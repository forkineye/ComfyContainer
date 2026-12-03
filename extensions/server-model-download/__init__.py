"""Server-side model download for the Missing Models list.

The self-hosted frontend's "Missing models" flow downloads via a browser
<a href="<url>" download> anchor, landing the file in the user's browser for
manual placement. This extension intercepts that click (see js/) and instead
fetches the file server-side into models/<directory>/, atomically, with a
job registry the frontend can poll.
"""

import logging
import os
import re
import threading
import time
import uuid
from urllib.parse import urlparse

import requests

WEB_DIRECTORY = "./js"
# No nodes to register — the extension is routes + JS only. An explicit empty
# dict (rather than omitting it) keeps the loader from logging a failed import.
NODE_CLASS_MAPPINGS = {}

LOGGER = logging.getLogger(__name__)

ALLOWED_HOSTS = {"huggingface.co", "civitai.com", "civitai.red"}
ALLOWED_EXTENSIONS = {".safetensors", ".sft", ".ckpt", ".pth", ".pt"}

_JOBS = {}
_ACTIVE = set()  # (directory_name, name) being downloaded right now
_JOBS_LOCK = threading.Lock()
MAX_JOBS = 100
MAX_CONCURRENT = 3
JOB_TTL_SECONDS = 3600


def _prune_jobs(now):
    with _JOBS_LOCK:
        stale = [jid for jid, job in _JOBS.items() if job["status"] != "downloading" and now - job["created"] > JOB_TTL_SECONDS]
        for jid in stale:
            del _JOBS[jid]
        if len(_JOBS) > MAX_JOBS:
            evictable = [jid for jid, job in _JOBS.items() if job["status"] != "downloading"]
            for jid in sorted(evictable, key=lambda j: _JOBS[j]["created"])[: max(0, len(_JOBS) - MAX_JOBS)]:
                del _JOBS[jid]


def _valid_url(raw):
    if not isinstance(raw, str):
        return None
    try:
        parts = urlparse(raw)
    except Exception:
        return None
    if parts.scheme not in ("http", "https"):
        return None
    host = (parts.hostname or "").lower()
    if host not in ALLOWED_HOSTS:
        return None
    return raw


def _valid_name(name):
    if not isinstance(name, str) or not name:
        return None
    if name != os.path.basename(name) or name.startswith("."):
        return None
    if os.path.splitext(name)[1].lower() not in ALLOWED_EXTENSIONS:
        return None
    return name


def _active_jobs():
    with _JOBS_LOCK:
        return [
            {
                "job_id": jid,
                "name": job.get("name"),
                "directory": job.get("directory"),
                "received_bytes": job["received"],
                "total_bytes": job["total"],
            }
            for jid, job in _JOBS.items()
            if job["status"] == "downloading"
        ]


def _valid_directory(directory):
    if not isinstance(directory, str) or not directory:
        return None
    if re.fullmatch(r"[A-Za-z0-9_\-.]+", directory) is None:
        return None
    import folder_paths

    try:
        paths = folder_paths.get_folder_paths(directory)
    except KeyError:
        return None
    return directory, paths


def _download_job(job_id, url, target_dir, name, directory_name, pid):
    tmp_path = os.path.join(target_dir, f".{name}.part-{pid}.{uuid.uuid4().hex[:8]}")
    target = os.path.join(target_dir, name)
    try:
        with requests.get(url, stream=True, timeout=(30, 60)) as resp:
            resp.raise_for_status()
            total = int(resp.headers.get("content-length") or 0) or None
            received = 0
            with open(tmp_path, "wb") as fh:
                for chunk in resp.iter_content(chunk_size=1 << 20):
                    if not chunk:
                        continue
                    fh.write(chunk)
                    received += len(chunk)
                    with _JOBS_LOCK:
                        job = _JOBS.get(job_id)
                        if job is not None:
                            job["received"] = received
                            job["total"] = total
        os.replace(tmp_path, target)
        with _JOBS_LOCK:
            job = _JOBS.get(job_id)
            if job is not None:
                job["status"] = "done"
                job["received"] = received
                job["total"] = total
    except Exception as exc:
        LOGGER.warning("server-model-download: job %s failed: %s", job_id, exc)
        with _JOBS_LOCK:
            job = _JOBS.get(job_id)
            if job is not None:
                job["status"] = "failed"
                job["error"] = str(exc)
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
    finally:
        with _JOBS_LOCK:
            _ACTIVE.discard((directory_name, name))


