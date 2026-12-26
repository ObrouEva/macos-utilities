#!/bin/sh
# Runs the core tests, in throwaway folders. Without Xcode, the Testing
# framework of the Command Line Tools has to be pointed at.
set -e
cd "$(dirname "$0")/.."
tools="$(xcode-select -p)/Library/Developer"
if [ -d "$tools/Frameworks/Testing.framework" ]; then
    exec swift test --scratch-path .build/tests -Xswiftc -F -Xswiftc "$tools/Frameworks" \
        -Xlinker -F -Xlinker "$tools/Frameworks" \
        -Xlinker -rpath -Xlinker "$tools/usr/lib" "$@"
fi
exec swift test --scratch-path .build/tests "$@"
