# rock5b-os
This is a framework for building the components that make a Debian Based System for the Radxa Rock 5B, from the bootloader to a Desktop Environment.

`build-bootloader.sh` pulls mainline `U-Boot` and `Arm Trusted Firmware` and compiles them into a bootloader for the SBC. It also uses `rkbin` from Rockchip for the DDR init blob and the maskrom USB loader.

`build-kernel.sh` builds the kernel from the Collabora repository, which has the latest improvements for this board. The board-specific options (PCIe, HDMI, Panthor GPU, Wi-Fi and Bluetooth cards, audio, ...) are in `config/kernel/rock5b.config`, merged on top of the arm64 `defconfig`. Device tree overlays in `config/kernel/overlays/` are compiled along with it.

Lastly, `build-debian.sh` uses `mmdebstrap` to build a bootable Debian (trixie) image with GNOME on Wayland, with the kernel and U-Boot from the other two scripts.

Everything runs inside a Docker container with Ubuntu Noble, that's where the scripts run. The infra scripts are in the root of the repository.

![fastfetch](https://raw.githubusercontent.com/ccar30/rock5b-os/refs/heads/main/fastfetch.png)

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
| `debian/config.sh` | Settings for `build-debian.sh`. Every value can be overridden from the environment. |

## The Debian image

- Debian trixie, GNOME (`gnome-core`) on Wayland with GDM. There's no boot splash: the boot messages show on HDMI and the serial console.
- GPU acceleration through Panthor + Mesa, HDMI video and audio, PipeWire.
- Hardware video decoding on the RK3588 VPUs (H.264, HEVC, VP8, AV1, MPEG-2; VP9 has no hardware decoder in the current kernel) through the V4L2 stateless API, used by GStreamer applications like GNOME Videos. Firefox, Chromium, mpv and VLC don't support it.
- NetworkManager for Ethernet (RTL8125B) and Wi-Fi/Bluetooth modules works without configuration. Firmware is included for the usual M.2 E-key cards: Radxa A2, A3 and A8. Bluetooth uses BlueZ.
- The kernel has everything Docker/Podman need (netfilter NAT, nftables and legacy iptables, cgroup limits, overlay/ipvlan networks, binfmt_misc) and AppArmor is enabled. 
- My own compiled U-Boot is written into the image, so it boots from an SD card even with an empty SPI flash. A U-Boot in SPI flash takes precedence.
- The minimal profile (default) keeps heavy optional packages out with an APT blocklist (all-language locale data, extra fonts, a compiler toolchain pulled in by `unar`, ...) and leaves out docs and man pages (`EXCLUDE_DOCS`).
- On first boot the root partition grows to fill the SD card, eMMC or NVMe drive. 
- Unique SSH host keys are also generated on first boot.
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

### Features tested on the board

| Feature | Rock 5B rev1.42 |
|---|---|
| HDMI | ✅ |
| Audio Jack | ✅  |
| Audio over HDMI | ✅ | 
| Wi-fi (A2 card) | ✅ |
| Bluetooth (A2 card) | ✅ |
| Ethernet | ✅ |
| Docker | ✅ |

### Flashing

```sh
sudo dd if=rock5b-debian-trixie-gnome-271231-2359.img of=/dev/<sdcard> bs=4M status=progress conv=fsync
```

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
