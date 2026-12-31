# osmos-docker

Builds [libosmos](https://github.com/mrsirg97-rgb/libosmos) — a deterministic local-AI
inference engine for AMD Strix Halo (ROCm/HIP) and NVIDIA CUDA — as a Docker image
and publishes it to the GitHub Container Registry:

```
ghcr.io/nobert/osmos-docker:latest
```

## What the workflow does

`.github/workflows/build-image.yml` builds `Dockerfile` with Docker Buildx and pushes
to GHCR using the workflow's `GITHUB_TOKEN` (no extra secrets needed — the repo needs
`packages: write`, which the workflow grants itself):

| Trigger | Result |
| --- | --- |
| push to `main` | publishes `:main`, `:sha-<commit>` |
| push of a `v*.*.*` tag | publishes `:v1.2.3`-style semver tags + `:1.2`, `:1` |
| pull request | builds only (no push), to verify a ref bump |
| manual dispatch (`workflow_dispatch`) | builds any `libosmos_ref` (branch or tag) on demand |

`.github/workflows/release-image.yml` polls the **latest published libosmos release**
via the GitHub API every 6 hours and can also be run manually (`workflow_dispatch`).
It builds an image from that exact tag, publishing it as
`ghcr.io/nobert/osmos-docker:<version>` (the release tag's leading `v` stripped, e.g.
`0.37.0`) with matching OCI version/source labels — and moves **`:latest` to it**.
Scheduled runs skip the build when that version tag already exists in GHCR; a manual
dispatch forces a rebuild. So stable images track libosmos releases automatically;
the `:main` and `:sha-*` tags from build-image.yml keep tracking the `main` branch.

The image is built inside `rocm/dev-ubuntu-24.04:7.2` — the same container libosmos's
own CI uses for its GPU build — so the runtime stage carries exactly the ROCm userland
the HIP binaries were linked against. The two stages are:

1. **builder** — clones `https://github.com/mrsirg97-rgb/libosmos.git` (with its
   `libevt` submodule) at the requested ref and runs `make serve api`: the host
   library, `libosmos_hip.a` (HIP kernels for `gfx1151`), `bin/osmos-serve` (GPU
   worker) and `bin/osmos-api` (OpenAI-compatible HTTP server).
2. **runtime** — the same ROCm base with just the two binaries in `/usr/local/bin`
   (`osmos-api` locates `osmos-serve` beside itself).

The image is large (multiple GB) because the ROCm stack is the payload; the engine
itself is a few MB. Layer caching via the GitHub Actions cache (`type=gha`) keeps
repeat builds fast.

## Building a different libosmos ref

```bash
gh workflow run build-image.yml -f libosmos_ref=<branch-or-tag>
```

or override the source directly when building by hand:

```bash
docker build \
  --build-arg LIBOSMOS_REPO=https://github.com/mrsirg97-rgb/libosmos.git \
  --build-arg LIBOSMOS_REF=<branch-or-tag> \
  -t osmos .
```

## Running the image

Models are **not** in the image (each pack is tens to hundreds of GB) — install them
on the host with libosmos's installer and mount the directory in. The GPU is handed
in with device passthrough:

```bash
docker run --rm -it \
  --device /dev/kfd --device /dev/dri --group-add video \
  -p 8091:8091 \
  -v ~/Models:/root/Models \
  ghcr.io/nobert/osmos-docker:latest \
  osmos-api --config /root/Models/osmos/<pack> --host 0.0.0.0 --port 8091
```

Then point any OpenAI client at `http://localhost:8091/v1`.

Host prerequisites (one-time, on the Strix Halo machine — from libosmos's README):
the TTM memory cap must be raised for the iGPU (`options ttm pages_limit=29637704`
in `/etc/modprobe.d/ttm.conf`, then reboot), and the ROCm driver stack must be
installed on the host.

Without a GPU the image still runs its binaries (e.g. `osmos-api --help`), but
serving needs the ROCm device nodes above.