#!/usr/bin/env bash
# ============================================================
# ROCK 5B - Linux kernel cross compilation
# Target: Radxa ROCK 5B (RK3588)
# Source: Collabora Linux
# ============================================================

source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

REPO_URL="https://gitlab.collabora.com/hardware-enablement/rockchip-3588/linux.git"
BRANCH="rockchip-v7.3"
BOARD_DTB="${BOARD_DTB:-rk3588-rock-5b.dtb}"

KERNEL_SRC="${SOURCES_DIR}/linux"
KERNEL_BUILD="${BUILD_DIR}/linux"
MODULES_STAGING="${BUILD_DIR}/linux-modules"
OUT_DIR="${OUTPUT_DIR}/linux"
CONFIG_FRAGMENT="${FRAMEWORK_DIR}/config/kernel/rock5b.config"
OVERLAYS_SRC="${FRAMEWORK_DIR}/config/kernel/overlays"
OVERLAYS_BUILD="${BUILD_DIR}/linux-overlays"

kmake() {
    make -C "$KERNEL_SRC" --no-print-directory \
        O="$KERNEL_BUILD" \
        ARCH=arm64 \
        CROSS_COMPILE="$CROSS_COMPILE" \
        "$@"
}

# Warn about fragment options that olddefconfig dropped or changed
# (missing dependencies, renamed or non-existent symbols)
verify_config() {
    local line symbol wanted actual mismatches=0

    # A symbol listed twice silently takes the last value
    for symbol in $(sed -n 's/^\(CONFIG_[A-Za-z0-9_]*\)=.*/\1/p' "$CONFIG_FRAGMENT" | sort | uniq -d); do
        log_warn "${symbol} is set more than once in $(basename "$CONFIG_FRAGMENT"), the last one wins"
        mismatches=$((mismatches + 1))
    done

    while IFS= read -r line; do
        [[ "$line" =~ ^(CONFIG_[A-Za-z0-9_]+)=(.*)$ ]] || continue
        symbol="${BASH_REMATCH[1]}"
        wanted="${BASH_REMATCH[2]}"
        actual="$(sed -n "s/^${symbol}=//p" "${KERNEL_BUILD}/.config")"
        if [[ "$actual" != "$wanted" ]]; then
            log_warn "${symbol}: requested '${wanted}', got '${actual:-not set}'"
            mismatches=$((mismatches + 1))
        fi
    done < "$CONFIG_FRAGMENT"

    if (( mismatches == 0 )); then
        log_ok "All options from $(basename "$CONFIG_FRAGMENT") applied"
    fi
}

configure_kernel() {
    log_step "Configuring kernel (defconfig + $(basename "$CONFIG_FRAGMENT"))"

    mkdir -p "$KERNEL_BUILD"

    kmake defconfig
    "${KERNEL_SRC}/scripts/kconfig/merge_config.sh" -m -O "$KERNEL_BUILD" \
        "${KERNEL_BUILD}/.config" "$CONFIG_FRAGMENT" >/dev/null
    kmake olddefconfig

    verify_config
}

build_kernel() {
    log_step "Compiling kernel, device trees and modules"
    make -C "$KERNEL_SRC" --no-print-directory \
        O="$KERNEL_BUILD" \
        ARCH=arm64 \
        CROSS_COMPILE="$CROSS_COMPILE" \
        "$@" \
        -j"$JOBS" \
        Image dtbs modules
    log_ok "Compilation finished"
}

# Device tree overlays from config/kernel/overlays, compiled with the
# kernel's dtc and headers (they are applied by U-Boot, see FDTOVERLAYS)
build_overlays() {
    log_step "Compiling device tree overlays"

    local dtso name
    rm -rf "$OVERLAYS_BUILD"
    mkdir -p "$OVERLAYS_BUILD"
    for dtso in "${OVERLAYS_SRC}"/*.dtso; do
        [[ -e "$dtso" ]] || continue
        name="$(basename "$dtso" .dtso)"
        cpp -nostdinc -undef -x assembler-with-cpp -D__DTS__ \
            -I "${KERNEL_SRC}/include" \
            -I "${KERNEL_SRC}/arch/arm64/boot/dts" \
            "$dtso" \
            | "${KERNEL_BUILD}/scripts/dtc/dtc" -q -@ -I dts -O dtb -o "${OVERLAYS_BUILD}/${name}.dtbo" -
        # Fail now rather than at boot if the overlay doesn't fit the board's device tree
        fdtoverlay -i "${KERNEL_BUILD}/arch/arm64/boot/dts/rockchip/${BOARD_DTB}" \
            -o /dev/null "${OVERLAYS_BUILD}/${name}.dtbo" \
            || die "${name}.dtbo doesn't apply to ${BOARD_DTB}"
        log_ok "Built ${name}.dtbo"
    done
}

collect_artifacts() {
    log_step "Collecting deliverables in ${OUT_DIR}"

    local release
    release="$(kmake -s kernelrelease)"

    rm -rf "$OUT_DIR" "$MODULES_STAGING"
    mkdir -p "${OUT_DIR}/dtbs/overlays" "${OUT_DIR}/modules"

    cp "${KERNEL_BUILD}/arch/arm64/boot/Image" "${OUT_DIR}/Image"
    cp "${KERNEL_BUILD}/arch/arm64/boot/dts/rockchip/${BOARD_DTB}" "${OUT_DIR}/dtbs/"
    if compgen -G "${OVERLAYS_BUILD}/*.dtbo" >/dev/null; then
        cp "${OVERLAYS_BUILD}"/*.dtbo "${OUT_DIR}/dtbs/overlays/"
    fi
    cp "${KERNEL_BUILD}/.config" "${OUT_DIR}/config-${release}"
    echo "$release" > "${OUT_DIR}/kernel.release"

    # Stripped modules: unstripped ones are several times bigger
    kmake INSTALL_MOD_PATH="$MODULES_STAGING" INSTALL_MOD_STRIP=1 modules_install >/dev/null

    local modules_dir
    modules_dir="$(find "$MODULES_STAGING" -type d -path "*/lib/modules/${release}" -print -quit)"
    [[ -n "$modules_dir" ]] || die "Installed modules for ${release} not found in ${MODULES_STAGING}"
    # "build" points at this machine's build tree, it would dangle on the target
    rm -f "${modules_dir}/build" "${modules_dir}/source"
    mv "$modules_dir" "${OUT_DIR}/modules/${release}"
    rm -rf "$MODULES_STAGING"

    log_ok "Kernel ${release}"
}

main() {
    log_banner "ROCK 5B - LINUX KERNEL BUILD"

    require_cmds git make cpp fdtoverlay "${CROSS_COMPILE}gcc"
    require_file "$CONFIG_FRAGMENT" "Kernel config fragment not found"

    log_step "Fetching sources"
    fetch_source linux "$REPO_URL" "$BRANCH"

    configure_kernel
    build_kernel
    build_overlays
    collect_artifacts

    log_banner "KERNEL BUILD COMPLETE"
    log_info "Generated files:"
    ls -lh "$OUT_DIR" "${OUT_DIR}/dtbs" "${OUT_DIR}/dtbs/overlays"
}

main "$@"
