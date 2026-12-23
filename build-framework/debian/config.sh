#!/usr/bin/env bash
# ============================================================
# Settings for build-debian.sh
# Every value can be overridden from the environment, e.g.:
#   DEFAULT_USER=me DESKTOP_PROFILE=full ./build-debian.sh
# ============================================================

# ---- Debian ----
DEBIAN_SUITE="${DEBIAN_SUITE:-trixie}"
# APT verifies the GPG signatures, plain http is what Debian uses by default (and works behind TLS-intercepting proxies)
DEBIAN_MIRROR="${DEBIAN_MIRROR:-http://deb.debian.org/debian}"
DEBIAN_SECURITY_MIRROR="${DEBIAN_SECURITY_MIRROR:-http://security.debian.org/debian-security}"
DEBIAN_COMPONENTS="${DEBIAN_COMPONENTS:-main contrib non-free non-free-firmware}"

# "minimal" = GNOME (gnome-core) + Firefox (smaller image)
# "full"    = the same plus task-gnome-desktop, like the Debian installer
DESKTOP_PROFILE="${DESKTOP_PROFILE:-minimal}"
# Leave out /usr/share/doc (except copyright files), man and info pages,
# also for packages installed later on the device
EXCLUDE_DOCS="${EXCLUDE_DOCS:-true}"

# ---- System ----
# (not HOSTNAME: bash sets that one to the build container's name)
IMAGE_HOSTNAME="${IMAGE_HOSTNAME:-rock5b}"
DEFAULT_USER="${DEFAULT_USER:-debian}"
DEFAULT_PASS="${DEFAULT_PASS:-debian}"
LOCALE="${LOCALE:-en_US.UTF-8}"
TIMEZONE="${TIMEZONE:-${TZ:-Etc/UTC}}"
KEYBOARD_LAYOUT="${KEYBOARD_LAYOUT:-us}"
# Two-letter regulatory domain for Wi-Fi (e.g. NL). Empty = kernel default.
WIFI_COUNTRY="${WIFI_COUNTRY:-}"
# Log in to GNOME automatically as DEFAULT_USER
AUTOLOGIN="${AUTOLOGIN:-false}"

# ---- Boot ----
BOARD_DTB="${BOARD_DTB:-rk3588-rock-5b.dtb}"
# Device tree overlays applied by U-Boot (space separated, from
# output/linux/dtbs/overlays). rock5b-m2-sdio powers SDIO Wi-Fi/Bluetooth
# modules (Radxa A2, A3) in the M.2 slot; harmless for PCIe/USB modules.
DTB_OVERLAYS="${DTB_OVERLAYS-rock5b-m2-sdio.dtbo}"
# Graphical boot splash (Plymouth) and a quiet kernel. Set to false to see
# all boot messages on HDMI and the serial console.
BOOT_SPLASH="${BOOT_SPLASH:-false}"
KERNEL_CMDLINE_EXTRA="${KERNEL_CMDLINE_EXTRA:-}"

# ---- Image layout ----
# U-Boot lives in the first 16MiB (raw, at sector 64), then the FAT boot
# partition, then the ext4 root partition.
BOOT_OFFSET_MB=16
BOOT_SIZE_MB="${BOOT_SIZE_MB:-256}"
# Free space left in the root filesystem. The root partition is grown to
# fill the SD card / eMMC / NVMe on first boot, so this can stay small.
ROOT_HEADROOM_MB="${ROOT_HEADROOM_MB:-512}"
# none | xz | zstd (the compressed file replaces the raw .img)
COMPRESS_IMAGE="${COMPRESS_IMAGE:-none}"
