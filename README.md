# UWE5622 WiFi for Debian kernels on the Orange Pi Zero 2W

Run Debian's stock arm64 kernel (`linux-image-arm64`) on the Orange Pi Zero 2W
(Allwinner H618) with the onboard Unisoc UWE5622 WiFi/Bluetooth chip.

Mainline Linux has no driver for the UWE5622. This repo builds the
community-maintained out-of-tree driver against Debian's exact kernel headers
on a build server and packages it as `.deb`s. Nothing is compiled on the
board. A manual tool adds the WiFi wiring to Debian's device tree.

| Path | What |
|---|---|
| `driver/` | Driver source, imported from [armbian/uwe5622](https://github.com/armbian/uwe5622) (see `driver/UPSTREAM`), with the changes listed below |
| `build/` | `build.sh` (cross-compile + package for one Debian kernel), example `Dockerfile` |
| `board/` | Files installed on the board: systemd units, kernel hook, test script, manual dtb patcher |

## Build (on the build server)

`build/build.sh` runs directly where you start it, normally inside your own
build container. It doesn't start containers and doesn't install anything
system-wide: the kernel headers are unpacked into a temporary directory.

```bash
build/build.sh                          # latest trixie kernel (asks apt)
```
```bash
build/build.sh 6.12.118+deb13-arm64     # a specific one (`uname -r` on the board)
```
```bash
build/build.sh -c                       # only check that the tools are there
```

**What the container needs:**

- `make`, `aarch64-linux-gnu-gcc-14` with a working aarch64 assembler,
  `aarch64-linux-gnu-{strip,ld,objdump}`, `modinfo` (kmod), `dpkg-deb`,
  `pahole` (dwarves), and optionally `git` for the package version
  - amd64 machine: `gcc-14-aarch64-linux-gnu binutils-aarch64-linux-gnu`
  - arm64 machine: the same, plus `binutils` (the native gcc runs plain `as`)
- for downloading headers: apt with Debian trixie (+ `trixie-security`)
  sources and the arm64 architecture enabled (`dpkg --add-architecture arm64`)

`build/Dockerfile` is a working example with all of these. Run as root,
`build.sh` refreshes apt's package lists itself; as another user it uses the
lists already there.

**Without Debian apt sources in the container,** download the three header
packages some other way and pass the directory with `-d`:

```bash
build/build.sh -d /path/to/debs 6.12.118+deb13-arm64
```

The directory must contain:

- `linux-headers-<kver>_*_arm64.deb`
- `linux-headers-<base>-common_*_all.deb`
- `linux-kbuild-<base>_*_<arch of the build machine>.deb`

`<base>` is `<kver>` without `-arm64`. Alternatively, `-k DIR` points at an
already unpacked headers tree.

Other options: `-o DIR` (output, default `./out`), `-j N`, and the
environment variables `PKGVER`, `CROSS_COMPILE`, `CC`.

Output in `out/`:

- `uwe5622-modules-<kernel>_<ver>_arm64.deb`: `uwe5622_bsp_sdio.ko`,
  `sprdwl_ng.ko` and `sprdbt_tty.ko` in `/lib/modules/<kernel>/updates/uwe5622/`
- `uwe5622-config_<ver>_all.deb`: kernel-independent board setup (below)
- `build-<kernel>.log`: the full kbuild log

**Every Debian kernel update needs a new modules package**, because Debian
gives each kernel version its own ABI name (`6.12.N+deb13-arm64`). The
board's kernel hook prints a warning when a kernel is installed without one.

### How the build works

- Debian's `linux-headers-*-arm64` package depends on the arm64-native
  compiler, so apt can't install it next to the cross compiler. The build
  unpacks the three packages kbuild needs into a temporary directory instead:
  - the arm64 headers
  - the `-common` headers
  - the `linux-kbuild` tools built for the build machine's own architecture

  It then rewrites the one absolute path in the arm64 headers' `Makefile`.
- The compiler is Debian trixie's `aarch64-linux-gnu-gcc-14`, the same one
  that built the kernel.
- `driver/` is already reduced to the one configuration this board uses
  (Allwinner, SDIO, UWE5622), the same as Armbian's in-kernel sunxi build
  including `AW_BIND_VERIFY` (the firmware's bind-verify handshake at boot)
  and the in-kernel Bluetooth vendor init. So the build passes no `CONFIG_*`
  or `-D` flags.
- The build fails on unresolved symbols or a kernel version mismatch.

## Device tree

Debian's `sun50i-h618-orangepi-zero2w.dtb` leaves `mmc1` (the SDIO bus to
the WiFi chip) disabled, so the chip is never found until that changes.
Nothing in these packages touches the dtb automatically; you decide which dtb
the board boots.

`uwe5622-patch-dtb` (in `uwe5622-config`, needs `device-tree-compiler`) is a
manual tool for this. Debian's dtbs are built without `__symbols__`, so
overlays (`.dtbo`) can't be applied to them; the tool edits a copy with
`fdtput` instead, finding the phandles in the dtb itself:

```bash
uwe5622-patch-dtb in.dtb out.dtb
```
```bash
uwe5622-patch-dtb --kernel 6.12.118+deb13-arm64
```

The `--kernel` form reads
`/usr/lib/linux-image-<kernel>/allwinner/sun50i-h618-orangepi-zero2w.dtb` and
writes `/boot/dtbs/<kernel>/allwinner/sun50i-h618-orangepi-zero2w.dtb`. Run it
again after each kernel update if you use it.

It adds:

- `/wifi-pwrseq`: `mmc-pwrseq-simple`, with the RTC 32 kHz fanout as
  `ext_clock`, reset on PG18 active-low, and a 200 ms post-power-on delay
- `mmc1`: enabled, 4-bit, non-removable, vmmc = vcc-3v3, vqmmc = AXP313
  ALDO1 (1.8 V, the port G supply)

This matches mainline's `sun50i-h616-bigtreetech-cb1` and Armbian's Zero 2W
dts. One difference from Armbian: Armbian names the clock `osc32k-out`, which
`mmc-pwrseq-simple` ignores, so the 32 kHz clock is never enabled there.

The same nodes, written as dts source for your own dtb:

```dts
wifi_pwrseq: wifi-pwrseq {
	compatible = "mmc-pwrseq-simple";
	clocks = <&rtc CLK_OSC32K_FANOUT>;
	clock-names = "ext_clock";
	reset-gpios = <&pio 6 18 GPIO_ACTIVE_LOW>;	/* PG18 */
	post-power-on-delay-ms = <200>;
};

&mmc1 {
	vmmc-supply = <&reg_vcc3v3>;
	vqmmc-supply = <&reg_aldo1>;
	mmc-pwrseq = <&wifi_pwrseq>;
	bus-width = <4>;
	non-removable;
	status = "okay";
};
```

### Overlay

`overlay/sun50i-h618-orangepi-zero2w-uwe5622.dtbo` (source: `.dts` next to
it) does the same as `uwe5622-patch-dtb`, but as an overlay applied at boot,
for example with U-Boot's `fdt apply`. Debian's dtbs have no `__symbols__`,
so labels can't be used:

- nodes are targeted by path (`target-path`)
- the two supply regulators are defined inside the overlay
- the pin controller (reset GPIO) and the RTC (32 kHz clock) are referenced
  by their numeric phandles in the base dtb

The committed file was generated from the `6.12.118+deb13-arm64` dtb
(pinctrl `0xf`, RTC `0xa`). Phandle numbers can change between kernels, so
regenerate and check the overlay against each kernel's dtb. The script also
test-applies it with `fdtoverlay`:

```bash
overlay/mkoverlay.sh /usr/lib/linux-image-<kver>/allwinner/sun50i-h618-orangepi-zero2w.dtb
```

## On the board

`uwe5622-config` installs:

- `/etc/kernel/postinst.d/zz-uwe5622`: only warns when a new kernel has no
  matching modules package; it changes nothing
- `/usr/sbin/uwe5622-patch-dtb`: the manual dtb tool (above)
- `uwe5622-wifi.service` (enabled): `modprobe sprdwl_ng`, which also loads
  the firmware. It only runs when the kernel's `sprdwl_ng` is an
  out-of-tree build under `/lib/modules/<kernel>/updates/`, so the vendor
  kernel isn't affected.
- `uwe5622-bluetooth.service` (disabled): `sprdbt_tty` plus stock BlueZ
  `btattach`
- `/etc/NetworkManager/conf.d/90-uwe5622.conf`: no MAC randomisation for
  scans. The driver can't abort a firmware scan, so NetworkManager switching
  the MAC back (interface down/up) leaves the firmware busy, and it rejects the
  next scan. Without cached results that added about 5 s to each reconnect.
- `/etc/modprobe.d/uwe5622.conf`: `sprdwl_ng disable_powersave=1`
  ([armbian/uwe5622#28](https://github.com/armbian/uwe5622/issues/28))
- `/usr/sbin/uwe5622-test`: the baseline test, see below

Firmware isn't packaged. The driver loads the files the vendor image already
has, through the kernel's firmware loader (`request_firmware()`), trying
`/lib/firmware/uwe5622/<name>` first, then `/lib/firmware/<name>`:

- `wcnmodem.bin`
- `wifi_2355b001_1ant.ini`
- `bt_configure_pskey.ini` and `bt_configure_rf.ini`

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

Then provide a dtb with `mmc1` enabled, for example:

```bash
apt install device-tree-compiler
```
```bash
uwe5622-patch-dtb --kernel 6.12.118+deb13-arm64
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
   - ~~load firmware from standard paths~~: done. `wcnmodem.bin` and the WiFi
     `.ini` now go through `request_firmware()`, and the image is kept in RAM
     for later power-ups. This also fixes a free of that RAM copy that broke
     the next power-up.
   - bind as a proper `sdio_driver` instead of a self-registered platform
     device. Postponed until after Stage 2: `sdiohal` already is an
     `sdio_driver` (registered at the first power-up), and the platform layer
     on top is the WiFi/BT/GNSS power state machine, which will be much
     smaller once the USB/PCIe/GNSS code is gone.
   - (MAC address from the SoC serial ID: dropped, the chip's own address is fine)
2. **Remove dead code:** in progress. Each step is verified to produce
   byte-identical modules (or, where only line numbers move, the same
   symbols and sizes). So far, 78,000 → 52,150 lines of C:
   - ~~files the build doesn't use~~ (USB, PCIe, SIPC, GNSS, …, hex firmware)
   - ~~the vendor's configuration `#ifdef`s~~, resolved to this board's
     configuration; the Makefiles pass no `-D` flags any more
   - ~~`#if 0` blocks and compatibility code for kernels older than 6.12~~.
     **The driver now needs Linux 6.12 or newer** (Debian 13's kernel);
     checks for newer kernels stay.
   - ~~unused functions~~: 58 functions nothing calls (gscan, WoWLAN, GNSS
     hooks, ring-buffer and test helpers, …) and the data only they used.
     Found by reachability over the relocation graph from the module
     entry points, then confirmed in the source. The driver now builds
     **without any compiler warning**, and `build.sh` fails if one appears
     (`ALLOW_WARNINGS=1` to override).
   - next: the procfs debug interface (`/proc/mdbg`), which stays for now: it
     is the only way to read firmware assert dumps
3. **Fix behaviour:** power save, interrupt-driven SDIO, recovery after a
   firmware crash, regulatory domain, based on the test results. Known so far:
   - closing the interface doesn't stop a running firmware scan, so the next
     scan fails (`sprdwl_event_scan_done error`); this makes NetworkManager's
     MAC randomisation cost about 5 s per reconnect. **Fix in testing:** a scan
     rejected within 5 s of such an abort is re-sent (every 200 ms, at most
     4 s, or as soon as the old scan reports done) instead of failing.
     Until it's confirmed on hardware, `90-uwe5622.conf` stays.
   - `tx_addba failed, reason=1` retried and logged every 3 s, indefinitely
   - idle latency spikes, possibly from wpa_supplicant's background scans
4. **Optional:** a native HCI Bluetooth driver instead of the tty plus `btattach`.
