#!/usr/bin/env bash
# Build Bruce + EmbedLink for the T-Embed CC1101 and stage it for the web flasher.
#   tools/build.sh            build + merge + copy into webflasher/firmware/
#   tools/build.sh --no-build only merge/copy the last build
#   tools/build.sh --serve    also serve webflasher/ on http://localhost:8000
# Never flashes anything.
set -euo pipefail

ENV=lilygo-t-embed-cc1101
HERE="$(cd "$(dirname "$0")/.." && pwd)"
BRUCE="$HERE/bruce"
PIO="$HERE/.venv/bin/pio"
WEB="$HERE/webflasher"
BUILD="$BRUCE/.pio/build/$ENV"
OUT_NAME="Bruce-EmbedLink-$ENV.bin"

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

mkdir -p "$WEB/firmware"
cp "$MERGED" "$WEB/firmware/$OUT_NAME"

APP_SIZE=$(stat -c %s "$BUILD/firmware.bin")
APP_PART=$((0x470000))
VERSION="$(cd "$BRUCE" && git describe --tags --always 2>/dev/null || echo dev)+embedlink-$(cd "$BRUCE" && git rev-parse --short HEAD)"
cat > "$WEB/manifest.json" <<JSON
{
  "name": "Bruce + EmbedLink (T-Embed CC1101)",
  "version": "$VERSION",
  "new_install_prompt_erase": true,
  "builds": [
    {
      "chipFamily": "ESP32-S3",
      "parts": [{ "path": "firmware/$OUT_NAME", "offset": 0 }]
    }
  ]
}
JSON

echo "app: $APP_SIZE bytes of $APP_PART ($((APP_SIZE * 100 / APP_PART))% of the factory partition)"
echo "merged: $WEB/firmware/$OUT_NAME ($(stat -c %s "$WEB/firmware/$OUT_NAME") bytes)"
echo "manifest: $WEB/manifest.json ($VERSION)"

if [[ "${1:-}" == "--serve" || "${2:-}" == "--serve" ]]; then
  echo "serving http://localhost:8000 (Chrome/Edge)"
  cd "$WEB" && exec python3 -m http.server 8000
fi
