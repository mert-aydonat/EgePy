#!/bin/bash
# Crash recovery: EgePy is killed (SIGKILL) with unsaved changes; on the next
# launch it must offer and restore them. Uses a throwaway backup folder.
#   Tests/crash_restore_test.sh
set -u
APP="$(cd "$(dirname "$0")/.." && scripts/test_app.sh)"   # own settings domain (never the user's)
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export EGEPY_BACKUP_DIR="$WORK/backups" EGEPY_CRASH_FILE="$WORK/notes.py"
printf "print('original')\n" > "$EGEPY_CRASH_FILE"

run_phase() {   # phase, report
  EGEPY_CRASH_TEST="$1" EGEPY_SELFTEST="$2" "$APP/Contents/MacOS/EgePy" >/dev/null 2>&1 &
  local pid=$!
  for _ in $(seq 1 90); do kill -0 $pid 2>/dev/null || break; sleep 1; done
  kill $pid 2>/dev/null
  wait $pid 2>/dev/null
  return 0
}

run_phase prepare "$WORK/prepare.txt"
n=$(ls "$EGEPY_BACKUP_DIR"/*.json 2>/dev/null | wc -l | tr -d ' ')
if [ "$n" -ge 2 ]; then echo "PASS crash: $n backups survived the kill"; else echo "FAIL crash: $n backups after kill"; cat "$WORK/prepare.txt" 2>/dev/null; exit 1; fi
run_phase verify "$WORK/verify.txt"
grep -E '^(STATUS|PASS|FAIL)' "$WORK/verify.txt"
head -1 "$WORK/verify.txt" | grep -q 'STATUS: OK'
