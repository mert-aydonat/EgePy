#!/bin/bash
# Downloads third-party dependencies into Vendor/ (run once; build.sh calls it if missing).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor"
MONACO_VERSION="0.57.0"
PY_TAG="20261110"
PY_VERSION="3.13.18"
PY_ASSET="cpython-${PY_VERSION}+${PY_TAG}-aarch64-apple-darwin-install_only_stripped.tar.gz"
PY_URL="https://github.com/astral-sh/python-build-standalone/releases/download/${PY_TAG}/${PY_ASSET/+/%2B}"

mkdir -p "$VENDOR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [ ! -d "$VENDOR/monaco/vs" ]; then
  echo "==> Monaco $MONACO_VERSION"
  curl -fL --retry 3 -o "$TMP/monaco.tgz" "https://registry.npmjs.org/monaco-editor/-/monaco-editor-${MONACO_VERSION}.tgz"
  mkdir -p "$TMP/monaco"
  tar -xzf "$TMP/monaco.tgz" -C "$TMP/monaco"
  rm -rf "$VENDOR/monaco"; mkdir -p "$VENDOR/monaco"
  cp -R "$TMP/monaco/package/min/vs" "$VENDOR/monaco/vs"
  cp "$TMP/monaco/package/LICENSE" "$VENDOR/monaco/LICENSE" 2>/dev/null || true
  echo "$MONACO_VERSION" > "$VENDOR/monaco/VERSION"
fi
# Stable name for the (classic, self-contained) editor worker bundle
if [ ! -f "$VENDOR/monaco/vs/egepy-editor-worker.js" ]; then
  W="$(ls "$VENDOR"/monaco/vs/assets/editor.worker-*.js | head -1)"
  cp "$W" "$VENDOR/monaco/vs/egepy-editor-worker.js"
fi

if [ ! -x "$VENDOR/python/bin/python3" ]; then
  echo "==> CPython $PY_VERSION ($PY_TAG)"
  curl -fL --retry 3 -o "$TMP/py.tgz" "$PY_URL"
  curl -fsL --retry 3 -o "$TMP/py.sha" "${PY_URL}.sha256" || true
  if [ -s "$TMP/py.sha" ]; then
    want="$(awk '{print $1}' "$TMP/py.sha")"; got="$(shasum -a 256 "$TMP/py.tgz" | awk '{print $1}')"
    [ "$want" = "$got" ] || { echo "SHA256 mismatch for Python"; exit 1; }
    echo "    sha256 ok"
  fi
  mkdir -p "$TMP/py"
  tar -xzf "$TMP/py.tgz" -C "$TMP/py"
  rm -rf "$VENDOR/python"
  mv "$TMP/py/python" "$VENDOR/python"
  echo "$PY_VERSION+$PY_TAG" > "$VENDOR/python/VERSION"
fi
# Code-intelligence tools (jedi, parso, pyflakes): pinned + hash-checked.
REQ="$ROOT/scripts/tools-requirements.txt"
STAMP="$VENDOR/tools/.requirements"
if [ ! -f "$STAMP" ] || ! cmp -s "$REQ" "$STAMP"; then
  echo "==> Tools (jedi, parso, pyflakes)"
  rm -rf "$VENDOR/tools"
  "$VENDOR/python/bin/python3" -I -B -m pip install --quiet --disable-pip-version-check \
      --no-deps --only-binary=:all: --require-hashes -r "$REQ" --target "$VENDOR/tools"
  cp "$REQ" "$STAMP"
fi

# Never keep quarantine flags on vendored content
xattr -cr "$VENDOR" 2>/dev/null || true
echo "==> Vendor ready"
