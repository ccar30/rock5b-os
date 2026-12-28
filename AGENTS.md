# AGENTS.md

Notes for AI agents (and humans) working on this repository. `README.md` covers
what the project does and how to use it; this file covers how the code is
organised, how to work on it, and hardware findings that aren't obvious from
the code.

## Project in one paragraph

Shell scripts that build a bootable Debian trixie + GNOME (Wayland) image for
the Radxa ROCK 5B (RK3588): mainline TF-A + U-Boot (`build-bootloader.sh`),
the Collabora kernel (`build-kernel.sh`), and the OS image with `mmdebstrap`
(`build-debian.sh`). Everything runs inside the `noble-workspace` Docker
container (Ubuntu 24.04), where `build-framework/` is mounted at
`/build-framework`. On an arm64 host (an Apple Silicon Mac, for example) the
container is native arm64: no qemu is involved, and `aarch64-linux-gnu-`
still works as `CROSS_COMPILE`. On an x86_64 host, `build-debian.sh` needs a
qemu-aarch64 binfmt handler, registered on the Docker host with the F flag
(e.g. `tonistiigi/binfmt`). The image itself has no qemu.

## Layout

```
Dockerfile, build-docker-image.sh, create-container.sh, start-container.sh   container infra
build-framework/
  build-bootloader.sh, build-kernel.sh, build-debian.sh                      entry points
  lib/common.sh                     paths, logging, fetch_source, checks (sourced by everything)
  config/kernel/rock5b.config       kernel config fragment (merged on defconfig)
  config/kernel/overlays/*.dtso     device tree overlays
  debian/config.sh                  image settings, all overridable from the environment
  debian/packages/*.list            package lists (one or more per line, # comments)
  debian/apt/rock5b-blocklist.pref  APT pins (-1) keeping heavy recommends out (minimal profile)
  debian/overlay/                   files copied verbatim into the rootfs
  debian/lib/rootfs.sh              mmdebstrap, kernel modules, extra firmware, configuration, checks
  debian/lib/image.sh               partitions, extlinux.conf, the GPT disk image
  sources/  build/  output/         generated, git-ignored
```

- `sources/` and `build/` are Docker named volumes (`rock5b-sources`,
  `rock5b-build`) mounted over the bind mount by `create-container.sh`.
  macOS is case-insensitive, and the kernel tree has case-only name pairs
  (`xt_TCPMSS.c` / `xt_tcpmss.c`). On the bind mount they overwrote each other
  and the kernel built as `...-dirty`. `check_work_dirs` (`lib/common.sh`)
  makes `build-bootloader.sh` and `build-kernel.sh` refuse to run on a
  case-insensitive directory. On the host, `build-framework/sources` and
  `build-framework/build` are therefore empty or stale.
- `sources/`: git checkouts (shallow; rkbin is fetched by commit hash) and
  firmware downloads.
- `build/`: out-of-tree builds (`O=` for U-Boot and the kernel, `BUILD_BASE=`
  for TF-A).
- `output/`: deliverables only (`bootloader/`, `linux/`, `debian/`). Each
  script wipes its own `output/` subdirectory.
- `build-debian.sh` consumes `output/linux/` (Image, dtbs, overlays,
  `kernel.release`, `modules/<release>/`) and
  `output/bootloader/u-boot-rockchip.bin` (optional).

## Conventions

- Scripts start with `#!/usr/bin/env bash` and `source .../lib/common.sh`,
  which sets `set -Eeuo pipefail` and an ERR trap that prints the failing
  command and line.
- **Logging:** use only `log_banner`, `log_step`, `log_info`, `log_ok`,
  `log_warn`, `log_error` and `die`. Never use bare `echo` for status.
  Output format: `[HH:MM:SS] [LEVEL] message`.
- **Structure:** code goes in functions with a `main "$@"` at the end. Paths
  come from `FRAMEWORK_DIR`, `SOURCES_DIR`, `BUILD_DIR` and `OUTPUT_DIR`,
  never from `$PWD`.
