#!/bin/bash
# Stage backup: tags HEAD and saves the whole git history as one bundle file.
#
#   scripts/backup.sh stage-1
#
# 1. Creates tag <tag> on HEAD (refuses if the tag already points elsewhere).
# 2. Writes ~/Documents/EgePy-Yedek/EgePy-<YYYY-MM-DD>-<tag>.bundle with
#    `git bundle create --all` (all branches + tags). iCloud backs up the
#    single file; the working tree itself never lives in iCloud.
# 3. Verifies the bundle and test-restores it with `git clone` into a temp
#    folder (HEAD, tag and `git fsck` must match).
# 4. Keeps the newest 5 bundles, deletes older ones.
#
# Restore:  git clone ~/Documents/EgePy-Yedek/<file>.bundle ~/Developer/EgePy-restored
#
# Env overrides (tests): EGEPY_BACKUP_DIR, EGEPY_BACKUP_KEEP, EGEPY_BACKUP_DATE
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

TAG="${1:-}"
if [[ ! "$TAG" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
  echo "usage: scripts/backup.sh <tag>   (e.g. stage-1)" >&2
  exit 2
fi
DEST="${EGEPY_BACKUP_DIR:-$HOME/Documents/EgePy-Yedek}"
KEEP="${EGEPY_BACKUP_KEEP:-5}"
DATE="${EGEPY_BACKUP_DATE:-$(date +%Y-%m-%d)}"

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "error: uncommitted changes to tracked files; commit first so the backup matches a stage." >&2
  exit 1
fi

HEAD_SHA="$(git rev-parse HEAD)"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  TAG_SHA="$(git rev-parse "$TAG^{commit}")"
  if [ "$TAG_SHA" != "$HEAD_SHA" ]; then
    echo "error: tag $TAG already exists on ${TAG_SHA:0:7}, not on HEAD ${HEAD_SHA:0:7}" >&2
    exit 1
  fi
  echo "==> Tag $TAG already on HEAD"
else
  git tag -a "$TAG" -m "EgePy $TAG"
  echo "==> Tagged ${HEAD_SHA:0:7} as $TAG"
fi

mkdir -p "$DEST"
FILE="$DEST/EgePy-$DATE-$TAG.bundle"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
git bundle create "$TMP/new.bundle" --all 2>/dev/null
git bundle verify "$TMP/new.bundle" >/dev/null 2>&1 || { echo "error: bundle verification failed" >&2; exit 1; }

# Test-restore before the bundle replaces anything.
git clone -q "$TMP/new.bundle" "$TMP/restore"
RESTORED_HEAD="$(git -C "$TMP/restore" rev-parse HEAD)"
RESTORED_TAG="$(git -C "$TMP/restore" rev-parse "$TAG^{commit}" 2>/dev/null || true)"
if [ "$RESTORED_HEAD" != "$HEAD_SHA" ] || [ "$RESTORED_TAG" != "$HEAD_SHA" ]; then
  echo "error: restored clone does not match (HEAD $RESTORED_HEAD, $TAG $RESTORED_TAG)" >&2
  exit 1
fi
git -C "$TMP/restore" fsck --full --strict >/dev/null 2>&1 || { echo "error: git fsck failed on the restored clone" >&2; exit 1; }
echo "==> Restore test OK (clone, HEAD, tag $TAG, fsck)"

mv -f "$TMP/new.bundle" "$FILE"
echo "==> Backup: $FILE ($(du -h "$FILE" | cut -f1))"

# Keep the newest $KEEP bundles (by modification time).
i=0
while IFS= read -r old; do
  i=$((i + 1))
  if [ "$i" -gt "$KEEP" ]; then
    rm -f -- "$old"
    echo "    removed old backup: $(basename "$old")"
  fi
done < <(ls -t "$DEST"/EgePy-*.bundle 2>/dev/null)
echo "==> $(ls "$DEST"/EgePy-*.bundle 2>/dev/null | wc -l | tr -d ' ') backup(s) in $DEST"
