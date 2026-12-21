#!/usr/bin/env bash
# ============================================================
# mmdebstrap customize hook: configures the installed root filesystem.
# Called by build-debian.sh as: customize.sh <rootfs-dir>
# Settings come from the environment (exported from debian/config.sh).
# mmdebstrap has /proc, /sys and /dev mounted in the rootfs while this runs.
# ============================================================

source "$(dirname "${BASH_SOURCE[0]}")/../../lib/common.sh"

ROOTFS="${1:?usage: customize.sh <rootfs-dir>}"
OVERLAY_DIR="${FRAMEWORK_DIR}/debian/overlay"

: "${DEFAULT_USER:?}" "${DEFAULT_PASS:?}" "${LOCALE:?}" "${TIMEZONE:?}" "${KEYBOARD_LAYOUT:?}" "${AUTOLOGIN:?}"
: "${WIFI_COUNTRY=}"

USER_GROUPS=(sudo adm audio video render input plugdev netdev bluetooth lpadmin)

in_chroot() {
    chroot "$ROOTFS" "$@"
}

install_overlay() {
    log_info "Installing configuration files from debian/overlay"
    rsync -a --chown=0:0 "${OVERLAY_DIR}/" "${ROOTFS}/"
    chmod 0755 "${ROOTFS}/usr/local/sbin/rock5b-firstboot"
}

configure_locale() {
    log_info "Configuring locale ${LOCALE}, timezone ${TIMEZONE}, keyboard ${KEYBOARD_LAYOUT}"

    local locale_gen="${ROOTFS}/etc/locale.gen"
    if grep -q "^# *${LOCALE} " "$locale_gen"; then
        sed -i "s/^# *\(${LOCALE} \)/\1/" "$locale_gen"
    elif ! grep -q "^${LOCALE} " "$locale_gen"; then
        echo "${LOCALE} ${LOCALE#*.}" >> "$locale_gen"
    fi
    in_chroot locale-gen >/dev/null
    echo "LANG=${LOCALE}" > "${ROOTFS}/etc/default/locale"

    [[ -e "${ROOTFS}/usr/share/zoneinfo/${TIMEZONE}" ]] || die "Unknown timezone: ${TIMEZONE}"
    ln -sf "/usr/share/zoneinfo/${TIMEZONE}" "${ROOTFS}/etc/localtime"
    echo "$TIMEZONE" > "${ROOTFS}/etc/timezone"

    cat > "${ROOTFS}/etc/default/keyboard" <<EOF
XKBMODEL="pc105"
XKBLAYOUT="${KEYBOARD_LAYOUT}"
XKBVARIANT=""
XKBOPTIONS=""
BACKSPACE="guess"
EOF
}

create_user() {
    log_info "Creating user ${DEFAULT_USER}"

    local group groups=()
    for group in "${USER_GROUPS[@]}"; do
        if in_chroot getent group "$group" >/dev/null; then
            groups+=("$group")
        fi
    done

    in_chroot useradd --create-home --shell /bin/bash \
        --groups "$(IFS=,; echo "${groups[*]}")" "$DEFAULT_USER"
    printf '%s:%s\n' "$DEFAULT_USER" "$DEFAULT_PASS" | in_chroot chpasswd
    in_chroot passwd --lock root >/dev/null
}

configure_sddm() {
    if ! in_chroot getent passwd sddm >/dev/null; then
        log_warn "sddm is not installed, skipping display manager configuration"
        return 0
    fi

    log_info "Configuring SDDM (Wayland greeter, Plasma Wayland session)"

    # Preselect the Plasma Wayland session and the default user in the greeter
    local sddm_home
    sddm_home="$(in_chroot getent passwd sddm | cut -d: -f6)"
    mkdir -p "${ROOTFS}${sddm_home}"
    cat > "${ROOTFS}${sddm_home}/state.conf" <<EOF
[Last]
Session=/usr/share/wayland-sessions/plasma.desktop
User=${DEFAULT_USER}
EOF
    in_chroot chown -R sddm:sddm "$sddm_home"

    if [[ "$AUTOLOGIN" == "true" ]]; then
        log_info "Enabling automatic login for ${DEFAULT_USER}"
        cat > "${ROOTFS}/etc/sddm.conf.d/20-autologin.conf" <<EOF
[Autologin]
User=${DEFAULT_USER}
Session=plasma
EOF
    fi
}

configure_wifi() {
    [[ -n "$WIFI_COUNTRY" ]] || return 0
    log_info "Setting Wi-Fi regulatory domain to ${WIFI_COUNTRY}"
    echo "options cfg80211 ieee80211_regdom=${WIFI_COUNTRY}" > "${ROOTFS}/etc/modprobe.d/cfg80211.conf"
}

enable_services() {
    log_info "Enabling services"
    in_chroot systemctl enable --quiet rock5b-firstboot.service NetworkManager.service ssh.service
    in_chroot systemctl set-default --quiet graphical.target
}

main() {
    log_step "Customizing root filesystem"
    install_overlay
    configure_locale
    create_user
    configure_sddm
    configure_wifi
    enable_services
}

main "$@"
