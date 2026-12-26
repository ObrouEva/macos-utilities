#!/bin/sh
# Builds dist/SORT.app, signed for this Mac only. Run tools/identity.sh once
# before, or macOS asks for folder access again after every update.
set -e
cd "$(dirname "$0")/.."
swift build -c release --product Sort
app=dist/SORT.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Sort" "$app/Contents/MacOS/Sort"
cp app/Info.plist "$app/Contents/Info.plist"
cp app/icon.icns "$app/Contents/Resources/icon.icns"
strip -x "$app/Contents/MacOS/Sort"

keychain="$HOME/Library/Keychains/local.sort.signing.keychain-db"
if [ -e "$keychain" ]; then
    security unlock-keychain -p "$(security find-generic-password -s local.sort.signing -w)" "$keychain"
    # codesign only looks in the search list, so the keychain is there while it signs.
    eval "set -- $(security list-keychains -d user | tr '\n' ' ')"
    trap 'security list-keychains -d user -s "$@"; security lock-keychain "$keychain"' EXIT
    security list-keychains -d user -s "$@" "$keychain"
    codesign --force --sign "SORT local signing" --options runtime "$app"
else
    echo "No signing identity: macOS will ask for folder access again after this build. See tools/identity.sh."
    codesign --force --sign - --options runtime "$app"
fi
codesign --verify --strict "$app"
echo "$PWD/$app"
