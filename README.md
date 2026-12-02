# ComfyContainer

Podman-native container for [ComfyUI](https://github.com/Comfy-Org/ComfyUI), tuned for **NVIDIA Blackwell GPUs (SM100/SM120)** using PyTorch `cu134` wheels on an `nvidia/cuda:13.4.x-runtime` base.

## Quickstart

```bash
# Build the image (podman required; docker is NOT used)
make build

# Run with GPU passthrough (bind-mounts local data dirs for persistence)
make run
# ...then open http://localhost:8188
```

Or via compose (recommended for persistence + GPU):

```bash
podman compose up -d
```

The image can also be pulled from the registry once published:

```bash
podman pull ghcr.io/forkineye/comfycontainer:latest
```

### Host setup

- **Podman** with the `podman-compose` provider (`/usr/bin/podman-compose`).
- **NVIDIA GPU on the host** with the **NVIDIA Container Toolkit** installed
  (provides `/var/run/cdi/nvidia.yaml`; see "Running with GPU" below).
- No Docker required.
- Host paths `./data/{models,input,output,custom_nodes,temp,user}` are created by compose on first run and bind-mounted into the container. Put your models into `./data/models` (ComfyUI expects `models/checkpoints`, etc.).

### Persistence

All persistent state lives under `./data/` on the host:

| Host path                    | Container path                 |
|------------------------------|--------------------------------|
| `./data/models`              | `/opt/ComfyUI/models`          |
| `./data/input`               | `/opt/ComfyUI/input`           |
| `./data/output`              | `/opt/ComfyUI/output`          |
| `./data/custom_nodes`        | `/opt/ComfyUI/custom_nodes`    |
| `./data/temp`                | `/opt/ComfyUI/temp`            |
| `./data/user`                | `/opt/ComfyUI/user`            |

To change these paths, edit `compose.yml` (or the `-v` flags in `make run`).

### ComfyUI flags / port

Defaults baked into the image: `--listen 0.0.0.0` and `--port 8188`. Override at **build time** with `--build-arg COMFYUI_FLAGS=... --build-arg EXPOSED_PORT=...`, or at **runtime** via the `COMFYUI_FLAGS` / `EXPOSED_PORT` environment variables (see `compose.yml`).

## Build args

| Arg                     | Default                                   | Notes |
|-------------------------|-------------------------------------------|-------|
| `BASE_IMAGE`            | `docker.io/nvidia/cuda:13.4.3-runtime-ubuntu24.04`  | Runtime base (not devel). Check Docker Hub for the latest 13.4.x. |
| `COMFYUI_REF`           | `v0.47.0`                                 | ComfyUI tag to pin (`git ls-remote --tags`). |
| `TORCH_VERSION`         | `2.15.0`                                  | cu134 wheels (`https://download.pytorch.org/whl/cu134`). |
| `TORCHVISION_VERSION`   | `0.29.2`                                  | Pairs with torch 2.15.0. |
| `TORCH_INDEX_URL`       | `https://download.pytorch.org/whl/cu134`  | |
| `COMFYUI_FLAGS`         | `--listen 0.0.0.0`                        | Passed to `main.py`. |
| `EXPOSED_PORT`          | `8188`                                    | |
| `EXTRA_PIP_REQS`        | *(empty)*                                 | Comma-separated extra pip pins, e.g. `some-pkg==1.2.3`. |

## Running with GPU

The default target is **GPU 1, NVIDIA GeForce RTX 5060 Ti** (SM120, PCI 02:00.0),
leaving GPU 0 (RTX PRO 4000 Blackwell, PCI 01:00.0) free — e.g. if another
process is already using it (`basalt`).

```bash
# GPU 1 (RTX 5060 Ti) only — compose.yml / Makefile default:
podman run --rm --device nvidia.com/gpu=1 -p 8188:8188 ...
# or:
podman compose up -d

# GPU selection mapping (recheck after adding/removing GPUs):
nvidia-smi --query-gpu=index,name,uuid --format=csv,noheader
cat /var/run/cdi/nvidia.yaml
```

**Fedora + SELinux (enforcing):** inside the container the devices fail with
`Failed to initialize NVML: Insufficient Permissions` unless the
`container_use_devices` boolean is ON:

```bash
sudo setsebool -P container_use_devices on
```

(Without it, `--device nvidia.com/gpu=...` mounts libraries but device nodes stay
unaccessible. The `:z` suffix on data-dir mounts handles normal host-file SELinux
labels; it is already applied in `compose.yml` and the `make run` target.)

## Blackwell notes

- Target GPUs are NVIDIA Blackwell (SM100/SM120). PyTorch 2.15.x cu134 wheels include Blackwell kernels; **no flash-attn / sageattention / xformers** are installed by default — PyTorch SDPA auto-selects the best kernels (cuDNN / flash-style) on Blackwell.
- If you later need custom kernels, add them via `EXTRA_PIP_REQS` (or a `pip install` line in the Containerfile). Install a **devel** CUDA base (`-devel-ubuntu24.04`) if you need to compile something.
- Known risk: ComfyUI `requirements.txt` may need `--no-build-isolation` for some native deps. If the build fails, try the devel base.

## Versioning

- Base image tag scheme: `<comfyui-version>-<increment>`, e.g. `v0.47.0-1`. The increment is stored in `.release-version` and resets to `1` for a new ComfyUI base version.
- `main` branch builds tag `latest` + the computed `<comfyui>-<increment>`.
- Release tags (`v*`) additionally push that exact tag.
- Version computation: read `.release-version`, resolve the latest ComfyUI tag via `gh api repos/Comfy-Org/ComfyUI/releases/latest`, compute the suffix, then bump `.release-version` and commit the bump.

## Layout

```
Containerfile          # podman-native build
.containerignore       # keep build context small
.release-version       # integer increment (single-line)
.env.example           # documented defaults
compose.yml            # podman-compatible compose
Makefile               # build/run/push convenience
README.md              # this file
.github/workflows/build.yml  # CI: build + push to ghcr.io
```

## Safety

**No remote pushes (git push, `gh repo create`, ghcr.io) happen without explicit user approval.** Local files, local builds, and local commits are fine.