- **Settings:** new settings go in `debian/config.sh` as
  `VAR="${VAR:-default}"` with a comment. Don't use `HOSTNAME`: bash sets it
  to the container's name, which is why the setting is `IMAGE_HOSTNAME`.
- **Kernel options:** add them to `config/kernel/rock5b.config` with a comment
  explaining why. Never set the same symbol twice (the last one silently
  wins); `build-kernel.sh` warns about duplicates and about options that
  `olddefconfig` dropped.
- **Container packages:** the `Dockerfile` installs with
  `--no-install-recommends` and lists only what the scripts use, grouped in a
  comment. A script that starts using a new tool needs its package added
  there (and the command in `require_cmds`). Recommends used to pull in about
  1 GB of unused tools (mostly the Clang/LLVM stack).
- **Linting:** run shellcheck before handing work back (see below). There are
  no other tests.
- **Commits:** nothing is committed unless the user asks.

## Testing without the board

There is no CI. The useful checks, all in throwaway containers so a running
`noble-workspace` container isn't touched. Anything that needs the
source trees must mount the volumes, e.g.
`-v rock5b-sources:/bf/sources:ro -v rock5b-build:/bf/build:ro` next to
`-v "$PWD/build-framework:/bf:ro"`; the host directories don't have them.

```sh
# lint
docker run --rm -v "$PWD:/repo:ro" noble-workspace bash -c \
  'apt-get update -qq && apt-get install -y -qq shellcheck >/dev/null; cd /repo &&
   shellcheck -x -S warning -e SC2034 build-framework/*.sh build-framework/lib/common.sh \
     build-framework/debian/lib/*.sh'

# kernel fragment against the real tree (uses sources/linux; needs a clean source tree)
make -C sources/linux O=/tmp/kb ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig
sources/linux/scripts/kconfig/merge_config.sh -m -O /tmp/kb /tmp/kb/.config config/kernel/rock5b.config
make -C sources/linux O=/tmp/kb ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
```

- **Overlays:** compile them with `cpp` + `build/linux/scripts/dtc/dtc -@`,
  then `fdtoverlay -i build/linux/.../rk3588-rock-5b.dtb`.
  `build-kernel.sh` does the same check.
- **Full image test:** run `build-debian.sh` with a fake kernel: a random
  `Image`, a dummy dtb/dtbo, `kernel.release`, and an empty
  `modules/<release>/modules.dep`. The container needs
  `--security-opt seccomp=unconfined --security-opt apparmor=unconfined --cap-add SYS_ADMIN`.
  A rootfs build takes about 6–10 minutes and downloads about 1.5 GB.
- **Inspecting an image:** `sgdisk -p`; `dd` out the partitions; `debugfs -R "cat /etc/fstab"`
  for ext4 and `mtype`/`mdir` for the FAT partition (set
  `MTOOLS_SKIP_CHECK=1`).
- **Blocklist / package list check (seconds instead of a full build):**
  in a plain `debian:trixie` container, copy in `rock5b-blocklist.pref` and
  switch the sources to `http` with all components. Then run
  `apt-get install -s -o APT::Install-Recommends=true $imp <packages from the lists>`,
  where `imp` is the `required`/`important` priority set that mmdebstrap also
  installs:
  `apt-cache dumpavail | awk '/^Package:/{p=$2} /^Priority: (required|important)/{print p}' | sort -u`.
  Without it the dry run misses what those packages pull in (`cron` →
  `exim4`).
  - Do this after every change to the package lists or the blocklist.
  - A clean exit isn't enough: grep the `Inst` lines for things that don't
    belong (`nvidia`, `dkms`, `gcc`, `linux-headers`). `verify_rootfs` warns
    about those too.
  - `-o Debug::pkgDepCache::Marker=1` shows who pulled in what.
- **Size analysis:** dump
  `dpkg-query -W -f='${Installed-Size}\t${Package}\n'` and the
  Depends/Recommends graph (`dpkg-query -W -f='${Package}|${Depends}|${Recommends}'`)
  from a kept rootfs, then trace why big packages got in. Block only packages
  that are pulled in *solely* as Recommends; a `-1` pin on a hard dependency
  makes apt fail.
