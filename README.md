# ComfyContainer

Podman-native container for [ComfyUI](https://github.com/Comfy-Org/ComfyUI), built for
**NVIDIA Blackwell GPUs (SM100/SM120)** using PyTorch `cu134` wheels on an
`nvidia/cuda:13.4.x-runtime` base.

**👉 New to this host? Start with [docs/INSTALL.md](docs/INSTALL.md)** — the full,
step-by-step installation guide (system requirements, NVIDIA Container Toolkit,
SELinux config, GPU selection, build & run, troubleshooting).

## Quickstart (assuming the install steps are done)

```bash
# Build the image (podman; docker is NOT used)
make build

# Run with GPU passthrough (persistent ./data/* mounts)
podman compose up -d        # recommended
# ...or: make run           # foreground
# ...then open http://localhost:8188
```

Once published, pull instead of build:

```bash
podman pull ghcr.io/forkineye/comfycontainer:latest
```

## Layout

```
Containerfile              # podman-native build
.containerignore           # keep build context small
.release-version           # integer increment (single-line)
.env.example               # documented defaults
compose.yml                # podman-compatible compose
Makefile                   # build/run/push convenience
docs/INSTALL.md            # FULL installation guide (start here)
README.md                  # this file
.github/workflows/build.yml  # CI: build + push to ghcr.io
```

## Shortcuts

- **Host paths**: `./data/{models,input,output,custom_nodes,temp,user}` (created on first
  run; edit `compose.yml` to change). SELinux-safe `:z` labels are already applied.
- **GPU**: defaults to GPU 1 (RTX 5060 Ti) so GPU 0 stays free. See
  [docs/INSTALL.md](docs/INSTALL.md#7-choose-the-right-gpu-very-important) for selection.
- **SELinux**: `sudo setsebool -P container_use_devices on` is required on Fedora enforcing hosts.
- **Flags/port**: defaults `--listen 0.0.0.0 --port 8188` (build arg `COMFYUI_FLAGS` / `EXPOSED_PORT`).

## Build args

| Arg | Default | Notes |
|-----|---------|-------|
| `BASE_IMAGE` | `docker.io/nvidia/cuda:13.4.3-runtime-ubuntu24.04` | Runtime base (not devel). |
| `COMFYUI_REF` | `v0.47.0` | ComfyUI tag to pin. |
| `TORCH_VERSION` | `2.15.0` | cu134 wheels. |
| `TORCHVISION_VERSION` | `0.29.2` | Pairs with torch 2.15.0. |
| `TORCH_INDEX_URL` | `https://download.pytorch.org/whl/cu134` | |
| `COMFYUI_FLAGS` | `--listen 0.0.0.0` | Passed to `main.py`. |
| `EXPOSED_PORT` | `8188` | |
| `EXTRA_PIP_REQS` | *(empty)* | Comma-separated extra pip pins. |

## Versioning

- Base image tag scheme: `<comfyui-version>-<increment>`, e.g. `v0.47.0-1`. Increment is
  stored in `.release-version` and resets to `1` for a new ComfyUI base version.
- `main` branch builds tag `latest` + the computed `<comfyui>-<increment>`.
- Release tags (`v*`) additionally push that exact tag.

## Safety

**No remote pushes (git push, `gh repo create`, ghcr.io) happen without explicit user
approval.** Local files, local builds, and local commits are fine.
