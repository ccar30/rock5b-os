# rock5b-os
Simple scripts to compile the components that make a simple Linux Operating System for the Radxa Rock 5B.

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
| `output/debian/` | the disk image and its sha256 |

Configuration lives next to the scripts:

| Path | Purpose |
|------|---------|
| `lib/common.sh` | shared paths, logging (`[HH:MM:SS] [LEVEL] message`) and helpers, sourced by every script |
| `config/kernel/rock5b.config` | kernel options merged on top of the arm64 `defconfig`; `build-kernel.sh` warns about any that don't apply |
| `config/kernel/overlays/*.dtso` | device tree overlays, compiled by `build-kernel.sh` and loaded by U-Boot (`FDTOVERLAYS`) |
| `debian/` | everything about the OS image, see below |

## The Debian image

- Debian trixie, GNOME (`gnome-core`) on Wayland with GDM, and Firefox ESR. A Plymouth boot splash shows the Debian theme.
- GPU acceleration through Panthor + Mesa, HDMI video and audio, PipeWire.
- Hardware video decoding on the RK3588 VPUs (H.264, HEVC, VP9, AV1, ...) through the V4L2 stateless API, used by GStreamer applications like GNOME Videos (the hardware decoders are given priority in `/etc/environment.d/90-rock5b-v4l2-codecs.conf`). Firefox and Debian's Chromium don't support it.
- NetworkManager for Ethernet (RTL8125B) and Wi-Fi. Firmware is included for the usual M.2 E-key cards: Radxa A8 / Realtek, Intel, MediaTek, Qualcomm and Broadcom. Bluetooth uses BlueZ.
- Every Wi-Fi/Bluetooth module works without configuration. PCIe/USB modules (Radxa A8 / RTL8852BE, Intel, MediaTek, ...) need nothing special. SDIO modules (Radxa A2 / AP6256, A3 / AP6398S) are powered up by the `rock5b-m2-sdio` device tree overlay, loaded by default (`DTB_OVERLAYS`) and harmless for the others, and use Radxa's firmware, which is included.
- The kernel has everything Docker/Podman need (netfilter NAT, nftables and legacy iptables, cgroup limits, overlay/ipvlan networks, binfmt_misc) and AppArmor is enabled. Install Debian's `docker.io` or Docker's `docker-ce` packages; images must be arm64 (or multi-arch) unless you add `qemu-user-static`.
- U-Boot is written into the image, so it boots from an SD card even with an empty SPI flash. A U-Boot in SPI flash takes precedence.
- The minimal profile (default) keeps heavy optional packages out with an APT blocklist (all-language locale data, extra fonts, a compiler toolchain pulled in by `unar`, ...) and leaves out docs and man pages (`EXCLUDE_DOCS`).
- The root partition is only as big as its content plus `ROOT_HEADROOM_MB`. On first boot it grows to fill the SD card, eMMC or NVMe drive. Unique SSH host keys are also generated on first boot.
- Default login: `debian` / `debian`. The root account is locked; use `sudo`.

Settings such as user, password, locale, timezone, keyboard, Wi-Fi country, device tree overlays, autologin, boot splash, desktop profile, image compression and partition sizes are in `debian/config.sh`. Any of them can be overridden from the environment:

```sh
DEFAULT_USER=me DEFAULT_PASS=secret WIFI_COUNTRY=NL COMPRESS_IMAGE=xz ./build-debian.sh
```

| Path | Purpose |
|------|---------|
| `debian/packages/*.list` | packages to install (`desktop-full.list` only with `DESKTOP_PROFILE=full`) |
| `debian/apt/rock5b-blocklist.pref` | recommended packages kept out of the minimal profile |
| `debian/hooks/customize.sh` | configuration done inside the new rootfs (user, locale, GDM, services) |
| `debian/overlay/` | files copied as-is into the rootfs (first-boot service, zram, NetworkManager, GStreamer settings) |
| `debian/lib/` | rootfs and disk image functions used by `build-debian.sh` |

### Flashing

```sh
sudo dd if=rock5b-debian-trixie-gnome.img of=/dev/<sdcard> bs=4M status=progress conv=fsync
```

The serial console is on the debug UART (`ttyS2`, 1500000 baud). With the boot splash on, the kernel is quiet there too: remove `quiet splash` from `/boot/extlinux/extlinux.conf` (or build with `BOOT_SPLASH=false`) when debugging.

### Known issues

- `hdmi-audio-codec ... ASoC error (-19)` messages in the kernel log come from PipeWire probing the HDMI port that has no display connected (the board has two). They are harmless.
