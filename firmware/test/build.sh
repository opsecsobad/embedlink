#!/usr/bin/env bash
# Build the optimized (dev) firmware: Bruce fork branch `embedlink-dev` = firmware/patches + test/patches.
# Output goes to test/webflasher/ (its own web flasher page + merged image), never to the main webflasher/.
#   test/build.sh            build + merge + size check
#   test/build.sh --no-build only merge/copy the last build
#   test/build.sh --export   also re-export test/patches from the fork (after committing on embedlink-dev)
# Never flashes anything.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
BRUCE="$HERE/bruce"
TEST="$HERE/test"

branch="$(git -C "$BRUCE" rev-parse --abbrev-ref HEAD)"
if [[ "$branch" != "embedlink-dev" ]]; then
  echo "error: firmware/bruce is on '$branch'; check out embedlink-dev first (see test/README.md)" >&2
  exit 1
fi

if [[ " $* " == *" --export "* ]]; then
  rm -f "$TEST"/patches/*.patch
  git -C "$BRUCE" format-patch -q embedlink..embedlink-dev -o "$TEST/patches"
  ls "$TEST/patches"
fi

mkdir -p "$TEST/webflasher"
cp "$HERE/webflasher/index.html" "$TEST/webflasher/index.html"
args=()
[[ " $* " == *" --no-build "* ]] && args+=(--no-build)
EL_WEB_DIR="$TEST/webflasher" \
EL_BIN_NAME="Bruce-EmbedLink-dev-lilygo-t-embed-cc1101.bin" \
EL_MANIFEST_NAME="Bruce + EmbedLink DEV (optimized, T-Embed CC1101)" \
  "$HERE/tools/build.sh" "${args[@]}"

# App-only image for updates: flashed at 0x10000 it leaves NVS alone, so Bluetooth pairings survive.
# (The merged image above starts at 0x0 and fills NVS at 0x9000 with 0xFF: every phone must re-pair after it.)
cp "$HERE/bruce/.pio/build/lilygo-t-embed-cc1101/firmware.bin" "$TEST/webflasher/firmware/Bruce-EmbedLink-dev-app-0x10000.bin"
echo "app-only: $TEST/webflasher/firmware/Bruce-EmbedLink-dev-app-0x10000.bin (flash at 0x10000, keeps pairings)"

# Keep every ELF by its SHA-256 prefix (the hash a coredump records), so crash dumps from any build flashed
# during testing can be decoded later: esp-coredump info_corefile -c core.bin test/elf/<sha12>.elf
mkdir -p "$TEST/elf"
ELF="$HERE/bruce/.pio/build/lilygo-t-embed-cc1101/firmware.elf"
cp "$ELF" "$TEST/elf/$(sha256sum "$ELF" | cut -c1-12).elf"
echo "elf: $TEST/elf/$(sha256sum "$ELF" | cut -c1-12).elf"

# Web flasher: three parts instead of the merged image, so "install without erase" skips NVS (0x9000-0xFFFF)
# and keeps Bluetooth bonds (no re-pairing the iPhone after an update) as well as LittleFS.
B="$HERE/bruce/.pio/build/lilygo-t-embed-cc1101"
cp "$B/bootloader.bin" "$TEST/webflasher/firmware/bootloader.bin"
cp "$B/partitions.bin" "$TEST/webflasher/firmware/partitions.bin"
python3 - "$TEST/webflasher/manifest.json" <<'PY'
import json, sys
p = sys.argv[1]; m = json.load(open(p))
m["builds"][0]["parts"] = [
    {"path": "firmware/bootloader.bin", "offset": 0},
    {"path": "firmware/partitions.bin", "offset": 0x8000},
    {"path": "firmware/Bruce-EmbedLink-dev-app-0x10000.bin", "offset": 0x10000},
]
json.dump(m, open(p, "w"), indent=2); open(p, "a").write("\n")
PY
sed -i 's#Updating an existing EmbedLink install: leave erase unchecked to keep LittleFS.#Updating an existing EmbedLink install: leave erase unchecked to keep LittleFS <b>and your iPhone pairing</b> (this dev page writes bootloader, partition table and app separately and never touches NVS).#' "$TEST/webflasher/index.html"
echo "web flasher: 3 parts (bootloader 0x0, partitions 0x8000, app 0x10000), NVS untouched"
