#!/usr/bin/env bash
# ============================================================
# Root filesystem functions for build-debian.sh (sourced).
#
# build_rootfs installs Debian and the packages with mmdebstrap. Everything
# after it works on the finished directory, with plain "chroot <rootfs>" for
# commands that must run inside it. configure_rootfs mounts /proc and /sys
# for those, nothing more: no package installs here, they belong in
# debian/packages/*.list.
# ============================================================

DEBIAN_DIR="${FRAMEWORK_DIR}/debian"
DEBIAN_KEYRING="/usr/share/keyrings/debian-archive-keyring.gpg"
# Supplementary groups of DEFAULT_USER (the ones that exist in the image)
USER_GROUPS=(sudo adm audio video render input plugdev netdev bluetooth lpadmin)

# Prints the packages of the given list files as a comma separated list
read_package_list() {
    sed -e 's/#.*//' "$@" | tr -s '[:space:]' '\n' | sed '/^$/d' | sort -u | paste -sd, -
}

package_lists() {
    local lists=("${DEBIAN_DIR}/packages/base.list" "${DEBIAN_DIR}/packages/firmware.list" "${DEBIAN_DIR}/packages/desktop.list")
    case "$DESKTOP_PROFILE" in
        minimal) ;;
        full) lists+=("${DEBIAN_DIR}/packages/desktop-full.list") ;;
        *) die "Unsupported DESKTOP_PROFILE='${DESKTOP_PROFILE}' (use 'minimal' or 'full')" ;;
    esac
    printf '%s\n' "${lists[@]}"
}

# build_rootfs <rootfs-dir>
build_rootfs() {
    local rootfs=$1
    local -a lists setup_hook=() dpkg_opts=()
    mapfile -t lists < <(package_lists)

    log_step "Building Debian ${DEBIAN_SUITE} (arm64) + GNOME root filesystem (${DESKTOP_PROFILE} profile)"

    if [[ "$DESKTOP_PROFILE" == "minimal" ]]; then
        # The blocklist must be in place before apt resolves the package set,
        # which happens inside mmdebstrap: the one thing that needs a hook
        setup_hook=(--setup-hook="mkdir -p \"\$1/etc/apt/preferences.d\" && cp '${DEBIAN_DIR}/apt/rock5b-blocklist.pref' \"\$1/etc/apt/preferences.d/\"")
    fi
    if [[ "$EXCLUDE_DOCS" == "true" ]]; then
        # mmdebstrap keeps these in /etc/dpkg/dpkg.cfg.d/99mmdebstrap on the image
        dpkg_opts+=(
            --dpkgopt='path-exclude=/usr/share/doc/*'
            --dpkgopt='path-include=/usr/share/doc/*/copyright'
            --dpkgopt='path-exclude=/usr/share/man/*'
            --dpkgopt='path-exclude=/usr/share/info/*'
        )
    fi

    mkdir -p "$rootfs"
    mmdebstrap \
        --mode=root \
        --variant=important \
        --architectures=arm64 \
        --keyring="$DEBIAN_KEYRING" \
        --aptopt='APT::Install-Recommends "true"' \
        --aptopt='Acquire::Retries "3"' \
        --include="$(read_package_list "${lists[@]}")" \
        "${dpkg_opts[@]}" \
        "${setup_hook[@]}" \
        "$DEBIAN_SUITE" \
        "$rootfs" \
        "deb ${DEBIAN_MIRROR} ${DEBIAN_SUITE} ${DEBIAN_COMPONENTS}" \
        "deb ${DEBIAN_MIRROR} ${DEBIAN_SUITE}-updates ${DEBIAN_COMPONENTS}" \
        "deb ${DEBIAN_SECURITY_MIRROR} ${DEBIAN_SUITE}-security ${DEBIAN_COMPONENTS}"

    log_ok "Root filesystem created"
}

# install_kernel_modules <rootfs-dir> <kernel-output-dir> <kernel-release>
install_kernel_modules() {
    local rootfs=$1 kernel_dir=$2 release=$3
    log_step "Installing kernel ${release} modules"
    mkdir -p "${rootfs}/usr/lib/modules"
    rsync -a --delete --chown=0:0 "${kernel_dir}/modules/${release}/" "${rootfs}/usr/lib/modules/${release}/"
}

