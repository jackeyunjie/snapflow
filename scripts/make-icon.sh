#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
ICONSET="$ROOT/Artifacts/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
PNG="$ROOT/Artifacts/AppIcon-1024.png"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
if [[ -x "$CHROME" ]]; then
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars \
    --screenshot="$PNG" --window-size=1024,1024 --default-background-color=00000000 \
    "file://$ROOT/Resources/AppIcon.svg" >/dev/null 2>&1
else
  sips -s format png "$ROOT/Resources/AppIcon.svg" --out "$PNG" >/dev/null
fi
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$PNG" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$PNG" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
printf '%s\n' "$ROOT/Resources/AppIcon.icns"
