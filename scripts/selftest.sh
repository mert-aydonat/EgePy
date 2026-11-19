#!/bin/bash
# Runs the in-app end-to-end self-test against the built app.
#   scripts/selftest.sh [extra -key value settings overrides]
set -u
APP="$("$(dirname "$0")/test_app.sh")"   # a copy with its own settings domain (never the user's)
OUT="$(mktemp -d)/selftest.txt"
# Programs whose Shell output must look the same in every run mode.
export EGEPY_OUTPUT_CORPUS="$(cd "$(dirname "$0")/.." && pwd)/Tests/output_corpus.json"
EGEPY_SELFTEST="$OUT" "$APP/Contents/MacOS/EgePy" "$@" >/dev/null 2>&1 &
PID=$!
for _ in $(seq 1 400); do
  [ -f "$OUT" ] && break
  kill -0 $PID 2>/dev/null || break
  sleep 1
done
sleep 1
kill $PID 2>/dev/null
if [ ! -f "$OUT" ]; then echo "STATUS: CRASHED (no report)"; exit 1; fi
grep -E '^(STATUS|PASS|FAIL|flood|settings|completion round trip|measure)' "$OUT"
if pgrep -f egepy_backend >/dev/null; then echo "WARN: backend processes left running"; fi
head -1 "$OUT" | grep -q 'STATUS: OK'
