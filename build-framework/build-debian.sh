#!/usr/bin/env bash
# ============================================================
# ROCK 5B - Debian + GNOME (Wayland) image
# Builds a bootable SD card / eMMC / NVMe image from the outputs of
# build-bootloader.sh and build-kernel.sh.
#
# Settings:     debian/config.sh (overridable from the environment)
# Packages:     debian/packages/*.list
# Rootfs files: debian/overlay/, configuration in debian/lib/rootfs.sh
# ============================================================

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
source "${FRAMEWORK_DIR}/debian/config.sh"
source "${FRAMEWORK_DIR}/debian/lib/rootfs.sh"
source "${FRAMEWORK_DIR}/debian/lib/image.sh"

KERNEL_OUT="${OUTPUT_DIR}/linux"
KERNEL_IMAGE="${KERNEL_OUT}/Image"
KERNEL_DTB="${KERNEL_OUT}/dtbs/${BOARD_DTB}"
KERNEL_OVERLAYS="${KERNEL_OUT}/dtbs/overlays"
UBOOT_BIN="${OUTPUT_DIR}/bootloader/u-boot-rockchip.bin"
IMAGE_DIR="${OUTPUT_DIR}/debian"
# Named after the build's start time (local time, yymmdd-HHMM), e.g.
# rock5b-debian-trixie-gnome-271231-2359.img
IMAGE_FILE="${IMAGE_DIR}/rock5b-debian-${DEBIAN_SUITE}-gnome-$(date +%y%m%d-%H%M).img"

WORK_DIR=""

cleanup() {
    [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]] || return 0
    # Never delete through a mount mmdebstrap may have left behind after a failure
    if findmnt -rn -o TARGET | grep "^${WORK_DIR}/" >/dev/null; then
        log_warn "Unmounting leftover mounts under ${WORK_DIR}"
        findmnt -rn -o TARGET | grep "^${WORK_DIR}/" | sort -r | xargs -r -n1 umount -l || true
    fi
    rm -rf --one-file-system "$WORK_DIR"
}

check_prerequisites() {
    log_step "Checking prerequisites"

    require_root
    require_cmds mmdebstrap rsync curl git mkfs.ext4 e2fsck dumpe2fs mkfs.vfat mmd mcopy sgdisk uuidgen findmnt

    if [[ "$(uname -m)" != "aarch64" && ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
        die "Building on $(uname -m) needs a qemu-aarch64 binfmt handler on the Docker host (e.g. docker run --privileged --rm tonistiigi/binfmt --install arm64)"
    fi

    require_file "$KERNEL_IMAGE" "Kernel image not found, run build-kernel.sh first"
    require_file "$KERNEL_DTB" "Device tree not found, run build-kernel.sh first"
    require_file "${KERNEL_OUT}/kernel.release" "Kernel release file not found, run build-kernel.sh first"
    KERNEL_RELEASE="$(<"${KERNEL_OUT}/kernel.release")"
    [[ -d "${KERNEL_OUT}/modules/${KERNEL_RELEASE}" ]] || die "Kernel modules not found, run build-kernel.sh first"

    if [[ -f "$UBOOT_BIN" ]]; then
        log_info "U-Boot: ${UBOOT_BIN}"
    else
        log_warn "U-Boot not found (${UBOOT_BIN}): the image will only boot with U-Boot in SPI flash. Run build-bootloader.sh to include it."
        UBOOT_BIN=""
    fi

    log_info "Kernel: ${KERNEL_RELEASE}"
    log_info "Suite: ${DEBIAN_SUITE}, profile: ${DESKTOP_PROFILE}, user: ${DEFAULT_USER}"
}

main() {
    log_banner "ROCK 5B - DEBIAN ${DEBIAN_SUITE^^} + GNOME IMAGE BUILD"

    check_prerequisites

    # Kept on the container's own filesystem: the bind-mounted build-framework
    # directory can't hold device nodes and root-owned files on macOS hosts
    WORK_DIR="$(mktemp -d "${TMPDIR:-/var/tmp}/rock5b-debian.XXXXXX")"
    trap cleanup EXIT

    local rootfs="${WORK_DIR}/rootfs"
    local boot_img="${WORK_DIR}/boot.vfat"
    local root_img="${WORK_DIR}/root.ext4"
    local boot_partuuid root_partuuid final_file
    boot_partuuid="$(uuidgen)"
    root_partuuid="$(uuidgen)"
    log_info "Boot PARTUUID: ${boot_partuuid}"
    log_info "Root PARTUUID: ${root_partuuid}"

    build_rootfs "$rootfs"
    install_kernel_modules "$rootfs" "$KERNEL_OUT" "$KERNEL_RELEASE"
    install_extra_firmware "$rootfs"
    configure_rootfs "$rootfs" "$root_partuuid" "$boot_partuuid"
    verify_rootfs "$rootfs" "$KERNEL_RELEASE"

    make_root_partition "$rootfs" "$root_img"
    make_boot_partition "$boot_img" "$KERNEL_IMAGE" "$KERNEL_DTB" "$KERNEL_OVERLAYS" "$root_partuuid"
    rm -rf "$IMAGE_DIR"
    assemble_image "$IMAGE_FILE" "$boot_img" "$root_img" "$boot_partuuid" "$root_partuuid" "$UBOOT_BIN"

    if [[ "$COMPRESS_IMAGE" != "none" ]]; then
        log_step "Compressing image (${COMPRESS_IMAGE})"
    fi
    final_file="$(compress_image "$IMAGE_FILE")"
    (cd "$IMAGE_DIR" && sha256sum "$(basename "$final_file")" > "$(basename "$final_file").sha256")

    log_banner "DEBIAN IMAGE BUILD COMPLETE"
    log_info "Generated files:"
    ls -lh "$IMAGE_DIR"
    log_info "Login: ${DEFAULT_USER} / ${DEFAULT_PASS}"
    log_info "Flash with: sudo dd if=$(basename "$IMAGE_FILE") of=/dev/<sdcard> bs=4M status=progress conv=fsync"
}

main "$@"
