"""Unit tests for extensions/server-model-download/__init__.py.

Run from the repo root: python3 -m unittest discover -s tests -v
No third-party dependencies (no ComfyUI / aiohttp required).
"""

import importlib.util
import sys
import tempfile
import time
import types
import unittest
from pathlib import Path
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parent.parent
EXT_INIT = REPO_ROOT / "extensions" / "server-model-download" / "__init__.py"

spec = importlib.util.spec_from_file_location("server_model_download", EXT_INIT)
ext = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ext)


def load_fake_folder_paths(paths_by_directory):
    """A fake `folder_paths` module for _valid_directory."""
    fake = types.ModuleType("folder_paths")

    def get_folder_paths(directory):
        try:
            return paths_by_directory[directory]
        except KeyError:
            raise KeyError(directory)

    fake.get_folder_paths = get_folder_paths
    return fake


class ValidationTests(unittest.TestCase):
    def test_valid_url_accepts_allowlisted_hosts(self):
        for host in ("huggingface.co", "civitai.com", "civitai.red"):
            self.assertEqual(
                ext._valid_url(f"https://{host}/models/x/y.safetensors"),
                f"https://{host}/models/x/y.safetensors",
            )

    def test_valid_url_is_case_insensitive_on_host(self):
        self.assertIsNotNone(ext._valid_url("https://HuggingFace.CO/x"))

    def test_valid_url_rejects_bad_schemes_and_hosts(self):
        self.assertIsNone(ext._valid_url("ftp://huggingface.co/x"))
        self.assertIsNone(ext._valid_url("file:///etc/passwd"))
        self.assertIsNone(ext._valid_url("https://evil.example.com/x"))
        self.assertIsNone(ext._valid_url("https://huggingface.co.evil.com/x"))

    def test_valid_url_rejects_non_strings(self):
        self.assertIsNone(ext._valid_url(None))
        self.assertIsNone(ext._valid_url(123))
        self.assertIsNone(ext._valid_url(""))

    def test_valid_name_rejects_path_traversal(self):
        self.assertIsNone(ext._valid_name("../evil.safetensors"))
        self.assertIsNone(ext._valid_name("sub/dir.safetensors"))
        self.assertIsNone(ext._valid_name("/abs.safetensors"))

    def test_valid_name_rejects_hidden_and_unsupported(self):
        self.assertIsNone(ext._valid_name(".hidden.safetensors"))
        self.assertIsNone(ext._valid_name("model.exe"))
        self.assertIsNone(ext._valid_name("model"))
        self.assertIsNone(ext._valid_name(""))
        self.assertIsNone(ext._valid_name(None))

    def test_valid_name_accepts_plain_basenames(self):
        for name in ("model.safetensors", "a.sft", "b.ckpt", "c.pth", "d.pt"):
            self.assertEqual(ext._valid_name(name), name)
        self.assertEqual(ext._valid_name("MODEL.SAFETENSORS"), "MODEL.SAFETENSORS")

    def test_valid_directory_rejects_bad_names(self):
        self.assertIsNone(ext._valid_directory(""))
        self.assertIsNone(ext._valid_directory("a/b"))
        self.assertIsNone(ext._valid_directory("a b"))
        self.assertIsNone(ext._valid_directory(None))

    def test_valid_directory_rejects_unknown_directory(self):
        with mock.patch.dict(sys.modules, {"folder_paths": load_fake_folder_paths({})}):
            self.assertIsNone(ext._valid_directory("checkpoints"))

    def test_valid_directory_returns_paths_for_known_directory(self):
        fake = load_fake_folder_paths({"checkpoints": ["/tmp/models/checkpoints"]})
        with mock.patch.dict(sys.modules, {"folder_paths": fake}):
            result = ext._valid_directory("checkpoints")
        self.assertEqual(result, ("checkpoints", ["/tmp/models/checkpoints"]))


