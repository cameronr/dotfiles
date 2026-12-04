# The fork's prod image (lamina). Upstream removed its own image (db378e8ba); this one lives here,
# beside run-lamina.sh, which is its only consumer and overrides the entrypoint with its own
# `lamina serve --config` call. The build stage is upstream's portable preset (build.sh); the
# server is the only program shipped. Since the CLI v2 work (70d0f20f1, 22ce1ffc6) it is named
# `lamina` rather than `lamina-server`, it takes subcommands (`lamina serve|check|bench|write-config`),
# and it runs the engine in its own process through in-process channels (lamina_serve_io): the
# separate `lamina-engine` binary is for tests and measurements and stays in the build folder, out
# of the release component and out of this image. Programs sit flat in /opt/lamina/build, and the
# image encoder is a part of the server (ef99402c8 through 3aed0f4f7), so there is no lamina-vision
# to ship; a recipe building a base that still has one (up to 92b222d89) must keep it in the COPY below.
#
#   docker build -f ~/dotfiles/lamina/Dockerfile -t lamina:main \
#     --build-arg CUDA_ARCHITECTURES="86-real;89-real" --build-arg JOBS=6 ~/lamina
#
# Videos need ffmpeg and ffprobe 5.1 or newer (docs/USING.md#videos); the runtime stage installs
# them, so videos and the ffmpeg-only picture formats work here.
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
# ffmpeg and ffprobe, 5.1 or newer (docs/USING.md#videos): the server reads videos through them, and
# TIFF, AVIF and HEIF pictures through them when its own decoders do not reach one. Ubuntu 24.04
# ships 6.1. Without them the server prints "videos are off" as the model loads and pictures work.
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libgomp1 libssl3 tini ffmpeg \
    && rm -rf /var/lib/apt/lists/* && ffprobe -version | head -1
WORKDIR /opt/lamina
COPY --from=build /opt/lamina/dist/ build/
# No data/ in the image. The programs embed every data/expert-profiles file since f386e6e7e, so
# --expert-profile builtin picks one by the model's shape, and a config still naming the old
# ./data/expert-profile.bin takes the built-in with a legacy_expert_profile_path log line. The chat
# template a config names as "chat_template_file" lives under /data (see the configs) rather than
# here: a config naming a template it cannot read stops the server, and a baked path would break the
# moment prod runs on an older image, where the file is not there at all.
VOLUME ["/data"]
EXPOSE 8080
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["/opt/lamina/build/lamina", "serve", "--help"]
