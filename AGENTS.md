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
  bakes no flags for `main.py`. The sample compose files pass `--enable-manager`
  at runtime (fallback in compose `.env`). Enabling the manager means it can
  download and install custom nodes over the network — set `COMFYUI_FLAGS=`
  (empty) in `.env` to keep it disabled. If you change this default (image or
  compose), mention the security implication to the user.
- **Accepted risk (not a default to fix):** the compose samples pass
  `--enable-manager` when `COMFYUI_FLAGS` is unset. This is the intended
  behavior, not an oversight — do not "fix" it by flipping the fallback to
  empty without a heads-up. The escape hatch is `COMFYUI_FLAGS=` (empty) in
  `.env`; document that in README/docs when touching the defaults.
- If a user needs a stricter posture (e.g. LAN exposure with no installs), the
  lever is setting `COMFYUI_FLAGS=` (empty) in `.env` — the compose fallback
  then leaves the manager disabled. Document that in README/docs when touching
  the defaults.

## Build / defaults

- The single source of truth for the default build args is `Containerfile`.
  Exception: `COMFYUI_REF` has no pinned default — the Makefile and CI resolve
  the latest release from GitHub at build/publish time and pass it as a build
  arg; a bare `<engine> build` without it fails with a clear error (do not
  re-add a pinned default). The Makefile only passes `COMFYUI_FLAGS` when it
  is explicitly set (`.env` or a `make` variable); CI passes no `COMFYUI_FLAGS`.
  Do not re-add flag strings to the Makefile or CI workflow — they will drift.
- The compose sample files pass `COMFYUI_FLAGS` through with a `--enable-manager`
  fallback (the image itself bakes no flags) — set it empty to disable the manager.
- Runtime port is `EXPOSED_PORT` (default 8188), set as env at build time.

## Testing

- Smoke check after a change to build defaults: `make -n build-latest`
  (with and without `COMFYUI_FLAGS` set) to confirm the build arg is passed.
  A full build needs a GPU host; that is the release gate.
