#!/bin/sh
# Runs the core tests: one build, then the suites side by side. Name suites to
# run only those. Without Xcode, the Testing framework of the Command Line
# Tools has to be pointed at.
set -e
cd "$(dirname "$0")/.."
tools="$(xcode-select -p)/Library/Developer"
set -- "${@:-}"
[ -n "$1" ] || set -- ContentTests DuplicateTests SidebarTests ListTests RemovalTests SecretTests MonitorTests ScaleTests HandoutTests CombinedTests ComposerTests
run() {
    if [ -d "$tools/Frameworks/Testing.framework" ]; then
        swift "$@" --scratch-path .build/tests -Xswiftc -F -Xswiftc "$tools/Frameworks" \
            -Xlinker -F -Xlinker "$tools/Frameworks" -Xlinker -rpath -Xlinker "$tools/usr/lib"
    else
        swift "$@" --scratch-path .build/tests
    fi
}
run build --build-tests
logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT
for suite in "$@"; do
    ( if run test --skip-build --ignore-lock --filter "$suite" >"$logs/$suite" 2>&1; then echo passed; else echo FAILED; fi >"$logs/$suite.result" ) &
done
wait
status=0
for suite in "$@"; do
    echo "$suite: $(cat "$logs/$suite.result") — $(grep -E 'Test run with' "$logs/$suite" | sed 's/^[^T]*//')"
    grep -E '^[0-9,]+ (items|mega)' "$logs/$suite" || true
    # A suite that found no tests proves nothing.
    if ! grep -q passed "$logs/$suite.result" || grep -q 'with 0 tests' "$logs/$suite"; then
        status=1; grep -E 'recorded an issue|error:|Fatal|↳' "$logs/$suite" | cut -c1-500 || true
    fi
done
exit $status