- **Environment gotchas:**
  - The `noble-workspace` image may be older than the `Dockerfile`; Install missing tools in the throwaway container.
    The image has no apt lists, so run `apt-get update` first.
  - Don't run two rootfs builds in parallel; mirror connections time out.
  - The Debian mirrors use `http://`: APT verifies the GPG signatures anyway,
    and plain http also works behind TLS-intercepting proxies. Keep it that
    way.

## Hardware and boot findings

### Boot chain

- U-Boot (in SPI flash, or at sector 64 of the image) uses extlinux on the
  FAT boot partition: `/extlinux/extlinux.conf`, `/Image`, `/dtbs/`, and
  `/dtbs/overlays/` applied with `FDTOVERLAYS`. U-Boot has
  `OF_LIBFDT_OVERLAY=y`.
- There is **no initramfs**. The kernel mounts `root=PARTUUID=...` directly,
  so storage, ext4 and vfat drivers must be built in (`=y`). When it's worth
  adding one, and NFS root.
- **Root is mounted `ro`, with `fsck.repair=yes`** (`image.sh`). Then
  `systemd-fsck-root` checks it and `systemd-remount-fs` remounts it
  read-write with the fstab options; `rock5b-firstboot` runs after that.
  - The command line used to say `rw`, which meant root was never checked:
    `systemd-fsck-root.service` has `ConditionPathIsReadWrite=!/`.
  - `fsck.repair=yes` instead of the default preen mode, because a check that
    fails ends in `emergency.target`, and with root locked that shell can't
    be used. Raspberry Pi OS does the same.
  - No RTC battery is fine: the image's ext4 has no check interval (`mkfs`
    default), and in that case `e2fsck -p` ignores a last mount time in the
    future (tested with trixie's e2fsprogs).
  - Not yet confirmed on the board.
- The debug UART is `ttyS2` at 1500000 baud.
- U-Boot's extlinux ignores `TIMEOUT` unless `PROMPT 1` is set (it boots
  the default label straight away), and this U-Boot's menu only shows on the
  serial console, not HDMI. That matters for any fallback-kernel entry.
- A rootfs mounted without an initramfs shows up as `/dev/root`. The
  first-boot resize therefore finds the partition through `mountpoint -d /`
  and `/sys/dev/block`.

### USB-C power delivery and the reset during boot

- The mainline DTS marks `fusb302` as `status = "fail"`. U-Boot (built with
  `TYPEC_FUSB302`) negotiates a PD contract and enables the node in
  `ft_board_setup`.
- The kernel then has to send PD messages within 5 s, or the power supply
  does a hard reset and the board loses power. That's a "reboot during
  boot", once per power-on.
- So `TYPEC`, `TYPEC_TCPM` and `TYPEC_FUSB302` must be `=y`, and
  `TYPEC_FUSB302=y` also requires `EXTCON=y`. As modules they loaded at about
  6.5 s.
- **`USB_DWC3_ROCKCHIP` must be `=y` too.** In this tree the RK3588 DWC3
  controllers are driven by the `dwc3-rockchip` glue (`core.c` blocklists
  `rockchip,rk3588-dwc3`), and defconfig leaves it `=m`. `tcpm_register_port()`
  waits for the controller's USB role switch, so with the glue as a module
  fusb302 still started only at about 5 s. Symptom in dmesg: the `xhci-hcd`
  lines appear at about 4.8 s instead of under 1 s.
- U-Boot (`TYPEC_FUSB302`, `OF_BOARD_SETUP`) negotiates PD and leaves the chip
  in low-power mode. Its `dev_info` lines don't show on the console, so the
  serial log has no "TCPM" lines even when it works. The kernel then
  re-negotiates with a soft reset when `vbus_never_low` is set (see
  `SNK_WAIT_CAPABILITIES` in `tcpm.c`).
- **Confirmed on the board** after the dwc3 fix: a cold-boot serial log shows
  a single U-Boot run, no reset. If it ever comes back, get a cold-boot
  serial log (the timestamp of the reset) and, from the boot that survives, `/sys/kernel/debug/usb/tcpm-*/log` and
  `/sys/kernel/debug/usb/fusb302-*`.

