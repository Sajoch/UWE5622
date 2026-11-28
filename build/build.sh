#!/bin/sh
# Build the UWE5622 kernel modules and board packages for a Debian arm64
# kernel, on an amd64 (or any) build server, in a Debian trixie container.
#
# Usage: build/build.sh [KERNEL_VERSION|latest]
#
#   KERNEL_VERSION  Debian kernel ABI name, as `uname -r` prints it on the
#                   board, e.g. 6.12.118+deb13-arm64. Default: latest, the
#                   version linux-image-arm64 currently points to in trixie /
#                   trixie-security.
#
# Environment:
#   OUT          output directory (default: ./out)
#   DOCKER       container CLI (default: docker; podman works too)
#   DOCKER_OPTS  extra options for both `build` and `run` (e.g. --network host)
#
# Output in $OUT:
#   uwe5622-modules-<kver>_<ver>_arm64.deb   the three .ko files for <kver>
#   uwe5622-config_<ver>_all.deb             dtb patcher, services, modprobe
#   build-<kver>.log                         full kbuild log
#   sun50i-h618-orangepi-zero2w-<kver>.dtb   patched dtb (for inspection)
set -eu

KVER=${1:-latest}
DOCKER=${DOCKER:-docker}
DOCKER_OPTS=${DOCKER_OPTS:-}
top=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-$top/out}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)

# Package version: commits on this repo + short hash (+dirty marker).
if git -C "$top" rev-parse HEAD >/dev/null 2>&1; then
	n=$(git -C "$top" rev-list --count HEAD)
	h=$(git -C "$top" rev-parse --short=8 HEAD)
	dirty=
	git -C "$top" diff --quiet HEAD -- driver board build || dirty=.dirty
	PKGVER="0.$n+g$h$dirty"
else
	PKGVER="0.0+nogit"
fi

# shellcheck disable=SC2086
$DOCKER build $DOCKER_OPTS -t uwe5622-build "$top/build"
# shellcheck disable=SC2086
$DOCKER run --rm $DOCKER_OPTS \
	-v "$top:/src:ro" -v "$OUT:/out" \
	-e PKGVER="$PKGVER" -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	uwe5622-build /src/build/build-in-container.sh "$KVER"
