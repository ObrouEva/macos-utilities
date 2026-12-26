#!/bin/sh
# Proves that the app tests leave nothing behind when they are ended half-way: by
# Ctrl-C, by being ended, and by Force Quit. Each time a run opens a drop window, a service,
# and windows in Terminal, TextEdit and Finder. An installed CLIP is not involved and goes on.
cd "$(dirname "$0")/.."
mkdir -p .build
if [ Tests/app/drive.swift -nt .build/drive ]; then swiftc -O Tests/app/drive.swift -o .build/drive || exit 1; fi
log="$(mktemp)"; trap 'rm -f "$log"; [ -z "$pid" ] || kill "$pid" 2>/dev/null' EXIT; trap 'exit 130' INT TERM HUP
# In a fixed order, and without starting an app by asking. An app that ran before must still run.
windows() { for a in Terminal TextEdit Finder; do if pgrep -x "$a" >/dev/null; then echo "$a: $(osascript -e "tell application \"$a\" to get id of every window" | tr -d ' ' | tr ',' '\n' | sort | tr '\n' ' ')"; fi; done; }
# Without looking at names or folders: whatever runs from this driver.
helpers() { pgrep -f "$PWD/.build/drive" | sort; }
status=0
check() { if [ -z "$2" ]; then echo "  ok    $1"; else echo "  FAIL  $1: $2"; status=1; fi; }
for how in INT TERM KILL; do
    echo "ended by $how"; before="$(windows)"; ran="$(helpers)"
    "$PWD/.build/drive" "$PWD/dist/CLIP.app" leave >"$log" 2>&1 & pid=$!
    n=0; until grep -q READY "$log"; do n=$((n+1)); if [ $n -gt 120 ] || ! kill -0 $pid 2>/dev/null; then cat "$log"; echo "  FAIL  the run did not get ready"; exit 1; fi; sleep 0.5; done
    folder="$(getconf DARWIN_USER_TEMP_DIR)clip-drive-$pid"
    [ -d "$folder" ] && [ -s "$folder/apps/reader" ] && [ "$(windows)" != "$before" ] && launchctl list | grep -q "local.clip.test.$pid" || { echo "  FAIL  nothing was open, so this proves nothing"; status=1; }
    reader="$(cut -d' ' -f1 "$folder/apps/reader")"
    kill -$how $pid; wait $pid 2>/dev/null
    n=0; while [ -d "$folder" ] && [ $n -lt 60 ]; do n=$((n+1)); sleep 0.5; done; sleep 1
    check "files" "$(ls -d "$folder" 2>/dev/null)"
    check "programs" "$(ps -axEww -o pid=,command= | grep "clip-drive-$pid" | grep -v grep | cut -c1-120; ps -o pid=,comm= -p "$reader"; [ "$(helpers)" = "$ran" ] || helpers)"
    check "service" "$(launchctl list | grep "local.clip.test.$pid")"
    after="$(windows)"; check "windows" "$([ "$after" = "$before" ] || printf 'before %s, after %s' "$before" "$after")"
    pid=""
done
exit $status
