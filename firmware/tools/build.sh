#!/usr/bin/env bash
# Build Bruce + EmbedLink for the T-Embed CC1101 and stage it for the web flasher.
#   tools/build.sh            build + merge + copy into webflasher/firmware/
#   tools/build.sh --no-build only merge/copy the last build
#   tools/build.sh --serve    also serve webflasher/ on http://localhost:8000
# Env overrides (used by test/build.sh): EL_WEB_DIR (output folder), EL_BIN_NAME (merged image name),
# EL_APP_NAME (app-only image name), EL_MANIFEST_NAME (name shown by the web flasher).
# Never flashes anything.
set -euo pipefail

ENV=lilygo-t-embed-cc1101
HERE="$(cd "$(dirname "$0")/.." && pwd)"
BRUCE="$HERE/bruce"
PIO="$HERE/.venv/bin/pio"
WEB="${EL_WEB_DIR:-$HERE/webflasher}"
BUILD="$BRUCE/.pio/build/$ENV"
OUT_NAME="${EL_BIN_NAME:-Bruce-EmbedLink-$ENV.bin}"
APP_NAME="${EL_APP_NAME:-Bruce-EmbedLink-$ENV-app-0x10000.bin}"

if [[ ! -x "$PIO" ]]; then
  python3 -m venv "$HERE/.venv"
  "$HERE/.venv/bin/pip" install -q platformio
fi

if [[ "${1:-}" != "--no-build" ]]; then
  (cd "$BRUCE" && "$PIO" run -e "$ENV")
fi

# Bruce's post:build.py already merges bootloader + partitions + app into
# Bruce-<env>.bin (bootloader at 0x0 on the S3). Fall back to esptool merge_bin.
MERGED="$BRUCE/Bruce-$ENV.bin"
if [[ ! -f "$MERGED" || "$MERGED" -ot "$BUILD/firmware.bin" ]]; then
  ESPTOOL_DIR="$(ls -d "$HOME"/.platformio/packages/tool-esptoolpy* | head -1)"
  "$HERE/.venv/bin/python" "$ESPTOOL_DIR/esptool.py" --chip esp32s3 merge_bin -o "$MERGED" \
    --flash_mode dio --flash_size 16MB \
    0x0 "$BUILD/bootloader.bin" 0x8000 "$BUILD/partitions.bin" 0x10000 "$BUILD/firmware.bin"
fi

# Size check against the env's app partition: factory (up to v0.13) or ota_0 (v0.14+, two slots for updates
# from the iPhone).
CSV_NAME="$(grep -E '^board_build.partitions' "$BRUCE/boards/$ENV/$ENV.ini" | tail -1 | sed 's/.*= *//')"
APP_PART=$(( $(awk -F, '$1 ~ /^ *(factory|ota_0)/ {gsub(/ /,"",$5); print $5; exit}' "$BRUCE/$CSV_NAME") ))
APP_SIZE=$(stat -c %s "$BUILD/firmware.bin")
if (( APP_PART == 0 )); then echo "error: no factory/ota_0 partition in $CSV_NAME" >&2; exit 1; fi
if (( APP_SIZE > APP_PART )); then
  echo "error: firmware.bin ($APP_SIZE B) exceeds the app partition ($APP_PART B) in $CSV_NAME" >&2
  exit 1
fi
# The merged image must carry this build's partition table.
if ! cmp -s <(dd if="$MERGED" bs=1 skip=$((0x8000)) count=$(stat -c %s "$BUILD/partitions.bin") 2>/dev/null) "$BUILD/partitions.bin"; then
  echo "error: merged image does not contain the current partitions.bin" >&2
  exit 1
fi

mkdir -p "$WEB/firmware"
cp "$MERGED" "$WEB/firmware/$OUT_NAME"
# The web flasher writes bootloader, partition table and app as three parts instead of the merged image: the
# merged image also fills NVS (0x9000) with 0xFF, which deletes every Bluetooth bond (the iPhone would have to
# be paired again after each update). Three parts leave NVS alone; with "erase" ticked it is a clean install.
# The merged image stays for esptool (flash at 0x0) and the release; the app-only image updates at 0x10000.
cp "$BUILD/bootloader.bin" "$WEB/firmware/bootloader.bin"
cp "$BUILD/partitions.bin" "$WEB/firmware/partitions.bin"
cp "$BUILD/firmware.bin" "$WEB/firmware/$APP_NAME"
# v0.14: with two app slots, otadata (0xE000) says which one boots. After an update from the iPhone it may point
# at ota_1, so anything that writes the app at 0x10000 (ota_0) also writes this blank otadata: ota_0 boots.
OTADATA_NAME="otadata-blank-0xE000.bin"
if grep -qE '^ *otadata' "$BRUCE/$CSV_NAME"; then
  head -c 8192 /dev/zero | tr '\0' '\377' > "$WEB/firmware/$OTADATA_NAME"
  OTADATA_PART="
        { \"path\": \"firmware/$OTADATA_NAME\", \"offset\": 57344 },"
else
  rm -f "$WEB/firmware/$OTADATA_NAME"
  OTADATA_PART=""
fi

VERSION="$(cd "$BRUCE" && git describe --tags --always 2>/dev/null || echo dev)+embedlink-$(cd "$BRUCE" && git rev-parse --short HEAD)"
cat > "$WEB/manifest.json" <<JSON
{
  "name": "${EL_MANIFEST_NAME:-Bruce + EmbedLink (T-Embed CC1101)}",
  "version": "$VERSION",
  "new_install_prompt_erase": true,
  "builds": [
    {
      "chipFamily": "ESP32-S3",
      "parts": [
        { "path": "firmware/bootloader.bin", "offset": 0 },
        { "path": "firmware/partitions.bin", "offset": 32768 },$OTADATA_PART
        { "path": "firmware/$APP_NAME", "offset": 65536 }
      ]
    }
  ]
}
JSON

echo "app: $APP_SIZE bytes of $APP_PART ($((APP_SIZE * 100 / APP_PART))% of the app partition, $CSV_NAME)"
echo "merged: $WEB/firmware/$OUT_NAME ($(stat -c %s "$WEB/firmware/$OUT_NAME") bytes, flash at 0x0)"
echo "app-only: $WEB/firmware/$APP_NAME (flash at 0x10000, keeps Bluetooth pairings and LittleFS)"
[[ -n "$OTADATA_PART" ]] && echo "  together with $WEB/firmware/$OTADATA_NAME at 0xE000 (boots ota_0 again)"
echo "web flasher: 3 parts (bootloader 0x0, partitions 0x8000, app 0x10000), NVS untouched"
echo "manifest: $WEB/manifest.json ($VERSION)"

if [[ "${1:-}" == "--serve" || "${2:-}" == "--serve" ]]; then
  echo "serving http://localhost:8000 (Chrome/Edge)"
  cd "$WEB" && exec python3 -m http.server 8000
fi
