#!/bin/sh
# Prepares the data of 1.1.0 for going back to 1.0.0, keeping every capture,
# also those made since the update. 1.0.0 has no completion, so that alone is
# taken out; a full copy, completion included, stays beside the data.
#
#   Quit CAPTURE, run tools/rollback.sh, then put CAPTURE 1.0.0 back.
set -e
cd "${CAPTURE_DATA:-$HOME/Library/Application Support/local.capture.app}"
stop() { echo "$1 Nothing was changed." >&2; exit 1; }
[ -f capture.db ] || stop "There is no capture.db in $PWD."
if [ -n "$(lsof -t capture.db 2>/dev/null)" ]; then stop "Quit CAPTURE first."; fi
[ "$(sqlite3 capture.db 'PRAGMA user_version')" = 2 ] || stop "This data is not from CAPTURE 1.1.0."

rows="SELECT rowid, id, hex(content), created, modified FROM captures ORDER BY rowid; SELECT key, hex(value) FROM meta ORDER BY key;"
before="$(sqlite3 capture.db "$rows" | shasum)"
copy="capture-v2-$(date +%Y%m%d-%H%M%S).db"
[ ! -e "$copy" ] || stop "$copy already exists."
sqlite3 -bail capture.db ".backup $copy"
[ "$(sqlite3 "$copy" 'PRAGMA integrity_check')" = ok ] && [ "$(sqlite3 "$copy" "$rows" | shasum)" = "$before" ] \
    || stop "The copy could not be verified."

sqlite3 -bail capture.db "BEGIN IMMEDIATE; ALTER TABLE captures DROP COLUMN completed; PRAGMA user_version = 1; COMMIT;"
if [ "$(sqlite3 capture.db "$rows" | shasum)" != "$before" ]; then
    echo "The captures differ after the change. The full copy is $PWD/$copy" >&2; exit 1
fi
echo "Ready for CAPTURE 1.0.0, with all $(sqlite3 capture.db 'SELECT count(*) FROM captures') captures."
echo "Full copy, with completion: $PWD/$copy"
