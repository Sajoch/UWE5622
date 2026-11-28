#!/bin/bash
# Runs inside the uwe5622-build container (see build.sh). Cross-compiles the
# modules against Debian's arm64 headers and writes .deb packages to /out.
#
# Debian's linux-headers-*-arm64 package depends on the arm64-native gcc-14,
# so apt cannot install it next to the amd64 cross compiler. Instead the
# three packages kbuild needs are unpacked directly:
#   linux-headers-<kver>          (arm64: .config, Module.symvers, arch headers)
#   linux-headers-<base>-common   (all:   the generic headers and Makefiles)
#   linux-kbuild-<base>           (amd64: fixdep, modpost, ... for this host)
set -euo pipefail

KVER=${1:-latest}
PKGVER=${PKGVER:-0.0}
SRC=/src
OUT=/out
DTB=sun50i-h618-orangepi-zero2w.dtb
CROSS=aarch64-linux-gnu-

log() { echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

apt-get update -qq

if [ "$KVER" = latest ]; then
	dep=$(apt-cache show linux-image-arm64:arm64 |
	      sed -n 's/^Depends: \(linux-image-[^ ,]*\).*/\1/p' | head -1)
	KVER=${dep#linux-image-}
	KVER=${KVER%-unsigned}
	[ -n "$KVER" ] || die "cannot resolve the latest kernel version"
fi
case "$KVER" in
	*-arm64) ;;
	*) die "kernel version must look like 6.12.118+deb13-arm64, got $KVER" ;;
esac
KBASE=${KVER%-arm64}
log "kernel $KVER, package version $PKGVER"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# --- kernel headers -----------------------------------------------------------
mkdir "$work/debs"
(cd "$work/debs" && apt-get download -q \
	"linux-headers-$KVER:arm64" \
	"linux-headers-$KBASE-common" \
	"linux-kbuild-$KBASE:amd64") 2>&1 | grep -v '^W: Download is performed unsandboxed' || true
for f in "$work"/debs/*.deb; do dpkg-deb -x "$f" /; done
KDIR=/usr/src/linux-headers-$KVER
[ -f "$KDIR/Module.symvers" ] || die "headers for $KVER not found"
kcc=$(sed -n 's/^CONFIG_CC_VERSION_TEXT="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$KDIR/include/config/auto.conf")
mycc=$("${CROSS}gcc-14" --version | head -1)
[ "$kcc" = "$mycc" ] ||
	log "warning: kernel built with '$kcc', building with '$mycc'"

# --- modules ------------------------------------------------------------------
# The CONFIG_* values reproduce what Armbian's in-kernel build gets from
# Kconfig on sunxi (SPARD_WLAN_SUPPORT selects AW_WIFI_DEVICE_UWE5622 and
# AW_BIND_VERIFY, BT_VENDOR_INIT defaults to y). Out of tree there is no
# autoconf.h, so symbols tested in C (#if IS_ENABLED) also go in KCFLAGS.
# AW_BIND_VERIFY answers the firmware's bind-verify handshake at boot;
# without it the chip can stay in SYNC_VERIFY_WAITING.
cp -a "$SRC/driver" "$work/driver"
log "building modules"
make_args=(
	-C "$KDIR" M="$work/driver" ARCH=arm64 CROSS_COMPILE="$CROSS"
	CONFIG_AW_WIFI_DEVICE_UWE5622=y
	CONFIG_WLAN_UWE5622=m
	CONFIG_TTY_OVERY_SDIO=m
	CONFIG_TTY_OVERY_SDIO_BT_VENDOR_INIT=y
	KCFLAGS="-DCONFIG_AW_BIND_VERIFY=1 -DCONFIG_TTY_OVERY_SDIO_BT_VENDOR_INIT=1"
)
buildlog=$OUT/build-$KVER.log
if ! make -j"$(nproc)" "${make_args[@]}" modules >"$buildlog" 2>&1; then
	grep -E 'error|undefined' "$buildlog" | head -20 >&2
	die "module build failed, see $buildlog"
fi
grep -q 'undefined!' "$buildlog" && die "unresolved symbols, see $buildlog"
log "$(grep -c 'warning:' "$buildlog" || true) compiler warnings (see $buildlog)"

mods=(unisocwcn/uwe5622_bsp_sdio.ko unisocwifi/sprdwl_ng.ko tty-sdio/sprdbt_tty.ko)
pkg=$work/pkg-modules
dest=$pkg/lib/modules/$KVER/updates/uwe5622
mkdir -p "$dest"
for m in "${mods[@]}"; do
	f=$work/driver/$m
	[ -f "$f" ] || die "$m was not built"
	vm=$(modinfo -F vermagic "$f")
	[ "${vm%% *}" = "$KVER" ] || die "$m vermagic '$vm' does not match $KVER"
	"${CROSS}strip" --strip-debug -o "$dest/${m##*/}" "$f"
done

# --- uwe5622-modules-<kver> ---------------------------------------------------
mkdir -p "$pkg/DEBIAN"
cat >"$pkg/DEBIAN/control" <<EOF
Package: uwe5622-modules-$KVER
Version: $PKGVER
Architecture: arm64
Maintainer: uwe5622 builder <root@localhost>
Depends: linux-image-$KVER | linux-image-$KVER-unsigned, uwe5622-config
Section: kernel
Priority: optional
Description: UWE5622 WiFi/Bluetooth modules for Linux $KVER
 uwe5622_bsp_sdio, sprdwl_ng and sprdbt_tty for the Unisoc UWE5622 combo
 chip on the Orange Pi Zero 2W, built against Debian's $KVER headers.
EOF
for s in postinst postrm; do
	printf '#!/bin/sh\nset -e\nif [ -d /lib/modules/%s ]; then depmod -a %s; fi\n' \
		"$KVER" "$KVER" >"$pkg/DEBIAN/$s"
	chmod 755 "$pkg/DEBIAN/$s"
done
dpkg-deb --root-owner-group -Zxz -b "$pkg" \
	"$OUT/uwe5622-modules-${KVER}_${PKGVER}_arm64.deb" >/dev/null

# --- uwe5622-config -----------------------------------------------------------
"$SRC/build/mkconfigdeb.sh" "$PKGVER" "$OUT"

# --- dtb check ----------------------------------------------------------------
# Run the board's dtb patcher against this kernel's dtb so a layout change in
# a new kernel shows up here rather than on the board.
log "checking the dtb patch against linux-image-$KVER"
(cd "$work/debs" && apt-get download -q "linux-image-$KVER:arm64" 2>/dev/null ||
	apt-get download -q "linux-image-$KVER-unsigned:arm64") 2>&1 |
	grep -v '^W: Download is performed unsandboxed' || true
img=$(ls "$work"/debs/linux-image-*.deb)
dpkg-deb --fsys-tarfile "$img" |
	tar -x -C "$work" --wildcards "*/allwinner/$DTB"
"$SRC/board/uwe5622-patch-dtb" \
	"$(find "$work" -path "*/linux-image-$KVER/allwinner/$DTB")" \
	"$OUT/${DTB%.dtb}-$KVER.dtb"

[ -n "${HOST_UID:-}" ] && chown -R "$HOST_UID:${HOST_GID:-$HOST_UID}" "$OUT"
log "done:"
ls -l "$OUT"
