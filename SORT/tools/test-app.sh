#!/bin/sh
# Drives dist/SORT.app in a throwaway home folder: its own Downloads, Desktop
# and Documents, never yours. The terminal needs Accessibility permission.
# Leave the keyboard and mouse alone while it runs. Quit an installed SORT first.
set -e
cd "$(dirname "$0")/.."
mkdir -p .build
if [ Tests/app/drive.swift -nt .build/drive ]; then swiftc -swift-version 5 Tests/app/drive.swift -o .build/drive; fi
exec "$PWD/.build/drive" "$PWD/dist/SORT.app"
