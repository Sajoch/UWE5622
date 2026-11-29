#!/bin/sh
# Build uwe5622-modules-arm64, the package to install on the board.
#
# Usage: mkmetadeb.sh <pkgver> <outdir> <kver> <linux-image-arm64 version> [arch]
#
# It contains everything that is not specific to one kernel (systemd units,
# modprobe and NetworkManager settings, tools, kernel hook, unattended-upgrades
# origin) and depends on
#   uwe5622-modules-<kver> (= <pkgver>)   the modules for that kernel, and
#   linux-image-arm64 (= <debver>)        exactly the Debian kernel they are for.
# The second dependency holds back a kernel update until a matching
# uwe5622-modules-arm64 exists; then apt/unattended-upgrades upgrade both.
#
# Version: <debver>+uwe<pkgver>, e.g. 6.12.118-1+uwe0.21+g1234abcd, so it
# grows with the kernel and with driver rebuilds for the same kernel.
set -eu
umask 022

pkgver=$1
out=$2
kver=$3
debver=$4
arch=${5:-arm64}
src=$(cd "$(dirname "$0")/../board" && pwd)
pkg=$(mktemp -d)
chmod 755 "$pkg"
trap 'rm -rf "$pkg"' EXIT

install -D -m 755 "$src/uwe5622-patch-dtb"         "$pkg/usr/sbin/uwe5622-patch-dtb"
install -D -m 755 "$src/uwe5622-test"              "$pkg/usr/sbin/uwe5622-test"
install -D -m 755 "$src/uwe5622-bt-attach"         "$pkg/usr/sbin/uwe5622-bt-attach"
install -D -m 755 "$src/kernel-hook"               "$pkg/etc/kernel/postinst.d/zz-uwe5622"
install -D -m 644 "$src/modprobe.conf"             "$pkg/etc/modprobe.d/uwe5622.conf"
install -D -m 644 "$src/NetworkManager.conf"       "$pkg/etc/NetworkManager/conf.d/90-uwe5622.conf"
install -D -m 644 "$src/unattended-upgrades.conf"  "$pkg/etc/apt/apt.conf.d/52uwe5622-unattended-upgrades"
install -D -m 644 "$src/uwe5622-wifi.service"      "$pkg/usr/lib/systemd/system/uwe5622-wifi.service"
install -D -m 644 "$src/uwe5622-bluetooth.service" "$pkg/usr/lib/systemd/system/uwe5622-bluetooth.service"

mkdir -p "$pkg/DEBIAN"
cat >"$pkg/DEBIAN/control" <<CTRL
Package: uwe5622-modules-arm64
Version: ${debver}+uwe${pkgver}
Architecture: $arch
Maintainer: uwe5622 builder <root@localhost>
Depends: uwe5622-modules-$kver (= $pkgver), linux-image-arm64 (= $debver), kmod
Recommends: bluez, rfkill, iw
Suggests: device-tree-compiler
Conflicts: uwe5622-config
Replaces: uwe5622-config
Section: kernel
Priority: optional
Description: UWE5622 WiFi/Bluetooth for the Orange Pi Zero 2W (latest Debian kernel)
 Installs the UWE5622 driver modules for the current Debian arm64 kernel
 ($kver) and loads them at boot, with a Bluetooth attach service and a
 test script (uwe5622-test).
 .
 Depends on exactly the linux-image-arm64 version the modules were built
 for, so a kernel update waits until the matching driver package is
 available, and both are then upgraded together (also by
 unattended-upgrades, which this package configures for the uwe5622
 repository origin).
 .
 uwe5622-patch-dtb is a manual tool that adds the SDIO WiFi wiring to
 Debian's sun50i-h618-orangepi-zero2w.dtb; nothing patches the dtb
 automatically.
CTRL
printf '%s\n' /etc/modprobe.d/uwe5622.conf /etc/kernel/postinst.d/zz-uwe5622 \
	/etc/NetworkManager/conf.d/90-uwe5622.conf /etc/apt/apt.conf.d/52uwe5622-unattended-upgrades \
	>"$pkg/DEBIAN/conffiles"
install -m 755 "$src/config.postinst" "$pkg/DEBIAN/postinst"
install -m 755 "$src/config.prerm"    "$pkg/DEBIAN/prerm"

dpkg-deb --root-owner-group -Zxz -b "$pkg" \
	"$out/uwe5622-modules-arm64_${debver}+uwe${pkgver}_${arch}.deb" >/dev/null
