#!/usr/bin/env bash
set -euo pipefail

# ================= CONFIGURATION =================
BOOT_OFFSET_MB=16
BOOT_SIZE_MB=512
ROOT_SIZE_MB=8192
# Leaves 16MB padding at the end for secondary GPT header
IMG_SIZE_MB=$((BOOT_OFFSET_MB + BOOT_SIZE_MB + ROOT_SIZE_MB + 16))

KERNEL_IMAGE="./linux/arch/arm64/boot/Image"
DTB_FILE="./linux/arch/arm64/boot/dts/rockchip/rk3588-rock-5b.dtb"
KERNEL_SRC_DIR="./linux"

DEBIAN_SUITE="trixie"
HOSTNAME="rock5b"
DEFAULT_USER="debian"
DEFAULT_PASS="debian"

# "task" = closer to Debian installer (task-kde-desktop)
# "minimal" = leaner Plasma desktop (kde-plasma-desktop + sddm)
KDE_PROFILE="task"

OUTPUT_IMG="./output/rock5b-debian-${DEBIAN_SUITE}-kde.img"
# =================================================

if [[ ! -f "$KERNEL_IMAGE" || ! -f "$DTB_FILE" ]]; then
    echo "Error: Kernel Image or DTB not found. Check paths at top of script."
    exit 1
fi

if [[ ! -f "$KERNEL_SRC_DIR/Makefile" ]]; then
    echo "Error: Kernel source not found, could not install modules into rootfs."
    exit 1
fi

mkdir -p "$(dirname "$OUTPUT_IMG")"

WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

ROOTFS_DIR="$WORK_DIR/rootfs"
BOOT_PART_IMG="$WORK_DIR/boot.fat32"
ROOT_PART_IMG="$WORK_DIR/root.ext4"

BOOT_PARTUUID=$(uuidgen)
ROOT_PARTUUID=$(uuidgen)
ROOT_OFFSET_MB=$((BOOT_OFFSET_MB + BOOT_SIZE_MB))

echo "Generated Boot PARTUUID: $BOOT_PARTUUID"
echo "Generated Root PARTUUID: $ROOT_PARTUUID"

BASE_PKGS="systemd-sysv,udev,kmod,iproute2,iputils-ping,netbase,ca-certificates,locales,tzdata,sudo,openssh-server,network-manager,firmware-linux-free"

if [[ "$KDE_PROFILE" == "task" ]]; then
    DESKTOP_PKGS="task-kde-desktop,plasma-nm"
elif [[ "$KDE_PROFILE" == "minimal" ]]; then
    DESKTOP_PKGS="kde-plasma-desktop,sddm,plasma-nm,pipewire-pulse,wireplumber"
else
    echo "Error: Unsupported KDE_PROFILE='$KDE_PROFILE' (use 'task' or 'minimal')."
    exit 1
fi

echo "[1/6] Building stock-like Debian $DEBIAN_SUITE (arm64) + KDE Plasma rootfs via mmdebstrap..."
mkdir -p "$ROOTFS_DIR"
mmdebstrap \
  --mode=unshare \
  --architectures=arm64 \
  --variant=standard \
  --keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
  --components="main,contrib,non-free-firmware" \
  --aptopt='APT::Install-Recommends "true"' \
  --include="${BASE_PKGS},${DESKTOP_PKGS}" \
  --customize-hook="echo '$HOSTNAME' > \"\$1/etc/hostname\"" \
  --customize-hook="printf '127.0.0.1 localhost\n127.0.1.1 %s\n' '$HOSTNAME' > \"\$1/etc/hosts\"" \
  --customize-hook="chroot \"\$1\" useradd -m -s /bin/bash -G sudo,netdev,audio,video,render,input '$DEFAULT_USER'" \
  --customize-hook="echo '$DEFAULT_USER:$DEFAULT_PASS' | chroot \"\$1\" chpasswd" \
  --customize-hook="chroot \"\$1\" passwd -l root" \
  --customize-hook="chroot \"\$1\" systemctl enable serial-getty@ttyS2.service NetworkManager systemd-timesyncd" \
  --customize-hook="rm -f \"\$1/etc/resolv.conf\" && ln -s ../run/systemd/resolve/stub-resolv.conf \"\$1/etc/resolv.conf\"" \
  "$DEBIAN_SUITE" \
  "$ROOTFS_DIR" \
  "deb https://deb.debian.org/debian ${DEBIAN_SUITE} main contrib non-free-firmware" \
  "deb https://security.debian.org/debian-security ${DEBIAN_SUITE}-security main contrib non-free-firmware" \
  "deb https://deb.debian.org/debian ${DEBIAN_SUITE}-updates main contrib non-free-firmware"

