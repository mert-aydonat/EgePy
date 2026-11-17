#!/bin/bash
# Builds build/PyEditor.app: compiles with SwiftPM (Command Line Tools only),
# assembles the bundle (Monaco + embedded CPython), ad-hoc signs it and clears
# quarantine so Gatekeeper never blocks the locally built app.
#
#   scripts/build.sh            release build
#   scripts/build.sh --debug    debug build
#   scripts/build.sh --install  also copy to ~/Applications
#   scripts/build.sh --open     launch after building
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG=release; INSTALL=0; OPEN=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG=debug ;;
    --install) INSTALL=1 ;;
    --open) OPEN=1 ;;
    *) echo "unknown option: $arg"; exit 2 ;;
  esac
done

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Command Line Tools are missing; starting the installer…"
  xcode-select --install || true
  echo "Re-run this script when the installation has finished."; exit 1
fi

[ -x Vendor/python/bin/python3 ] && [ -f Vendor/monaco/vs/pyeditor-editor-worker.js ] || scripts/fetch_deps.sh

SCRATCH="${PYEDITOR_SCRATCH_DIR:-$HOME/Library/Developer/PyEditor/swiftpm}"
echo "==> swift build ($CONFIG)"
swift build -c "$CONFIG" --arch arm64 --scratch-path "$SCRATCH"
BIN="$(swift build -c "$CONFIG" --arch arm64 --scratch-path "$SCRATCH" --show-bin-path)/PyEditor"

# Build outside ~/Documents: iCloud Drive (File Provider) re-adds FinderInfo
# xattrs to bundles in synced folders, which breaks code signing.
OUT="${PYEDITOR_BUILD_DIR:-$HOME/Library/Developer/PyEditor/build}"
mkdir -p "$OUT"
ln -sfn "$OUT" "$ROOT/build"
APP="$OUT/PyEditor.app"
C="$APP/Contents"
echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$C/MacOS" "$C/Resources"
cp "$BIN" "$C/MacOS/PyEditor"
cp Resources/Info.plist "$C/Info.plist"
printf 'APPL????' > "$C/PkgInfo"

# Web editor
mkdir -p "$C/Resources/Web"
cp Resources/Web/* "$C/Resources/Web/"
cp -R Vendor/monaco/vs "$C/Resources/Web/vs"

# Backend + embedded CPython (trimmed)
cp -R Resources/Backend "$C/Resources/Backend"
rsync -a \
  --exclude 'include/' --exclude 'share/' --exclude 'lib/pkgconfig/' \
  --exclude 'lib/python3.*/test/' --exclude 'lib/python3.*/idlelib/idle_test/' \
  --exclude 'lib/python3.*/tkinter/test/' --exclude 'lib/python3.*/config-*/' \
  Vendor/python/ "$C/Resources/python/"
# Precompile the stdlib once; the backend runs with -B so nothing is ever
# written inside the signed bundle.
"$C/Resources/python/bin/python3" -I -m compileall -q -j 0 "$C/Resources/python/lib" >/dev/null 2>&1 || true

# Icon
if [ ! -f "$OUT/AppIcon.icns" ] || [ scripts/make_icon.swift -nt "$OUT/AppIcon.icns" ]; then
  echo "==> Rendering icon"
  ICONSET="$OUT/AppIcon.iconset"; rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  swift scripts/make_icon.swift "$OUT/icon_1024.png"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$OUT/icon_1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$OUT/icon_1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$OUT/AppIcon.icns"
fi
cp "$OUT/AppIcon.icns" "$C/Resources/AppIcon.icns"

echo "==> Clearing extended attributes (quarantine)"
xattr -cr "$APP"

echo "==> Ad-hoc signing"
# Every nested Mach-O first (inside-out), then the bundle itself.
find "$C/Resources/python" -type f \( -name '*.so' -o -name '*.dylib' -o -perm -u+x \) -print0 |
  while IFS= read -r -d '' f; do
    if file -b "$f" | grep -q 'Mach-O'; then
      codesign --force --sign - --timestamp=none "$f" 2>/dev/null
    fi
  done
codesign --force --sign - --timestamp=none --identifier app.pyeditor.PyEditor "$APP"
codesign --verify --deep --strict "$APP"
echo "    signature OK"

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true

if [ "$INSTALL" = 1 ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/PyEditor.app"
  ditto "$APP" "$HOME/Applications/PyEditor.app"
  xattr -cr "$HOME/Applications/PyEditor.app"
  echo "==> Installed to ~/Applications/PyEditor.app"
fi

echo "==> Done: $APP ($(du -sh "$APP" | cut -f1))"
[ "$OPEN" = 1 ] && open "$APP"
exit 0
