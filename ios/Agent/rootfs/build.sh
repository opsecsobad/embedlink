#!/bin/bash
# Builds the Agent's Debian rootfs: LinuxKit's Debian edition (vendor setup.sh) + the EmbedLink agent layer
# (Claude Code preinstalled, lilygo CLI, /home/agent). Needs Docker on arm64 Linux (GitHub ubuntu-24.04-arm).
#
#   ios/Agent/rootfs/build.sh <linuxkit checkout> out/agent-rootfs.tar.gz
set -euo pipefail
vendor=$(realpath "$1")
out=$(realpath -m "${2:-agent-rootfs.tar.gz}")
here=$(cd "$(dirname "$0")" && pwd)
bundle=$(cd "$here/../overlay/RootfsPatch.bundle" && pwd)
version=$(python3 -c "import plistlib,sys;print(plistlib.load(open(sys.argv[1],'rb'))['version'])" "$bundle/manifest.plist")
name=embedlink-rootfs-$$
work=$(mktemp -d)
trap 'docker rm -f "$name" >/dev/null 2>&1 || true; sudo rm -rf "$work"' EXIT

docker run --name "$name" --platform linux/arm64 \
    -e OVERLAY_VERSION="$version" \
    -v "$vendor/scripts/debian-rootfs/setup.sh:/linuxkit-setup.sh:ro" \
    -v "$vendor/app/RootfsPatch.bundle/files:/linuxkit-overlay:ro" \
    -v "$here/agent-setup.sh:/agent-setup.sh:ro" \
    -v "$bundle/files:/agent-overlay:ro" \
    "${DEBIAN_IMAGE:-debian:trixie-slim}" bash -c 'bash /linuxkit-setup.sh && bash /agent-setup.sh'

mkdir -p "$work/root"
docker export "$name" | sudo tar -xp --numeric-owner -C "$work/root"
sudo rm -f "$work/root/.dockerenv" "$work/root/linuxkit-setup.sh" "$work/root/agent-setup.sh"
sudo rmdir "$work/root/linuxkit-overlay" "$work/root/agent-overlay" 2>/dev/null || true
printf '127.0.0.1\tlocalhost\n127.0.1.1\tembedlink\n::1\t\tlocalhost ip6-localhost ip6-loopback\n' | sudo tee "$work/root/etc/hosts" >/dev/null
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' | sudo tee "$work/root/etc/resolv.conf" >/dev/null

# Sanity checks.
file -L "$work/root/usr/bin/bash" | grep -q 'ARM aarch64'
test -e "$work/root/usr/sbin/init"
test -x "$work/root/usr/local/bin/embedlink-agentd"
test -x "$work/root/usr/local/bin/embedlink-init"
test -x "$work/root/usr/local/bin/lilygo"
# claude is an absolute symlink into ~/.local/share/claude/versions: resolve it inside the rootfs.
claude_target=$(readlink "$work/root/home/agent/.local/bin/claude")
test -x "$work/root$claude_target"
grep -q '^root:[^:]*:0:0:[^:]*:/home/agent:' "$work/root/etc/passwd"

mkdir -p "$(dirname "$out")"
sudo tar --numeric-owner -czf "$out" -C "$work/root" .
sudo chown "$(id -u):$(id -g)" "$out"
ls -lh "$out"
sha256sum "$out"
