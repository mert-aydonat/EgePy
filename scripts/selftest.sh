#!/bin/bash
# Runs the in-app end-to-end self-test against the built app.
#   scripts/selftest.sh [extra -key value settings overrides]
set -u
APP="${PYEDITOR_APP:-$HOME/Library/Developer/PyEditor/build/PyEditor.app}"
OUT="$(mktemp -d)/selftest.txt"
PYEDITOR_SELFTEST="$OUT" "$APP/Contents/MacOS/PyEditor" "$@" >/dev/null 2>&1 &
PID=$!
for _ in $(seq 1 200); do
  [ -f "$OUT" ] && break
  kill -0 $PID 2>/dev/null || break
  sleep 1
done
sleep 1
kill $PID 2>/dev/null
if [ ! -f "$OUT" ]; then echo "STATUS: CRASHED (no report)"; exit 1; fi
grep -E '^(STATUS|PASS|FAIL|flood|settings)' "$OUT"
if pgrep -f pyeditor_backend >/dev/null; then echo "WARN: backend processes left running"; fi
head -1 "$OUT" | grep -q 'STATUS: OK'
