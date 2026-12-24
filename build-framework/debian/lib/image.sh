#!/usr/bin/env bash
# ============================================================
# Disk image functions for build-debian.sh (sourced).
#
# Layout:
#   0      - 32KiB   GPT
#   32KiB  - 16MiB   U-Boot (u-boot-rockchip.bin, raw at sector 64)
#   16MiB  - ...     p1: FAT32 /boot (kernel, device tree + overlays, extlinux.conf)
#   ...    - ...     p2: ext4 / (sized to its content + ROOT_HEADROOM_MB,
#                        grown to fill the media on first boot)
#   last 1MiB        backup GPT
# ============================================================

MIB=$((1024 * 1024))

# Runs e2fsck, accepting "errors corrected" (exit 1) as success
fsck_image() {
    local img=$1 rc=0
    e2fsck -fy "$img" >/dev/null 2>&1 || rc=$?
    (( rc <= 1 )) || die "e2fsck failed on ${img} (exit ${rc})"
}

# Prints a numeric field of the ext4 superblock ("Block count", ...)
ext4_field() {
    dumpe2fs -h "$1" 2>/dev/null | awk -F: -v field="$2" '$1 == field { gsub(/ /, "", $2); print $2 }'
}

# make_root_partition <rootfs-dir> <image-file>
# Creates the ext4 image as small as its content allows plus ROOT_HEADROOM_MB:
# a first, oversized pass measures the space the content really takes
# (data + metadata + journal), the second creates the filesystem at that size.
# Sets ROOT_PART_MB.
make_root_partition() {
    local rootfs=$1 img=$2
    local content_mb files inodes initial_mb block_size used_blocks used_mb

    log_step "Creating ext4 root filesystem image"

    content_mb="$(du -s --block-size=1M "$rootfs" | cut -f1)"
    files="$(find "$rootfs" -xdev | wc -l)"
    # Enough inodes for the content plus growth; more are added when the
    # filesystem is grown on first boot
    inodes=$(( files * 3 / 2 + 16384 ))
    initial_mb=$(( content_mb * 3 / 2 + 1024 ))
    log_info "Content: ${content_mb} MiB in ${files} files, measuring with a ${initial_mb} MiB filesystem"

    rm -f "$img"
    truncate -s "${initial_mb}M" "$img"
    mkfs.ext4 -q -F -N "$inodes" -d "$rootfs" "$img"

    block_size="$(ext4_field "$img" "Block size")"
    used_blocks=$(( $(ext4_field "$img" "Block count") - $(ext4_field "$img" "Free blocks") ))
    used_mb=$(( (used_blocks * block_size + MIB - 1) / MIB ))
    ROOT_PART_MB=$(( used_mb + ROOT_HEADROOM_MB ))
    log_info "Used: ${used_mb} MiB, final size with ${ROOT_HEADROOM_MB} MiB headroom: ${ROOT_PART_MB} MiB"

    rm -f "$img"
    truncate -s "${ROOT_PART_MB}M" "$img"
    mkfs.ext4 -q -F -L rootfs -N "$inodes" -d "$rootfs" "$img"
    fsck_image "$img"

    log_ok "Root filesystem image: ${ROOT_PART_MB} MiB ($(( $(ext4_field "$img" "Free blocks") * block_size / MIB )) MiB free)"
}

