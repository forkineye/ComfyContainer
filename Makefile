# ComfyContainer — build/push/run convenience targets.
# Container engine is auto-detected: podman (preferred) or docker.
# podman uses compose.podman.yml (with SELinux `:z` mount labels); docker uses the
# equivalent compose.docker.yml (same content without `:z` labels). If the user
# renamed a sample to compose.yml (the default compose filename), that is used instead.

# Load local .env (gitignored) if present: overrides the defaults below.
# Values and comments in .env are handled by make (comments skipped).
ifeq ($(strip $(wildcard .env)),)
  # no .env — fine, defaults apply
else
  include .env
endif

IMAGE_NAME ?= ghcr.io/forkineye/comfycontainer
COMFYUI_REF ?= $(shell git ls-remote --tags https://github.com/Comfy-Org/ComfyUI.git 2>/dev/null | grep -oE 'v[0-9.]+$$' | sort -V | tail -1 || echo v0.47.0)
INCREMENT ?= $(shell cat .release-version 2>/dev/null || echo 1)
TAG ?= $(COMFYUI_REF)-$(INCREMENT)
DOCKERFILE ?= Containerfile
BASE_IMAGE ?= docker.io/nvidia/cuda:13.4.3-runtime-ubuntu24.04
TORCH_VERSION ?= 2.15.0
TORCHVISION_VERSION ?= 0.29.2
TORCH_INDEX_URL ?= https://download.pytorch.org/whl/cu134
EXPOSED_PORT ?= 8188
COMFYUI_FLAGS ?= --listen 0.0.0.0
# GPU selector passed to the engine: "all" (default), a CDI index such as "1", or a UUID.
# Narrow it if another process is already using the other GPUs on your host.
GPU_SELECTOR ?= all

ENGINE := $(shell scripts/detect-engine.sh)
ifeq ($(strip $(ENGINE)),)
$(error no container engine found: install podman (preferred) or docker)
endif
IS_PODMAN := $(filter podman,$(ENGINE))
SELINUX_LABEL := $(if $(IS_PODMAN),:z,)
ifeq ($(wildcard compose.yml),)
COMPOSE_FILE := $(if $(IS_PODMAN),compose.podman.yml,compose.docker.yml)
else
COMPOSE_FILE := compose.yml
endif
COMPOSE := $(ENGINE) compose -f $(COMPOSE_FILE)

.PHONY: help build build-latest run stop restart logs pull push-ghcr check-compose clean up down

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

build-latest: ## Build the local image tagged :latest (+ <comfyui>-<increment>)
	@echo "Using container engine: $(ENGINE)"
	$(ENGINE) build --build-arg BASE_IMAGE=$(BASE_IMAGE) \
		--build-arg COMFYUI_REF=$(COMFYUI_REF) \
		--build-arg TORCH_VERSION=$(TORCH_VERSION) \
		--build-arg TORCHVISION_VERSION=$(TORCHVISION_VERSION) \
		--build-arg TORCH_INDEX_URL=$(TORCH_INDEX_URL) \
		--build-arg EXPOSED_PORT=$(EXPOSED_PORT) \
		--build-arg COMFYUI_FLAGS="--listen 0.0.0.0" \
		-t $(IMAGE_NAME):latest \
		-t $(IMAGE_NAME):$(TAG) \
		-f $(DOCKERFILE) .

build: build-latest ## Alias for build-latest

up: $(COMPOSE_FILE) ## Start ComfyUI in the background (compose, persistent ./data mounts)
	$(COMPOSE) up -d

run: ## Run the container in the foreground (all GPUs by default; GPU_SELECTOR=<n> to narrow)
	@echo "GPU: nvidia.com/gpu=$(GPU_SELECTOR) (default: all). See README 'Running with GPU' — SELinux requires: sudo setsebool -P container_use_devices on"
	@echo "Using container engine: $(ENGINE)"
	$(ENGINE) run --rm -it --device nvidia.com/gpu=$(GPU_SELECTOR) \
		-p $(EXPOSED_PORT):$(EXPOSED_PORT) \
		-v "$(CURDIR)/data/models:/opt/ComfyUI/models$(SELINUX_LABEL)" \
		-v "$(CURDIR)/data/input:/opt/ComfyUI/input$(SELINUX_LABEL)" \
		-v "$(CURDIR)/data/output:/opt/ComfyUI/output$(SELINUX_LABEL)" \
		-v "$(CURDIR)/data/custom_nodes:/opt/ComfyUI/custom_nodes$(SELINUX_LABEL)" \
		-v "$(CURDIR)/data/temp:/opt/ComfyUI/temp$(SELINUX_LABEL)" \
		-v "$(CURDIR)/data/user:/opt/ComfyUI/user$(SELINUX_LABEL)" \
		--shm-size 1g \
		$(IMAGE_NAME):latest

down: $(COMPOSE_FILE) ## Stop the running ComfyUI container (if started via compose)
	$(COMPOSE) down

stop: down ## Alias for down

restart: $(COMPOSE_FILE) ## Restart the compose service
	$(COMPOSE) restart

logs: $(COMPOSE_FILE) ## Follow container logs
	$(COMPOSE) logs -f

pull: ## Pull the published image
	$(ENGINE) pull $(IMAGE_NAME):latest

push-ghcr: ## Push latest + computed tag to ghcr.io (requires auth + user approval)
	@echo "WARNING: pushes to ghcr.io require explicit user approval." >&2
	@read -r -p "Type 'yes' to push $(IMAGE_NAME):latest and :$(TAG) to ghcr.io: " ans; \
		[ "$$ans" = "yes" ] || { echo "Aborted."; exit 1; }
	$(ENGINE) login ghcr.io
	$(ENGINE) push $(IMAGE_NAME):latest
	$(ENGINE) push $(IMAGE_NAME):$(TAG)

check-compose: $(COMPOSE_FILE) ## Validate compose file for the active engine
	$(COMPOSE) config >/dev/null && echo "$(COMPOSE_FILE) OK (engine: $(ENGINE))"

clean: ## Remove local images built from this context (does not touch the registry)
	-$(ENGINE) rmi $(IMAGE_NAME):latest
	-$(ENGINE) rmi $(IMAGE_NAME):$(TAG)
