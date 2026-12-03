# ComfyContainer — build/publish convenience targets.
# Container engine is auto-detected: podman (preferred) or docker.
# Running is done via compose (compose.podman.yml / compose.docker.yml) — not via make.

# Load local .env (gitignored) if present: overrides the defaults below.
# Values and comments in .env are handled by make (comments skipped).
ifeq ($(strip $(wildcard .env)),)
  # no .env — fine, defaults apply
else
  include .env
endif

IMAGE_NAME ?= ghcr.io/forkineye/comfycontainer
# Resolve the latest release lazily — only when a recipe actually needs it (not at
# parse time), only when not set via make/.env.
ifeq ($(origin COMFYUI_REF),undefined)
COMFYUI_REF = $(shell curl -fsSL --max-time 5 -s https://api.github.com/repos/Comfy-Org/ComfyUI/releases/latest 2>/dev/null | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)
endif
TAG ?= $(COMFYUI_REF)
DOCKERFILE ?= Containerfile
BASE_IMAGE ?= docker.io/nvidia/cuda:13.4.3-runtime-ubuntu24.04
TORCH_VERSION ?= 2.15.0
TORCHVISION_VERSION ?= 0.29.2
TORCH_INDEX_URL ?= https://download.pytorch.org/whl/cu134
EXPOSED_PORT ?= 8188
# Optional COMFYUI_FLAGS override (default: empty — the image itself enables no
# flags; the compose samples enable the manager at runtime). Pass it only when
# explicitly set (.env or make variable); otherwise the Containerfile default applies.
ifneq ($(strip $(COMFYUI_FLAGS)),)
COMFYUI_FLAGS_ARG := --build-arg COMFYUI_FLAGS="$(COMFYUI_FLAGS)"
else
COMFYUI_FLAGS_ARG :=
endif

ENGINE := $(shell scripts/detect-engine.sh)
ifeq ($(strip $(ENGINE)),)
$(error no container engine found: install podman (preferred) or docker)
endif

.PHONY: help build build-latest push-ghcr

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

build-latest: ## Build the local image tagged :latest (+ <comfyui>)
	@test -n "$(COMFYUI_REF)" || { echo "error: could not resolve the latest ComfyUI release from GitHub (offline or rate-limited) — set COMFYUI_REF=vX.Y.Z in .env or pass it as a make variable" >&2; exit 1; }
	@echo "Using container engine: $(ENGINE)"
	$(ENGINE) build --build-arg BASE_IMAGE=$(BASE_IMAGE) \
		--build-arg COMFYUI_REF=$(COMFYUI_REF) \
		--build-arg TORCH_VERSION=$(TORCH_VERSION) \
		--build-arg TORCHVISION_VERSION=$(TORCHVISION_VERSION) \
		--build-arg TORCH_INDEX_URL=$(TORCH_INDEX_URL) \
		--build-arg EXPOSED_PORT=$(EXPOSED_PORT) $(COMFYUI_FLAGS_ARG) \
		--build-arg EXTRA_PIP_REQS="$(EXTRA_PIP_REQS)" \
		-t $(IMAGE_NAME):latest \
		-t $(IMAGE_NAME):$(TAG) \
		-f $(DOCKERFILE) .

build: build-latest ## Alias for build-latest

push-ghcr: ## Push latest + <comfyui> tag to ghcr.io (requires auth + user approval)
	@test -n "$(COMFYUI_REF)" || { echo "error: could not resolve the latest ComfyUI release from GitHub (offline or rate-limited) — set COMFYUI_REF=vX.Y.Z in .env or pass it as a make variable" >&2; exit 1; }
	@echo "WARNING: pushes to ghcr.io require explicit user approval." >&2
	@echo "Local build provenance: $$(git describe --always --dirty 2>/dev/null || echo unknown)" >&2
	@echo "This overwrites $(IMAGE_NAME):latest and :$(TAG) on ghcr.io (released images land on CI tags)." >&2
	@read -r -p "Type 'yes' to push $(IMAGE_NAME):latest and :$(TAG) to ghcr.io: " ans; \
		[ "$$ans" = "yes" ] || { echo "Aborted."; exit 1; }
	$(ENGINE) login ghcr.io
	$(ENGINE) push $(IMAGE_NAME):latest
	$(ENGINE) push $(IMAGE_NAME):$(TAG)