# make_boot_partition <image-file> <kernel-image> <dtb> <overlays-dir> <root-partuuid>
make_boot_partition() {
    local img=$1 kernel=$2 dtb=$3 overlays_dir=$4 root_partuuid=$5
    local dtb_name extlinux cmdline overlay fdtoverlays=""
    dtb_name="$(basename "$dtb")"
    extlinux="$(dirname "$img")/extlinux.conf"

    log_step "Creating FAT32 boot partition image (${BOOT_SIZE_MB} MiB)"

    for overlay in $DTB_OVERLAYS; do
        require_file "${overlays_dir}/${overlay}" "Device tree overlay not found, run build-kernel.sh again"
        fdtoverlays+=" /dtbs/overlays/${overlay}"
        log_info "Device tree overlay: ${overlay}"
    done

    # ttyS2 is the debug UART; the last console= gets the kernel messages and emergency shell.
    # ro: systemd-fsck-root checks the root filesystem only while it's read-only,
    # then systemd-remount-fs makes it read-write (fstab). fsck.repair=yes: fix
    # whatever it finds instead of stopping in emergency mode, which is no use
    # with the root account locked.
    # plymouth.enable=0: Plymouth still gets installed (desktop-base recommends
    # it), and without "splash" it would replay the kernel log on every console
    cmdline="root=PARTUUID=${root_partuuid} rootfstype=ext4 rootwait ro fsck.repair=yes console=ttyS2,1500000n8 console=tty1 plymouth.enable=0 ${KERNEL_CMDLINE_EXTRA}"

    {
        echo "# Device tree overlays (FDTOVERLAYS, space separated) are in /dtbs/overlays."
        echo "DEFAULT debian"
        echo "TIMEOUT 20"
        echo
        echo "LABEL debian"
        echo "    MENU LABEL Debian GNU/Linux ${DEBIAN_SUITE} (GNOME)"
        echo "    LINUX /Image"
        echo "    FDT /dtbs/${dtb_name}"
        [[ -z "$fdtoverlays" ]] || echo "    FDTOVERLAYS${fdtoverlays}"
        echo "    APPEND ${cmdline% }"
    } > "$extlinux"

    rm -f "$img"
    truncate -s "${BOOT_SIZE_MB}M" "$img"
    mkfs.vfat -F 32 -n BOOT "$img" >/dev/null

    export MTOOLS_SKIP_CHECK=1
    mmd -i "$img" ::/extlinux ::/dtbs ::/dtbs/overlays
    mcopy -i "$img" "$kernel" ::/Image
    mcopy -i "$img" "$dtb" "::/dtbs/${dtb_name}"
    if compgen -G "${overlays_dir}/*.dtbo" >/dev/null; then
        mcopy -i "$img" "${overlays_dir}"/*.dtbo ::/dtbs/overlays/
    fi
    mcopy -i "$img" "$extlinux" ::/extlinux/extlinux.conf

    log_ok "Boot partition image created"
}

# assemble_image <output-image> <boot-image> <root-image> <boot-partuuid> <root-partuuid> [u-boot-bin]
assemble_image() {
    local out=$1 boot_img=$2 root_img=$3 boot_partuuid=$4 root_partuuid=$5 uboot=${6:-}
    local boot_mb root_mb root_offset_mb total_mb

    boot_mb=$(( $(stat -c %s "$boot_img") / MIB ))
    root_mb=$(( $(stat -c %s "$root_img") / MIB ))
    root_offset_mb=$(( BOOT_OFFSET_MB + boot_mb ))
    total_mb=$(( root_offset_mb + root_mb + 1 ))

    log_step "Assembling ${total_mb} MiB GPT disk image"

    mkdir -p "$(dirname "$out")"
    rm -f "$out"
    truncate -s "${total_mb}M" "$out"

    sgdisk --clear \
        --new=1:"${BOOT_OFFSET_MB}M":+"${boot_mb}M" \
        --typecode=1:EF00 \
        --change-name=1:BOOT \
        --partition-guid=1:"$boot_partuuid" \
        --attributes=1:set:2 \
        --new=2:"${root_offset_mb}M":+"${root_mb}M" \
        --typecode=2:8305 \
        --change-name=2:rootfs \
        --partition-guid=2:"$root_partuuid" \
        "$out" >/dev/null

    dd if="$boot_img" of="$out" bs=1M seek="$BOOT_OFFSET_MB" conv=notrunc,sparse status=none
    dd if="$root_img" of="$out" bs=1M seek="$root_offset_mb" conv=notrunc,sparse status=none

    if [[ -n "$uboot" ]]; then
        local max_bytes=$(( BOOT_OFFSET_MB * MIB - 64 * 512 ))
        (( $(stat -c %s "$uboot") <= max_bytes )) || die "$(basename "$uboot") doesn't fit before the boot partition"
        log_info "Writing $(basename "$uboot") at sector 64"
        dd if="$uboot" of="$out" bs=512 seek=64 conv=notrunc status=none
    fi

    log_ok "Disk image created: ${out}"
}

# compress_image <image-file>; prints the path of the final file
compress_image() {
    local img=$1
    case "$COMPRESS_IMAGE" in
        none) echo "$img" ;;
        xz)   xz -T0 -6 -f "$img" && echo "${img}.xz" ;;
        zstd) zstd -T0 -19 --rm -q -f "$img" && echo "${img}.zst" ;;
        *)    die "Unsupported COMPRESS_IMAGE='${COMPRESS_IMAGE}' (use none, xz or zstd)" ;;
    esac
}
