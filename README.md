# rock5b-os
This is a framework for building the components that make a Debian Based System for the Radxa Rock 5B, from the bootloader to a Desktop Environment.

`build-bootloader.sh` pulls mainline `U-Boot` and `Arm Trusted Firmware` and compiles them into a bootloader for the SBC. It also uses `rkbin` from Rockchip for the DDR init blob and the maskrom USB loader.

`build-kernel.sh` builds the kernel from the Collabora repository, which has the latest improvements for this board. The board-specific options (PCIe, HDMI, Panthor GPU, Wi-Fi and Bluetooth cards, audio, ...) are in `config/kernel/rock5b.config`, merged on top of the arm64 `defconfig`. Device tree overlays in `config/kernel/overlays/` are compiled along with it.

Lastly, `build-debian.sh` uses `mmdebstrap` to build a bootable Debian (trixie) image with GNOME on Wayland, with the kernel and U-Boot from the other two scripts.

Everything runs inside a Docker container with Ubuntu Noble, that's where the scripts run. The infra scripts are in the root of the repository.

## Usage

```sh
./build-docker-image.sh # build the noble-workspace Docker image (again after Dockerfile changes)
./create-container.sh   # create and enter the container (first time)
./start-container.sh    # enter it again later

# inside the container, in /build-framework
./build-bootloader.sh
./build-kernel.sh
./build-debian.sh
```

## Directory layout (inside `build-framework/`)

| Directory | Contents |
|-----------|----------|
| `sources/` | git checkouts: `u-boot`, `arm-trusted-firmware`, `rkbin`, `linux`; Radxa Wi-Fi/Bluetooth firmware downloads (`rkwifibt-*`) |
| `build/`   | out-of-tree build directories for U-Boot, TF-A, the kernel and its device tree overlays |
| `output/bootloader/` | `u-boot-rockchip.bin` (SD/eMMC), `u-boot-rockchip-spi.bin` (SPI flash), `rk3588_loader_*.bin` (maskrom USB loader) |
| `output/linux/` | `Image`, `dtbs/` (with `overlays/`), stripped `modules/`, the kernel config |
| `output/debian/` | the disk image, named after the build time (`rock5b-debian-trixie-gnome-<yymmdd-HHMM>.img`), and its sha256 |

`sources/` and `build/` are Docker named volumes (`rock5b-sources`, `rock5b-build`), not folders on the Mac: macOS filesystems are case-insensitive, and the kernel has files whose names differ only in case. The scripts refuse to run if those directories are case-insensitive. To reach the files from macOS, use `docker cp` or look inside the container. `docker volume rm rock5b-sources rock5b-build` throws them away (the next build clones and compiles again).

Configuration lives next to the scripts:

| Path | Purpose |
|------|---------|
| `config/kernel/rock5b.config` | kernel options merged on top of the arm64 `defconfig`; `build-kernel.sh` warns about any that don't apply |
| `config/kernel/overlays/*.dtso` | device tree overlays, compiled by `build-kernel.sh` and loaded by U-Boot (`FDTOVERLAYS`) |
| `debian/` | everything about the OS image, see below |

## The Debian image

- Debian trixie, GNOME (`gnome-core`) on Wayland with GDM, and Firefox ESR. There's no boot splash: the boot messages show on HDMI and the serial console.
- GPU acceleration through Panthor + Mesa, HDMI video and audio, PipeWire.
- Hardware video decoding on the RK3588 VPUs (H.264, HEVC, VP8, AV1, MPEG-2; VP9 has no hardware decoder in this kernel) through the V4L2 stateless API, used by GStreamer applications like GNOME Videos. Firefox, Chromium, mpv and VLC don't support it.
- NetworkManager for Ethernet (RTL8125B) and Wi-Fi. Firmware is included for the usual M.2 E-key cards: Radxa A8 / Realtek, Intel, MediaTek, Qualcomm and Broadcom. Bluetooth uses BlueZ.
- Every Wi-Fi/Bluetooth module works without configuration. PCIe/USB modules (Radxa A8 / RTL8852BE, Intel, MediaTek, ...) need nothing special. SDIO modules (Radxa A2 / AP6256, A3 / AP6398S) are powered up by the `rock5b-m2-sdio` device tree overlay, loaded by default (`DTB_OVERLAYS`) and harmless for the others, and use Radxa's firmware, which is included.
- The kernel has everything Docker/Podman need (netfilter NAT, nftables and legacy iptables, cgroup limits, overlay/ipvlan networks, binfmt_misc) and AppArmor is enabled. Install Debian's `docker.io` or Docker's `docker-ce` packages; images must be arm64 (or multi-arch) unless you add `qemu-user-static`.
- U-Boot is written into the image, so it boots from an SD card even with an empty SPI flash. A U-Boot in SPI flash takes precedence.
- The minimal profile (default) keeps heavy optional packages out with an APT blocklist (all-language locale data, extra fonts, a compiler toolchain pulled in by `unar`, ...) and leaves out docs and man pages (`EXCLUDE_DOCS`).
- The root partition is only as big as its content plus `ROOT_HEADROOM_MB`. On first boot it grows to fill the SD card, eMMC or NVMe drive. Unique SSH host keys are also generated on first boot.
- Default login: `debian` / `debian`. The root account is locked; use `sudo`.

Settings such as user, password, locale, timezone, keyboard, Wi-Fi country, device tree overlays, autologin, extra kernel parameters, desktop profile, image compression and partition sizes are in `debian/config.sh`. Any of them can be overridden from the environment:

