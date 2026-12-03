#!/bin/bash
# Writes THIRD_PARTY_LICENSES (repo root) from the license files of what the
# app bundles: embedded CPython and its C libraries, Monaco, jedi/parso/
# pyflakes (+ typeshed, django-stubs bundled in jedi), pip (+ its vendored
# packages). Run after scripts/fetch_deps.sh, when a bundled version changes.
set -euo pipefail
cd "$(dirname "$0")/.."
V=Vendor
PYLIB="$(ls -d $V/python/lib/python3.*/ | head -1)"
PIP="$(ls -d "$PYLIB"site-packages/pip-*.dist-info | head -1)"
OUT=THIRD_PARTY_LICENSES
section() { printf '\n\n==========================================================================\n%s\n==========================================================================\n\n' "$1"; }
file() { printf -- '--- %s ---\n\n' "$2"; cat "$1"; printf '\n'; }
{
  echo "EgePy bundles the third-party software listed below. Each part keeps its own"
  echo "license; EgePy's own code is under the MIT License (see LICENSE)."
  echo
  echo "  CPython $(cat $V/python/VERSION 2>/dev/null || $V/python/bin/python3 -c 'import sys;print(sys.version.split()[0])') (python-build-standalone)   PSF-2.0, + C libraries below"
  echo "  Monaco Editor $(cat $V/monaco/VERSION)                          MIT"
  for d in $V/tools/*.dist-info "$PIP"; do
    n=$(sed -n 's/^Name: //p' "$d/METADATA"); v=$(sed -n 's/^Version: //p' "$d/METADATA")
    l=$(sed -n 's/^License-Expression: //p;s/^License: //p' "$d/METADATA" | head -1)
    printf '  %-45s %s\n' "$n $v" "$l"
  done
  echo "  typeshed (bundled in jedi)                    Apache-2.0 / MIT"
  echo "  django-stubs (bundled in jedi)                MIT"
  section "CPython - Python Software Foundation License"
  file "${PYLIB}LICENSE.txt" "${PYLIB#$V/}LICENSE.txt"
  section "C libraries in the embedded CPython"
  cat docs/licenses/c-libraries.txt
  printf '\n'
  file docs/licenses/bzip2-1.0.8-LICENSE.txt "bzip2-1.0.8 LICENSE"
  file docs/licenses/tcl-9.0.4-license.terms "Tcl 9.0.4 license.terms"
  file docs/licenses/tk-9.0.4-license.terms "Tk 9.0.4 license.terms"
  file docs/licenses/itcl-4.3.8-license.terms "itcl 4.3.8 license.terms"
  file docs/licenses/thread-3.0.6-license.terms "Thread 3.0.6 license.terms"
  section "Monaco Editor"
  file $V/monaco/LICENSE "monaco-editor LICENSE"
  file docs/licenses/monaco-editor-0.57.0-ThirdPartyNotices.txt "monaco-editor ThirdPartyNotices.txt (from the npm package)"
  section "jedi, parso, pyflakes (code intelligence)"
  for d in $V/tools/*.dist-info; do
    for f in $(find "$d" -type f \( -iname 'LICENSE*' -o -iname 'AUTHORS*' -o -iname 'COPYING*' -o -path '*/licenses/*' \) | sort -u); do
      file "$f" "${f#$V/tools/}"
    done
  done
  file $V/tools/jedi/third_party/typeshed/LICENSE "jedi/third_party/typeshed/LICENSE"
  file $V/tools/jedi/third_party/django-stubs/LICENSE.txt "jedi/third_party/django-stubs/LICENSE.txt"
  section "pip and the packages it vendors"
  for f in $(find "$PIP/licenses" -type f | sort); do file "$f" "pip: ${f#$PIP/licenses/}"; done
} > "$OUT"
echo "wrote $OUT ($(wc -l < "$OUT" | tr -d ' ') lines)"
