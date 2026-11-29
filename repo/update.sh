#!/bin/sh
# Build and publish the driver for the newest Debian kernel, unless the
# repository already has it built from the checked-out commit. Meant for a timer/cron job on the build
# server (in the build container, with reprepro and the signing key).
#
# Usage: repo/update.sh <repo-dir>
# Environment: as for build/build.sh and repo/publish.sh; FORCE=1 rebuilds
# even when the repository is up to date.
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

# Up to date when the repository has this kernel's modules built from the
# commit checked out here (package versions end in +g<commit>).
head=$(git -c safe.directory="$top" -C "$top" rev-parse --short=8 HEAD 2>/dev/null || true)
have=$(reprepro -b "$repo" list "$CODENAME" "uwe5622-modules-$kver" 2>/dev/null | awk '{print $3}')
if [ -n "$have" ] && [ -n "$head" ] && [ "${have%+g"$head"}" != "$have" ] &&
   [ "${FORCE:-0}" != 1 ]; then
	echo "repository already has uwe5622-modules-$kver $have (commit $head)"
	exit 0
fi

OUT=$out "$top/build/build.sh" -o "$out" "$kver"
"$top/repo/publish.sh" "$repo" "$out"/uwe5622-modules-*.deb
