# Cross-build environment for the UWE5622 modules against Debian's arm64
# kernel headers. Runs on an amd64 build server; nothing is compiled on the
# board. Kernel headers are installed at run time (build-in-container.sh)
# so one image serves every kernel version.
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
      file dwarves && \
    rm -rf /var/lib/apt/lists/*
