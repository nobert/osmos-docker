# syntax=docker/dockerfile:1
#
# Builds the libosmos inference engine (https://github.com/mrsirg97-rgb/libosmos)
# into a container image: the host library, the HIP kernels compiled for gfx1151
# (AMD Strix Halo), the GPU worker (osmos-serve) and the OpenAI-compatible HTTP
# server (osmos-api).
#
# Both stages share libosmos's own CI build environment (rocm/dev-ubuntu-24.04:7.2,
# the container its gpu-build CI job uses), so the runtime stage carries exactly
# the ROCm userland the HIP binaries were linked and built against. The image is
# large by design - the ROCm stack is the payload; the engine itself is a few MB.

ARG ROCM_TAG=rocm/dev-ubuntu-24.04:7.2

FROM ${ROCM_TAG} AS builder

ARG LIBOSMOS_REPO=https://github.com/mrsirg97-rgb/libosmos.git
ARG LIBOSMOS_REF=main

# the build's tools - the ROCm image carries hipcc, but not git/make/gcc
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends ca-certificates git make gcc g++ \
 && rm -rf /var/lib/apt/lists/*

# the engine and its libevt submodule (third_party/libevt), at the requested ref
# (a branch or a tag - --depth 1 --branch)
RUN git clone --depth 1 --branch "${LIBOSMOS_REF}" --recurse-submodules --shallow-submodules \
      "${LIBOSMOS_REPO}" /src

WORKDIR /src

# libosmos.a, libosmos_hip.a (the HIP kernels), bin/osmos-serve and bin/osmos-api.
# osmos-api finds osmos-serve beside itself via /proc/self/exe (tools/api/main.c),
# so the runtime stage keeps the two in one directory.
RUN make -j"$(nproc)" serve api \
 && test -x bin/osmos-serve && test -x bin/osmos-api

FROM ${ROCM_TAG} AS runtime

COPY --from=builder /src/bin/osmos-api /src/bin/osmos-serve /usr/local/bin/

# Models live outside the image (they are tens to hundreds of GB each): mount them,
# e.g. -v ~/Models:/root/Models, and hand the GPU in with --device /dev/kfd
# --device /dev/dri (see README.md for a full run example).
CMD ["osmos-api", "--help"]