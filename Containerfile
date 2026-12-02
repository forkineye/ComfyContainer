# syntax=docker/dockerfile:1
#
# ComfyContainer — engine-agnostic ComfyUI image for NVIDIA Blackwell GPUs (SM100/SM120).
# Built by podman (preferred) or docker; the Makefile/CI auto-detect the engine.
#
# Base: nvidia/cuda runtime image (NOT devel) — torch is installed from the
# official cu134 wheel index. GPU is only needed at runtime, not at build time.
#
# Key build args:
#   BASE_IMAGE       - nvidia/cuda:13.4.x-runtime-ubuntu24.04
#   COMFYUI_REF      - ComfyUI tag/commit to pin (default v0.47.0)
#   TORCH_VERSION    - torch version (default 2.15.0, cu134 wheels)
#   TORCHVISION_VERSION - torchvision version (default 0.29.2)
#   TORCH_INDEX_URL  - wheel index (default cu134)
#   COMFYUI_FLAGS    - extra flags for main.py (default "--listen 0.0.0.0")
#   EXPOSED_PORT     - port ComfyUI listens on (default 8188)
#   EXTRA_PIP_REQS   - comma-separated extra pip requirement pins
#
ARG BASE_IMAGE=docker.io/nvidia/cuda:13.4.3-runtime-ubuntu24.04
FROM ${BASE_IMAGE}

ARG COMFYUI_REF=v0.47.0
ARG TORCH_VERSION=2.15.0
ARG TORCHVISION_VERSION=0.29.2
ARG TORCH_INDEX_URL=https://download.pytorch.org/whl/cu134
ARG COMFYUI_FLAGS="--listen 0.0.0.0"
ARG EXPOSED_PORT=8188
ARG EXTRA_PIP_REQS=""

ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_BREAK_SYSTEM_PACKAGES=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    COMFYUI_FLAGS=${COMFYUI_FLAGS} \
    EXPOSED_PORT=${EXPOSED_PORT}

# --- System packages: python3 (3.12 on ubuntu24.04), pip, git (shallow clone) ---
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        python3 \
        python3-pip \
        python3-venv \
        git \
        ca-certificates \
        curl \
        libgl1 \
        libglib2.0-0 \
    && rm -rf /var/lib/apt/lists/*

# --- PyTorch (cu134 wheels). torch is deliberately installed first so that
# --- ComfyUI's requirements.txt (unpinned `torch`) is already satisfied. ---
RUN python3 -m pip install --no-cache-dir \
        torch==${TORCH_VERSION} \
        torchvision==${TORCHVISION_VERSION} \
        --index-url ${TORCH_INDEX_URL}

# --- ComfyUI, pinned to a tag ---
RUN git clone --depth 1 --branch ${COMFYUI_REF} \
        https://github.com/Comfy-Org/ComfyUI.git \
        /opt/ComfyUI

# --- ComfyUI python requirements ---
RUN python3 -m pip install --no-cache-dir \
        -r /opt/ComfyUI/requirements.txt

# --- Optional extra pip requirements (extensibility hook) ---
RUN if [ -n "${EXTRA_PIP_REQS}" ]; then \
        python3 -m pip install --no-cache-dir $(echo "${EXTRA_PIP_REQS}" | tr ',' ' '); \
    fi

# --- Runtime directories (bind-mounted from the host in compose) ---
RUN mkdir -p /opt/ComfyUI/models \
             /opt/ComfyUI/input \
             /opt/ComfyUI/output \
             /opt/ComfyUI/custom_nodes \
             /opt/ComfyUI/temp \
             /opt/ComfyUI/user

WORKDIR /opt/ComfyUI

EXPOSE ${EXPOSED_PORT}

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD curl -fsS "http://127.0.0.1:${EXPOSED_PORT}/" >/dev/null || exit 1

CMD ["/bin/sh", "-c", "exec python3 main.py ${COMFYUI_FLAGS} --port ${EXPOSED_PORT}"]
