#!/bin/sh
# Puts dist/SORT.app in ~/Applications. An update has to be the same
# application to macOS as the one it replaces, or its permissions would be lost.
set -e
cd "$(dirname "$0")/.."
new=dist/SORT.app
app="$HOME/Applications/SORT.app"
if pgrep -f "^$app/Contents/MacOS/Sort" >/dev/null; then echo "Quit SORT first."; exit 1; fi
codesign --verify --strict "$new"
if [ -e "$app" ]; then
    known="$(codesign -d -r- "$app" 2>/dev/null | sed -n 's/^#* *designated => //p')"
    case "$known" in
        cdhash*) echo "The installed SORT has no lasting identity: macOS will ask for folder access once more." ;;
        *) codesign --verify --strict -R="$known" "$new" || { echo "Signed differently from the installed SORT. Nothing was changed."; exit 1; } ;;
    esac
fi
mkdir -p "$HOME/Applications"
rm -rf "$app.new"
ditto "$new" "$app.new"
rm -rf "$app"
mv "$app.new" "$app"
codesign --verify --strict "$app"
echo "$app"
