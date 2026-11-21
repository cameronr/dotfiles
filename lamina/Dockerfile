# The fork's prod image (lamina). Upstream removed its own image (db378e8ba); this one lives here,
# beside run-lamina.sh, which is its only consumer and overrides the entrypoint with its own
# lamina-server --config call. The build stage is upstream's portable preset (build.sh); the
# lamina-server and the engine sit flat in /opt/lamina/build. Since upstream's image encoder became
# a part of the server (ef99402c8 through 3aed0f4f7) there is no lamina-vision program to ship;
# a recipe building a base that still has one (up to 92b222d89) must keep it in the COPY below.
#
#   docker build -f ~/dotfiles/lamina/Dockerfile -t lamina:main \
#     --build-arg CUDA_ARCHITECTURES="86-real;89-real" --build-arg JOBS=6 ~/lamina
#
# The context is the checkout, so build from one that is clean: the ignore comes from
# Dockerfile.dockerignore next to this file, and without it the context is the checkout's build
# trees, gigabytes of them. The image needs a CUDA 13.0 toolkit and AVX2 or better CPUs (the server
# refuses below it); running it needs --ulimit memlock=-1 for pinned memory.

ARG CUDA_VERSION=13.0.0

FROM nvidia/cuda:${CUDA_VERSION}-devel-ubuntu24.04 AS build
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends build-essential ca-certificates cmake libssl-dev \
    ninja-build && rm -rf /var/lib/apt/lists/*
WORKDIR /opt/lamina
COPY . .
ARG CUDA_ARCHITECTURES="86-real;89-real;120-real;120-virtual"
# build jobs at once (default: half the CPU's threads, fewer when the build's free RAM holds fewer at 1.5 GB a job)
ARG JOBS=
RUN sh build.sh portable -DCMAKE_CUDA_ARCHITECTURES="$CUDA_ARCHITECTURES" ${JOBS:+-DLAMINA_JOBS=$JOBS} && \
    cmake --install build-portable --component lamina --prefix /opt/lamina/dist

FROM nvidia/cuda:${CUDA_VERSION}-runtime-ubuntu24.04
ENV DEBIAN_FRONTEND=noninteractive PYTHONUNBUFFERED=1 NVIDIA_DRIVER_CAPABILITIES=compute,utility
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libgomp1 libssl3 tini \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /opt/lamina
# the base expert profile the configs' "--expert-profile ./data/expert-profile.bin" reads relative to this folder,
# the same file the old COPY . . layout baked in; the learned profile under /data replaces it at start when it fits
COPY data/expert-profile.bin data/
COPY --from=build /opt/lamina/dist/lamina /opt/lamina/dist/lamina-server build/
VOLUME ["/data"]
EXPOSE 8080
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["/opt/lamina/build/lamina-server", "--help"]
