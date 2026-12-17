#!/usr/bin/env bash
set -euo pipefail

# ================= CONFIGURATION =================
SD_DEV="/dev/mmcblk1"
KERNEL_IMAGE="build-framework/output/linux/Image"
DTB_FILE="build-framework/output/linux/rk3588-rock-5b.dtb"
# =================================================

BOOT_PART="${SD_DEV}p1"
MNT_BOOT="/mnt/rock5b_boot"

if [[ $EUID -ne 0 ]]; then
   echo "Error: Run this script as root (sudo)."
   exit 1
fi

if [[ ! -b "$SD_DEV" ]]; then
    echo "Error: Block device $SD_DEV not found."
    exit 1
fi

if [[ ! -f "$KERNEL_IMAGE" || ! -f "$DTB_FILE" ]]; then
    echo "Error: Kernel Image or DTB not found. Check paths at top of script."
    exit 1
fi

echo "WARNING: This will erase $SD_DEV!"
read -p "Type 'yes' to continue: " confirm
[[ "$confirm" == "yes" ]] || exit 1

cleanup() {
    umount -q "$MNT_BOOT" 2>/dev/null || true
    rmdir "$MNT_BOOT" 2>/dev/null || true
}
trap cleanup EXIT

echo "[1/4] Unmounting existing partitions..."
umount -q "${SD_DEV}"* 2>/dev/null || true

echo "[2/4] Creating GPT with single FAT32 boot partition..."
wipefs -a "$SD_DEV"
parted -s "$SD_DEV" mklabel gpt
parted -s "$SD_DEV" mkpart primary fat32 16MiB 528MiB
parted -s "$SD_DEV" set 1 boot on

partprobe "$SD_DEV"
sleep 2

echo "[3/4] Formatting $BOOT_PART as FAT32..."
mkfs.vfat -F 32 -n "BOOT" "$BOOT_PART"

echo "[4/4] Copying Image, DTB, and extlinux.conf..."
mkdir -p "$MNT_BOOT"
mount "$BOOT_PART" "$MNT_BOOT"

mkdir -p "$MNT_BOOT/extlinux"
cp "$KERNEL_IMAGE" "$MNT_BOOT/Image"
cp "$DTB_FILE" "$MNT_BOOT/rk3588-rock-5b.dtb"

cat <<EOF > "$MNT_BOOT/extlinux/extlinux.conf"
DEFAULT test
TIMEOUT 10

LABEL test
    MENU LABEL Kernel & DTB Boot Test
    LINUX /Image
    FDT /rk3588-rock-5b.dtb
    APPEND console=ttyS2,1500000n8 earlycon
EOF

sync
echo "Done! Insert SD card into ROCK 5B and watch UART at 1500000 baud."