### No boot splash (Plymouth disabled)

- The image has no boot splash; the boot messages show on HDMI and the serial
  console. There used to be a `BOOT_SPLASH` setting
  (`quiet splash plymouth.ignore-serial-consoles`) that installed Plymouth
  explicitly. It added nothing useful and was removed.
- Plymouth is still installed: `desktop-base` (Debian's artwork, a
  dependency of GDM and GNOME) recommends `plymouth-label`, which depends on
  `plymouth`. It isn't pinned out; it's kept from running instead.
- `plymouth.enable=0` is always on the kernel command line (`image.sh`), and
  all of Plymouth's units honour it. Without it, Plymouth runs in details mode
  (no `splash`) and replays the whole kernel log in colour on every console,
  the serial one included, which looks like a second boot.
- The display driver (`DRM_ROCKCHIP`, HDPTX PHY) stays built in so the
  console shows up on HDMI early.

### HDMI

- There are two HDMI outputs. `ASoC error (-19)` comes from
  `dw_hdmi_qp_audio_prepare()` returning `-ENODEV` when an output isn't active
  (`tmds_char_rate == 0`), typically PipeWire probing the unused port.
  Harmless.

### M.2 E-key Wi-Fi/Bluetooth

- **PCIe/USB modules** (Radxa A8 = RTL8852BE via `rtw89`, Intel, MediaTek, ...)
  need only drivers and firmware, both already included.
- **SDIO modules:** the slot also has SDIO (`&sdio`, `mmc2`) and `uart6`.
  Mainline enables both but without power sequencing, so an SDIO module never
  answers: `mmc2: Failed to initialize a non-removable card`.
  `config/kernel/overlays/rock5b-m2-sdio.dtso` adds the missing pieces, with
  pins taken from Radxa's vendor DT (`radxa/kernel`, `rk3588-rock-5b.dts`):
  - `mmc-pwrseq-simple` with WL_REG_ON on GPIO0_C4 (active low reset)
  - the hym8563 RTC as the 32.768 kHz `ext_clock`
  - a `brcm,bcm4329-fmac` node
  - Bluetooth on `uart6` (`brcm,bcm4345c5`, BT_REG_ON on GPIO3_A6,
    `max-speed` 1500000, `lpo` clock)
- **The overlay is loaded by default for every module.** Without an SDIO
  module the controller finds no card. A UART Bluetooth node with no chip
  fails setup in `hci_power_on()` before `mgmt_index_added()`, so `bluetoothd`
  and GNOME never see it. Radxa's vendor DT has these nodes unconditionally
  too.
- **Bluetooth must stay a device-tree (serdev) node.** Attaching it from
  userspace with `btattach` keeps it at 115200 baud: `bcm_proto` has no
  `oper_speed` in ldisc mode, which is too slow for A2DP.
- **Firmware:** Debian doesn't package it (only `raspi-firmware` has 43456
  files, and they're meant for Raspberry Pi boards). `debian/lib/rootfs.sh`
  downloads it from `radxa/rkwifibt`, pinned to a commit and checked by git
  blob SHA-1, into `/usr/lib/firmware/updates/brcm/`:
  - A2 (AP6256): `brcmfmac43456-sdio.{bin,txt}` and `BCM4345C5.hcd`
  - A3 (AP6398S, BCM4359): `brcmfmac4359-sdio.{bin,txt}` and `BCM4359C0.hcd`

  `brcmfmac` and `btbcm` pick the files by chip ID, so one overlay serves both
  modules.
- Confirmed on a board with a Radxa A2: Wi-Fi and Bluetooth (including a
  Bluetooth headset) work. The A3 setup is still unconfirmed.

### GPU and video

- Panthor needs `arm/mali/arch10.8/mali_csffw.bin`, from
  `firmware-misc-nonfree`. Without it GNOME falls back to software rendering.
- The VPUs are stateless V4L2 decoders: hantro (H.264, VP8, MPEG-2), rkvdec
  (`vdpu381` variant: H.264 and HEVC only) and the AV1 decoder. **RK3588 has
  no hardware VP9** in this kernel; the VP9 entry in `rkvdec.c` is RK3399's.
