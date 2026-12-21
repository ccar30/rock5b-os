# rock5b-os
Simple scripts to compile the components that make a simple Linux Operating System for the Radxa Rock 5B.

`build-bootloader.sh` pulls mainline `U-Boot` and `Arm Trusted Firmware` and compiles them into a bootloader for the SBC. It also uses `rkbin` from Rockchip for the DDR init blob and the maskrom USB loader.

`build-kernel.sh` builds the kernel from the Collabora repository, which has the latest improvements for this board. The board-specific options (PCIe, HDMI, Panthor GPU, Wi-Fi and Bluetooth cards, audio, ...) are in `config/kernel/rock5b.config`, merged on top of the arm64 `defconfig`.

Lastly, `build-debian.sh` uses `mmdebstrap` to build a bootable Debian (trixie) image with KDE Plasma on Wayland, with the kernel and U-Boot from the other two scripts.

Everything runs inside a Docker container with Ubuntu Noble, that's where the scripts run. The infra scripts are in the root of the repository.

## Usage

```sh
./build-image.sh        # build the noble-workspace Docker image (again after Dockerfile changes)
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
| `sources/` | git checkouts: `u-boot`, `arm-trusted-firmware`, `rkbin`, `linux` |
| `build/`   | out-of-tree build directories for U-Boot, TF-A and the kernel |
| `output/bootloader/` | `u-boot-rockchip.bin` (SD/eMMC), `u-boot-rockchip-spi.bin` (SPI flash), `rk3588_loader_*.bin` (maskrom USB loader) |
| `output/linux/` | `Image`, `dtbs/`, stripped `modules/`, the kernel config |
| `output/debian/` | the disk image and its sha256 |

## The Debian image

- Debian trixie, KDE Plasma 6 on Wayland. SDDM also runs its greeter on Wayland (KWin).
- GPU acceleration through Panthor + Mesa, HDMI video and audio, PipeWire.
- NetworkManager for Ethernet (RTL8125B) and Wi-Fi. Firmware is included for the usual M.2 E-key cards: Radxa A8 / Realtek, Intel, MediaTek, Qualcomm and Broadcom. Bluetooth uses BlueZ.
- U-Boot is written into the image, so it boots from an SD card even with an empty SPI flash.
- The minimal profile (default) keeps heavy optional packages out with an APT blocklist (extra fonts, a compiler toolchain pulled in by `unar`, Plasma Vault, ...) and leaves out docs and man pages (`EXCLUDE_DOCS`). The image is about 4.3GB, the old one was 9GB.
- The root partition is only as big as its content plus `ROOT_HEADROOM_MB`. On first boot it grows to fill the SD card, eMMC or NVMe drive. Unique SSH host keys are also generated on first boot.
- Default login: `debian` / `debian`. The root account is locked; use `sudo`.

Settings such as user, password, locale, timezone, keyboard, Wi-Fi country, autologin, desktop profile, image compression and partition sizes are in `debian/config.sh`. Any of them can be overridden from the environment:

```sh
DEFAULT_USER=me DEFAULT_PASS=secret WIFI_COUNTRY=NL COMPRESS_IMAGE=xz ./build-debian.sh
```

| Path | Purpose |
|------|---------|
| `debian/packages/*.list` | packages to install (`desktop-full.list` only with `DESKTOP_PROFILE=full`) |
| `debian/apt/rock5b-blocklist.pref` | recommended packages kept out of the minimal profile |
| `debian/hooks/customize.sh` | configuration done inside the new rootfs (user, locale, SDDM, services) |
| `debian/overlay/` | files copied as-is into the rootfs |
| `debian/lib/` | rootfs and disk image functions used by `build-debian.sh` |

### Flashing

```sh
sudo dd if=rock5b-debian-trixie-kde.img of=/dev/<sdcard> bs=4M status=progress conv=fsync
```

The serial console is on the debug UART (`ttyS2`, 1500000 baud).
