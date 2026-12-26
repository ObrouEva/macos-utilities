#!/bin/sh
# Uses the preview of dist/SORT.app, or of the application given, at random:
# tools/test-stress.sh [seeds] [actions] [application]
# Three copies run at a time, each in a throwaway home folder. Nothing is approved.
cd "$(dirname "$0")/.."
mkdir -p .build
if [ Tests/app/stress.swift -nt .build/stress ]; then swiftc -swift-version 5 Tests/app/stress.swift -o .build/stress || exit 1; fi
app="${3:-$PWD/dist/SORT.app}"
seq 1 "${1:-24}" | xargs -P 3 -I{} "$PWD/.build/stress" "$app" {} "${2:-60}"
status=$?
[ $status = 0 ] && echo "stress: all ok" || echo "stress: FAILED"
exit $status