- Userspace support is GStreamer `v4l2codecs` (`gstreamer1.0-plugins-bad`).
  Its decoders register at rank `PRIMARY + 1` (`sys/v4l2codecs/plugin.c`),
  above the software decoders, so no `GST_PLUGIN_FEATURE_RANK` setting is
  needed. An earlier `environment.d` file setting it was redundant and was
  removed.
- Firefox, Debian's Chromium and Debian's ffmpeg (and so mpv and VLC) can't
  use the VPUs. Upstream ffmpeg has no V4L2 request API support; an
  out-of-tree patch set exists (LibreELEC).
- **GTK 4 + PanVK abort, worked around with `GDK_DISABLE=vulkan`**
  (`debian/overlay/etc/environment.d/90-rock5b-gtk.conf`). GNOME Settings →
  Mouse & Touchpad died with
  `Gdk:ERROR:gdkvulkancontext.c:1596:gdk_display_create_vulkan_device: assertion failed: (features & GDK_VULKAN_FEATURE_YCBCR)`.
  - GTK 4.18.6 sets its DMABUF feature from three extensions (external
    memory fd, dma-buf, DRM format modifiers) and YCBCR separately, then
    asserts DMABUF implies YCBCR. PanVK in Mesa 25.0.7 has the former, not
    `samplerYcbcrConversion`.
  - Showing a video makes GTK query dmabuf formats
    (`gdk_display_init_dmabuf` → `gdk_vulkan_init_dmabuf`), which probes
    Vulkan whatever the renderer. So `GSK_RENDERER=ngl` alone doesn't help.
    `GDK_VULKAN_DISABLE=dmabuf` would avoid the assert too, but still
    creates a Vulkan device in every GTK app.
  - The panel's demo videos are VP9 and decoded in software; the VPU and
    GStreamer ranks have nothing to do with it.
  - Confirmed on the board: with the workaround the panel opens.
  - Revisit when trixie gets a newer GTK or Mesa: PanVK gaining YCbCr, or
    GTK dropping the assumption, makes the workaround unnecessary.
  - Debugging lesson: `gnome-control-center <panel>` from a terminal forwards
    to an already running instance. `GDBus.Error...NoReply` plus a clean
    "Destroying cached objects" exit means the terminal process wasn't the
    one that crashed. `pkill -f gnome-control-center` first.
- A Chromium build with V4L2 decoding is possible but hasn't been done: it
  takes hours of compiling and about 100 GB of disk.

### Suspend

- Mainline TF-A implements RK3588 system suspend (`rockchip_soc_sys_pwr_dm_suspend`
  in `plat/rockchip/rk3588/drivers/pmu/pmu.c`), but the board didn't wake up
  (GNOME suspended it on inactivity). No resume log exists yet.
- Disabled in the image: `debian/overlay/etc/systemd/sleep.conf.d/90-rock5b-no-suspend.conf`
  (which also hides Suspend in GNOME), and
  `debian/overlay/usr/share/glib-2.0/schemas/90_rock5b.gschema.override`
  (no idle suspend in the session or at the GDM greeter). `install_overlay`
  runs `glib-compile-schemas` after copying the overlay.
- Confirmed on the board: GNOME no longer offers Suspend.
- Hibernation can't work regardless: swap is zram only.
- Worth trying on the board before re-enabling anything: `s2idle`
  (`echo s2idle > /sys/power/mem_sleep`).

### Findings from the first cold-boot serial log (open or accepted)

- **`exim4` is installed** because `cron` (priority important) recommends a
  mail server. About 7 MB, left alone: blocking it risks the same
  virtual-package trap (apt picking postfix or another MTA).
- **AppArmor denials from `cupsd`** (`/etc/paperspecs`, `net_admin`): the
  trixie CUPS profile being too strict. Harmless noise.
- **Radxa A2:** `brcmfmac: no clm_blob available, device may have limited
  channels available`. rkwifibt has no `.clm_blob` for AP6256, so the
  firmware uses its built-in channel list; some 5 GHz channels may be
  missing. Raspberry Pi's 43456 blob exists but is tied to its own firmware
  build, so it isn't shipped.
