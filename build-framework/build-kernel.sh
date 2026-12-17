#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# ROCK 5B - Linux Kernel Cross Compilation
# Target: Radxa ROCK 5B (RK3588)
# Source: Collabora Linux
# ============================================================

REPO_URL="https://gitlab.collabora.com/hardware-enablement/rockchip-3588/linux.git"
BRANCH="rockchip-v7.3"

WORK_DIR="${PWD}"
SRC_DIR="${WORK_DIR}/linux"
OUT_DIR="${WORK_DIR}/output/linux"

JOBS="$(nproc)"
ARCH="arm64"
CROSS_COMPILE=aarch64-linux-gnu-

if [ ! -d "${SRC_DIR}" ]; then
    echo "[SCRIPT] Cloning RK3588 kernel..."
    git clone --depth=1 --branch "${BRANCH}" "${REPO_URL}" "${SRC_DIR}"
else
    echo "[SCRIPT] Using existing kernel source in ${SRC_DIR}"
fi

cd "$SRC_DIR"

make ARCH="$ARCH" \
    CROSS_COMPILE="$CROSS_COMPILE" \
    defconfig 

# Enable Rockchip RK3588 / Rock 5B options if not already enabled by defconfig
./scripts/config \
    --enable ARCH_ROCKCHIP \
    --enable PCIE_ROCKCHIP_HOST \
    --enable PHY_ROCKCHIP_SNPS_PCIE3 \
    --enable PHY_ROCKCHIP_NANENG_COMBO_PHY \
    --enable R8169 \
    --enable MMC_DW \
    --enable MMC_DW_ROCKCHIP \
    --enable MMC_SDHCI \
    --enable MMC_SDHCI_OF_DWCMSHC \
    --enable BLK_DEV_NVME \
    --enable MMC_BLOCK \
    --enable EXT4_FS \
    --enable DRM \
    --module DRM_PANTHOR \
    --enable MEDIA_SUPPORT \
    --module VIDEO_DEV \
    --module VIDEO_HANTRO \
    --module VIDEO_HANTRO_ROCKCHIP \
    --module VIDEO_ROCKCHIP_VDEC \
    --enable VSI_IOMMU \
    --module VIDEO_ROCKCHIP_RGA \
    --module DRM_ACCEL_ROCKET

make ARCH="$ARCH" \
    CROSS_COMPILE="$CROSS_COMPILE" \
    olddefconfig

make ARCH="$ARCH" \
    CROSS_COMPILE="$CROSS_COMPILE" \
    -j"$JOBS" \
    Image dtbs modules

echo "[SCRIPT] Compilation finished successfully"

# Extract generated artifacts
rm -rf "$OUT_DIR"
mkdir -p "${OUT_DIR}/modules"

cp arch/arm64/boot/Image "${OUT_DIR}/Image"
cp arch/arm64/boot/dts/rockchip/rk3588-rock-5b.dtb "${OUT_DIR}/rk3588-rock-5b.dtb"
make ARCH="$ARCH" \
    CROSS_COMPILE="$CROSS_COMPILE" \
    INSTALL_MOD_PATH="${OUT_DIR}/modules" \
    modules_install

echo ""
echo "============================================================"
echo " KERNEL BUILD COMPLETE"
echo "============================================================"

echo ""
echo "Generated files:"
ls -lh "$OUT_DIR"
