# AGENTS.md — ComfyContainer

This file tracks decisions an agent (or a new contributor) must respect. Read it
before changing the image defaults, flags, or networking.

## Security posture (do not change without a heads-up)

- The container is intended to run on a **trusted local network**. It binds
  `0.0.0.0` and publishes port 8188 with **no
  authentication**. Anyone who can reach the port can use the API. If the manager
  is enabled at runtime, it can also download and install custom nodes and run
  their code. Do not expose this container to an untrusted network; do not add
  auth knobs or make the instance publicly reachable.
- The manager is **installed by default** (the Containerfile pip-installs
  `manager_requirements.txt`) but **not enabled by the image itself** — the image
  bakes no flags for `main.py`. The sample compose files pass
  `--enable-manager --enable-manager-legacy-ui` at runtime (fallback in compose
  `.env`); enabling the manager lets it download and install custom nodes over
  the network. If you change this default (image or compose), mention the security
  implication to the user.
- **Accepted risk (not a default to fix):** the compose fallback enables the
  manager when `COMFYUI_FLAGS` is unset — do not flip it empty without a
  heads-up. The escape hatch is `COMFYUI_FLAGS=` (empty) in `.env`; document it
  in README/docs when touching the defaults.

## Build / defaults

- The image bakes one custom node, `extensions/server-model-download/` (server-side
  model downloads for the Missing Models list). It is loaded via an auto-loaded
  `/opt/ComfyUI/extra_model_paths.yaml` pointing at
  `/opt/ComfyUI/baked_custom_nodes/` — do not move it under `data/` (excluded from
  the build context) and do not add flags to load it.
- The single source of truth for the default build args is `Containerfile`.
  Exception: `COMFYUI_REF` has no pinned default — the Makefile and CI resolve
  the latest release from GitHub at build/publish time and pass it as a build
  arg; a bare `<engine> build` without it fails with a clear error (do not
  re-add a pinned default). The Makefile only passes `COMFYUI_FLAGS` when it
  is explicitly set (`.env` or a `make` variable); CI passes no `COMFYUI_FLAGS`.
  Do not re-add flag strings to the Makefile or CI workflow — they will drift.
- The compose sample files pass the manager flags at runtime (see Security posture
  above) — do not add flag strings to the Makefile or CI.
- Runtime port is `EXPOSED_PORT` (default 8188), set as env at build time.

## Testing

- Extension unit tests (stdlib only): `python3 -m unittest discover -s tests -v`
  Run after touching `extensions/server-model-download/`. No ComfyUI needed —
  the module imports `server` lazily, so plain python imports it fine.
- Shell tests for `scripts/detect-engine.sh`: `sh tests/test_detect-engine.sh`
- Smoke check after a change to build defaults: `make -n build-latest`
  (with and without `COMFYUI_FLAGS` set) to confirm the build arg is passed.
- Compose samples: `podman compose -f <sample> config >/dev/null` (same with `docker compose`)
- Lint the Containerfile: `docker run --rm -i docker.io/hadolint/hadolint < Containerfile` (podman works too)
- CI runs all of the above in the `test` job before any build/push; a full
  build needs a GPU host; that is the release gate.

## Safety

**No remote pushes (git push, `gh repo create`, ghcr.io) happen without explicit user
approval.** Local files, local builds, and local commits are fine.
