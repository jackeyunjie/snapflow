#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
VERSION="${1:-0.3.0-beta.8}"
APP_NAME="SnapFlow.app"
DMG="$ROOT/dist/SnapFlow-$VERSION.dmg"
STAGE="$ROOT/Artifacts/dmg-root"
MOUNT="$ROOT/Artifacts/dmg-mount"

"$ROOT/scripts/build-app.sh" release
rm -rf "$STAGE" "$MOUNT"
mkdir -p "$STAGE" "$MOUNT"
cp -R "$ROOT/dist/$APP_NAME" "$STAGE/$APP_NAME"
cp "$ROOT/Resources/BETA-README.txt" "$STAGE/先读我.txt"
ln -s /Applications "$STAGE/Applications"
codesign --verify --deep --strict "$STAGE/$APP_NAME"
hdiutil create \
  -volname "SnapFlow $VERSION" \
  -fs HFS+ \
  -format UDZO \
  -imagekey zlib-level=9 \
  -srcfolder "$STAGE" \
  -ov "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null
(cd "$ROOT/dist" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
printf 'DMG: %s\n' "$DMG"
cat "$DMG.sha256"
