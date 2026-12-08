#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MacUpdate"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
ICON_SRC="$ROOT_DIR/assets/AppIcon-1024.png"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
INSTALL_APP=false
ICONSET_DIR=""

cleanup() {
  if [[ -n "$ICONSET_DIR" && -d "$ICONSET_DIR" ]]; then
    rm -rf "$ICONSET_DIR"
  fi
}
trap cleanup EXIT

for arg in "$@"; do
  case "$arg" in
    --install)
      INSTALL_APP=true
      ;;
    --help|-h)
      echo "Usage: $(basename "$0") [--install]"
      echo "  --install   Install built app bundle to /Applications/$APP_NAME.app"
      echo "  CODESIGN_IDENTITY=<id>  Optional signing identity (defaults to ad-hoc '-')"
      exit 0
      ;;
    *)
      echo "Error: unknown option '$arg'" >&2
      exit 1
      ;;
  esac
done

cd "$ROOT_DIR"

echo "Building $APP_NAME (release)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"

if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: expected binary not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

ICON_PLIST_ENTRY=""
if [[ -f "$ICON_SRC" ]]; then
  echo "Generating AppIcon.icns from $ICON_SRC..."
  ICONSET_DIR="$(mktemp -d "$BUILD_DIR/AppIcon.XXXXXX.iconset")"

  sips -z 16 16     "$ICON_SRC" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
  sips -z 32 32     "$ICON_SRC" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
  sips -z 32 32     "$ICON_SRC" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
  sips -z 64 64     "$ICON_SRC" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
  sips -z 128 128   "$ICON_SRC" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
  sips -z 256 256   "$ICON_SRC" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "$ICON_SRC" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
  sips -z 512 512   "$ICON_SRC" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "$ICON_SRC" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
  sips -z 1024 1024 "$ICON_SRC" --out "$ICONSET_DIR/icon_512x512@2x.png" >/dev/null

  iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
  rm -rf "$ICONSET_DIR"
  ICONSET_DIR=""
  ICON_PLIST_ENTRY=$'  <key>CFBundleIconFile</key>\n  <string>AppIcon</string>'
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>MacUpdate</string>
${ICON_PLIST_ENTRY}
  <key>CFBundleIdentifier</key>
  <string>io.github.devttyac.mac-update</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>MacUpdate</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

echo "Signing $APP_BUNDLE (identity: $CODESIGN_IDENTITY)..."
codesign --force --sign "$CODESIGN_IDENTITY" "$APP_BUNDLE"
codesign --verify --strict "$APP_BUNDLE"

echo "Built: $APP_BUNDLE"

if [[ "$INSTALL_APP" == true ]]; then
  if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    echo "Note: $APP_NAME is currently running; restart it after install."
  fi
  echo "Installing to /Applications/$APP_NAME.app..."
  rm -rf "/Applications/$APP_NAME.app"
  ditto "$APP_BUNDLE" "/Applications/$APP_NAME.app"
  echo "Installed: /Applications/$APP_NAME.app"
fi