# Firmware that Debian doesn't package: Radxa A2 (AP6256) and A3 (AP6398S)
# Wi-Fi + Bluetooth, from Radxa's rkwifibt repository at a fixed commit.
# Entries: <path in rkwifibt> <git blob sha1> <name under /usr/lib/firmware/updates>
RKWIFIBT_URL="https://raw.githubusercontent.com/radxa/rkwifibt"
RKWIFIBT_REF="c020662eddfc2a588f1fb969c58fe2b958c795e3"
RKWIFIBT_FILES=(
    "firmware/broadcom/AP6256/wifi/fw_bcm43456c5_ag.bin 23b750fcfb0daf62d230ac25d091fe75b04b928f brcm/brcmfmac43456-sdio.bin"
    "firmware/broadcom/AP6256/wifi/nvram_ap6256.txt a61242b133c0b9be7b724043a073e1c50e9569c8 brcm/brcmfmac43456-sdio.txt"
    "firmware/broadcom/AP6256/bt/BCM4345C5.hcd cd87646faf267c570e4e90290c2e0baf8cec1827 brcm/BCM4345C5.hcd"
    "firmware/broadcom/AP6398S/wifi/fw_bcm4359c0_ag.bin 70c8c7ba7c1f78f38ada982281d7a7060c16e410 brcm/brcmfmac4359-sdio.bin"
    "firmware/broadcom/AP6398S/wifi/nvram_ap6398s.txt b69fe56db7d7b559c7e2c794ae08f623ec4e123a brcm/brcmfmac4359-sdio.txt"
    "firmware/broadcom/AP6398S/bt/BCM4359C0.hcd 5dad3e7bbac96f836cd131e9ba500af6de640546 brcm/BCM4359C0.hcd"
)

# install_extra_firmware <rootfs-dir>
install_extra_firmware() {
    local rootfs=$1 entry src sha dest cached
    local cache="${SOURCES_DIR}/rkwifibt-${RKWIFIBT_REF:0:12}"
    log_step "Installing Radxa A2 / A3 (AP6256 / AP6398S) Wi-Fi/Bluetooth firmware"

    for entry in "${RKWIFIBT_FILES[@]}"; do
        read -r src sha dest <<< "$entry"
        cached="${cache}/${src}"
        if [[ ! -f "$cached" ]]; then
            log_info "Downloading ${src}"
            mkdir -p "$(dirname "$cached")"
            curl -fsSL --retry 3 -o "${cached}.part" "${RKWIFIBT_URL}/${RKWIFIBT_REF}/${src}"
            mv "${cached}.part" "$cached"
        fi
        [[ "$(git hash-object "$cached")" == "$sha" ]] || die "Checksum mismatch for ${cached}, delete it and run again"
        install -D -m 0644 "$cached" "${rootfs}/usr/lib/firmware/updates/${dest}"
        log_info "Installed /usr/lib/firmware/updates/${dest}"
    done
}

# ------------------------------------------------------------
# Configuration
# ------------------------------------------------------------

# configure_rootfs <rootfs-dir> <root-partuuid> <boot-partuuid>
configure_rootfs() {
    local rootfs=$1 root_partuuid=$2 boot_partuuid=$3
    log_step "Configuring root filesystem"

    # systemctl calls a chroot without them "not a supported mode of operation".
    # If a step fails, cleanup() in build-debian.sh unmounts them.
    mount -t proc proc "${rootfs}/proc"
    mount -t sysfs sysfs "${rootfs}/sys"

    install_overlay "$rootfs"
    configure_network "$rootfs"
    configure_apt_sources "$rootfs"
    write_fstab "$rootfs" "$root_partuuid" "$boot_partuuid"
    configure_locale "$rootfs"
    create_user "$rootfs"
    configure_gdm "$rootfs"
    enable_services "$rootfs"
    clear_machine_identity "$rootfs"

    # Before mkfs.ext4 -d copies the tree
    umount "${rootfs}/sys" "${rootfs}/proc"
}

# install_overlay <rootfs-dir>: the files from debian/overlay, owned by root
install_overlay() {
    local rootfs=$1
    log_info "Installing configuration files from debian/overlay"
    rsync -a --chown=0:0 "${DEBIAN_DIR}/overlay/" "${rootfs}/"
    chmod 0755 "${rootfs}/usr/local/sbin/rock5b-firstboot"
    # Schema overrides from the overlay only take effect once compiled
    chroot "$rootfs" glib-compile-schemas /usr/share/glib-2.0/schemas
}

