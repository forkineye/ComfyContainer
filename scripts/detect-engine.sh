#!/bin/sh
# Detect the container engine for ComfyContainer.
# Prefers podman (default); falls back to docker.
#
# Usage:
#   ENGINE="$(scripts/detect-engine.sh)"
#   scripts/detect-engine.sh            # prints just the engine name
#   scripts/detect-engine.sh --compose   # prints "<engine> compose"
set -eu

case "${1:-}" in
    --compose)
        if command -v podman >/dev/null 2>&1; then
            echo "podman compose"
        elif command -v docker >/dev/null 2>&1; then
            echo "docker compose"
        else
            echo "error: no container engine found (install podman, preferred, or docker)" >&2
            exit 1
        fi
        ;;
    "")
        if command -v podman >/dev/null 2>&1; then
            echo "podman"
        elif command -v docker >/dev/null 2>&1; then
            echo "docker"
        else
            echo "error: no container engine found (install podman, preferred, or docker)" >&2
            exit 1
        fi
        ;;
    *)
        echo "usage: $0 [--compose]" >&2
        exit 2
        ;;
esac