def _start_job(job_id, url, target_dir, name, directory_name):
    threading.Thread(
        target=_download_job,
        args=(job_id, url, target_dir, name, directory_name, os.getpid()),
        daemon=True,
    ).start()


def _handle_download(body):
    """Route logic, kept free of aiohttp so it can be tested without a server.

    Returns (status_code, payload_dict).
    """
    url = _valid_url(body.get("url"))
    name = _valid_name(body.get("name"))
    directory = _valid_directory(body.get("directory"))

    if url is None:
        return 400, {"error": "URL is not on an allowlisted host (huggingface.co, civitai.com, civitai.red)"}
    if name is None:
        return 400, {"error": "name must be a plain basename with an allowed extension (.safetensors, .sft, .ckpt, .pth, .pt)"}
    if directory is None:
        return 400, {"error": "directory is not a known model folder"}

    directory_name, paths = directory

    for path in paths:
        if os.path.exists(os.path.join(path, name)):
            return 409, {"error": f"{name} already exists in models/{directory_name}/"}

    target_dir = paths[0]
    try:
        os.makedirs(target_dir, exist_ok=True)
    except OSError as exc:
        return 500, {"error": f"cannot create models/{directory_name}: {exc}"}

    _prune_jobs(time.time())
    job_id = uuid.uuid4().hex[:12]
    key = (directory_name, name)
    with _JOBS_LOCK:
        if key in _ACTIVE:
            existing = next((jid for jid, job in _JOBS.items() if job.get("key") == key), None)
            payload = {"error": f"{name} is already being downloaded"}
            if existing:
                payload["job_id"] = existing
            return 409, payload
        downloading = sum(1 for job in _JOBS.values() if job["status"] == "downloading")
        if downloading >= MAX_CONCURRENT:
            return 429, {"error": "too many concurrent downloads"}
        _ACTIVE.add(key)
        _JOBS[job_id] = {
            "status": "downloading",
            "received": 0,
            "total": None,
            "error": None,
            "created": time.time(),
            "name": name,
            "directory": directory_name,
            "key": key,
        }

    try:
        _start_job(job_id, url, target_dir, name, directory_name)
    except Exception as exc:
        with _JOBS_LOCK:
            _ACTIVE.discard(key)
            _JOBS.pop(job_id, None)
        return 500, {"error": f"cannot start download: {exc}"}

    return 200, {"job_id": job_id}


def _handle_active():
    return 200, {"jobs": _active_jobs()}


def _handle_status(job_id):
    """Returns (status_code, payload_dict)."""
    job = _JOBS.get(job_id)
    if job is None:
        return 404, {"status": "failed", "error": "unknown job"}
    return 200, {
        "status": job["status"],
        "received_bytes": job["received"],
        "total_bytes": job["total"],
        "error": job["error"],
    }


def _register_routes():
    try:
        from server import PromptServer
    except ModuleNotFoundError as exc:
        if exc.name != "server":
            raise
        LOGGER.warning("server-model-download: server module unavailable; routes not registered")
        return
    server = getattr(PromptServer, "instance", None)
    if server is None:
        LOGGER.warning("server-model-download: PromptServer not ready yet; routes not registered")
        return

    @server.routes.post("/server_model_download/download")
    async def download(request):
        from aiohttp import web

        try:
            body = await request.json()
        except Exception:
            body = {}

        status, payload = _handle_download(body)
        if status == 200:
            return web.json_response(payload)
        return web.json_response(payload, status=status)

    @server.routes.get("/server_model_download/active")
    async def active(request):
        from aiohttp import web

        status_code, payload = _handle_active()
        return web.json_response(payload, status=status_code)

    @server.routes.get("/server_model_download/status/{job_id}")
    async def status(request):
        from aiohttp import web

        status_code, payload = _handle_status(request.match_info["job_id"])
        if status_code == 200:
            return web.json_response(payload)
        return web.json_response(payload, status=status_code)


_register_routes()