# configure_network <rootfs-dir>
configure_network() {
    local rootfs=$1
    log_info "Hostname: ${IMAGE_HOSTNAME}"
    echo "$IMAGE_HOSTNAME" > "${rootfs}/etc/hostname"
    cat > "${rootfs}/etc/hosts" <<EOF
127.0.0.1   localhost
127.0.1.1   ${IMAGE_HOSTNAME}
::1         localhost ip6-localhost ip6-loopback
ff02::1     ip6-allnodes
ff02::2     ip6-allrouters
EOF

    # NetworkManager writes resolv.conf itself; don't ship the build host's
    rm -f "${rootfs}/etc/resolv.conf"

    if [[ -n "$WIFI_COUNTRY" ]]; then
        log_info "Wi-Fi regulatory domain: ${WIFI_COUNTRY}"
        echo "options cfg80211 ieee80211_regdom=${WIFI_COUNTRY}" > "${rootfs}/etc/modprobe.d/cfg80211.conf"
    fi
}

# configure_apt_sources <rootfs-dir>
configure_apt_sources() {
    local rootfs=$1
    log_info "APT sources (deb822)"
    rm -f "${rootfs}/etc/apt/sources.list"
    cat > "${rootfs}/etc/apt/sources.list.d/debian.sources" <<EOF
Types: deb
URIs: ${DEBIAN_MIRROR}
Suites: ${DEBIAN_SUITE} ${DEBIAN_SUITE}-updates
Components: ${DEBIAN_COMPONENTS}
Signed-By: ${DEBIAN_KEYRING}

Types: deb
URIs: ${DEBIAN_SECURITY_MIRROR}
Suites: ${DEBIAN_SUITE}-security
Components: ${DEBIAN_COMPONENTS}
Signed-By: ${DEBIAN_KEYRING}
EOF
}

# write_fstab <rootfs-dir> <root-partuuid> <boot-partuuid>
write_fstab() {
    local rootfs=$1 root_partuuid=$2 boot_partuuid=$3
    log_info "fstab"
    cat > "${rootfs}/etc/fstab" <<EOF
# <file system>  <mount point>  <type>  <options>  <dump>  <pass>
PARTUUID=${root_partuuid}  /      ext4  defaults,noatime              0  1
PARTUUID=${boot_partuuid}  /boot  vfat  defaults,noatime,umask=0022   0  2
EOF
}

# configure_locale <rootfs-dir>: locale, timezone and keyboard layout
configure_locale() {
    local rootfs=$1
    local locale_gen="${rootfs}/etc/locale.gen"
    log_info "Locale ${LOCALE}, timezone ${TIMEZONE}, keyboard ${KEYBOARD_LAYOUT}"

    if grep -q "^# *${LOCALE} " "$locale_gen"; then
        sed -i "s/^# *\(${LOCALE} \)/\1/" "$locale_gen"
    elif ! grep -q "^${LOCALE} " "$locale_gen"; then
        echo "${LOCALE} ${LOCALE#*.}" >> "$locale_gen"
    fi
    chroot "$rootfs" locale-gen >/dev/null
    echo "LANG=${LOCALE}" > "${rootfs}/etc/default/locale"

    [[ -e "${rootfs}/usr/share/zoneinfo/${TIMEZONE}" ]] || die "Unknown timezone: ${TIMEZONE}"
    ln -sf "/usr/share/zoneinfo/${TIMEZONE}" "${rootfs}/etc/localtime"
    echo "$TIMEZONE" > "${rootfs}/etc/timezone"

    cat > "${rootfs}/etc/default/keyboard" <<EOF
XKBMODEL="pc105"
XKBLAYOUT="${KEYBOARD_LAYOUT}"
XKBVARIANT=""
XKBOPTIONS=""
BACKSPACE="guess"
EOF
}

# create_user <rootfs-dir>: DEFAULT_USER with sudo rights; root stays locked
create_user() {
    local rootfs=$1 group groups=()
    log_info "Creating user ${DEFAULT_USER}"

    for group in "${USER_GROUPS[@]}"; do
        if chroot "$rootfs" getent group "$group" >/dev/null; then
            groups+=("$group")
        fi
    done

    chroot "$rootfs" useradd --create-home --shell /bin/bash \
        --groups "$(IFS=,; echo "${groups[*]}")" "$DEFAULT_USER"
    printf '%s:%s\n' "$DEFAULT_USER" "$DEFAULT_PASS" | chroot "$rootfs" chpasswd
    chroot "$rootfs" passwd --lock root >/dev/null
}

