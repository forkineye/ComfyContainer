# Installing ComfyContainer

For the short version, see the [README](../README.md). This guide is the full, step-by-step reference.

This guide walks a human through everything needed to run the ComfyUI container on a
GPU host — from a clean Fedora/RHEL-like system to a serving ComfyUI at
`http://localhost:<EXPOSED_PORT>` (8188 by default — the configured
`EXPOSED_PORT` if you changed it). It covers the host GPU tooling, the NVIDIA Container Toolkit,
SELinux, and the ComfyContainer build/run itself.

Everything is tested on **Fedora 45, x86_64, Podman 6.2.0 + podman-compose 1.6.0,
NVIDIA driver 620.70.06, NVIDIA Container Toolkit 1.20.2** on a multi-GPU host. Docker is
supported, too — every script and automation uses podman when it is available and
falls back to docker otherwise.

---

## 1. What you need (system requirements)

| Requirement | Why |
|------------|-----|
| A 64-bit Linux host (Fedora/RHEL-like tested; other distros should work — adjust the package commands) | The container is an OCI image; the host provides the kernel |
| podman >= 4 and `podman-compose` (preferred) **or** docker >= 25 | Container engine — auto-detected (podman wins when both are available) |
| An NVIDIA GPU (Blackwell SM100/SM120 tested; SM80/SM90 should also work) | ComfyUI requires CUDA |
| The NVIDIA driver installed and working | `nvidia-smi` must print the GPU table on the host |
| The **NVIDIA Container Toolkit** (provides the CDI spec used for GPU access) | Without it, `--device nvidia.com/gpu=...` fails |
| SELinux **not blocking device access** (Fedora enforcing: `container_use_devices` boolean ON) | The devices stay inaccessible ("Insufficient Permissions") otherwise |
| ~10 GB free disk (build context + pip cache + image, plus model storage at runtime) | ComfyUI clones ~400 MB of Python code; torch pulls ~2.5 GB of cu134 wheels |

Not required: a CUDA toolkit on the host (only the driver), `nvidia-smi`
inside the container (the image ships its own CUDA runtime).

---

## 2. Verify the host before installing anything

```bash
nvidia-smi                  # prints the GPU table; if it fails, fix the driver first
scripts/detect-engine.sh    # prints "podman" or "docker" (the engine used below)
podman --version            # podman path (e.g. 6.2.0)
podman-compose --version    # podman path
# docker path: docker --version && docker compose version
```

