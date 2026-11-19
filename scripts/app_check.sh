#!/bin/bash
# One in-app check (SelfTest.swift, EGEPY_CHECK) in the built app:
#   scripts/app_check.sh bigfile       5,000-line file: typing, completion, live errors (measured)
#   scripts/app_check.sh longsession   200 Runs + 100 Debug sessions: memory of app/backend/editor
# Prints PASS/FAIL and "measure" lines; exit status 0 = all passed.
set -u
NAME="${1:?check name}"; shift
APP="$("$(dirname "$0")/test_app.sh")"   # a copy with its own settings domain (never the user's)
OUT="$(mktemp -d)/check.txt"
EGEPY_SELFTEST="$OUT" EGEPY_CHECK="$NAME" "$APP/Contents/MacOS/EgePy" "$@" >/dev/null 2>&1 &
PID=$!
for _ in $(seq 1 600); do [ -f "$OUT" ] && break; kill -0 $PID 2>/dev/null || break; sleep 1; done
for _ in 1 2 3 4 5; do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null; wait $PID 2>/dev/null
if [ ! -f "$OUT" ]; then echo "STATUS: CRASHED (no report)"; exit 1; fi
grep -E '^(STATUS|PASS|FAIL|measure|first:)' "$OUT"
head -1 "$OUT" | grep -q 'STATUS: OK'
