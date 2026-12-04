#!/usr/bin/env bash
# Start the fork container running THIS FORK's engine (lamina-era image layout).
#
# The image builds THIS FORK from the Dockerfile sitting next to this script (upstream removed its own
# image, db378e8ba, so this recipe is fork-local and lives with its only consumer):
#   docker build -f ~/dotfiles/lamina/Dockerfile -t lamina:main \
#     --build-arg CUDA_ARCHITECTURES="86-real;89-real" --build-arg JOBS=6 ~/lamina
# BuildKit takes the ignore from Dockerfile.dockerignore beside it (58 MB of context, against the
# checkout's 5 GB); build from a checkout whose tracked files match the commit you mean. The image's
# programs sit flat in /opt/lamina/build: one program, the server, named `lamina` since upstream's
# CLI v2 (70d0f20f1, 22ce1ffc6) and running the engine inside its own process. `lamina-engine` is for
# tests and measurements and is not installed. Since upstream's ef99402c8..3aed0f4f7 there is no
# lamina-vision to ship at all (the image encoder is a part of the server); a config's "vision.exe"
# is unknown to it and "vision.model" is accepted with no effect (docs/PARAMETERS.md), so no config
# here carries either. We override the entrypoint and run build/lamina with `serve` and our own
# config, because the CLI v2 refuses options before the command. --pack is gone upstream (the native
# GGUFs are the weight source).
# Rollback: IMAGE=lamina:main-20261120. The strata-era runners in ~/dotfiles/strata have no image on
# this box any more (2026-11-20), so that path is a rebuild from its own source, not a tag.
#
# The configs/ here are in the shape the server itself writes: top-level "model", the cards as "gpu"
# (named, so a --gpus device=N run cannot silently move the model), and "args" as an object holding
# only what differs from the engine's defaults. Regenerate rather than hand-edit after an engine
# upgrade:  docker run --rm --gpus all --entrypoint /opt/lamina/build/lamina \
#   -v ~/strata-data:/data:ro -v <conf>:/cfg/lamina.json:ro -v <out-dir>:/out \
#   lamina:main write-config /out/<conf> --config /cfg/lamina.json
# then strip the vision.cuda_device it pins.  `lamina check --config /cfg/lamina.json` says whether
# the resolved config can start (exit 1 when it cannot), which is how you prove a rewrite starts the
# same process it replaces.
#
# The model files, MTP draft layer and learned expert profile are already under /data
# (~/strata-data); nothing is downloaded.
#
# Lives here in dotfiles; ~/lamina/run-lamina.sh symlinks here.
# Configs come from the configs/ dir next to this script (the fork clone's configs/ symlinks
# the same files), so it works run from either place.
# CONF=<file in configs/> overrides the tuned config.
# IMAGE=<tag> overrides the image (default: the image named after the container, :latest).
# MEM_MIN_GIB=<n> overrides the free-memory floor (default 70); DRY_RUN=1 resolves everything and exits.
#
#   ./run-lamina.sh [container] [gpus]     gpus: "all" (dual) or a --gpus value (single)
set -eu

CONTAINER_NAME="${1:-lamina}"
GPUS="${2:-all}"

# Free-memory guard. Loading pins about 56 GiB (the model plus the cudaHostRegister'd expert
# arena); launching on top of an already tight host memcg-thrashes or OOM-reboots the machine
# (this box rebooted on 2026-11-12 from two arenas at once). Require MEM_MIN_GIB free before
# the engine starts: default 70, MEM_MIN_GIB=0 disables it.
#
# A container already running under this same name is about to be replaced by us, so its pages
# are counted as free: that keeps a restart from being blocked by the very server it restarts.
MEM_MIN_GIB="${MEM_MIN_GIB:-70}"
if [ "${MEM_MIN_GIB}" -gt 0 ]; then
  avail_kb=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo)
  old_pid=$(docker inspect -f '{{.State.Pid}}' "$CONTAINER_NAME" 2>/dev/null || true)
  if [ -n "${old_pid:-}" ] && [ "${old_pid:-0}" != "0" ]; then
    old_cg=$(awk -F'::' '$1=="0"{print $2}' /proc/"$old_pid"/cgroup 2>/dev/null || true)
    if [ -n "${old_cg:-}" ] && [ -f "/sys/fs/cgroup${old_cg}/memory.current" ]; then
      avail_kb=$(( avail_kb + $(awk '{print int($1/1024)}' "/sys/fs/cgroup${old_cg}/memory.current") ))
    fi
  fi
  min_kb=$(( MEM_MIN_GIB * 1024 * 1024 ))
  if [ "$avail_kb" -lt "$min_kb" ]; then
    echo "run-lamina: $(( avail_kb / 1048576 )) GiB available, below the ${MEM_MIN_GIB} GiB floor; not launching." >&2
    echo "run-lamina: free some memory, lower MEM_MIN_GIB, or set MEM_MIN_GIB=0 to skip this check." >&2
    exit 1
  fi
fi

# the script's own dir with symlinks resolved (a worktree's run-lamina.sh symlink must land
# on the dotfiles configs/, not on the worktree it was called from)
HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"

