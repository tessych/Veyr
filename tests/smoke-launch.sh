#!/usr/bin/env bash
# Only called with the isolated temporary source tree created by run-offline.sh.
set -euo pipefail
cfg="$(realpath app/shell.qml)"
log="$(mktemp -p "$XDG_RUNTIME_DIR" launch.XXXXXXXX)"
./launch >"$log" 2>&1 &
pid=$!
cleanup() {
    if kill -0 "$pid" 2>/dev/null; then
        qs kill -p "$cfg" >/dev/null 2>&1 || kill "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || :
    fi
}
trap cleanup EXIT
for _ in {1..100}; do
    if grep -q 'Configuration Loaded' "$log"; then break; fi
    kill -0 "$pid" 2>/dev/null || { cat "$log"; exit 1; }
    sleep .1
done
grep -q 'Configuration Loaded' "$log" || { cat "$log"; exit 1; }
[[ "$(qs ipc -p "$cfg" call duxStandalone activatePlayer)" == "dux-visible" ]]
./launch
kill -0 "$pid"
if grep -E 'ReferenceError|TypeError|Failed to load|unknown type' "$log"; then exit 1; fi
echo 'PASS: unmodified player launcher, private D-Bus, activation and second launch'
