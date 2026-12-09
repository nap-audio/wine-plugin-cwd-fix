#!/bin/sh
# Install what the tests need in a fresh container (run as root). Shared by
# CI and tests/containers.sh so both set up the same way. shellcheck is
# required on x86_64; on other architectures it may be missing (Arch Linux
# ARM does not package it), and the caller then skips lint explicitly.
set -eu
arch=$(uname -m)
if command -v apt-get >/dev/null; then
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
        make git shellcheck desktop-file-utils >/dev/null
elif command -v dnf >/dev/null; then
    dnf install -y -q make git-core ShellCheck desktop-file-utils findutils util-linux shadow-utils >/dev/null
elif command -v pacman >/dev/null; then
    # Full upgrade: a partial -Sy on an older image breaks on Arch.
    pacman -Syu --noconfirm --needed make git desktop-file-utils >/dev/null
    if ! pacman -S --noconfirm --needed shellcheck >/dev/null 2>&1; then
        [ "$arch" != x86_64 ] || { echo "ci-deps: shellcheck could not be installed on x86_64" >&2; exit 1; }
        echo "ci-deps: shellcheck is not packaged for $arch; lint will be skipped there"
    fi
else
    echo "ci-deps: unknown package manager" >&2
    exit 1
fi
