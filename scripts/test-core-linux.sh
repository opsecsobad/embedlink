#!/usr/bin/env bash
# Build + test EmbedLinkCore on Linux with a user-local Swift toolchain (no root, no system install).
#
# Toolchain: official swift.org release tarball (signature checked) unpacked to ~/.cache/embedlink-swift.
#   curl -LO https://download.swift.org/swift-6.2.3-release/ubuntu2404/swift-6.2.3-RELEASE/swift-6.2.3-RELEASE-ubuntu24.04.tar.gz{,.sig}
# On Arch-like distros two compat symlinks are needed (see env.sh in that folder):
#   libncurses.so.6 -> /usr/lib/libncursesw.so.6, libxml2.so.2 -> /usr/lib/libxml2.so.16
# Alternative: docker run --rm -v "$PWD":/src -w /src/EmbedLinkCore swift:6.2 swift test
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
if ! command -v swift >/dev/null 2>&1; then
  # shellcheck disable=SC1091
  . "$HOME/.cache/embedlink-swift/env.sh"
fi
cd "$here/EmbedLinkCore"
swift build 2>&1 | grep -v "no version information available" || true
swift test 2>&1 | grep -v "no version information available"
