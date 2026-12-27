#!/bin/bash
# Checks the core and builds "Pedal Editor by Mr.Tee.app" in this folder. Needs Xcode.
set -euo pipefail
cd "$(dirname "$0")"
swift run -c release CoreCheck
# For both Apple silicon and Intel
BOTH=(-c release --arch arm64 --arch x86_64)
swift build "${BOTH[@]}" --product PedalEditorNative
BIN="$(swift build "${BOTH[@]}" --show-bin-path)"
APP="Pedal Editor by Mr.Tee.app"; NEW="$(mktemp -d)/$APP"; mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
cp "$BIN/PedalEditorNative" "$NEW/Contents/MacOS/"
cp Fonts/*.ttf Fonts/OFL-*.txt LICENSE THIRD-PARTY-NOTICES.md "$NEW/Contents/Resources/"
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
