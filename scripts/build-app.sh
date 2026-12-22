#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CONFIG="${1:-release}"
if [[ ! -f "$ROOT/Resources/AppIcon.icns" || "$ROOT/Resources/AppIcon.svg" -nt "$ROOT/Resources/AppIcon.icns" ]]; then
  "$ROOT/scripts/make-icon.sh" >/dev/null
fi
swift build -c "$CONFIG"
BIN="$ROOT/.build/$CONFIG/SnapFlow"
APP="$ROOT/dist/SnapFlow.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SnapFlow"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
RESOURCE_BUNDLE="$ROOT/.build/$CONFIG/SnapFlow_SnapFlow.bundle"
if [[ -d "$RESOURCE_BUNDLE" ]]; then
  cp -R "$RESOURCE_BUNDLE" "$APP/Contents/Resources/"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --deep --sign "${SNAPFLOW_SIGN_IDENTITY:--}" "$APP" >/dev/null
printf '%s\n' "$APP"
