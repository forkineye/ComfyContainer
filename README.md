# ComfyContainer

Podman-first container for [ComfyUI](https://github.com/Comfy-Org/ComfyUI), built for
**NVIDIA Blackwell GPUs (SM100/SM120)** using PyTorch `cu134` wheels on an
`nvidia/cuda:13.4.x-runtime` base.

**Container engine:** podman (preferred) or docker — auto-detected everywhere
(Makefile, scripts, CI). Podman wins whenever it is available.

**👉 New to this host? Start with [docs/INSTALL.md](docs/INSTALL.md)** — the full,
step-by-step installation guide (system requirements, NVIDIA Container Toolkit,
SELinux config, GPU selection, build & run, troubleshooting).

## Quickstart (assuming the install steps are done)

No build needed once published — download and run with either compose file:

```bash
# 1. Pick the sample matching your engine, and rename it to compose.yml:
mv compose.podman.yml compose.yml    # podman (default)
# (or: mv compose.docker.yml compose.yml  # docker)

# 2. Download and run — compose.yml is the default filename
podman compose up -d     # podman (or: docker compose up -d)

# ...then open http://localhost:8188
```

Or build the image first, then run:

```bash
make build                  # engine auto-detected: podman, else docker
make up                     # compose, background
# ...or: make run           # foreground
```

Once published, you can pull instead of build:

```bash
podman pull ghcr.io/forkineye/comfycontainer:latest    # or: docker pull ...
```

## Container engines

Everything in this repository detects the container engine at runtime
(Makefile, scripts, CI); wherever you use make, the detected engine is used:

- **podman** (preferred, default) — used when installed. `compose.podman.yml` holds
  the SELinux `:z` mount labels needed on Fedora enforcing hosts.
- **docker** — used when podman is absent. `compose.docker.yml` is the
  equivalent sample (same content without the podman-only `:z` labels).
  Docker also accepts the CDI device selector
  (`--device nvidia.com/gpu=all` by default) on modern versions (>= 25) with the NVIDIA
  Container Toolkit.

Both compose files are committed as copy-paste samples — rename the one
matching your engine to `compose.yml` (gitignored) and use the default
filename, no make required:

```bash
mv compose.podman.yml compose.yml    # podman sample
# (or: mv compose.docker.yml compose.yml  # docker sample)

podman compose up -d                 # podman (or: docker compose up -d)
```

Use `scripts/detect-engine.sh` to print the detected engine, and
`make check-compose` to validate the compose file for the active engine.

## Compute backends & attention paths

There are two distinct "backend" layers in ComfyUI, and it helps to keep them apart:

1. **`comfy-kitchen` kernel backends** (cuda / eager / triton / hip / ascend) — GPU kernels
   used for quantized/weight-only ops. (Default: cuda, no triton.)
2. **Attention implementation** (pytorch SDPA, xformers, SageAttention, flash-attn,
   Comfy Kitchen int8/sol, split/quad cross-attention) — the algorithm used for the
   standard attention layers. (Default: PyTorch SDPA on NVIDIA.)

Both are selected at launch; the attention layer is the one users usually care about.

### Attention implementation (dense attention layers)

| Implementation | Flag / how selected | In this image | When to use |
|----------------|---------------------|----------------|-------------|
| **PyTorch SDPA** (default) | Automatic on NVIDIA + torch ≥ 2 | ✅ enabled | Standard generation on Blackwell (SM100/SM120). Uses `sdpa_kernel` with priority **FLASH_ATTENTION → CUDNN_ATTENTION → EFFICIENT_ATTENTION → MATH** (set via `set_priority=True`), plus native GQA support when the hardware can use it. Best general choice; no extra setup. |
| **xformers** | Auto-enabled when `xformers` is installed (`--disable-xformers` to turn off) | ❌ not installed | Optional memory/speed win on large-resolution workloads when `xformers` is installed. Not needed for typical image gen at 1024px. |
| **SageAttention** (classic, `sageattention`) | `--use-sage-attention` | ❌ not installed | Install `sageattention` (`pip install sageattention`); ~2x on long-sequence workloads on Ampere+. Not auto-selected; exclusive with pytorch/flash/ck/split/quad. |
| **SageAttention3 (Blackwell-optimized, `sageattn3`)** | Auto-registered as `"sage3"` attention fn (models/checkpoints or workflows can select it) | ❌ not installed | Install `sageattn3`; designed specifically for Blackwell (sm120). Falls back to PyTorch for head_dim ≥ 256, seq ≤ 1024, non-fp16/bf16, or masked attention. Best choice for long-sequence/large-res Blackwell runs once installed. |
| **FlashAttention** (`flash-attn` package) | `--use-flash-attention` | ❌ not installed | Install `flash-attn` (`pip install flash-attn`); used for large-batch/long-sequence attention when flash kernels are available. Exclusive with the others. |
| **Comfy Kitchen INT8 attention** | `--use-ck-attention`, or the **Model Attention Backend** node ("comfy kitchen attention"), or checkpoint config | ✅ available | Quantized INT8 attention for NVIDIA/AMD. Worth A/B testing for **quantized/weight-only model** workloads or low-VRAM situations. Being a separate kernel, it does not change fp16/bf16 default behaviour. |
| **Comfy Kitchen sol_attention (sparse)** | Checkpoint config `"comfy_kitchen_sol"` | ✅ available | Long-sequence sparse attention (sink blocks); used by the sparse-attention nodes (`comfy_extras/nodes_sparse_attention.py`). Not a general default. |
| **Split / quad cross-attention** | `--use-split-cross-attention` / `--use-quad-cross-attention` | ✅ (pure pytorch) | Memory-saving cross-attention for **large/long cross-context** workloads. `--use-split-cross-attention` trades a bit of speed for lower memory; `--use-quad-cross-attention` is sub-quadratic (higher ceiling, more overhead). Both are ignored when xformers is used. |

**Notes:**

- All `--use-*` attention flags are in one **mutually exclusive group** — only one wins.
- `--use-pytorch-cross-attention` forces the PyTorch path explicitly (and disables xformers).
- Small inputs (< 1024×128 elements) skip the SDPA priority setting and use plain SDPA.
- Masked attention (e.g. inpaint in some paths) is handled by the PyTorch path automatically.
- **Decode-time text-encoder attention** uses Comfy Kitchen's `flash_attention_decode`
  (gqa + tree merge) automatically — llama-style text encoders benefit from this with
  no flags; it is available on this image.

### comfy-kitchen kernel backends (quantized / weight-only ops)

| Backend | Flag / how | Status | When to use |
|---------|------------|--------|-------------|
| **cuda** | Default (auto) | ✅ enabled | The right choice on NVIDIA. Superset of triton's ops: fp16 conv3d/linear, window_attention, int8/fp8 quantization, `sol_attn`, mesh_bvh, `connected_components`, etc. |
| **eager** | Automatic fallback | ✅ enabled | Fallback/reference implementation (slower). Rarely wanted alone. |
| **triton** | `--enable-triton-backend` (opt-in; `--disable-triton-backend` to force off) | ❌ disabled by default | Only for **quantized/weight-only paths** (fp8/fp4/int8: `quantize_mxfp8`, `quantize_nvfp4`, `int8_linear`, `dequantize_per_tensor_fp8`, `na3d`, rope/`rms_*` variants, `w4a8_int8_linear`). NOT a general speed boost. |
| **hip** (ROCm/AMD) | Auto-selected on AMD | ❌ not applicable | AMD-only; would auto-select `"hip"` on supported AMD devices. Not on this host. |
| **ascend** | Not installed | ❌ | Ascend NPUs; requires `torch_npu`. Not on this host. |

#### Why triton is NOT enabled by default

1. It is explicitly opt-in in `comfy/quant_ops.py` and **disabled at launch on every platform**.
2. It only accelerates the **quantized/weight-only** paths. The standard fp16/bf16
   inference path (PyTorch SDPA + fp16 conv3d/linear) never touches triton.
3. The cuda backend has a **strict superset** of triton's capabilities and is the path
   this image is tuned for on Blackwell. Enabling triton adds compile/cache overhead
   on first use with no measured general benefit.

#### When enabling triton is worth testing

- You specifically run **quantized models** (fp8/fp4/int8 weight-only) and observe a
  measurable slowdown in those ops on Blackwell, or
- You want to A/B the kernel selection for quantized paths.

```bash
python3 main.py --listen 0.0.0.0 --port 8188 --enable-triton-backend
```

Benchmark the same workflow before/after, then revert if there is no benefit.

### Quick decision guide

| Your situation | What to use |
|----------------|-------------|
| Normal fp16/bf16 generation on Blackwell | Default (PyTorch SDPA + cuda backend) — nothing to change |
| Long-sequence / large-res fp16 workloads, Blackwell | Install `sageattn3`, benchmark `"sage3"` attention vs default |
| Quantized models (fp8/fp4/int8) | Default attention; install `flash-attn` or enable triton for quantized ops only |
| Low VRAM / large cross-context | `--use-split-cross-attention`; consider `--use-ck-attention` for INT8 attention |
| Sparse attention / long-context workflows | Sparse-attention nodes (use `sol_attn` support automatically) |

## Layout

```
Containerfile              # engine-agnostic build
.containerignore           # keep build context small
.release-version           # integer increment (single-line)
.env.example               # documented defaults
compose.podman.yml                # podman sample (:z SELinux labels)
compose.docker.yml         # docker sample (same, without :z labels)
compose.yml                  # local, gitignored — rename of the sample you want
Makefile                   # build/run/push convenience (engine-detected)
scripts/detect-engine.sh   # engine detection helper (podman > docker)
docs/INSTALL.md            # FULL installation guide (start here)
README.md                  # this file
.github/workflows/build.yml  # CI: build + push to ghcr.io (engine-detected)
```

`compose.podman.yml` and `compose.docker.yml` are committed sample compose files
for podman and docker respectively. Pick the one matching your engine and
rename it to `compose.yml` (gitignored) — plain `podman compose up -d` /
`docker compose up -d` then work with no `-f` flag. `make` uses your local
`compose.yml` when present, and falls back to the engine-specific sample
otherwise.

## Shortcuts

- **Host paths**: `./data/{models,input,output,custom_nodes,temp,user}` (created on first
  run; edit your `compose.yml` to change). SELinux-safe `:z` labels are applied automatically
  (podman only; stripped automatically for docker).
- **GPU**: all GPUs by default (`nvidia.com/gpu=all`). For local testing on a host
  where another process is already using a GPU (e.g. GPU 0 RTX PRO 4000 Blackwell),
  set `GPU_SELECTOR=1` in `.env` or pass `GPU_SELECTOR=1` to `make run`/compose to
  target only the RTX 5060 Ti. See
  [docs/INSTALL.md](docs/INSTALL.md#7-choose-the-right-gpu-very-important) for selection.
- **SELinux**: `sudo setsebool -P container_use_devices on` is required on Fedora enforcing hosts (podman only — docker handles mounts its own way).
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
