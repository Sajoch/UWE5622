#!/bin/sh
# Build uwe5622-config_<ver>_all.deb from board/.
# Usage: mkconfigdeb.sh <version> <outdir>
set -eu

ver=$1
out=$2
src=$(cd "$(dirname "$0")/../board" && pwd)
pkg=$(mktemp -d)
chmod 755 "$pkg"
trap 'rm -rf "$pkg"' EXIT

install -D -m 755 "$src/uwe5622-patch-dtb"        "$pkg/usr/sbin/uwe5622-patch-dtb"
install -D -m 755 "$src/uwe5622-test"             "$pkg/usr/sbin/uwe5622-test"
install -D -m 755 "$src/uwe5622-bt-attach"        "$pkg/usr/sbin/uwe5622-bt-attach"
install -D -m 755 "$src/kernel-hook"              "$pkg/etc/kernel/postinst.d/zz-uwe5622"
install -D -m 755 "$src/kernel-hook"              "$pkg/etc/kernel/postrm.d/zz-uwe5622"
install -D -m 644 "$src/modprobe.conf"            "$pkg/etc/modprobe.d/uwe5622.conf"
install -D -m 644 "$src/uwe5622-wifi.service"     "$pkg/usr/lib/systemd/system/uwe5622-wifi.service"
install -D -m 644 "$src/uwe5622-bluetooth.service" "$pkg/usr/lib/systemd/system/uwe5622-bluetooth.service"

mkdir -p "$pkg/DEBIAN"
cat >"$pkg/DEBIAN/control" <<EOF
Package: uwe5622-config
Version: $ver
Architecture: all
Maintainer: uwe5622 builder <root@localhost>
Depends: device-tree-compiler, kmod
Recommends: bluez, rfkill, iw
Section: kernel
Priority: optional
Description: Orange Pi Zero 2W UWE5622 WiFi setup for Debian kernels
 Patches Debian's sun50i-h618-orangepi-zero2w.dtb with the SDIO WiFi
 wiring (into /boot/dtbs/<kernel>/) on every kernel install, loads the
 UWE5622 modules at boot and provides a Bluetooth attach service and a
 test script. The modules come from uwe5622-modules-<kernel>.
EOF
printf '/etc/modprobe.d/uwe5622.conf\n/etc/kernel/postinst.d/zz-uwe5622\n/etc/kernel/postrm.d/zz-uwe5622\n' \
	>"$pkg/DEBIAN/conffiles"
install -m 755 "$src/config.postinst" "$pkg/DEBIAN/postinst"
install -m 755 "$src/config.prerm"    "$pkg/DEBIAN/prerm"

dpkg-deb --root-owner-group -Zxz -b "$pkg" "$out/uwe5622-config_${ver}_all.deb" >/dev/null
