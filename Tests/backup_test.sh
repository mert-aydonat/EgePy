#!/bin/bash
# Tests scripts/backup.sh in a throwaway clone and backup folder (the real
# repository and ~/Documents/EgePy-Yedek are never touched).
#   Tests/backup_test.sh
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fail=0
pass() { echo "PASS $1"; }
bad()  { echo "FAIL $1"; fail=1; }

git clone -q "$ROOT" "$WORK/repo"
# Test the working-tree version of the script, even before it is committed.
cp "$ROOT/scripts/backup.sh" "$WORK/repo/scripts/backup.sh"
git -C "$WORK/repo" -c user.name=t -c user.email=t@t commit -qam "test copy" --allow-empty
export EGEPY_BACKUP_DIR="$WORK/backups" EGEPY_BACKUP_KEEP=5
run() { (cd "$WORK/repo" && scripts/backup.sh "$@") >"$WORK/out.txt" 2>&1; }

# 1. Seven backups -> only the newest five remain.
for n in 1 2 3 4 5 6 7; do
  EGEPY_BACKUP_DATE="2026-01-0$n" run "t$n" || bad "backup t$n failed: $(cat "$WORK/out.txt")"
  sleep 1   # distinct modification times
done
count=$(ls "$WORK/backups"/EgePy-*.bundle | wc -l | tr -d ' ')
[ "$count" = 5 ] && pass "retention keeps 5 bundles" || bad "retention: $count bundles"
[ -f "$WORK/backups/EgePy-2026-01-07-t7.bundle" ] && [ ! -f "$WORK/backups/EgePy-2026-01-01-t1.bundle" ] \
  && pass "oldest removed, newest kept" || bad "wrong bundles kept: $(ls "$WORK/backups")"
grep -q "Restore test OK" "$WORK/out.txt" && pass "script test-restores every bundle" || bad "no restore check"

# 2. Restore by hand from the newest bundle.
git clone -q "$WORK/backups/EgePy-2026-01-07-t7.bundle" "$WORK/restored" \
  && [ "$(git -C "$WORK/restored" rev-parse HEAD)" = "$(git -C "$WORK/repo" rev-parse HEAD)" ] \
  && git -C "$WORK/restored" rev-parse -q --verify refs/tags/t7 >/dev/null \
  && [ "$(git -C "$WORK/restored" log --oneline | wc -l)" = "$(git -C "$WORK/repo" log --oneline | wc -l)" ] \
  && pass "git clone from bundle restores full history and tags" || bad "manual restore failed"

# 3. A tag that already points at another commit is refused.
git -C "$WORK/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "next"
if run t7; then bad "re-using tag t7 on a new commit was allowed"; else pass "existing tag on another commit refused"; fi

# 4. Uncommitted changes are refused.
echo "# dirty" >> "$WORK/repo/README.md"
if run t8; then bad "backup with uncommitted changes was allowed"; else pass "uncommitted changes refused"; fi
git -C "$WORK/repo" checkout -q -- README.md

# 5. Bad tag names are refused.
if run "../evil"; then bad "unsafe tag name accepted"; else pass "unsafe tag name refused"; fi

exit $fail
