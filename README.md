# ComfyContainer

Prebuilt container image for [ComfyUI](https://github.com/Comfy-Org/ComfyUI), tuned for
**NVIDIA Blackwell GPUs (SM100/SM120)** — PyTorch `cu134` wheels on an `nvidia/cuda`
runtime base.

**Nothing to build.** The image is published at `ghcr.io/forkineye/comfycontainer`. To use
it, copy the compose sample for your engine from this repo and run it with `podman compose`
or `docker compose` — no build step. (For building the image yourself, see
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).)

> **Security.** The container binds `0.0.0.0` with **no authentication**. Run it only on a
> **trusted local network** — never expose it to the internet or an untrusted network.

## Quickstart

Requires the host setup in [docs/INSTALL.md](docs/INSTALL.md) (NVIDIA driver, NVIDIA
Container Toolkit, podman or docker; SELinux boolean on Fedora).

```bash
# 1. Pick the compose sample matching your engine and rename it to compose.yml:
cp compose.podman.yml compose.yml   # podman (preferred)
# (or: cp compose.docker.yml compose.yml  # docker)

# 2. Start — compose.yml is the default filename
podman compose up -d                 # podman (or: docker compose up -d)

# 3. Open http://localhost:8188
```

That is the whole user-facing workflow — no make, no build, no flags.
`compose.yml` is gitignored; `podman compose pull` / `docker compose pull` fetches the image first if it is not cached.

## What you need

| Requirement | Notes |
|-------------|-------|
| An NVIDIA GPU (Blackwell SM100/SM120 tested; SM80/SM90 should work) | ComfyUI requires CUDA |
| The NVIDIA driver installed and working | `nvidia-smi` must print the GPU table on the host |
| The **NVIDIA Container Toolkit** | Provides the CDI device selector used for GPU access |
| podman >= 4 with `podman-compose`, **or** docker >= 25 | Auto-detected and documented per file; the compose sample you pick must match your engine |
| SELinux device access (Fedora enforcing hosts) | `sudo setsebool -P container_use_devices on` |
| ~10 GB free disk | Image + runtime model storage |

Full details, including distro-specific install commands: [docs/INSTALL.md](docs/INSTALL.md).

## Configuration

The compose samples read a few environment variables — all with sensible defaults, so no
`.env` file is required. Copy `.env.example` to `.env` (gitignored) to override.

| Variable | Default | Effect |
|----------|---------|--------|
| `DATA_DIR` | `./data` | Root directory for all bind-mounted runtime data (see below) |
| `GPU_SELECTOR` | `all` | Which GPUs to pass through — CDI index (`0`), UUID (`GPU-…`), or `all` |
| `EXPOSED_PORT` | `8188` | Port ComfyUI listens on (host port follows the same value) |
| `COMFYUI_FLAGS` | `--enable-manager --enable-manager-legacy-ui` | Flags passed to `main.py` at runtime |

**Keep the manager disabled** (it can download and install custom nodes over the network):

```bash
echo 'COMFYUI_FLAGS=' > .env
```

**Pin the ComfyUI release**: the published image is built from the latest ComfyUI release
at publish time — there is nothing to pin at runtime. Published images come in three tags:
`latest` (newest release — not moved by pre-release tags like `v1.2.0-rc1`), the release
tag (e.g. `v1.2.0`, the pin you want if you want a specific build), and the ComfyUI version
inside it (e.g. `v0.47.0`, for discovery). To
build your own against a specific release, see [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Data & persistence

All runtime state lives under `DATA_DIR` on the host (bind-mounted), one directory per
component: `models`, `input`, `output`, `custom_nodes`, `temp`, `user`. Override the root
with `DATA_DIR` in `.env`. ComfyUI expects `models/checkpoints/`, `models/loras/`,
`models/vae/`, etc. — create the subdirectories yourself; empty skeletons are not created.

The image bakes a small extension (`extensions/server-model-download/`) that makes the
frontend's "Missing models" Download button fetch files **server-side** into
`models/<directory>/` — no manual file moving. Only allowlisted hosts (huggingface.co,
civitai.com, civitai.red) and plain model basenames are fetched; anything else falls back
to the normal browser download. Your host-mounted `custom_nodes` directory keeps working
alongside it.

## GPUs

All GPUs are passed through by default. If another process is using a GPU on your host,
narrow the selector — **CDI index ≠ host CUDA index**, so check the mapping first:

```bash
nvidia-smi --query-gpu=index,name,uuid --format=csv,noheader
cat /var/run/cdi/nvidia.yaml
# then set GPU_SELECTOR in .env, e.g. GPU_SELECTOR=GPU-<uuid>
```

More detail (including why and when) in [docs/INSTALL.md](docs/INSTALL.md#7-choose-the-right-gpu-very-important).
To tune attention/kernel backends (SageAttention, Comfy Kitchen INT8, split cross-attention,
triton for quantized ops, …), see [docs/GPU.md](docs/GPU.md).

## Security & flags

- Port is exposed on `0.0.0.0` with **no authentication** — trusted local network only.
- The sample compose files enable the **ComfyUI-Manager** at runtime (it downloads and
  installs custom nodes — a network trust decision). Set `COMFYUI_FLAGS=` (empty) in `.env`
  to keep it disabled. The image itself bakes no flags.
- The baked model-download extension is in the same trust class as the manager.

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `Failed to initialize NVML: Insufficient Permissions` | SELinux boolean off — `sudo setsebool -P container_use_devices on` |
| `unresolvable CDI devices nvidia.com/gpu=...` | NVIDIA Container Toolkit missing — install it (needs `/var/run/cdi/nvidia.yaml`) |
| Wrong GPU used (e.g. busy) | Check the CDI mapping (see GPUs above); set `GPU_SELECTOR` |
| `curl: (7) Failed to connect` | Not running yet or wrong port — check `podman ps`/`docker ps`, then `podman compose logs` / `docker compose logs` |
| Cannot reach the port from another machine | Host firewall (e.g. firewalld/ufw) blocking the published port — allow it (e.g. `sudo firewall-cmd --permanent --add-port=${EXPOSED_PORT:-8188}/tcp && sudo firewall-cmd --reload`) |
| `Failed to remove temp directory ...` | Harmless — `temp` is a bind mount; ComfyUI continues |

Full troubleshooting table (and logs, GPU selection depth): [docs/INSTALL.md](docs/INSTALL.md#11-troubleshooting).

## Documentation

- [docs/INSTALL.md](docs/INSTALL.md) — full installation guide: requirements, engine setup, NVIDIA Container Toolkit, SELinux, GPU selection, run, verify, troubleshooting.
- [docs/GPU.md](docs/GPU.md) — GPU attention & kernel backend reference (defaults are right for normal use).
- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) — building, versioning, testing, layout (developers only).
