#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# SYS_ADMIN and no seccomp/apparmor confinement: mmdebstrap mounts /proc,
# /sys and /dev inside the root filesystem it builds
docker run -it \
    --name=noble-workspace \
    --hostname=noble-workspace \
    --security-opt seccomp=unconfined \
    --security-opt apparmor=unconfined \
    --cap-add SYS_ADMIN \
    -e TZ=Europe/Amsterdam \
    -v "${REPO_DIR}/build-framework:/build-framework" \
    -w /build-framework \
    noble-workspace