# configure_gdm <rootfs-dir>
configure_gdm() {
    local rootfs=$1 autologin="false"
    if [[ ! -d "${rootfs}/etc/gdm3" ]]; then
        log_warn "gdm3 is not installed, skipping display manager configuration"
        return 0
    fi

    # GDM starts the Wayland session by default; this only keeps it from
    # falling back to Xorg and sets up automatic login
    log_info "Configuring GDM (Wayland)"
    [[ "$AUTOLOGIN" == "true" ]] && autologin="true"
    cat > "${rootfs}/etc/gdm3/daemon.conf" <<EOF
# Written by build-debian.sh (debian/lib/rootfs.sh)
[daemon]
WaylandEnable=true
AutomaticLoginEnable=${autologin}
AutomaticLogin=${DEFAULT_USER}

[security]

[xdmcp]

[chooser]

[debug]
EOF
    [[ "$autologin" == "false" ]] || log_info "Enabling automatic login for ${DEFAULT_USER}"
}

# enable_services <rootfs-dir>
enable_services() {
    local rootfs=$1
    log_info "Enabling services"
    chroot "$rootfs" systemctl enable --quiet rock5b-firstboot.service NetworkManager.service ssh.service
    chroot "$rootfs" systemctl set-default --quiet graphical.target
}

# clear_machine_identity <rootfs-dir>: every board generates its own on first
# boot (systemd writes machine-id, rock5b-firstboot the SSH host keys)
clear_machine_identity() {
    local rootfs=$1
    log_info "Removing machine-id and SSH host keys (regenerated on first boot)"
    : > "${rootfs}/etc/machine-id"
    rm -f "${rootfs}"/etc/ssh/ssh_host_*
}

# ------------------------------------------------------------
# Verification
# ------------------------------------------------------------

# verify_rootfs <rootfs-dir> <kernel-release>
verify_rootfs() {
    local rootfs=$1 release=$2 path errors=0
    log_step "Verifying root filesystem"

    [[ "$(stat -c '%u %A' "${rootfs}/usr/bin/sudo")" == 0\ -rws* ]] \
        || { log_error "/usr/bin/sudo is not setuid root, file ownership is broken"; errors=$((errors + 1)); }

    for path in \
        usr/bin/gnome-shell \
        usr/sbin/gdm3 \
        usr/share/wayland-sessions/gnome.desktop \
        usr/sbin/NetworkManager \
        usr/bin/growpart \
        "usr/lib/modules/${release}/modules.dep" \
        usr/lib/firmware/regulatory.db; do
        # -L too: alternatives are absolute symlinks that only resolve on the target
        [[ -e "${rootfs}/${path}" || -L "${rootfs}/${path}" ]] || { log_error "Missing /${path}"; errors=$((errors + 1)); }
    done

    # Warn only: the system boots without these, but the GPU / Ethernet won't work fully
    for path in \
        usr/lib/firmware/arm/mali/arch10.8/mali_csffw.bin \
        usr/lib/firmware/rtl_nic/rtl8125b-2.fw \
        usr/lib/firmware/rtw89/rtw8852b_fw.bin \
        usr/lib/firmware/updates/brcm/brcmfmac43456-sdio.bin; do
        [[ -e "${rootfs}/${path}" || -L "${rootfs}/${path}" ]] || log_warn "Missing firmware /${path}"
    done

    # Warn only: these have no use on this board, and getting them means a
    # package list or blocklist change made apt resolve something unexpected
    # (blocking vdpau-driver-all once pulled in the NVIDIA driver, DKMS and GCC)
    local unexpected
    unexpected="$(chroot "$rootfs" dpkg-query -W -f '${Package}\n' \
        | { grep -E '^(nvidia-|libnvidia-|dkms$|linux-headers-|gcc-[0-9]+$|g\+\+-[0-9]+$|build-essential$)' || true; } \
        | paste -sd' ' -)"
    [[ -z "$unexpected" ]] || log_warn "Unexpected packages installed: ${unexpected}"

    (( errors == 0 )) || die "Root filesystem verification failed (${errors} errors)"
    log_ok "Root filesystem looks good ($(du -sh "$rootfs" | cut -f1))"
}