- **RTC:** `rtc-hym8563: no valid clock/calendar values` means the board has
  no RTC battery (or it was never set). Time is wrong until NTP sync after
  each power cut; `RTC_SYSTOHC` writes it back once synced.
- **Kernel warning at power-off** (`Voluntary context switch within RCU
  read-side critical section`, from `rk808_power_off` → `rk806_spi_bus_read`):
  the RK806 PMIC sits on SPI, and its power-off handler sleeps in the atomic
  power-off notifier. An upstream driver issue, seen right after
  `reboot: Power down`; power-off itself still proceeds.
- `ifupdown`'s `networking.service` runs next to NetworkManager (priority
  important). `/etc/network/interfaces` only has `lo`, so it's harmless.
- `bpf-restrict-fs: BPF LSM hook not enabled`: systemd's
  `RestrictFileSystems=` needs `CONFIG_BPF_LSM` and BTF debug info. Not
  enabled (build time and size); nothing in the image depends on it.

### GNOME quirks

- About → System Details shows no processor. `get_cpu_info()` looks for
  `model name`/`cpu`/`Processor`/`Model Name` in `/proc/cpuinfo`, and arm64
  has none of them. Cosmetic; fastfetch reads the CPU parts instead.

### Containers (Docker)

- The arm64 defconfig in this tree has **no NAT or packet filtering**, so
  `dockerd` couldn't start. The "Containers" block in `rock5b.config` adds
  them, checked with moby's
  [`contrib/check-config.sh`](https://github.com/moby/moby/blob/master/contrib/check-config.sh)
  against a scratch `olddefconfig` (see Testing). Everything "Generally
  Necessary" passes.
- **Kernel 7.x quirks:**
  - The legacy `IP_NF_*` / `IP6_NF_*` tables need `NETFILTER_XTABLES_LEGACY`,
    `IP_NF_IPTABLES_LEGACY` and `IP6_NF_IPTABLES_LEGACY` (since 6.17).
  - `CRYPTO_GHASH` no longer exists (GCM selects `CRYPTO_LIB_GF128HASH`), so
    check-config's "missing" for it is a false alarm.
- **AppArmor:** `SECURITY_APPARMOR=y` alone doesn't activate it. `CONFIG_LSM`
  is set explicitly with `apparmor` in the list, and the `apparmor` package is
  in `base.list`.
- The same NAT support also makes NetworkManager connection sharing
  (hotspot) work.
- Confirmed on the board: Docker installs and runs containers.

### Ethernet

- RTL8125B on PCIe uses the `r8169` driver, with firmware `rtl_nic/rtl8125b-2.fw`
  from `firmware-realtek`.

## Debian image decisions (and why)

- **`mmdebstrap --mode=root --variant=important`:** root mode because we're
  root in the container and the rootfs must be owned by real root
  (`verify_rootfs` checks that sudo is setuid root). Unshare mode as root can
  leave the files owned by the wrong user.
- **Configuration runs after mmdebstrap, as plain functions:**
  `configure_rootfs` in `rootfs.sh`, called from `build-debian.sh`. There is
  no customize hook any more.
  - Only one hook is left: `--setup-hook` copies the blocklist in (minimal
    profile). It can't be a plain function, because apt resolves the package
    set inside the same mmdebstrap run.
  - mmdebstrap unmounts everything when it's done, so `configure_rootfs`
    mounts `/proc` and `/sys` itself and unmounts them at the end, before
    `mkfs.ext4 -d`. If a step fails, `cleanup()` in `build-debian.sh` unmounts
    whatever is left under the work directory.
  - Without them, trixie's `systemctl` prints "/proc/ is not mounted. This is
    not a supported mode of operation" (twice: `enable` and `set-default`).
    The symlinks were still created, but systemd uses `/proc` internally, so
    don't rely on it. The other chroot commands (`locale-gen`, `useradd`,
    `chpasswd`, `glib-compile-schemas`) work either way.
  - `/dev` isn't mounted. Installing packages there isn't supported: they go
    in the package lists.
  - When checking a build log, read stderr too: this warning has no
    `[LEVEL]` tag, so grepping for tagged lines hides it.
  - Running last also means mmdebstrap's own cleanup can't undo any of it
    (hostname, `resolv.conf`).
