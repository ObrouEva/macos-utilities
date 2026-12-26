#!/bin/sh
# Puts dist/CLIP.app in ~/Applications. An update has to be the same application to
# macOS as the one it replaces, or its permission would be lost.
set -e
cd "$(dirname "$0")/.."
new=dist/CLIP.app
app="$HOME/Applications/CLIP.app"
if pgrep -f "^$app/Contents/MacOS/Clip" >/dev/null; then echo "Quit CLIP first."; exit 1; fi
codesign --verify --strict "$new"
if [ -e "$app" ]; then
    known="$(codesign -d -r- "$app" 2>/dev/null | sed -n 's/^#* *designated => //p')"
    case "$known" in
        cdhash*) echo "The installed CLIP has no lasting identity. From this version on it has one." ;;
        *) codesign --verify --strict -R="$known" "$new" || { echo "Signed differently from the installed CLIP. Nothing was changed."; exit 1; } ;;
    esac
fi
mkdir -p "$HOME/Applications"
rm -rf "$app.new"
ditto "$new" "$app.new"
rm -rf "$app"
mv "$app.new" "$app"
codesign --verify --strict "$app"
echo "$app"
