#!/bin/sh
# Drives dist/CAPTURE.app with real key events, on throwaway data. Leave the
# keyboard and mouse alone while it runs; it stops if you touch them. The
# terminal needs Accessibility permission. Quit an installed CAPTURE first to run
# everything; most parts, named one by one, also run beside it.
#
#   tools/test-app.sh                  everything
#   tools/test-app.sh history files    only these parts
set -e
cd "$(dirname "$0")/.."
mkdir -p .build
if [ Tests/app/drive.swift -nt .build/drive ]; then swiftc Tests/app/drive.swift -o .build/drive; fi
exec "$PWD/.build/drive" "$PWD/dist/CAPTURE.app" "$@"