# one card gets the single config, "all" (the 4090+3090 pair) the dual
# Eval (2026-11-05): defaults switched to unsloth Dynamic 3.1 UD-IQ4_XS (the -v31 configs: 4-shard
# V3.1 files, thinking-mode sampling temp 1.0). There is no config-level rollback to the V3 files:
# that model is off this box, and those configs are in configs/.trash with a manifest. Roll back on
# the image instead (IMAGE= below).
if [ "$GPUS" = "all" ]; then
  CONF="${CONF:-ud-iq4_xs-v31-dual.json}"
else
  # A one-card container renumbers its card to CUDA 0, so the single-card config's "gpu" is
  # "0,reserve=700M": it binds whichever card the container sees and keeps the engine's headless
  # main-card reserve, instead of the 1536M it would default to on the 4090, whose HDMI reads as
  # connected even with nothing drawing on it. "auto" binds the card as well but takes no settings in
  # the first position, and `lamina check` does not catch that: the engine exits 2 while parsing.
  # Naming a real card is worse, since the other card's container then cannot start at all, which is
  # what the config in configs/.trash did to the 4090-only llama-swap model. CONF= still pins a card.
  CONF="${CONF:-ud-iq4_xs-v31-single.json}"
fi
# Default: lamina:main, a build of fork main. Since upstream's ef99402c8..3aed0f4f7 that build
# encodes pictures inside the server itself, on the engine's kernels, borrowing the engine's
# expert-cache slots for each picture ("vision": {"gpu": true, "lend": true}) and holding nothing on
# a card between pictures; there is no lamina-vision binary in it at all. The fork's own answer to
# the same problem (the encode inside the ENGINE process) is CLOSED: upstream shipped it first and
# better, and the second CUDA context that was the last argument for it does not exist, because with
# one engine the engine runs as a thread in the server process. See
# ~/lamina/plans/13-in-engine-vision/CLOSED.md. Its image is pruned; the code is reachable at the
# git tag archive/in-engine-vision, and no config here sets the "in_engine" key that build needed.
# Rollback to the pre-lend build of main: IMAGE=lamina:main-20261120 (main-<date> tags are kept).
# Roll the config back along with the image: that build reads a "vision.exe" the current configs no
# longer carry, so its pictures are off until the config from its own commit comes back with it.
if [ -z "${IMAGE:-}" ]; then
  IMAGE=lamina:main
  docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "run-lamina: $IMAGE not built; build it or pass IMAGE=<tag>" >&2; exit 1; }
fi

# Which program the image runs, and whether it takes a subcommand. Since the CLI v2 (70d0f20f1,
# 22ce1ffc6) the server is `lamina` and `serve` is a subcommand that must come first. A pre-v0.5
# image runs `lamina-server` with no subcommand, and an image from before 2026-11-15 ships the
# ENGINE as `lamina` next to `lamina-server`, so the choice keys on lamina-server being there:
# that is the program those releases ran. Deciding here keeps a rollback image on its own layout.
PROG=$(docker run --rm --entrypoint sh "$IMAGE" -c \
       'if [ -x /opt/lamina/build/lamina-server ]; then echo lamina-server; else echo lamina; fi')
case "$PROG" in
  lamina)        SUBCMD=(serve) ;;
  lamina-server) SUBCMD=() ;;
  *) echo "run-lamina: $IMAGE has no /opt/lamina/build/lamina and no lamina-server" >&2; exit 1 ;;
esac
echo "run-lamina: $IMAGE runs /opt/lamina/build/$PROG${SUBCMD:+ ${SUBCMD[*]}}"

if [ "${DRY_RUN:-0}" = 1 ]; then
  echo "run-lamina: checks passed. image=$IMAGE conf=$CONF gpus=$GPUS available=$(( $(awk '/^MemAvailable:/{print int($2/1048576)}' /proc/meminfo) )) GiB (no launch)"
  exit 0
fi

# the server always serves with an API key; keep a stable one
# (clients send: Authorization: Bearer $(cat /home/cam/strata-data/api-key))
KEY_FILE=/home/cam/strata-data/api-key
if [ ! -s "$KEY_FILE" ]; then
  umask 077
  openssl rand -hex 24 >"$KEY_FILE"
  echo "made a new API key: $KEY_FILE"
fi

docker rm --force "$CONTAINER_NAME" 2>/dev/null || true

# LAMINA_DRAFT_PROXY: the 2-bit draft head copy. 0 = the exact head over every row (the safe
# default, as on the strata-era image). Override for an A/B: LAMINA_DRAFT_PROXY=1 ./run-lamina.sh ...
set -x

docker run --rm \
  --name "$CONTAINER_NAME" \
  --gpus "$GPUS" \
  --stop-timeout 120 \
  --memory=88g \
  --memory-swap=88g \
  -p "${PORT:-18020}:8080" \
  --ulimit memlock=-1 \
  --shm-size 2g \
  -v /home/cam/strata-data:/data \
  -v "$HERE/configs/$CONF:/cfg/lamina.json:ro" \
  -e "LAMINA_API_KEY=$(cat "$KEY_FILE")" \
  -e "LAMINA_ALLOWED_HOSTS=mediabox.theringfamily.org,mediabox" \
  -e "LAMINA_DRAFT_PROXY=${LAMINA_DRAFT_PROXY:-0}" \
  --entrypoint "/opt/lamina/build/$PROG" \
  "$IMAGE" \
  "${SUBCMD[@]}" --config /cfg/lamina.json --host 0.0.0.0 --port 8080
