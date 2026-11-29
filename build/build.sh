#!/bin/bash
# Build the UWE5622 modules and board packages for one Debian arm64 kernel.
#
# Runs directly in the current environment (e.g. inside your build
# container); it starts no containers of its own and installs nothing
# system-wide. Kernel headers are unpacked into a temporary directory.
#
# Usage: build/build.sh [options] [KERNEL_VERSION|latest]
#
#   KERNEL_VERSION  Debian kernel ABI name as `uname -r` prints it on the
#                   board, e.g. 6.12.118+deb13-arm64. "latest" (default)
#                   asks apt which version linux-image-arm64 points to.
#
# Options:
#   -o DIR   output directory (default: ./out)
#   -d DIR   take the header .debs from DIR instead of `apt-get download`:
#              linux-headers-<kver>_*_arm64.deb
#              linux-headers-<base>-common_*_all.deb
#              linux-kbuild-<base>_*_<build-arch>.deb
#            (<base> is <kver> without -arm64). Use this when the container
#            has no Debian apt sources with arm64 enabled.
#   -k DIR   use an existing kernel headers/build tree instead (no
#            download at all), e.g. /usr/src/linux-headers-<kver>
#   -V VER   version of Debian's linux-image-arm64 that depends on this
#            kernel (e.g. 6.12.118-1); looked up with apt-cache when omitted.
#            Needed with -d / -k when apt has no Debian sources.
#   -j N     parallel make jobs (default: nproc)
#   -c       check tools and exit
#
# Environment: PKGVER (package version; default from git), CROSS_COMPILE
# (default aarch64-linux-gnu-), CC, ALLOW_WARNINGS=1 (do not fail on
# compiler warnings).
#
# Tools needed: bash, make, aarch64-linux-gnu-gcc-14 (Debian's kernel
# Makefile asks for exactly this name; override with CC=...),
# aarch64-linux-gnu-strip, modinfo (kmod), dpkg-deb, pahole (dwarves; Debian
# kernels have BTF), and apt-get unless -d/-k is given. build/Dockerfile
# lists the Debian packages that provide them.
#
# Output in the output directory:
#   uwe5622-modules-<kver>_<ver>_arm64.deb          the three .ko files for <kver>
#   uwe5622-modules-arm64_<debver>+uwe<ver>_arm64.deb   the package to install:
#        services, settings, tools; depends on the modules above and on
#        exactly linux-image-arm64 (= <debver>), see build/mkmetadeb.sh
#   build-<kver>.log                                full kbuild log
set -euo pipefail
umask 022

top=$(cd "$(dirname "$0")/.." && pwd)
OUT=$top/out
DEBDIR=
KDIR=
DEBVER=
JOBS=$(nproc)
CHECK_ONLY=0
CROSS=${CROSS_COMPILE:-aarch64-linux-gnu-}

usage() { sed -n '2,/^set -euo/{/^set/d;s/^# \{0,1\}//p}' "$0"; exit 2; }
log() { echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

while getopts "o:d:k:V:j:ch" o; do
	case $o in
	V) DEBVER=$OPTARG ;;
	o) OUT=$OPTARG ;;
	d) DEBDIR=$(cd "$OPTARG" && pwd) ;;
	k) KDIR=$(cd "$OPTARG" && pwd) ;;
	j) JOBS=$OPTARG ;;
	c) CHECK_ONLY=1 ;;
	*) usage ;;
	esac
done
shift $((OPTIND - 1))
KVER=${1:-latest}

# --- tools ------------------------------------------------------------------
missing=()
need() { command -v "$1" >/dev/null 2>&1 || missing+=("$1 ($2)"); }
need make make
need "${CROSS}gcc-14" "gcc-aarch64-linux-gnu / gcc-14-aarch64-linux-gnu"
need "${CROSS}strip" binutils-aarch64-linux-gnu
need modinfo kmod
need dpkg-deb dpkg
need pahole dwarves
[ -n "$DEBDIR$KDIR" ] || need apt-get "apt (or use -d / -k)"
need "${CROSS}ld" binutils-aarch64-linux-gnu
need "${CROSS}objdump" binutils-aarch64-linux-gnu
# The compiler must also find an aarch64 assembler. A cross gcc uses
# /usr/aarch64-linux-gnu/bin/as (binutils-aarch64-linux-gnu); the native gcc
# on an arm64 machine runs plain `as` (binutils).
if [ ${#missing[@]} -eq 0 ]; then
	t=$(mktemp -d)
	echo 'int uwe5622_probe(void) { return 0; }' >"$t/t.c"
	if ! "${CROSS}gcc-14" -c -o "$t/t.o" "$t/t.c" 2>"$t/err" ||
	   ! "${CROSS}objdump" -f "$t/t.o" 2>/dev/null | grep -q aarch64; then
		sed 's/^/  /' "$t/err" >&2
		case $(uname -m) in
		aarch64) hint="binutils (the native gcc runs plain 'as')" ;;
		*) hint="binutils-aarch64-linux-gnu" ;;
		esac
		missing+=("an aarch64 assembler for ${CROSS}gcc-14 ($hint)")
	fi
	rm -rf "$t"