If `nvidia-smi` fails, install/reinstall the NVIDIA driver for your distro (Fedora:
`sudo dnf install kmod-nvidia xorg-x11-drv-nvidia` — see the
[NVIDIA documentation](https://docs.nvidia.com/datacenter/tesla/tesla-linux-driver/)
for your exact distro; Secure Boot must be disabled or signed in some cases).

---

## 3. Install the container engine (podman preferred, docker also supported)

Detect the engine with `scripts/detect-engine.sh`. Podman wins when both are
available.

**Podman (default):**

```bash
sudo dnf install -y podman podman-compose
```

(Ubuntu/Debian equivalent: `sudo apt install podman podman-compose` — note the NVIDIA
toolkit and SELinux steps below are Fedora-specific; on non-SELinux systems skip that step.)

**Docker (fallback):**

```bash
# Fedora: sudo dnf install -y docker  (docker compose plugin: sudo dnf install -y docker-compose-plugin)
# Ubuntu/Debian: sudo apt install -y docker.io docker-compose-v2
```

Requires docker >= 25 (CDI device-selector support) with the NVIDIA Container
Toolkit. No `podman-compose` needed — `docker compose` handles the compose file, and
`compose.docker.yml` is the committed docker equivalent — no variant generation, no make step.

---

## 4. Install the NVIDIA Container Toolkit

This provides `/var/run/cdi/nvidia.yaml`, which lets podman (and docker >= 25) pass
specific GPUs into a container via `--device nvidia.com/gpu=<selector>`.

The simplest path (recommended):

```bash
# 1. Add the vendor repo (one-line repo file, official NVIDIA source)
sudo curl -sSL https://nvidia.github.io/libnvidia-container/stable/nvidia-container-toolkit.repo \
  -o /etc/yum.repos.d/nvidia-container-toolkit.repo

# 2. Install it
sudo dnf install -y nvidia-container-toolkit
```

The install may prompt for a GPG key import (`"Is this ok [y/N]?"`) — answer `y`
(the key is the official NVIDIA one: `nvidia.github.io/libnvidia-container/gpgkey`).
If you prefer not to trust the prompt, import the key first:

```bash
sudo rpm --import https://nvidia.github.io/libnvidia-container/gpgkey
```

Verify:

```bash
nvidia-ctk cdi list
# -> nvidia.com/gpu=0, =1, =GPU-<uuid>..., =all

cat /var/run/cdi/nvidia.yaml   # shows which CDI name maps to which /dev/nvidiaN
```

> **Note:** running `dnf install` can appear to hang at the GPG prompt — do not
> interrupt it; just answer the prompt (or import the key first).

---

## 5. Configure SELinux (Fedora enforcing hosts only)

On a Fedora host with SELinux enforcing, **all** NVIDIA devices inside containers fail
with `Failed to initialize NVML: Insufficient Permissions` — even with the toolkit
properly installed — until you enable the device-access boolean:

```bash
sudo setsebool -P container_use_devices on
getsebool container_use_devices
# -> container_use_devices --> on
```

This is a narrow, persistent change: it only allows containers to use the device nodes
they are explicitly granted. It keeps the rest of SELinux isolation for all containers.
(The alternative `--security-opt label=disable` on a per-container basis works but
drops SELinux separation for that container — avoid it when the boolean is available.)

---

## 6. Get the image

The recommended path is to use the published image — no source checkout or build needed:

```bash
# Pick the sample compose file matching your engine and rename it to compose.yml:
#   podman (default)          docker
#   mv compose.podman.yml compose.yml   mv compose.docker.yml compose.yml
# (compose.yml is gitignored — plain `podman compose up -d` / `docker compose up -d` works;
#  make sure the image is present first: `podman compose pull`. The samples carry no
#  `build:` section — building is the Makefile's job; a missing image here fails, not builds)
```

If you only have the image locally (not from a registry), or you are developing the
image itself, follow the build path in step 8 instead.

---

## 7. Choose the right GPU (very important)

**The shipped samples pass every GPU through (`nvidia.com/gpu=all`) by default.** That
is the right choice for a dedicated ComfyUI host — if another process is already using
one of your GPUs, narrow the selector instead of hand-editing flags:

```bash
# If another process is already using a GPU on this host, pass through only the
# idle one (one-shot — then verify with nvidia-smi inside the container):
GPU_SELECTOR=<index-or-uuid> podman compose up -d
# ...or, persistently (.env is gitignored):
#   echo 'GPU_SELECTOR=<index-or-uuid>' > .env
```

If you add/remove GPUs, or the indices look wrong, recheck the mapping:

```bash
# 1. See which host index / name / UUID your GPU is:
nvidia-smi --query-gpu=index,name,uuid --format=csv,noheader

# 2. Check which CDI name maps to it (CDI index N is NOT the same as host CUDA index):
cat /var/run/cdi/nvidia.yaml

# 3. Select it (replace INDEX with the CDI index for the GPU you want):
<engine> run --rm --device nvidia.com/gpu=INDEX <image> nvidia-smi
```
(`<engine>` = `scripts/detect-engine.sh`, e.g. `podman` or `docker`.)

The `devices:` section of both compose samples defaults to
`all`; override via `GPU_SELECTOR` (in `.env`) or an edit of `devices:` — e.g.
`"nvidia.com/gpu=0"`, or `"nvidia.com/gpu=GPU-<uuid>"` for the most precise selector.

---

## 8. Build the image (optional — development only)

Skip this for normal installs — use the published image from step 6. Build from scratch
only if you are developing the image or want different pinned defaults — see
[DEVELOPMENT.md](DEVELOPMENT.md) for the full build reference:

```bash
cd ComfyContainer
make build   # or: <engine> build ... — engine is auto-detected
```

This runs `<engine> build` with the defaults from `Containerfile` (`COMFYUI_REF` is not pinned — it resolves to the latest release, or fails):

| Build arg | Default |
|-----------|---------|
| `BASE_IMAGE` | `docker.io/nvidia/cuda:13.4.3-runtime-ubuntu24.04` |
| `COMFYUI_REF` | *(latest release — not pinned)* |
| `TORCH_VERSION` | `2.15.0` |
| `TORCHVISION_VERSION` | `0.29.2` |
| `TORCH_INDEX_URL` | `https://download.pytorch.org/whl/cu134` |
| `COMFYUI_FLAGS` | *(empty)* | Extra flags for `main.py`. The image bakes none — the compose samples enable the manager by default; see the security note below. |
| `EXPOSED_PORT` | `8188` |
| `EXTRA_PIP_REQS` | *(empty)* — comma-separated extra pip pins |

Use `<engine> build ... --build-arg <NAME>=<value>` directly, or edit the defaults, if you
want to change any of them. The build needs **no GPU** — it only needs network access
to the PyTorch wheel index and GitHub.

**Security note.** The container binds `0.0.0.0` (all interfaces) with **no
authentication**. Run the container only on a **trusted local network** — never
expose it to the internet or an untrusted network. The sample compose files enable
the ComfyUI-Manager by default (it can download and install custom nodes over the
network) — set `COMFYUI_FLAGS=` (empty) in `.env` to keep it disabled.

---

## 9. Run it (compose only — no make)

Both sample compose files are committed — rename the one matching your
engine to `compose.yml` (gitignored), then use the default filename:

```bash
# podman
mv compose.podman.yml compose.yml
podman compose up -d

# docker
mv compose.docker.yml compose.yml
docker compose up -d
```

The compose file
bind-mounts one directory per runtime component (`models`, `input`, `output`, `custom_nodes`,
`temp`, `user`) into `/opt/ComfyUI/<same>`, with all of them rooted at `DATA_DIR` (default `./data`),
and passes all GPUs via `devices: ["nvidia.com/gpu=${GPU_SELECTOR:-all}"]`
(narrow with `GPU_SELECTOR` in `.env`).
The podman sample carries SELinux `:z` mount labels (needed on Fedora enforcing
hosts); the docker sample is the same file without those labels — docker handles
mount labels itself. The podman sample sets the labels via the long syntax
(`bind: {selinux: z}`), which also keeps paths containing colons or spaces from
breaking the mount.

Runtime flags are passed via the `COMFYUI_FLAGS` environment variable, which
overrides the image's baked default (none — the image bakes no flags). The sample
compose files pass `--enable-manager --enable-manager-legacy-ui` by default; set
`COMFYUI_FLAGS=` (empty) in `.env` to keep the manager disabled.

Then open **http://localhost:<EXPOSED_PORT>** (8188 by default).

### Persistence

All runtime state lives under `DATA_DIR` (default `./data`) on the host (bind-mounted).
Set `DATA_DIR` in `.env` to relocate the root. Put your models into the `models`
subdirectory of `DATA_DIR` — ComfyUI expects `models/checkpoints/`, `models/loras/`, `models/vae/`
etc. (create the subdirectories yourself; the empty skeletons are not created for you).

The image also bakes a small extension (`extensions/server-model-download/` in the repo,
installed into `/opt/ComfyUI/baked_custom_nodes/` inside the image) that makes the
frontend's "Missing models" **Download** button fetch the file **server-side** into
`models/<directory>/` — no manual file moving. Only allowlisted hosts (huggingface.co,
civitai.com, civitai.red) and plain model basenames are fetched; anything else falls back
to the normal browser download. The extension auto-loads via the image's baked
`extra_model_paths.yaml` — no flags or compose changes — and your host-mounted
`custom_nodes` subdirectory under `DATA_DIR` keeps working alongside it. The new endpoint is intentionally the
same trust class as the otherwise-enabled ComfyUI-Manager node installs; do not expose
the container beyond the trusted network.

---

## 10. Verify the installation

```bash
# 1. Services serving...
curl -fsS http://127.0.0.1:<EXPOSED_PORT>/ | head -5  # default port: 8188

# 2. GPU really inside the container:
<engine> run --rm --device nvidia.com/gpu=all \
  docker.io/nvidia/cuda:13.4.3-runtime-ubuntu24.04 \
  nvidia-smi --query-gpu=index,name,memory.total --format=csv,noheader

# 3. Inside ComfyContainer, torch sees the GPU:
<engine> run --rm --device nvidia.com/gpu=all \
  ghcr.io/forkineye/comfycontainer:latest \
  python3 -c 'import torch; print(torch.cuda.get_device_name(0))'
```

(Use `GPU_SELECTOR`/a narrow selector in the above for local testing — see step 7.)

---

## 11. Troubleshooting

| Symptom | Cause / fix |
|---------|-------------|
| `Failed to initialize NVML: Insufficient Permissions` in the container | SELinux boolean off → `sudo setsebool -P container_use_devices on` |
| `unresolvable CDI devices nvidia.com/gpu=...` | NVIDIA Container Toolkit missing/not generated → install it (step 4); check `/var/run/cdi/nvidia.yaml` exists |
| Wrong GPU used (e.g. a GPU that is busy) | CDI index ≠ host CUDA index; check the mapping in step 7 and edit the selector accordingly |
| `ls: cannot access '/opt/ComfyUI/custom_nodes': Permission denied` | SELinux shared label missing → add `:z` to host-dir mounts (default in the podman compose sample) |
| `Failed to remove temp directory /opt/ComfyUI/temp: Device or resource busy` | Harmless — `temp` is a bind mount; ComfyUI continues |
| `nvidia-smi` shows both GPUs | Default is `all` — if you want only one GPU, set `GPU_SELECTOR` (step 7) to the CDI index/UUID you want |
| `curl: (7) Failed to connect` | Not running yet, or wrong port → check `podman ps`/`docker ps` and the host port mapping in compose; see logs: `podman compose logs` / `docker compose logs` |
| GPU in use by another process (e.g. another container/workload) | Narrow the selector to the idle GPU: `GPU_SELECTOR=<index-or-uuid>` (step 7) |

---

## 12. Optional: per-host overrides

- **Attention & kernel backends**: the image runs the **default PyTorch SDPA attention**
  (with FLASH→CUDNN→EFFICIENT→MATH priority) and the **cuda** kernel backend (triton
  disabled — see the "Compute backends & attention paths" section of
  [docs/GPU.md](GPU.md)). Enable triton only for
  quantized/weight-only paths and only after measuring a win:
  `python3 main.py ... --enable-triton-backend`. See docs/GPU.md for when to install
  `sageattn3` / `flash-attn` and how to select `"comfy_kitchen_int8"` attention.

- **Different GPU**: set `GPU_SELECTOR` in `.env`, or edit `devices:` in your `compose.yml` (step 7).
- **Different port**: set `EXPOSED_PORT` in `.env` — the published host port and the container's listen port follow it. To bake a different default
  into the image, also pass `--build-arg EXPOSED_PORT=<n>`.
- **Extra pip packages**: add `EXTRA_PIP_REQS` build arg (comma-separated pins, e.g.
  `EXTRA_PIP_REQS=some-pkg==1.2.3`) or bake them into the `Containerfile`.
- **`.env`**: copy `.env.example` to `.env` and adjust (`.env` is gitignored).
