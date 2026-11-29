#!/bin/sh
# Add packages to the private apt repository (reprepro), creating it first
# if needed. Serve the repository directory with any web server (or a file
# share); see the README for the board side.
#
# Usage: repo/publish.sh <repo-dir> <package.deb>...
#
# Environment:
#   SIGN_WITH   GPG key (fingerprint or e-mail) that signs the repository;
#               required when the repository is created. The board needs the
#               public key: gpg --export SIGN_WITH > uwe5622-archive.gpg
#   CODENAME    distribution name (default: trixie)
#   ORIGIN      Release "Origin" (default: uwe5622). The board's
#               unattended-upgrades configuration allows "origin=uwe5622".
#   ALLOW_DIRTY=1  publish packages built from uncommitted changes
#
# reprepro keeps one version per package name: every kernel has its own
# uwe5622-modules-<kver>, so the modules for older kernels stay available,
# and uwe5622-modules-arm64 always points at the newest kernel.
set -eu

repo=${1:?usage: $0 <repo-dir> <package.deb>...}
shift
[ $# -gt 0 ] || { echo "no packages given" >&2; exit 2; }
CODENAME=${CODENAME:-trixie}
ORIGIN=${ORIGIN:-uwe5622}

if [ ! -f "$repo/conf/distributions" ]; then
	[ -n "${SIGN_WITH:-}" ] || { echo "set SIGN_WITH to create the repository" >&2; exit 2; }
	mkdir -p "$repo/conf"
	cat >"$repo/conf/distributions" <<CONF
Origin: $ORIGIN
Label: $ORIGIN
Codename: $CODENAME
Suite: $CODENAME
Architectures: arm64
Components: main
Description: UWE5622 driver packages for Debian kernels
SignWith: $SIGN_WITH
CONF
	printf 'verbose\nask-passphrase\n' >"$repo/conf/options"
	echo "created repository in $repo (origin $ORIGIN, $CODENAME)"
fi

# A build from uncommitted changes has a ".dirty" version, which sorts above
# the clean build of the same commit; publishing one would block that.
for deb in "$@"; do
	case "$deb" in *.dirty_*)
		[ "${ALLOW_DIRTY:-0}" = 1 ] || {
			echo "$deb was built from uncommitted changes; commit first (or ALLOW_DIRTY=1)" >&2
			exit 2
		} ;;
	esac
done

# Modules first, then the package that depends on them.
for deb in "$@"; do
	case "$deb" in */uwe5622-modules-arm64_*) ;; *)
		reprepro -b "$repo" includedeb "$CODENAME" "$deb" ;;
	esac
done
for deb in "$@"; do
	case "$deb" in */uwe5622-modules-arm64_*)
		reprepro -b "$repo" includedeb "$CODENAME" "$deb" ;;
	esac
done
reprepro -b "$repo" list "$CODENAME"