fi
if [ ${#missing[@]} -gt 0 ]; then
	printf 'missing: %s\n' "${missing[@]}" >&2
	die "install the packages above (see build/Dockerfile)"
fi
[ "$CHECK_ONLY" = 1 ] && { log "all tools found"; exit 0; }

# --- package version: commits + short hash (+dirty) ----------------------------
# Override with PKGVER=... . safe.directory: the checkout is often owned by
# another user when bind-mounted into a container.
g() { git -c safe.directory="$top" -C "$top" "$@"; }
if [ -n "${PKGVER:-}" ]; then
	:
elif command -v git >/dev/null && g rev-parse HEAD >/dev/null 2>&1; then
	n=$(g rev-list --count HEAD)
	h=$(g rev-parse --short=8 HEAD)
	dirty=
	g diff --quiet HEAD -- driver board build 2>/dev/null || dirty=.dirty
	PKGVER="0.$n+g$h$dirty"
else
	PKGVER="0.0+nogit"
	log "warning: no git checkout; package version $PKGVER (set PKGVER=...)"
fi

# --- apt index (only when apt is used) -------------------------------------------
if [ -z "$DEBDIR$KDIR" ]; then
	if [ "$(id -u)" = 0 ]; then
		apt-get update -qq
	else
		log "not root: using apt's existing package lists (run apt-get update for new kernels)"
	fi
fi

# --- kernel version -------------------------------------------------------------
if [ "$KVER" = latest ]; then
	[ -z "$KDIR$DEBDIR" ] || die "give the kernel version explicitly with -d / -k"
	dep=$(apt-cache show linux-image-arm64:arm64 |
	      sed -n 's/^Depends: \(linux-image-[^ ,]*\).*/\1/p' | head -1)
	KVER=${dep#linux-image-}
	KVER=${KVER%-unsigned}
	[ -n "$KVER" ] || die "apt does not know linux-image-arm64:arm64 (arm64 architecture and trixie sources needed; or use -d / -k)"
fi
case "$KVER" in
*-arm64) ;;
*) die "kernel version must look like 6.12.118+deb13-arm64, got $KVER" ;;
esac
KBASE=${KVER%-arm64}
if [ -z "$DEBVER" ] && command -v apt-cache >/dev/null; then
	# the linux-image-arm64 version whose Depends names this kernel
	DEBVER=$(apt-cache show linux-image-arm64:arm64 2>/dev/null | awk -v k="linux-image-$KVER" '
		/^Version:/ { v = $2 }
		/^Depends:/ && index($0, k " ") { print v; exit }')
fi
[ -n "$DEBVER" ] || die "cannot find the linux-image-arm64 version for $KVER; pass it with -V"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
log "kernel $KVER (linux-image-arm64 $DEBVER), package version $PKGVER"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# --- kernel headers -------------------------------------------------------------
# Debian's linux-headers-*-arm64 depends on the arm64-native gcc-14, so apt
# cannot install it next to the cross compiler. Unpack the three packages
# kbuild needs into $work/root instead; the arm64 tree uses the build-arch
# linux-kbuild (fixdep, modpost, ...) through a relative symlink.
if [ -z "$KDIR" ]; then
	root=$work/root
	if [ -z "$DEBDIR" ]; then
		DEBDIR=$work/debs
		mkdir "$DEBDIR"
		(cd "$DEBDIR" && apt-get download -q \
			"linux-headers-$KVER:arm64" \
			"linux-headers-$KBASE-common" \
			"linux-kbuild-$KBASE") 2>&1 |
			grep -v '^W: Download is performed unsandboxed' || true
	fi
	for p in "linux-headers-${KVER}_*_arm64.deb" \
	         "linux-headers-$KBASE-common_*_all.deb" \
	         "linux-kbuild-${KBASE}_*.deb"; do
		# shellcheck disable=SC2086
		f=$(ls "$DEBDIR"/$p 2>/dev/null | head -1)
		[ -n "$f" ] || die "$p not found in $DEBDIR"
		dpkg-deb -x "$f" "$root"
	done
	KDIR=$root/usr/src/linux-headers-$KVER
	# The arm64 tree includes the common Makefile by absolute path.
	sed -i "s|^include /usr/src/|include $root/usr/src/|" "$KDIR/Makefile"
	if command -v file >/dev/null &&
	   ! file "$root/usr/lib/linux-kbuild-$KBASE/scripts/basic/fixdep" |
	     grep -q "$(uname -m | sed 's/_/-/')"; then
		log "warning: linux-kbuild tools may not match this machine ($(uname -m))"
	fi
fi
[ -f "$KDIR/Module.symvers" ] || die "no Module.symvers in $KDIR"

kcc=$(sed -n 's/^CONFIG_CC_VERSION_TEXT="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$KDIR/include/config/auto.conf")
mycc=$("${CROSS}gcc-14" --version | head -1)
[ "$kcc" = "$mycc" ] ||
	log "warning: kernel built with '$kcc', building with '$mycc'"

# --- modules --------------------------------------------------------------------
# driver/ is already reduced to the Allwinner SDIO configuration (the
# vendor's #ifdef variants are resolved in the sources), so no CONFIG_* or
# -D flags are needed here.
cp -a "$top/driver" "$work/driver"
log "building modules"
make_args=(
	-C "$KDIR" M="$work/driver" ARCH=arm64 CROSS_COMPILE="$CROSS"
)
[ -n "${CC:-}" ] && make_args+=(CC="$CC")
buildlog=$OUT/build-$KVER.log
if ! make -j"$JOBS" "${make_args[@]}" modules >"$buildlog" 2>&1; then
	grep -E 'error|undefined' "$buildlog" | head -20 >&2
	die "module build failed, see $buildlog"
fi
grep -q 'undefined!' "$buildlog" && die "unresolved symbols, see $buildlog"
# The driver builds without warnings; keep it that way unless told not to
# (a newer compiler can add warnings: ALLOW_WARNINGS=1 to build anyway).
nwarn=$(grep -c 'warning:' "$buildlog" || true)
if [ "$nwarn" -gt 0 ]; then
	grep 'warning:' "$buildlog" | head -20 >&2
	[ "${ALLOW_WARNINGS:-0}" = 1 ] || die "$nwarn compiler warnings (ALLOW_WARNINGS=1 to ignore), see $buildlog"
	log "warning: $nwarn compiler warnings, see $buildlog"
fi

mods=(unisocwcn/uwe5622_bsp_sdio.ko unisocwifi/sprdwl_ng.ko tty-sdio/sprdbt_tty.ko)
pkg=$work/pkg-modules
dest=$pkg/lib/modules/$KVER/updates/uwe5622
mkdir -p "$dest"
chmod 755 "$pkg"
for m in "${mods[@]}"; do
	f=$work/driver/$m
	[ -f "$f" ] || die "$m was not built"
	vm=$(modinfo -F vermagic "$f")
	[ "${vm%% *}" = "$KVER" ] || die "$m vermagic '$vm' does not match $KVER"
	"${CROSS}strip" --strip-debug -o "$dest/${m##*/}" "$f"
done

# --- uwe5622-modules-<kver> -------------------------------------------------------
mkdir -p "$pkg/DEBIAN"
cat >"$pkg/DEBIAN/control" <<EOF
Package: uwe5622-modules-$KVER
Version: $PKGVER
Architecture: arm64
Maintainer: uwe5622 builder <root@localhost>
Depends: linux-image-$KVER | linux-image-$KVER-unsigned
Section: kernel
Priority: optional
Description: UWE5622 WiFi/Bluetooth modules for Linux $KVER
 uwe5622_bsp_sdio, sprdwl_ng and sprdbt_tty for the Unisoc UWE5622 combo
 chip on the Orange Pi Zero 2W, built against Debian's $KVER headers.
 Install uwe5622-modules-arm64, which pulls in the modules package for
 the current kernel and loads the modules at boot.
EOF
for s in postinst postrm; do
	printf '#!/bin/sh\nset -e\nif [ -d /lib/modules/%s ]; then depmod -a %s; fi\n' \
		"$KVER" "$KVER" >"$pkg/DEBIAN/$s"
	chmod 755 "$pkg/DEBIAN/$s"
done
dpkg-deb --root-owner-group -Zxz -b "$pkg" \
	"$OUT/uwe5622-modules-${KVER}_${PKGVER}_arm64.deb" >/dev/null

# --- uwe5622-modules-arm64 ----------------------------------------------------------
"$top/build/mkmetadeb.sh" "$PKGVER" "$OUT" "$KVER" "$DEBVER"

log "done:"
ls -l "$OUT"
