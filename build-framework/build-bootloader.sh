
#!/bin/bash
set -Eeuo pipefail

# ============================================================
# ROCK 5B - Mainline U-Boot build environment
# ============================================================

WORK_DIR="${PWD}"
CROSS_COMPILE="aarch64-linux-gnu-"
JOBS="$(nproc)"

echo "============================================================"
echo " ROCK 5B MAINLINE U-BOOT BUILD"
echo "============================================================"

echo "[SCRIPT] Cloning repositories..."

if [ -d "arm-trusted-firmware" ] && git -C "arm-trusted-firmware" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "arm-trusted-firmware repository already exists"
else
    git clone --depth 1 --branch lts-v2.16.0 https://github.com/ARM-software/arm-trusted-firmware.git
    cd arm-trusted-firmware/
    git submodule update --init contrib/dtc
    cd ..
fi

if [ -d "rkbin" ] && git -C "rkbin" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "rkbin repository already exists"
else
    git clone https://github.com/rockchip-linux/rkbin
    cd "$WORK_DIR/rkbin/"
    git checkout bffaab066e126037bf237bd7066e50db60af7f03 # commit where they updated ddr blob to v1.24, rockchip doesn't use tags/branches
    cd ..
fi

if [ -d "u-boot" ] && git -C "u-boot" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "u-boot repository already exists"
else
    git clone --depth 1 \
        --branch v2026.10 \
        https://source.denx.de/u-boot/u-boot.git
fi

echo "[SCRIPT] Configuring Rockchip DDR initialization..."

export ROCKCHIP_TPL="$WORK_DIR/rkbin/bin/rk35/rk3588_ddr_lp4_2112MHz_lp5_2400MHz_v1.24.bin"

if [[ ! -f "$ROCKCHIP_TPL" ]]; then
    echo "ERROR: DDR initialization blob not found!"
    exit 1
fi

echo "[SCRIPT] Creating the USB init loader..."

cd "$WORK_DIR/rkbin"
./tools/boot_merger RKBOOT/RK3588MINIALL.ini # builds the USB init loader used by RKDevTool / rkdeveloptool
cd ..

echo "[SCRIPT] Compiling TrustedFirmware-A..."

cd "$WORK_DIR/arm-trusted-firmware"

unset BL31 # var must be empty! if present, make will skip the bl31 target

make realclean

make CROSS_COMPILE="$CROSS_COMPILE" \
     PLAT=rk3588 \
     bl31 \
     -j"$JOBS"

export BL31="$WORK_DIR/arm-trusted-firmware/build/rk3588/release/bl31/bl31.elf"
# alternative: instead of compiling TF-A, use precompiled BL31 from rockchip:
# export BL31="$WORK_DIR/rkbin/bin/rk35/rk3588_bl31_v1.56.elf"

if [[ ! -f "$BL31" ]]; then
    echo "ERROR: BL31 ELF not found!"
    exit 1
fi

cd ..

echo "[SCRIPT] Configuring U-Boot..."

cd "$WORK_DIR/u-boot"

make rock5b-rk3588_defconfig

# Enable verbose logging
# ./scripts/config --enable LOG
# ./scripts/config --set-val LOG_MAX_LEVEL 7
# ./scripts/config --set-val LOG_DEFAULT_LEVEL 7

# Keep upstream TF-A platform parameter handling
# ./scripts/config --disable SPL_ATF_NO_PLATFORM_PARAM 

# Resolve configuration dependencies
make olddefconfig

echo "[SCRIPT] Compiling U-Boot..."

make CROSS_COMPILE="$CROSS_COMPILE" -j"$JOBS"

# Extract generated artifacts

if [ -d "$WORK_DIR/output" ]; then
    rm -f "$WORK_DIR/output"/*
else
    mkdir "$WORK_DIR/output"
fi

cp "$WORK_DIR/rkbin"/rk3588_loader_v* "$WORK_DIR/output/"
# cp "$WORK_DIR/u-boot/idbloader.img" "$WORK_DIR/output/"
# cp "$WORK_DIR/u-boot/u-boot.itb" "$WORK_DIR/output/"
# cp "$WORK_DIR/u-boot/idbloader-spi.img" "$WORK_DIR/output/"
cp "$WORK_DIR/u-boot/u-boot-rockchip.bin" "$WORK_DIR/output/"
cp "$WORK_DIR/u-boot/u-boot-rockchip-spi.bin" "$WORK_DIR/output/"

echo ""
echo "============================================================"
echo " U-BOOT BUILD COMPLETE"
echo "============================================================"

echo ""
echo "Generated files:"

ls -lh "$WORK_DIR/output"

####### WRITING TO MEDIA #######
# write to sdcard 
# sudo dd if=u-boot-rockchip.bin of=/dev/mmcblk1 bs=32k seek=1 conv=fsync
# sync
#
# erase spi:
# sudo flash_erase /dev/mtd0 0 16
# write to spi
# sudo flashcp -v -p u-boot-rockchip-spi.bin /dev/mtd0
