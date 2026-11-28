# UWE5622 WiFi for Debian kernels on the Orange Pi Zero 2W

Run Debian's stock arm64 kernel (`linux-image-arm64`) on the Orange Pi Zero 2W
(Allwinner H618) with the onboard Unisoc UWE5622 WiFi/Bluetooth chip.

Mainline Linux has no driver for the UWE5622. This repo builds the
community-maintained out-of-tree driver against Debian's exact kernel headers
on a build server, packages it as `.deb`s, and wires the chip into Debian's
device tree. Nothing is compiled on the board.

| Path | What |
|---|---|
| `driver/` | Driver source, imported unmodified from [armbian/uwe5622](https://github.com/armbian/uwe5622) (see `driver/UPSTREAM`) |
| `build/` | Container + scripts that cross-compile and package for one Debian kernel version |
| `board/` | Files installed on the board: dtb patcher, kernel hook, systemd units, test script |

## Build (on the build server)

Needs Docker or Podman. Any CPU architecture; the build cross-compiles.

```bash
build/build.sh                          # latest trixie kernel
```
```bash
build/build.sh 6.12.118+deb13-arm64     # a specific one (`uname -r` on the board)
```

Output in `out/`:

- `uwe5622-modules-<kernel>_<ver>_arm64.deb`: `uwe5622_bsp_sdio.ko`,
  `sprdwl_ng.ko` and `sprdbt_tty.ko` in `/lib/modules/<kernel>/updates/uwe5622/`
- `uwe5622-config_<ver>_all.deb`: kernel-independent board setup (below)
- `build-<kernel>.log`: the full kbuild log
- `sun50i-h618-orangepi-zero2w-<kernel>.dtb`: the patched dtb, for inspection

Use `DOCKER=podman`, `OUT=dir` or `DOCKER_OPTS=...` to adjust.

**Every Debian kernel update needs a new modules package**, because Debian
gives each kernel version its own ABI name (`6.12.N+deb13-arm64`). The
board's kernel hook prints a warning when a kernel is installed without one.

### How the build works

- Debian's `linux-headers-*-arm64` package depends on the arm64-native
  compiler, so apt can't install it next to the amd64 cross compiler. The
  build unpacks the three packages kbuild needs instead:
  - the arm64 headers
  - the `-common` headers
  - the **amd64** `linux-kbuild`
- The compiler is Debian trixie's `aarch64-linux-gnu-gcc-14`, the same one
  that built the kernel.
- The `CONFIG_*` values reproduce Armbian's in-kernel sunxi build, including
  `AW_BIND_VERIFY` (the firmware's bind-verify handshake at boot) and the
  in-kernel Bluetooth vendor init. Armbian's `dkms.conf` leaves out both.
- The build fails on unresolved symbols or a kernel version mismatch. It then
  runs the dtb patcher against that kernel's real dtb, so a device-tree layout
  change shows up on the server, not on the board.

## Device tree

Debian's `sun50i-h618-orangepi-zero2w.dtb` leaves `mmc1` (the SDIO bus to
the WiFi chip) disabled, and it's built without `__symbols__`, so overlays
(`.dtbo`) can't be applied to it. `uwe5622-patch-dtb` edits a copy with
`fdtput` instead, finding the phandles in the dtb itself. It adds:

- `/wifi-pwrseq`: `mmc-pwrseq-simple`, with the RTC 32 kHz fanout as
  `ext_clock`, reset on PG18 active-low, and a 200 ms post-power-on delay
- `mmc1`: enabled, 4-bit, non-removable, vmmc = vcc-3v3, vqmmc = AXP313
  ALDO1 (1.8 V, the port G supply)

This matches mainline's `sun50i-h616-bigtreetech-cb1` and Armbian's Zero 2W
dts. One difference from Armbian: Armbian names the clock `osc32k-out`, which
`mmc-pwrseq-simple` ignores, so the 32 kHz clock is never enabled there.

The kernel hook writes the result to
`/boot/dtbs/<kernel>/allwinner/sun50i-h618-orangepi-zero2w.dtb` on every
kernel install. This is the same layout `flash-kernel` uses.

## On the board

`uwe5622-config` installs:

- `/usr/sbin/uwe5622-patch-dtb`, plus `/etc/kernel/{postinst,postrm}.d/zz-uwe5622`
- `uwe5622-wifi.service` (enabled): `modprobe sprdwl_ng`, which also loads
  the firmware. It only runs on kernels that have the modules in
  `/lib/modules/<kernel>/updates/uwe5622`, so the vendor kernel isn't affected.
- `uwe5622-bluetooth.service` (disabled): `sprdbt_tty` plus stock BlueZ
  `btattach`
- `/etc/modprobe.d/uwe5622.conf`: `sprdwl_ng disable_powersave=1`
  ([armbian/uwe5622#28](https://github.com/armbian/uwe5622/issues/28))
- `/usr/sbin/uwe5622-test`: the baseline test, see below

Firmware isn't packaged. The driver reads the files the vendor image already
has: `/lib/firmware/uwe5622/wcnmodem.bin`, `wifi_2355b001_1ant.ini`, and
`/lib/firmware/bt_configure_{pskey,rf}.ini`.

### Install (while still running the vendor kernel)

```bash
cp -a /boot /root/boot.vendor-backup
```

Check for initramfs hooks that rewrite `/boot/uInitrd` (common on Orange Pi and
Armbian images). Installing a Debian kernel would trigger them:

```bash
ls /etc/initramfs/post-update.d/ /etc/kernel/postinst.d/
```

Then:

```bash
apt install linux-image-6.12.118+deb13-arm64
```
```bash
apt install ./uwe5622-config_*.deb ./uwe5622-modules-6.12.118+deb13-arm64_*.deb
```

### First boot (manually, from the U-Boot prompt over UART)

Interrupt U-Boot, then check the load addresses and partition:

```
printenv kernel_addr_r fdt_addr_r ramdisk_addr_r
ls mmc 0:1 /boot
```

Then load and boot (Debian's `vmlinuz` is an uncompressed arm64 `Image`):

```
setenv k 6.12.118+deb13-arm64
load mmc 0:1 ${kernel_addr_r} /boot/vmlinuz-${k}
load mmc 0:1 ${fdt_addr_r} /boot/dtbs/${k}/allwinner/sun50i-h618-orangepi-zero2w.dtb
load mmc 0:1 ${ramdisk_addr_r} /boot/initrd.img-${k}
setenv bootargs root=UUID=<your root uuid> rootwait console=ttyS0,115200
booti ${kernel_addr_r} ${ramdisk_addr_r}:${filesize} ${fdt_addr_r}
```

Nothing on the card changes, so a plain reset boots the vendor kernel again.
Make it the default only once WiFi works.

### Baseline test

Run the same test on the vendor kernel and on the Debian kernel, then compare
the two logs (saved in `/var/tmp/uwe5622-test-<kernel>-<time>.log`):

```bash
uwe5622-test -t 60 -s <iperf3-server> -r
```

`-s` needs `iperf3` on both ends (`iperf3 -s` on the server). `-r` drops and
reconnects the link, so run it from the UART console.

## Known differences from the vendor kernel

- **MAC address:** there's no `sunxi_addr` module, so the address comes from
  the chip or the driver's random-MAC fallback, not from the SoC serial ID. It
  may differ from the vendor kernel's address, and may change between boots.
  Stage 1 fixes this.
- **modprobe warning:** the vendor kernel's `sprdwl_ng` may not have the
  `disable_powersave` parameter. On that kernel modprobe logs
  `unknown parameter ... ignored` and otherwise loads as normal.

## Roadmap

0. **Baseline** (this): unmodified upstream driver, reproducible build,
   packaging, dtb, test script.
1. **Remove vendor dependencies:**
   - MAC address from the device tree / SoC serial ID instead of `sunxi_addr`
   - bind as a proper `sdio_driver` instead of a self-registered platform device
   - load firmware from standard paths
2. **Remove dead code:** other chips and buses (USB, PCIe, GNSS), procfs
   debug, platform `#ifdef`s. Put kernel-version compatibility in one place.
   Build clean with `-Werror`.
3. **Fix behaviour:** power save, interrupt-driven SDIO, recovery after a
   firmware crash, regulatory domain, based on the test results.
4. **Optional:** a native HCI Bluetooth driver instead of the tty plus `btattach`.
