#!/bin/sh
# Build and publish the driver for the newest Debian kernel, if the
# repository does not have it yet. Meant for a timer/cron job on the build
# server (in the build container, with reprepro and the signing key).
#
# Usage: repo/update.sh <repo-dir>
# Environment: as for build/build.sh and repo/publish.sh; FORCE=1 rebuilds
# even when the repository already has this kernel and driver version.
set -eu

top=$(cd "$(dirname "$0")/.." && pwd)
repo=${1:?usage: $0 <repo-dir>}
CODENAME=${CODENAME:-trixie}
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

[ "$(id -u)" = 0 ] && apt-get update -qq
dep=$(apt-cache show linux-image-arm64:arm64 | sed -n 's/^Depends: \(linux-image-[^ ,]*\).*/\1/p' | head -1)
kver=${dep#linux-image-}
kver=${kver%-unsigned}
[ -n "$kver" ] || { echo "cannot find the latest kernel" >&2; exit 1; }

have=$(reprepro -b "$repo" list "$CODENAME" "uwe5622-modules-$kver" 2>/dev/null | awk '{print $3}')
if [ -n "$have" ] && [ "${FORCE:-0}" != 1 ]; then
	echo "repository already has uwe5622-modules-$kver ($have)"
	exit 0
fi

OUT=$out "$top/build/build.sh" -o "$out" "$kver"
"$top/repo/publish.sh" "$repo" "$out"/uwe5622-modules-*.deb