```sh
DEFAULT_USER=me DEFAULT_PASS=secret WIFI_COUNTRY=NL COMPRESS_IMAGE=xz ./build-debian.sh
```

| Path | Purpose |
|------|---------|
| `debian/packages/*.list` | packages to install (`desktop-full.list` only with `DESKTOP_PROFILE=full`) |
| `debian/apt/rock5b-blocklist.pref` | recommended packages kept out of the minimal profile |
| `debian/overlay/` | files copied as-is into the rootfs (first-boot service, zram, NetworkManager, suspend and GTK settings) |
| `debian/lib/rootfs.sh` | builds the rootfs with `mmdebstrap` and configures it (user, locale, GDM, network, fstab, services) |
| `debian/lib/image.sh` | creates the partitions, `extlinux.conf` and the disk image |

### Flashing

```sh
sudo dd if=rock5b-debian-trixie-gnome-271231-2359.img of=/dev/<sdcard> bs=4M status=progress conv=fsync
```

Each build replaces the previous image in `output/debian/`.

The serial console is on the debug UART (`ttyS2`, 1500000 baud) and shows every boot message. For a quieter boot, set `KERNEL_CMDLINE_EXTRA=quiet` or add `quiet` to `APPEND` in `/boot/extlinux/extlinux.conf`.

### Known issues

- Suspend and hibernation are disabled (`/etc/systemd/sleep.conf.d/90-rock5b-no-suspend.conf`), and GNOME and the login screen don't suspend on inactivity. With the mainline kernel the board didn't wake up from suspend, and hibernation has no swap device (swap is zram). The screen still blanks.
- Hardware video decoding works in GStreamer players (GNOME Videos), not in mpv, VLC or Firefox: they decode through ffmpeg, which has no V4L2 stateless support upstream.
- GTK 4 apps draw with OpenGL, not Vulkan (`GDK_DISABLE=vulkan` in `/etc/environment.d/90-rock5b-gtk.conf`). Mesa's Mali Vulkan driver makes GTK 4.18 abort whenever an app shows a video, e.g. Settings → Mouse & Touchpad. Other Vulkan applications are unaffected.
- GNOME's About → System Details shows no processor: it reads a `model name` line from `/proc/cpuinfo`, which arm64 kernels don't have. Cosmetic.
- `hdmi-audio-codec ... ASoC error (-19)` messages in the kernel log come from PipeWire probing the HDMI port that has no display connected (the board has two). They are harmless.

## Future work

- **Kernel as a Debian package.** Today the kernel isn't managed by apt: updating it means reflashing the image or copying `Image`, the device tree, overlays and modules onto the board by hand. The plan:
  - `build-kernel.sh` also produces a `linux-image-<release>.deb` (the kernel's `make bindeb-pkg` target), with a build number in the release name so rebuilds of the same source don't overwrite each other's modules.
  - The image gets a kernel install/remove hook (`/etc/kernel/postinst.d`, `postrm.d`) that copies the kernel and device tree into `/boot` and rewrites `extlinux.conf`: the newest kernel as the default, the previous one as a fallback entry in U-Boot's menu (`PROMPT 1`, shown on the serial console).
  - Updating then becomes `sudo apt install ./linux-image-*.deb` and a reboot, and `apt remove` cleans out old kernels.
- **Initramfs.** The image boots without one: storage, ext4, vfat and the display driver are built into the kernel, and the kernel finds the root partition by `PARTUUID` on its own. An initramfs becomes worth it:
  - once the kernel is a Debian package: Debian's kernel hooks rebuild the initramfs automatically when `initramfs-tools` is installed, so keeping it in sync with the modules costs nothing. With the kernel copied by hand, a forgotten rebuild leaves a stale initramfs.
  - for an encrypted root (LUKS), LVM or RAID: unlocking or assembling the root filesystem needs userspace before it's mounted.
  - What it takes: `initramfs-tools` in the image, `update-initramfs` during the build, `initrd.img` on the boot partition and an `INITRD` line in `extlinux.conf` (the kernel already has `BLK_DEV_INITRD`). The USB-C power delivery drivers stay built in either way: they have to talk to the power supply within 5 seconds of power-on.
- **Root filesystem over NFS.** The board mounts its root filesystem from a server instead of the SD card, eMMC or NVMe drive, which makes trying out changes quick.
  - The kernel already has the NFS client and NFS root support built in (`NFS_FS`, `ROOT_NFS`, `IP_PNP_DHCP`, from the arm64 `defconfig`). The Ethernet driver (`R8169`) is a module, though. Either build it in, or use an initramfs (Debian's `initramfs-tools` supports NFS root with `boot=nfs`). Built in, it can't load its firmware patch before the root filesystem is there, which the RTL8125B usually works without.
  - On the image side: `build-debian.sh` already builds the rootfs as a directory before turning it into ext4, so it could also produce a tarball to unpack into the NFS export. fstab would drop the root partition, and the kernel command line becomes `root=/dev/nfs nfsroot=<server>:<path> ip=dhcp`. The first-boot resize already skips a root that isn't a partition. NetworkManager has to leave the interface the root filesystem is on alone.
  - U-Boot could also fetch the kernel and device tree over the network (TFTP, or PXE with the same extlinux format), so a board with U-Boot in SPI flash would need no storage at all. Whether this U-Boot build drives the RTL8125B still needs checking.
  - Mounting NFS shares on a normally booted system needs nothing from the build: install `nfs-common` on the board.
