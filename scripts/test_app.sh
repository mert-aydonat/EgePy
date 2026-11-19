#!/bin/bash
# Prints the path of a test copy of an EgePy app (default: the build), with
# its own bundle id - app.egepy.EgePy.selftest - so the self-tests' settings
# (panels, split views, toolbar, window frame, font, breakpoints, session)
# never go into the user's own settings, and the user's never into a test.
# The test settings are reset each time, so every run starts from defaults.
#   APP="$(scripts/test_app.sh [path/to/EgePy.app])"
set -eu
SRC="${1:-${EGEPY_APP:-$HOME/Library/Developer/EgePy/build/EgePy.app}}"
ID=app.egepy.EgePy.selftest
DST="$(dirname "$SRC")/$(basename "$SRC" .app)-SelfTest.app"
if [ ! -d "$DST" ] || [ "$SRC/Contents/MacOS/EgePy" -nt "$DST/Contents/MacOS/EgePy" ] \
   || [ -n "$(find "$SRC/Contents/Resources" -newer "$DST/Contents/Info.plist" -print -quit 2>/dev/null)" ]; then
  rm -rf "$DST"
  ditto "$SRC" "$DST"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" "$DST/Contents/Info.plist"
  codesign --force --sign - --timestamp=none --identifier "$ID" "$DST" >/dev/null 2>&1
fi
defaults delete "$ID" >/dev/null 2>&1 || true
echo "$DST"
