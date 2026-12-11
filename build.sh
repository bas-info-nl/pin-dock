#!/bin/bash
# Builds PinDock.app next to this script. Needs the Xcode Command Line Tools
# (install with: xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

APP="PinDock.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

# Pin the deployment target: some toolchains default to a macOS newer than
# the one running, which makes the app refuse to launch. Keep in sync with
# LSMinimumSystemVersion below.
swiftc -O PinDock.swift \
  -target "$(uname -m)-apple-macos11.0" \
  -framework Cocoa -framework ServiceManagement \
  -o "$APP/Contents/MacOS/PinDock"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>PinDock</string>
  <key>CFBundleIdentifier</key><string>local.pindock.PinDock</string>
  <key>CFBundleName</key><string>PinDock</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

# Ad-hoc signature so macOS can remember the Accessibility grant.
codesign --force --sign - "$APP"

echo "Built $(pwd)/$APP"
echo "Move it to /Applications, open it, and allow it under Accessibility."
