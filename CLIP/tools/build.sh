#!/bin/sh
# Builds dist/CLIP.app, signed for this Mac only. Run tools/identity.sh once before,
# or macOS forgets the Accessibility permission with every update.
set -e
cd "$(dirname "$0")/.."
swift build -c release --product Clip
app=dist/CLIP.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Clip" "$app/Contents/MacOS/Clip"
cp app/Info.plist "$app/Contents/Info.plist"
cp app/icon.icns "$app/Contents/Resources/icon.icns"
strip -x "$app/Contents/MacOS/Clip"

keychain="$HOME/Library/Keychains/local.clip.signing.keychain-db"
if [ -e "$keychain" ]; then
    security unlock-keychain -p "$(security find-generic-password -s local.clip.signing -w)" "$keychain"
    # codesign only looks in the search list, so the keychain is there while it signs.
    eval "set -- $(security list-keychains -d user | tr '\n' ' ')"
    trap 'security list-keychains -d user -s "$@"; security lock-keychain "$keychain"' EXIT
    security list-keychains -d user -s "$@" "$keychain"
    codesign --force --sign "CLIP local signing" --options runtime "$app"
else
    echo "No signing identity: macOS will forget CLIP's Accessibility permission after this build. See tools/identity.sh."
    codesign --force --sign - --options runtime "$app"
fi
codesign --verify --strict "$app"
echo "$PWD/$app"