- **Work directory:** under `/var/tmp` inside the container, not on the macOS
  bind mount (device nodes, ownership, case-insensitive filesystem).
- **Install-Recommends stays on** for a normal Debian experience. Size is
  controlled with the blocklist instead. Chains found so far:
  - `firmware-misc-nonfree` → NVIDIA/Intel GPU firmware

  **Blocking a `-all` metapackage is a trap.** Blocking `va-driver-all` and
  `vdpau-driver-all` made apt satisfy `libvdpau1`'s
  `vdpau-driver-all | vdpau-driver` with another provider of the virtual
  package: `nvidia-tesla-535-vdpau-driver`. That pulled in the whole NVIDIA
  Tesla 535 stack, DKMS and, through DKMS, GCC/G++ and `build-essential`
  (+666 MB, plus a failing `nvidia-persistenced.service`). The block is gone;
  Mesa's VA/VDPAU drivers cost 2 MB. Before blocking anything that satisfies a
  virtual package or an `a | b` alternative, check what apt picks instead.

  Not blockable: `x11-xserver-utils` (it pulls in `cpp`) is a hard
  dependency of `gdm3`. Blocking it broke the build; the Depends/Recommends
  trace had misread it as a Recommends. 
- **`EXCLUDE_DOCS`:** dpkg `path-exclude` for doc/man/info. It persists on the
  device in `/etc/dpkg/dpkg.cfg.d/99mmdebstrap`.
- **Root filesystem size:** two-pass `mkfs.ext4 -d`. The first pass is
  oversized to measure the space actually used; the second is that size plus
  `ROOT_HEADROOM_MB`. `resize2fs -M` was tried and left about 1 GB of slack.
  `rock5b-firstboot.service` grows the partition (`sgdisk -e`, `growpart`)
  and the filesystem, and generates SSH host keys. The image ships without
  them and with an empty `machine-id`. Confirmed in a first-boot serial log.
- **Image name:** `rock5b-debian-<suite>-gnome-<yymmdd-HHMM>.img`, the time
  the build started, in the container's local time (`TZ`, set by
  `create-container.sh`). `output/debian/` is still wiped on every build, so
  it only ever holds the latest image.
- **`resolv.conf`:** removed so NetworkManager writes it.
  `systemd-resolved` isn't installed. An earlier bug pointed `resolv.conf` at
  its stub and broke DNS.
- **APT sources:** deb822 `/etc/apt/sources.list.d/debian.sources`. The
  security suite uses `security.debian.org/debian-security`.
- **Package name gotchas found the hard way:**
  - Debian's `fonts-noto` is a huge metapackage
  - `sddm` hard-depends on `xserver-xorg | xserver`
- **`.gitignore` gotcha:** the C template contains `*.d`, which would ignore
  `conf.d`/`environment.d` directories. It has an exception for
  `build-framework/debian/overlay/**`. Check `git check-ignore -v` when adding
  overlay files.

## Kernel and bootloader details

- **Kernel:** Collabora (`hardware-enablement/rockchip-3588/linux`).
  `build-kernel.sh` runs defconfig, then `merge_config.sh -m` with the
  fragment, then `olddefconfig`, then `verify_config`. Modules are installed
  stripped (`INSTALL_MOD_STRIP=1`), and the dangling `build` symlink is
  removed.
- **Bootloader:**
  - TF-A, U-Boot (`rock5b-rk3588_defconfig`)
  - rkbin pinned to `bffaab066e...`, which has the DDR blob v1.24
  - BL31 must be unset in the environment while building TF-A
  - `boot_merger` (maskrom USB loader) is an x86_64 binary; failure is only a
    warning
- **Image layout:** GPT, U-Boot raw at sector 64, FAT32 `/boot` at 16 MiB
  (`EF00`, legacy-boot attribute), ext4 root (`8305`), 1 MiB tail for the
  backup GPT.
