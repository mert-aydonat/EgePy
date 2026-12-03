#!/bin/bash
# Builds build/EgePy.app: compiles with SwiftPM (Command Line Tools only),
# assembles the bundle (Monaco + embedded CPython), ad-hoc signs it and clears
# quarantine so Gatekeeper never blocks the locally built app.
#
#   scripts/build.sh            release build
#   scripts/build.sh --debug    debug build
#   scripts/build.sh --install  also copy to ~/Applications
#   scripts/build.sh --open     launch after building
#   scripts/build.sh --tsan     Thread Sanitizer build: build/EgePy-TSan.app
#                               (debug, separate build folder; never installed)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG=release; INSTALL=0; OPEN=0; TSAN=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG=debug ;;
    --install) INSTALL=1 ;;
    --open) OPEN=1 ;;
    --tsan) TSAN=1; CONFIG=debug ;;
    *) echo "unknown option: $arg"; exit 2 ;;
  esac
done

case "$ROOT" in
  "$HOME/Documents"*|"$HOME/Desktop"*|"$HOME/Library/Mobile Documents"*)
    echo "warning: the project is inside an iCloud-synced folder ($ROOT);"
    echo "         move it to ~/Developer to avoid sync conflicts (see README)." ;;
esac

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Command Line Tools are missing; starting the installer…"
  xcode-select --install || true
  echo "Re-run this script when the installation has finished."; exit 1
fi

scripts/fetch_deps.sh >/dev/null

SCRATCH="${EGEPY_SCRATCH_DIR:-$HOME/Library/Developer/EgePy/swiftpm}"
SAN=()
NAME=EgePy
if [ "$TSAN" = 1 ]; then
  [ "$INSTALL" = 1 ] && { echo "--tsan builds are never installed"; exit 2; }
  SAN=(--sanitize=thread); SCRATCH="$SCRATCH-tsan"; NAME=EgePy-TSan
fi
echo "==> swift build ($CONFIG${SAN[*]:+, ${SAN[*]}})"
swift build -c "$CONFIG" --arch arm64 --scratch-path "$SCRATCH" ${SAN[@]+"${SAN[@]}"}
BIN="$(swift build -c "$CONFIG" --arch arm64 --scratch-path "$SCRATCH" ${SAN[@]+"${SAN[@]}"} --show-bin-path)/EgePy"

# Build outside ~/Documents: iCloud Drive (File Provider) re-adds FinderInfo
# xattrs to bundles in synced folders, which breaks code signing.
OUT="${EGEPY_BUILD_DIR:-$HOME/Library/Developer/EgePy/build}"
mkdir -p "$OUT"
ln -sfn "$OUT" "$ROOT/build"
APP="$OUT/$NAME.app"
C="$APP/Contents"
echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$C/MacOS" "$C/Resources"
cp "$BIN" "$C/MacOS/EgePy"
cp Resources/Info.plist "$C/Info.plist"
printf 'APPL????' > "$C/PkgInfo"

# Web editor
mkdir -p "$C/Resources/Web"
cp Resources/Web/* "$C/Resources/Web/"
cp -R Vendor/monaco/vs "$C/Resources/Web/vs"

# Licenses: EgePy's own and those of everything it bundles (scripts/make_licenses.sh)
cp LICENSE THIRD_PARTY_LICENSES "$C/Resources/"

# Backend + embedded CPython (trimmed)
cp -R Resources/Backend "$C/Resources/Backend"
rsync -a \
  --exclude 'include/' --exclude 'share/' --exclude 'lib/pkgconfig/' \
  --exclude 'lib/python3.*/test/' --exclude 'lib/python3.*/idlelib/idle_test/' \
  --exclude 'lib/python3.*/tkinter/test/' --exclude 'lib/python3.*/config-*/' \
  Vendor/python/ "$C/Resources/python/"
# Code-intelligence tools (jedi, parso, pyflakes) for the language process. Their
# console scripts (bin/) are left out: unused, and pip writes the build machine's path into them.
mkdir -p "$C/Resources/Tools"
rsync -a --exclude '.requirements' --exclude '__pycache__' --exclude 'bin/' Vendor/tools/ "$C/Resources/Tools/site-packages/"
# Precompile the stdlib once; the backend runs with -B so nothing is ever
# written inside the signed bundle.
"$C/Resources/python/bin/python3" -I -m compileall -q -j 0 "$C/Resources/python/lib" "$C/Resources/Tools" >/dev/null 2>&1 || true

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
codesign --force --sign - --timestamp=none --identifier app.egepy.EgePy "$APP"
codesign --verify --deep --strict "$APP"
echo "    signature OK"

[ "$TSAN" = 1 ] || /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true

if [ "$INSTALL" = 1 ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/EgePy.app"
  ditto "$APP" "$HOME/Applications/EgePy.app"
  xattr -cr "$HOME/Applications/EgePy.app"
  echo "==> Installed to ~/Applications/EgePy.app"
fi

echo "==> Done: $APP ($(du -sh "$APP" | cut -f1))"
[ "$OPEN" = 1 ] && open "$APP"
exit 0
