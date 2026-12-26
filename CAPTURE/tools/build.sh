#!/bin/sh
# Builds dist/CAPTURE.app, signed for this Mac only.
set -e
cd "$(dirname "$0")/.."
swift build -c release --product Capture
app=dist/CAPTURE.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Capture" "$app/Contents/MacOS/Capture"
cp app/Info.plist "$app/Contents/Info.plist"
cp app/icon.icns "$app/Contents/Resources/icon.icns"
strip -x "$app/Contents/MacOS/Capture"
codesign --force --sign - --options runtime "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