class RouteLogicTests(unittest.TestCase):
    def setUp(self):
        # Fresh registry + a capture-only job spawner; reset after each test.
        with ext._JOBS_LOCK:
            ext._JOBS.clear()
            ext._ACTIVE.clear()
        self.spawned = []
        self._patcher = mock.patch.object(ext, "_start_job", side_effect=lambda *a: self.spawned.append(a))
        self._patcher.start()
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.target_dir = self.tmp.name
        self.folder_paths = load_fake_folder_paths({"checkpoints": [self.target_dir]})
        patcher = mock.patch.dict(sys.modules, {"folder_paths": self.folder_paths})
        patcher.start()
        self.addCleanup(patcher.stop)

    def tearDown(self):
        self._patcher.stop()
        with ext._JOBS_LOCK:
            ext._JOBS.clear()
            ext._ACTIVE.clear()

    def download(self, **overrides):
        body = {"url": "https://huggingface.co/x/model.safetensors",
                "name": "model.safetensors",
                "directory": "checkpoints"}
        body.update(overrides)
        return ext._handle_download(body)

    def test_download_creates_job_and_spawns_it(self):
        status, payload = self.download()
        self.assertEqual(status, 200)
        self.assertIn("job_id", payload)
        self.assertEqual(len(self.spawned), 1)
        job_id, url, target_dir, name, directory_name = self.spawned[0]
        self.assertEqual(job_id, payload["job_id"])
        self.assertEqual(name, "model.safetensors")
        self.assertEqual(directory_name, "checkpoints")
        self.assertEqual(target_dir, self.target_dir)

    def test_download_rejects_bad_url_name_directory(self):
        self.assertEqual(self.download(url="https://evil.example.com/x")[0], 400)
        self.assertEqual(self.download(name="../evil.safetensors")[0], 400)
        self.assertEqual(self.download(directory="nope")[0], 400)
        self.assertEqual(self.download(url=None)[0], 400)
        self.assertEqual(len(self.spawned), 0)

    def test_download_rejected_when_file_exists(self):
        existing = Path(self.target_dir) / "model.safetensors"
        existing.write_text("x")
        status, payload = self.download()
        self.assertEqual(status, 409)
        self.assertIn("already exists", payload["error"])

    def test_download_rejected_when_already_downloading(self):
        status, _ = self.download()
        self.assertEqual(status, 200)
        status, payload = self.download()
        self.assertEqual(status, 409)
        self.assertIn("already being downloaded", payload["error"])
        self.assertEqual(payload.get("job_id"), self.spawned[0][0])

    def test_active_lists_downloading_jobs(self):
        self.assertEqual(ext._handle_active()[1], {"jobs": []})
        status, payload = self.download()
        self.assertEqual(status, 200)
        _, active = ext._handle_active()
        self.assertEqual(len(active["jobs"]), 1)
        job = active["jobs"][0]
        self.assertEqual(job["job_id"], payload["job_id"])
        self.assertEqual(job["name"], "model.safetensors")
        self.assertEqual(job["directory"], "checkpoints")
        self.assertEqual(job["received_bytes"], 0)
        self.assertIsNone(job["total_bytes"])

    def test_prune_keeps_downloading_jobs_even_when_stale(self):
        self.download()
        job_id = self.spawned[0][0]
        with ext._JOBS_LOCK:
            ext._JOBS[job_id]["created"] = time.time() - ext.JOB_TTL_SECONDS - 1
        ext._prune_jobs(time.time())
        self.assertIn(job_id, ext._JOBS)
        with ext._JOBS_LOCK:
            ext._JOBS[job_id]["status"] = "done"
        ext._prune_jobs(time.time())
        self.assertNotIn(job_id, ext._JOBS)

    def test_active_excludes_finished_jobs(self):
        self.download()
        job_id = self.spawned[0][0]
        with ext._JOBS_LOCK:
            ext._JOBS[job_id]["status"] = "done"
        _, active = ext._handle_active()
        self.assertEqual(active["jobs"], [])

    def test_download_rejected_when_too_many_concurrent(self):
        with ext._JOBS_LOCK:
            for i in range(ext.MAX_CONCURRENT):
                ext._JOBS[f"job{i}"] = {"status": "downloading", "received": 0,
                                       "total": None, "error": None, "created": time.time()}
        status, payload = self.download()
        self.assertEqual(status, 429)
        self.assertIn("too many concurrent", payload["error"])

    def test_download_500s_and_cleans_up_if_spawn_fails(self):
        self._patcher.stop()
        failing = mock.patch.object(ext, "_start_job", side_effect=RuntimeError("boom"))
        failing.start()
        self.addCleanup(failing.stop)
        status, payload = self.download()
        self.assertEqual(status, 500)
        self.assertIn("cannot start download", payload["error"])
        with ext._JOBS_LOCK:
            self.assertEqual(ext._JOBS, {})
            self.assertEqual(ext._ACTIVE, set())

    def test_handle_status_unknown_job_404(self):
        status, payload = ext._handle_status("does-not-exist")
        self.assertEqual(status, 404)
        self.assertEqual(payload["status"], "failed")

    def test_handle_status_known_job(self):
        self.download()
        job_id = self.spawned[0][0]
        status, payload = ext._handle_status(job_id)
        self.assertEqual(status, 200)
        self.assertEqual(payload["status"], "downloading")
        self.assertEqual(payload["received_bytes"], 0)
        self.assertIsNone(payload["total_bytes"])


if __name__ == "__main__":
    unittest.main()
