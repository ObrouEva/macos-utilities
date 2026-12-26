#!/bin/sh
# Drives dist/CLIP.app with real key events and drags, on throwaway data and a clipboard
# of its own: the real clipboard is neither read nor changed. Leave the
# keyboard and mouse alone while it runs; it stops if you touch them. The
# terminal needs Accessibility permission. Quit an installed CLIP first.
#
#   tools/test-app.sh                  everything
#   tools/test-app.sh keys privacy     only these parts
#   tools/test-app.sh web              drags into Chrome, with an empty profile
set -e
cd "$(dirname "$0")/.."
mkdir -p .build
if [ Tests/app/drive.swift -nt .build/drive ]; then swiftc -O Tests/app/drive.swift -o .build/drive; fi
exec "$PWD/.build/drive" "$PWD/dist/CLIP.app" "$@"
