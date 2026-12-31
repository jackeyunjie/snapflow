#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CONFIG="${1:-release}"
if [[ -z "${SDKROOT:-}" ]]; then
  CLT_BASE="$(xcode-select -p 2>/dev/null || echo /Library/Developer/CommandLineTools)"
  CLT_SDK_DIR="$CLT_BASE/SDKs"
  if [[ -d "$CLT_SDK_DIR/MacOSX26.5.sdk" && -L "$CLT_SDK_DIR/MacOSX.sdk" ]] && readlink "$CLT_SDK_DIR/MacOSX.sdk" | grep -q "27\."; then
    export SDKROOT="$CLT_SDK_DIR/MacOSX26.5.sdk"
    echo "Using fallback SDKROOT=$SDKROOT (MacOSX.sdk points to 27.x)" >&2
  fi
fi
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
