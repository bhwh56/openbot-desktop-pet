#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${APP_DIR:-$HOME/Applications/InoriPet.app}"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"

mkdir -p "$MACOS_DIR" "$RES_DIR"

echo "[1/4] Compiling OpenBot Desktop Pet (InoriPet) native macOS binary..."
swiftc -O -swift-version 5 \
  "$PROJECT_DIR/Sources/OpenBotMonitor.swift" \
  "$PROJECT_DIR/Sources/PetConfig.swift" \
  "$PROJECT_DIR/Sources/PetViews.swift" \
  "$PROJECT_DIR/Sources/TerminalWindowView.swift" \
  "$PROJECT_DIR/Sources/AppDelegate.swift" \
  "$PROJECT_DIR/Sources/main.swift" \
  -o "$MACOS_DIR/InoriPet" \
  -framework AppKit \
  -framework SwiftUI \
  -framework Combine \
  -lsqlite3

echo "[2/4] Bundling desktop pet sprite & app icon..."
PET_IMG=""
for candidate in \
  "$PROJECT_DIR/assets/custom_pet.png" \
  "$PROJECT_DIR/assets/inori_pet.png" \
  "$PROJECT_DIR/assets/default_pet.png"; do
  if [ -f "$candidate" ]; then
    PET_IMG="$candidate"
    break
  fi
done

ICON_IMG=""
for candidate in \
  "$PROJECT_DIR/assets/custom_icon.png" \
  "$PROJECT_DIR/assets/inori_icon.png" \
  "$PROJECT_DIR/assets/default_icon.png"; do
  if [ -f "$candidate" ]; then
    ICON_IMG="$candidate"
    break
  fi
done

if [ -z "$PET_IMG" ] || [ -z "$ICON_IMG" ]; then
  echo "Error: Missing pet/icon PNG in assets/. Put custom_pet.png + custom_icon.png or default_pet.png + default_icon.png in assets/." >&2
  exit 1
fi

echo "  Using sprite: $(basename "$PET_IMG")"
echo "  Using icon:   $(basename "$ICON_IMG")"
cp "$PET_IMG" "$RES_DIR/pet.png"
cp "$ICON_IMG" "$RES_DIR/icon.png"

ICONSET_DIR="$PROJECT_DIR/build/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"
for sz in 16 32 64 128 256; do
  sips -z "$sz" "$sz" "$ICON_IMG" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
done
sips -z 32 32   "$ICON_IMG" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
sips -z 64 64   "$ICON_IMG" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
sips -z 256 256 "$ICON_IMG" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns" || true

echo "[3/4] Writing Info.plist..."
cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>InoriPet</string>
  <key>CFBundleDisplayName</key>
  <string>OpenBot Desktop Pet</string>
  <key>CFBundleIdentifier</key>
  <string>com.openbotpet.app</string>
  <key>CFBundleVersion</key>
  <string>1.0.0</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleExecutable</key>
  <string>InoriPet</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

echo "[4/4] Ad-hoc codesigning bundle..."
codesign --force --deep --sign - "$APP_DIR"
echo "Done: $APP_DIR"
