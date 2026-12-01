#!/bin/bash
# Builds build/NoDoze.app (menu bar app). Needs Xcode or the Command Line Tools; macOS 13+.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/NoDoze.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/plugin"

swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos13.0" \
  app/NoDoze.swift -o "$APP/Contents/MacOS/NoDoze"

cp skills/nodoze/nodoze.sh assets/AppIcon.icns "$APP/Contents/Resources/"
cp -R .claude-plugin hooks skills assets README.md "$APP/Contents/Resources/plugin/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>NoDoze</string>
  <key>CFBundleIdentifier</key><string>local.nodoze</string>
  <key>CFBundleExecutable</key><string>NoDoze</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1
echo "Built $APP"
