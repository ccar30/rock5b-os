#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# sources/ and build/ live on Docker named volumes instead of the bind mount:
# macOS filesystems are case-insensitive, and the kernel tree has files that
# differ only in case (xt_TCPMSS.c / xt_tcpmss.c), which then overwrite each
# other. output/ stays on the bind mount so the deliverables reach the host.
#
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
    -v rock5b-sources:/build-framework/sources \
    -v rock5b-build:/build-framework/build \
    -w /build-framework \
    noble-workspace
