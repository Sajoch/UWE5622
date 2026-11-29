# Example build environment for build/build.sh: Debian trixie with the
# arm64 architecture enabled (so `apt-get download` finds the arm64 kernel
# headers) and the cross toolchain Debian builds its kernels with. Add these
# packages / sources to your own container, or build this one:
#   docker build -t uwe5622-build build
#   docker run --rm -v "$PWD:/src" -w /src uwe5622-build build/build.sh
# Kernel headers are fetched by build.sh at run time, so one image serves
# every kernel version.
FROM debian:trixie

RUN rm -f /etc/apt/sources.list && \
    printf '%s\n' \
      'Types: deb' \
      'URIs: https://deb.debian.org/debian' \
      'Suites: trixie trixie-updates' \
      'Components: main' \
      'Architectures: amd64 arm64' \
      'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' \
      '' \
      'Types: deb' \
      'URIs: https://deb.debian.org/debian-security' \
      'Suites: trixie-security' \
      'Components: main' \
      'Architectures: amd64 arm64' \
      'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' \
      > /etc/apt/sources.list.d/debian.sources && \
    dpkg --add-architecture arm64 && \
    apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates gcc-aarch64-linux-gnu libc6-dev-arm64-cross \
      make bc kmod dpkg-dev device-tree-compiler binutils-aarch64-linux-gnu \
      file dwarves git reprepro gnupg && \
    rm -rf /var/lib/apt/lists/*
