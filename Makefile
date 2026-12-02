# ComfyContainer — build/push/run convenience targets.
# Podman-first; docker is not required.

IMAGE_NAME ?= ghcr.io/forkineye/comfycontainer
COMFYUI_REF ?= $(shell git ls-remote --tags https://github.com/Comfy-Org/ComfyUI.git 2>/dev/null | grep -oE 'v[0-9.]+$' | sort -V | tail -1 || echo v0.47.0)
INCREMENT ?= $(shell cat .release-version 2>/dev/null || echo 1)
TAG ?= $(COMFYUI_REF)-$(INCREMENT)
DOCKERFILE ?= Containerfile
BASE_IMAGE ?= docker.io/nvidia/cuda:13.4.3-runtime-ubuntu24.04
TORCH_VERSION ?= 2.15.0
TORCHVISION_VERSION ?= 0.29.2
TORCH_INDEX_URL ?= https://download.pytorch.org/whl/cu134
EXPOSED_PORT ?= 8188
COMFYUI_FLAGS ?= --listen 0.0.0.0

.PHONY: help build build-latest run stop restart logs pull push-ghcr check-compose clean

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

build-latest: ## Build the local image tagged :latest (+ <comfyui>-<increment>)
	podman build --build-arg BASE_IMAGE=$(BASE_IMAGE) \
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

run: ## Run the container in the foreground (GPU 1 passthrough, SELinux :z mounts)
	@echo "GPU: nvidia.com/gpu=1 (RTX 5060 Ti). See README 'Running with GPU' — SELinux requires: sudo setsebool -P container_use_devices on"
	podman run --rm -it --device nvidia.com/gpu=1 \
		-p $(EXPOSED_PORT):$(EXPOSED_PORT) \
		-v "$(CURDIR)/data/models:/opt/ComfyUI/models:z" \
		-v "$(CURDIR)/data/input:/opt/ComfyUI/input:z" \
		-v "$(CURDIR)/data/output:/opt/ComfyUI/output:z" \
		-v "$(CURDIR)/data/custom_nodes:/opt/ComfyUI/custom_nodes:z" \
		-v "$(CURDIR)/data/temp:/opt/ComfyUI/temp:z" \
		-v "$(CURDIR)/data/user:/opt/ComfyUI/user:z" \
		--shm-size 1g \
		$(IMAGE_NAME):latest

stop: ## Stop the running ComfyUI container (if started via compose)
	podman compose down

restart: ## Restart the compose service
	podman compose restart

logs: ## Follow container logs
	podman compose logs -f

pull: ## Pull the published image
	podman pull $(IMAGE_NAME):latest

push-ghcr: ## Push latest + computed tag to ghcr.io (requires auth + user approval)
	@echo "WARNING: pushes to ghcr.io require explicit user approval." >&2
	@read -r -p "Type 'yes' to push $(IMAGE_NAME):latest and :$(TAG) to ghcr.io: " ans; \
		[ "$$ans" = "yes" ] || { echo "Aborted."; exit 1; }
	podman login ghcr.io
	podman push $(IMAGE_NAME):latest
	podman push $(IMAGE_NAME):$(TAG)

check-compose: ## Validate compose.yml
	podman compose config >/dev/null && echo "compose.yml OK"

clean: ## Remove local images built from this context (does not touch the registry)
	-podman rmi $(IMAGE_NAME):latest
	-podman rmi $(IMAGE_NAME):$(TAG)
