#!/usr/bin/env bash
# ============================================================
# ROCK 5B - Bootloader build
# Mainline TF-A (BL31) + mainline U-Boot, with the Rockchip DDR
# init blob (TPL) from rkbin.
# ============================================================

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

ATF_REPO="https://github.com/ARM-software/arm-trusted-firmware.git"
ATF_REF="lts-v2.16.0"
RKBIN_REPO="https://github.com/rockchip-linux/rkbin.git"
RKBIN_REF="bffaab066e126037bf237bd7066e50db60af7f03" # DDR blob v1.24; rockchip doesn't tag rkbin
UBOOT_REPO="https://source.denx.de/u-boot/u-boot.git"
UBOOT_REF="v2026.10"
UBOOT_DEFCONFIG="rock5b-rk3588_defconfig"

ATF_SRC="${SOURCES_DIR}/arm-trusted-firmware"
RKBIN_SRC="${SOURCES_DIR}/rkbin"
UBOOT_SRC="${SOURCES_DIR}/u-boot"

ATF_BUILD="${BUILD_DIR}/arm-trusted-firmware"
RKBIN_BUILD="${BUILD_DIR}/rkbin"
UBOOT_BUILD="${BUILD_DIR}/u-boot"

OUT_DIR="${OUTPUT_DIR}/bootloader"

ROCKCHIP_TPL="${RKBIN_SRC}/bin/rk35/rk3588_ddr_lp4_2112MHz_lp5_2400MHz_v1.24.bin" # can be found in the commit referenced by $RKBIN_REF
BL31="${ATF_BUILD}/rk3588/release/bl31/bl31.elf"
# Alternative to compiling TF-A: the precompiled BL31 from rockchip
# BL31="${RKBIN_SRC}/bin/rk35/rk3588_bl31_v1.56.elf"
LOADER_INI="RKBOOT/RK3588MINIALL.ini"

fetch_sources() {
    log_step "Fetching sources"
    check_work_dirs
    fetch_source arm-trusted-firmware "$ATF_REPO" "$ATF_REF"
    git -C "$ATF_SRC" submodule update --quiet --init --depth 1 contrib/dtc
    fetch_source rkbin "$RKBIN_REPO" "$RKBIN_REF"
    fetch_source u-boot "$UBOOT_REPO" "$UBOOT_REF"

    require_file "$ROCKCHIP_TPL" "DDR initialization blob not found"
}

# USB loader used by RKDevTool / rkdeveloptool to flash the board in maskrom mode
build_usb_loader() {
    log_step "Creating the USB maskrom loader"

    local loader_name
    loader_name="$(sed -n 's/^PATH=//p' "${RKBIN_SRC}/${LOADER_INI}" | tr -d '\r')"
    [[ -n "$loader_name" ]] || die "Could not read the loader file name from ${LOADER_INI}"

    # boot_merger is an x86_64 binary and resolves the paths in the .ini
    # relative to the rkbin root, so it has to run from there
    if ! (cd "$RKBIN_SRC" && ./tools/boot_merger "$LOADER_INI" >/dev/null); then
        log_warn "boot_merger failed (it needs x86_64 emulation on arm64 hosts), skipping the USB loader"
        return 0
    fi

    mkdir -p "$RKBIN_BUILD"
    mv -f "${RKBIN_SRC}/${loader_name}" "${RKBIN_BUILD}/${loader_name}"
    log_ok "Created ${loader_name}"
}

build_atf() {
    log_step "Compiling TF-A (BL31)"

    rm -rf "$ATF_BUILD"
    # BL31 must not be set while building TF-A, otherwise make skips the bl31 target
    env -u BL31 make -C "$ATF_SRC" --no-print-directory \
        CROSS_COMPILE="$CROSS_COMPILE" \
        PLAT=rk3588 \
        BUILD_BASE="$ATF_BUILD" \
        -j"$JOBS" \
        bl31

    require_file "$BL31" "BL31 ELF not found"
    log_ok "Built ${BL31}"
}

build_uboot() {
    log_step "Configuring U-Boot (${UBOOT_DEFCONFIG})"

    local -a umake=(make -C "$UBOOT_SRC" --no-print-directory O="$UBOOT_BUILD" CROSS_COMPILE="$CROSS_COMPILE")

    "${umake[@]}" "$UBOOT_DEFCONFIG"

    # Enable verbose logging
    # "${UBOOT_SRC}/scripts/config" --file "${UBOOT_BUILD}/.config" --enable LOG \
    #     --set-val LOG_MAX_LEVEL 7 --set-val LOG_DEFAULT_LEVEL 7

    # Keep upstream TF-A platform parameter handling
    # "${UBOOT_SRC}/scripts/config" --file "${UBOOT_BUILD}/.config" --disable SPL_ATF_NO_PLATFORM_PARAM

    "${umake[@]}" olddefconfig

    log_step "Compiling U-Boot"
    "${umake[@]}" BL31="$BL31" ROCKCHIP_TPL="$ROCKCHIP_TPL" -j"$JOBS"

    require_file "${UBOOT_BUILD}/u-boot-rockchip.bin" "U-Boot image not found"
    require_file "${UBOOT_BUILD}/u-boot-rockchip-spi.bin" "U-Boot SPI image not found"
}

collect_artifacts() {
    log_step "Collecting deliverables in ${OUT_DIR}"

    rm -rf "$OUT_DIR"
    mkdir -p "$OUT_DIR"

    cp "${UBOOT_BUILD}/u-boot-rockchip.bin" "$OUT_DIR/"
    cp "${UBOOT_BUILD}/u-boot-rockchip-spi.bin" "$OUT_DIR/"
    # cp "${UBOOT_BUILD}/idbloader.img" "${UBOOT_BUILD}/u-boot.itb" "$OUT_DIR/"
    if compgen -G "${RKBIN_BUILD}/*.bin" >/dev/null; then
        cp "${RKBIN_BUILD}"/*.bin "$OUT_DIR/"
    fi
}

main() {
    log_banner "ROCK 5B - MAINLINE U-BOOT BUILD"

    require_cmds git make "${CROSS_COMPILE}gcc"

    fetch_sources
    build_usb_loader
    build_atf
    build_uboot
    collect_artifacts

    log_banner "U-BOOT BUILD COMPLETE"
    log_info "Generated files:"
    ls -lh "$OUT_DIR"
}

main "$@"

####### WRITING TO MEDIA #######
# The Debian image built by build-debian.sh already contains u-boot-rockchip.bin.
#
# write to sdcard / emmc
# sudo dd if=u-boot-rockchip.bin of=/dev/mmcblk1 bs=32k seek=1 conv=fsync
#
# erase spi:
# sudo flash_erase /dev/mtd0 0 0
# write to spi
# sudo flashcp -v -p u-boot-rockchip-spi.bin /dev/mtd0