cat <<EOF > "$ROOTFS_DIR/etc/apt/sources.list"
deb https://deb.debian.org/debian ${DEBIAN_SUITE} main contrib non-free-firmware
deb https://deb.debian.org/debian ${DEBIAN_SUITE}-security main contrib non-free-firmware
deb https://deb.debian.org/debian ${DEBIAN_SUITE}-updates main contrib non-free-firmware
EOF

cat <<EOF > "$ROOTFS_DIR/etc/fstab"
PARTUUID=${ROOT_PARTUUID}  /      ext4  defaults,noatime  0  1
PARTUUID=${BOOT_PARTUUID}  /boot  vfat  defaults,noatime  0  2
EOF

echo "[2/6] Installing kernel modules into rootfs..."
make -C "$KERNEL_SRC_DIR" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- INSTALL_MOD_PATH="$ROOTFS_DIR" modules_install

echo "[3/6] Creating FAT32 boot partition image (${BOOT_SIZE_MB}MB)..."
truncate -s "${BOOT_SIZE_MB}M" "$BOOT_PART_IMG"
mkfs.vfat -F 32 -n "BOOT" "$BOOT_PART_IMG" >/dev/null

cat <<EOF > "$WORK_DIR/extlinux.conf"
DEFAULT debian
TIMEOUT 20

LABEL debian
    MENU LABEL Debian (${DEBIAN_SUITE}) KDE Plasma
    LINUX /Image
    FDT /rk3588-rock-5b.dtb
    APPEND root=PARTUUID=${ROOT_PARTUUID} rootwait rw console=ttyS2,1500000n8
EOF

mmd -i "$BOOT_PART_IMG" ::/extlinux
mcopy -i "$BOOT_PART_IMG" "$KERNEL_IMAGE" ::/Image
mcopy -i "$BOOT_PART_IMG" "$DTB_FILE" ::/rk3588-rock-5b.dtb
mcopy -i "$BOOT_PART_IMG" "$WORK_DIR/extlinux.conf" ::/extlinux/extlinux.conf

echo "[4/6] Creating ext4 rootfs partition image (${ROOT_SIZE_MB}MB) without mounting..."
truncate -s "${ROOT_SIZE_MB}M" "$ROOT_PART_IMG"
mkfs.ext4 -F -L "ROOTFS" -d "$ROOTFS_DIR" "$ROOT_PART_IMG" >/dev/null

echo "[5/6] Creating GPT disk image (${IMG_SIZE_MB}MB) with matching PARTUUIDs..."
rm -f "$OUTPUT_IMG"
truncate -s "${IMG_SIZE_MB}M" "$OUTPUT_IMG"

sgdisk --clear \
  --new=1:${BOOT_OFFSET_MB}M:+${BOOT_SIZE_MB}M \
  --typecode=1:EF00 \
  --change-name=1:"BOOT" \
  --partition-guid=1:"${BOOT_PARTUUID}" \
  --attributes=1:set:2 \
  --new=2:${ROOT_OFFSET_MB}M:+${ROOT_SIZE_MB}M \
  --typecode=2:8300 \
  --change-name=2:"ROOTFS" \
  --partition-guid=2:"${ROOT_PARTUUID}" \
  "$OUTPUT_IMG" >/dev/null

echo "[6/6] Assembling partitions into $OUTPUT_IMG..."
dd if="$BOOT_PART_IMG" of="$OUTPUT_IMG" bs=1M seek="$BOOT_OFFSET_MB" conv=notrunc status=none
dd if="$ROOT_PART_IMG" of="$OUTPUT_IMG" bs=1M seek="$ROOT_OFFSET_MB" conv=notrunc status=none

echo "Done! Built $OUTPUT_IMG successfully"
echo "Flash to SD card on host with: sudo dd if=$OUTPUT_IMG of=/dev/mmcblk1 bs=4M status=progress conv=fsync"
