#!/bin/bash
# First launch as a new user: a copy of the app with its own bundle id (so
# its settings domain is empty) and EGEPY_STATE_ROOT (empty Application
# Support / Caches) - the real settings, packages and backups are not touched.
#   Tests/first_launch_test.sh
set -u
APP="${EGEPY_APP:-$HOME/Library/Developer/EgePy/build/EgePy.app}"
ID=app.egepy.EgePy.firstlaunchtest
WORK="$(mktemp -d)"
cleanup() { defaults delete "$ID" >/dev/null 2>&1; rm -f "$HOME/Library/Preferences/$ID.plist"; rm -rf "$WORK"; }
trap cleanup EXIT
cleanup; WORK="$(mktemp -d)"
COPY="$WORK/EgePy-FirstLaunch.app"
ditto "$APP" "$COPY"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" "$COPY/Contents/Info.plist"
codesign --force --sign - --timestamp=none --identifier "$ID" "$COPY" 2>/dev/null
if [ -e "$HOME/Library/Preferences/$ID.plist" ] || defaults read "$ID" >/dev/null 2>&1; then
  echo "FAIL first: the test's settings domain is not empty before the launch"; exit 1
fi
echo "PASS first: no settings and no state before the launch"
mkdir -p "$WORK/state"
OUT="$WORK/report.txt"
EGEPY_SELFTEST="$OUT" EGEPY_CHECK=firstlaunch EGEPY_STATE_ROOT="$WORK/state" "$COPY/Contents/MacOS/EgePy" >/dev/null 2>&1 &
PID=$!
for _ in $(seq 1 120); do [ -f "$OUT" ] && break; kill -0 $PID 2>/dev/null || break; sleep 1; done
for _ in 1 2 3 4 5; do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null; wait $PID 2>/dev/null
if [ ! -f "$OUT" ]; then echo "STATUS: CRASHED (no report)"; exit 1; fi
grep -E '^(STATUS|PASS|FAIL|first:|measure)' "$OUT"
echo "first: written on the way: $(cd "$WORK/state" && find . -mindepth 1 -maxdepth 3 | sort | tr '\n' ' ')"
head -1 "$OUT" | grep -q 'STATUS: OK'
