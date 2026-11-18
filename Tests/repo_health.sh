#!/bin/bash
# Repository health checks (Stage 0): the project must live outside iCloud,
# git must be intact, and Finder/build clutter must never be committed.
#   Tests/repo_health.sh
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
fail=0
pass() { echo "PASS $1"; }
bad()  { echo "FAIL $1"; fail=1; }

# 1. Not in an iCloud-synced location (Desktop & Documents, iCloud Drive).
case "$ROOT" in
  "$HOME/Documents"*|"$HOME/Desktop"*|"$HOME/Library/Mobile Documents"*)
    bad "project is in an iCloud-synced folder: $ROOT" ;;
  *) pass "project outside iCloud: $ROOT" ;;
esac
if xattr "$ROOT" 2>/dev/null | grep -q 'com.apple.fileprovider'; then
  bad "project folder carries File Provider (iCloud) attributes"
else
  pass "no File Provider attributes on the project folder"
fi

# 2. Git object store intact.
if git fsck --full --strict >/dev/null 2>&1; then pass "git fsck --full --strict"; else bad "git fsck reported problems"; fi

# 3. No Finder / build clutter tracked, and it stays ignored.
tracked=$(git ls-files | grep -E '(^|/)\.DS_Store$|^\.build/|^build$|^Vendor/' || true)
if [ -z "$tracked" ]; then pass "no .DS_Store / build output / Vendor tracked"; else bad "tracked clutter: $tracked"; fi
for p in .DS_Store sub/dir/.DS_Store .build/x build Vendor/x; do
  if ! git check-ignore -q "$p"; then bad ".gitignore does not cover $p"; fi
done
[ $fail = 0 ] && pass ".gitignore covers .DS_Store, .build, build, Vendor"

exit $fail
