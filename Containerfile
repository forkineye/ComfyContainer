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
#   COMFYUI_REF      - ComfyUI tag to build. NO DEFAULT: the Makefile and CI
#                        resolve the latest release automatically; a bare build
#                        that omits it fails immediately with a clear error.
#   TORCH_VERSION    - torch version (default 2.15.0, cu134 wheels)
#   TORCHVISION_VERSION - torchvision version (default 0.29.2)
#   TORCH_INDEX_URL  - wheel index (default cu134)
#   COMFYUI_FLAGS    - extra flags for main.py (default empty). The manager is not
#                        enabled by the image itself — the compose samples enable it at runtime
#   EXPOSED_PORT     - port ComfyUI listens on (default 8188)
#   EXTRA_PIP_REQS   - comma-separated extra pip requirement pins
#
ARG BASE_IMAGE=docker.io/nvidia/cuda:13.4.3-runtime-ubuntu24.04
FROM ${BASE_IMAGE}

# Bash for RUN so pipes fail the build (no pipefail in dash).
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ARG COMFYUI_REF=""
ARG TORCH_VERSION=2.15.0
ARG TORCHVISION_VERSION=0.29.2
ARG TORCH_INDEX_URL=https://download.pytorch.org/whl/cu134
ARG COMFYUI_FLAGS=""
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
# hadolint ignore=DL3008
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

# --- ComfyUI, tag resolved by the caller (see header comment) ---
RUN if [ -z "${COMFYUI_REF}" ]; then \
        echo "error: COMFYUI_REF is required — the Makefile/CI resolve the latest release automatically; pass it directly with --build-arg COMFYUI_REF=vX.Y.Z" >&2; \
        exit 1; \
    fi \
    && git clone --depth 1 --branch ${COMFYUI_REF} \
        https://github.com/Comfy-Org/ComfyUI.git \
        /opt/ComfyUI

# --- ComfyUI python requirements ---
RUN python3 -m pip install --no-cache-dir \
        -r /opt/ComfyUI/requirements.txt

# --- ComfyUI-Manager dependencies (installed so it can be enabled at runtime; see docs) ---
RUN if [ ! -f /opt/ComfyUI/manager_requirements.txt ]; then \
        echo "error: manager_requirements.txt missing from ComfyUI (${COMFYUI_REF}) — upstream layout may have changed; try a different COMFYUI_REF or install the manager deps manually" >&2; \
        exit 1; \
    fi \
    && python3 -m pip install --no-cache-dir \
        -r /opt/ComfyUI/manager_requirements.txt

# --- Baked server-model-download extension ---
# Delivered by the image itself: loaded as a custom node from
# /opt/ComfyUI/baked_custom_nodes (see extra_model_paths.yaml, auto-loaded by
# main.py — no flags). User-mounted /opt/ComfyUI/custom_nodes keeps working.
COPY extensions/server-model-download/ /opt/ComfyUI/baked_custom_nodes/server-model-download/
COPY extensions/server-model-download/extra_model_paths.yaml /opt/ComfyUI/extra_model_paths.yaml

# --- Optional extra pip requirements (extensibility hook) ---
# hadolint ignore=DL3013,SC2046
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

# hadolint ignore=DL3025
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD curl -fsS "http://127.0.0.1:${EXPOSED_PORT}/" >/dev/null || exit 1

CMD ["/bin/sh", "-c", "exec python3 main.py --listen 0.0.0.0 ${COMFYUI_FLAGS} --port ${EXPOSED_PORT}"]
