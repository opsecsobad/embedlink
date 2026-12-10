#!/bin/bash
# macOS (Xcode) only. Fetches LinuxKit at the pinned ref (Agent/vendor.env) into Agent/vendor/ios-linuxkit and builds
# its runtime as static libraries for iPhone (arm64) into Agent/build/linuxkit/lib:
#   libish.a libish_emu.a libfakefs.a (Meson: kernel, AArch64 interpreter, fake fs)
#   libiSHApp.a (LinuxKit's app layer: boot, terminal view controller, xterm.js bridge, settings)
#   libarchive.a (rootfs import)
# EmbedLink links these and adds the storyboards / terminal assets as resources (see project.yml).
# Needs: Xcode, meson, ninja (brew install meson ninja).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck disable=SC1091
. "$here/vendor.env"
vendor=$here/vendor/ios-linuxkit
out=$here/build/linuxkit

if [ ! -d "$vendor/.git" ]; then
    git init -q "$vendor"
    git -C "$vendor" remote add origin "$LINUXKIT_REPO"
fi
if [ "$(git -C "$vendor" rev-parse HEAD 2>/dev/null)" != "$LINUXKIT_REF" ]; then
    git -C "$vendor" fetch -q --depth 1 origin "$LINUXKIT_REF"
    git -C "$vendor" checkout -q --force FETCH_HEAD
fi
git -C "$vendor" submodule update -q --init --depth 1 deps/libarchive

if [ "$(cat "$out/lib/.ref" 2>/dev/null)" = "$LINUXKIT_REF" ] && [ -f "$out/lib/libiSHApp.a" ] && [ -z "${FORCE:-}" ]; then
    echo "LinuxKit libraries for $LINUXKIT_REF are up to date (FORCE=1 rebuilds)"
    exit 0
fi

common=(
    -configuration Release -sdk iphoneos
    ARCHS=arm64 ONLY_ACTIVE_ARCH=NO
    IPHONEOS_DEPLOYMENT_TARGET=15.0
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
    SYMROOT="$out/sym" OBJROOT="$out/obj"
)
log=$out/xcodebuild.log
mkdir -p "$out"
# 1. The runtime (Meson/Ninja). LinuxKit's app target runs app/xcode-build-arm64.sh as a build phase with
#    Xcode's environment; give it the same environment here (SDKROOT + IPHONEOS_DEPLOYMENT_TARGET make the
#    cross clang target iPhoneOS; build-machine tools unset them).
(
    export SRCROOT="$vendor" TARGET_NAME=iSH-ARM64 CONFIGURATION=Release ARCHS=arm64 GUEST_ARCH=arm64
    export SDKROOT="$(xcrun --sdk iphoneos --show-sdk-path)" IPHONEOS_DEPLOYMENT_TARGET=15.0
    export MESON_BUILD_DIR="$out/meson" CONFIGURATION_BUILD_DIR="$out/meson-products"
    export NINJA_TARGETS="libish.a libish_emu.a libfakefs.a" ISH_LOG="" ISH_LOGGER=nslog
    export GCC_PREPROCESSOR_DEFINITIONS="GUEST_ARM64=1 DEBUG=1 USE_XTERM_RENDERER=1"
    /bin/sh "$vendor/app/xcode-build-arm64.sh"
) >"$log" 2>&1 || { grep -E 'error|ERROR' "$log" | head -60; tail -60 "$log"; exit 1; }

# 2. LinuxKit's app layer (boot, terminal VC, settings) with the iSH-ARM64 app's defines (AppARM64.xcconfig).
xcodebuild -project "$vendor/iSH.xcodeproj" -target libiSHApp "${common[@]}" \
    GCC_PREPROCESSOR_DEFINITIONS='GUEST_ARM64=1 DEBUG=1 USE_XTERM_RENDERER=1' \
    build >>"$log" 2>&1 || { grep -E 'error:' "$log" | head -60; tail -40 "$log"; exit 1; }
xcodebuild -project "$vendor/deps/libarchive.xcodeproj" -target libarchive "${common[@]}" \
    build >>"$log" 2>&1 || { grep -E 'error:' "$log" | head -60; tail -40 "$log"; exit 1; }

mkdir -p "$out/lib"
products=$out/sym/Release-iphoneos
for lib in libish libish_emu libfakefs; do
    cp -fL "$out/meson/$lib.a" "$out/lib/$lib.a"
done
cp -fL "$products/libiSHApp.a" "$out/lib/libiSHApp.a"
archive=$(find "$out/sym" -name 'libarchive.a' -o -name 'libarchive*.a' | head -n 1)
test -n "$archive" || { echo 'libarchive.a not found'; find "$out/sym" -name '*.a'; exit 1; }
cp -fL "$archive" "$out/lib/libarchive.a"
echo "$LINUXKIT_REF" >"$out/lib/.ref"
ls -la "$out/lib"
