#!/bin/bash
# Crash recovery: EgePy is killed (SIGKILL) with unsaved changes; on the next
# launch it must offer and restore them. Uses a throwaway backup folder.
# The second round changes the file while EgePy is not running: the first
# Save after the restore must ask (the backup keeps the file's hash).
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

# Two crashes: the file is left alone (Save just writes), then the file is
# changed by another program while EgePy is not running (the first Save asks).
status=0
for expect in same conflict; do
  rm -rf "$EGEPY_BACKUP_DIR"
  printf "print('original')\n" > "$EGEPY_CRASH_FILE"
  run_phase prepare "$WORK/prepare.txt"
  n=$(ls "$EGEPY_BACKUP_DIR"/*.json 2>/dev/null | wc -l | tr -d ' ')
  if [ "$n" -ge 2 ]; then echo "PASS crash ($expect): $n backups survived the kill"; else echo "FAIL crash ($expect): $n backups after kill"; cat "$WORK/prepare.txt" 2>/dev/null; exit 1; fi
  if ! grep -q '"diskSHA"' "$EGEPY_BACKUP_DIR"/*.json; then echo "FAIL crash ($expect): no disk hash in the backup"; status=1; fi
  if [ "$expect" = conflict ]; then printf "print('changed while EgePy was closed')\n" > "$EGEPY_CRASH_FILE"; fi
  EGEPY_CRASH_EXPECT=$expect run_phase verify "$WORK/verify.txt"
  grep -E '^(STATUS|PASS|FAIL)' "$WORK/verify.txt"
  head -1 "$WORK/verify.txt" | grep -q 'STATUS: OK' || status=1
done
exit $status
