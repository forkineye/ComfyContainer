# Building & developing ComfyContainer

Everything an end user needs to **run** the image lives in the [README](../README.md)
and [docs/INSTALL.md](INSTALL.md). This page is for people who want to **build or
modify the image itself**.

## Build

The single source of truth for the default build args is `Containerfile`. `COMFYUI_REF`
has no pinned default — the Makefile and CI resolve the latest release from GitHub at
build time and pass it as a build arg; a bare `<engine> build` without it fails with a
clear error (do not re-add a pinned default).

```bash
make build            # engine auto-detected: podman, else docker
```

| Build arg | Default | Notes |
|-----|---------|-----|
| `BASE_IMAGE` | `docker.io/nvidia/cuda:13.4.3-runtime-ubuntu24.04` | Runtime base (not devel). |
| `COMFYUI_REF` | *(resolved)* | ComfyUI tag. Resolved from GitHub releases; fails if unresolvable. |
| `TORCH_VERSION` | `2.15.0` | cu134 wheels. |
| `TORCHVISION_VERSION` | `0.29.2` | Pairs with torch 2.15.0. |
| `TORCH_INDEX_URL` | `https://download.pytorch.org/whl/cu134` | |
| `COMFYUI_FLAGS` | *(empty)* | Extra flags for `main.py`. The image bakes none — see the README's security note. The Makefile only passes this when explicitly set. |
| `EXPOSED_PORT` | `8188` | |
| `EXTRA_PIP_REQS` | *(empty)* | Comma-separated extra pip pins. |

Building needs **no GPU** — only network access to the PyTorch wheel index and GitHub.

## Engine detection

Everything in this repo detects the container engine at runtime (`scripts/detect-engine.sh`,
Makefile, CI): **podman wins when available**, else **docker**. It is used for building
and pushing — running is done by the user via the compose samples, which pick the file
matching their engine. No make step generates a per-engine variant; `compose.podman.yml`
and `compose.docker.yml` are committed as-is.

## Layout

```
Containerfile              # engine-agnostic build
.containerignore           # keep build context small
.env.example               # documented defaults
compose.podman.yml         # podman sample (:z SELinux labels)
compose.docker.yml         # docker sample (same, without :z labels)
compose.yml                # local, gitignored — rename of the sample you want
Makefile                   # build/push convenience (engine-detected)
scripts/detect-engine.sh   # engine detection helper (podman > docker)
docs/INSTALL.md            # full installation guide for end users
docs/GPU.md                # GPU attention & kernel backend reference
docs/DEVELOPMENT.md        # this file
.github/workflows/build.yml  # CI: test, then build + push to ghcr.io
```

## Versioning

- Builds happen only on tag pushes (`v*`). The pipeline tags the image with three names:
  `latest` (always updated), the git tag (e.g. `v1.2.0`, unique per release), and the ComfyUI
  version the build resolved (e.g. `v0.47.0`, shared across releases on the same ComfyUI base).
- The git tag is the canonical release identifier — pin it if you want a specific build.
  The ComfyUI version tag is for discovery (“which ComfyUI does this build contain?”) and may
  be overwritten by a newer release on the same ComfyUI base.
- Release tags are created by tagging a commit and pushing the tag, e.g. `git push --tags`.
  That publishes the release image: the git tag and the ComfyUI version tag are pushed every
  time, `latest` moves only for stable tags (anything with a `-`, like `v1.2.0-rc1`, skips
  `latest` and the ComfyUI version tag).
- The ComfyUI version tag is re-pushed whenever a stable release is cut on the same ComfyUI
  base, so it reflects the newest stable release on that base — not any specific one.

## Runtime extensions

The image bakes one custom node, `extensions/server-model-download/` (server-side model
downloads for the Missing Models list), loaded via an auto-loaded
`/opt/ComfyUI/extra_model_paths.yaml` pointing at `/opt/ComfyUI/baked_custom_nodes/` — it
must not move under `data/` (excluded from the build context) and must not need flags.
See the README's persistence section for the user-facing description.

## Testing & lint

```bash
python3 -m unittest discover -s tests -v   # extension unit tests (stdlib only)
sh tests/test_detect-engine.sh               # engine detection shell tests
make -n build-latest                          # smoke check, with and without COMFYUI_FLAGS
podman compose -f compose.podman.yml config >/dev/null
docker compose -f compose.docker.yml config >/dev/null
docker run --rm -i docker.io/hadolint/hadolint < Containerfile
```

CI runs the above in the `test` job before any build/push. A full build needs a GPU
host and is the release gate.

## Safety

No remote pushes (`git push`, `gh repo create`, ghcr.io) happen without explicit user
approval. Local files, local builds, and local commits are fine.
