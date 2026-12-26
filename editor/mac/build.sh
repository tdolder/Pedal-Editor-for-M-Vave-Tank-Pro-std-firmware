#!/bin/bash
# Builds "Pedal Editor by Mr.Tee.app" in this folder. Needs the Command Line Tools from Apple (swiftc).
set -euo pipefail
cd "$(dirname "$0")"
APP="Pedal Editor by Mr.Tee.app"; NEW="$(mktemp -d)/$APP"; mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
PARTS="$(mktemp -d)"   # one app for Apple silicon and Intel
for cpu in arm64 x86_64; do swiftc -O -swift-version 5 -target "$cpu-apple-macos13.0" -o "$PARTS/$cpu" main.swift; done
lipo -create "$PARTS/arm64" "$PARTS/x86_64" -output "$NEW/Contents/MacOS/TankProEditor"
cp tank-pro-editor.html bridge.js lang.json "$NEW/Contents/Resources/"
SET="$(mktemp -d)/icon.iconset"; mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s icon.png --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) icon.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$NEW/Contents/Resources/icon.icns"
cp Info.plist "$NEW/Contents/Info.plist"; plutil -lint "$NEW/Contents/Info.plist"
codesign --force --sign - "$NEW"; codesign --verify --strict "$NEW"
[ -e "$APP" ] && mv "$APP" "$(mktemp -d)/"
mv "$NEW" "$APP"; echo "Done: $PWD/$APP"
