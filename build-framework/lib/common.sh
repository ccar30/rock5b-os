#!/usr/bin/env bash
# ============================================================
# Shared helpers for the build-framework scripts.
# Source it from a script, don't execute it directly.
# ============================================================

set -Eeuo pipefail

# ------------------------------------------------------------
# Directory layout
#   sources/  git checkouts (u-boot, arm-trusted-firmware, rkbin, linux)
#   build/    intermediate build trees and compiled artifacts
#   output/   deliverables (bootloader binaries, kernel, OS image)
# ------------------------------------------------------------
FRAMEWORK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCES_DIR="${FRAMEWORK_DIR}/sources"
BUILD_DIR="${FRAMEWORK_DIR}/build"
OUTPUT_DIR="${FRAMEWORK_DIR}/output"

CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
JOBS="${JOBS:-$(nproc)}"

# ------------------------------------------------------------
# Logging
# Every message is printed as "[HH:MM:SS] [LEVEL] message".
# Warnings and errors go to stderr.
# ------------------------------------------------------------
_log() {
    local level=$1
    shift
    printf '[%s] [%-5s] %s\n' "$(date '+%H:%M:%S')" "$level" "$*"
}

log_banner() {
    local line
    line="$(printf '=%.0s' {1..60})"
    printf '\n%s\n %s\n%s\n' "$line" "$*" "$line"
}

log_step()  { printf '\n'; _log STEP "$*"; }
log_info()  { _log INFO "$*"; }
log_ok()    { _log OK "$*"; }
log_warn()  { _log WARN "$*" >&2; }
log_error() { _log ERROR "$*" >&2; }

die() {
    log_error "$*"
    exit 1
}

trap 'log_error "Command failed (exit $?) at line ${LINENO}: ${BASH_COMMAND}"' ERR

# ------------------------------------------------------------
# Checks
# ------------------------------------------------------------
require_root() {
    [[ $EUID -eq 0 ]] || die "This script must run as root (it is meant to run inside the build container)"
}

require_cmds() {
    local cmd
    for cmd in "$@"; do
        command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: ${cmd}"
    done
}

# Dies if $1 is on a case-insensitive filesystem (macOS bind mounts): the
# kernel and U-Boot trees have files whose names differ only in case
require_case_sensitive() {
    local dir=$1 probe
    mkdir -p "$dir"
    probe="$(mktemp "${dir}/.case-probe.XXXXXX")"
    if [[ -e "${dir}/$(basename "${probe^^}")" ]]; then
        rm -f "$probe"
        die "${dir} is on a case-insensitive filesystem, source trees would get corrupted. Use the Docker volumes from create-container.sh."
    fi
    rm -f "$probe"
}

require_file() {
    [[ -f "$1" ]] || die "${2:-Required file not found}: $1"
}

# ------------------------------------------------------------
# Sources
# ------------------------------------------------------------

# True only if $1 is the top level of its own git repository. A plain
# "rev-parse --is-inside-work-tree" also succeeds for an empty directory
# inside the rock5b-os checkout itself.
is_git_checkout() {
    local dir=$1 top
    top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || return 1
    [[ "$(cd "$top" && pwd -P)" == "$(cd "$dir" && pwd -P)" ]]
}

# Both checked once per script: every build fetches sources and builds out of tree
check_work_dirs() {
    require_case_sensitive "$SOURCES_DIR"
    require_case_sensitive "$BUILD_DIR"
}

# fetch_source <name> <url> <ref>
# Clones <url> into sources/<name> at <ref> (a branch, tag or full commit
# hash), shallowly. An existing checkout is reused as-is.
fetch_source() {
    local name=$1 url=$2 ref=$3
    local dir="${SOURCES_DIR}/${name}"

    if is_git_checkout "$dir" 2>/dev/null; then
        log_info "Using existing ${name} source in ${dir} ($(git -C "$dir" describe --tags --always 2>/dev/null))"
        return 0
    fi

    [[ ! -e "$dir" ]] || die "${dir} exists but is not a git checkout, remove it and run again"

    log_info "Cloning ${name} (${ref}) from ${url}"
    if [[ "$ref" =~ ^[0-9a-f]{40}$ ]]; then
        git init --quiet "$dir"
        git -C "$dir" remote add origin "$url"
        git -C "$dir" fetch --quiet --depth 1 origin "$ref"
        git -C "$dir" checkout --quiet FETCH_HEAD
    else
        git clone --quiet --depth 1 --branch "$ref" "$url" "$dir"
    fi
}
