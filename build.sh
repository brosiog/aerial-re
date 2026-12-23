#!/bin/bash
# Build AerialLite.app: compile main.swift, bundle, ad-hoc sign.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/AerialLite.app
BIN="$APP/Contents/MacOS/AerialLite"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O \
  -framework AppKit -framework AVFoundation -framework CoreGraphics \
  -o "$BIN" Sources/AerialLite/main.swift

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>AerialLite</string>
  <key>CFBundleIdentifier</key><string>com.aerial.lite</string>
  <key>CFBundleName</key><string>AerialLite</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "built: $APP"