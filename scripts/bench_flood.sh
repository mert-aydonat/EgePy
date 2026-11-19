#!/bin/bash
# Shell print flood benchmark in the real app: the REPL prints 300k lines,
# N times in a row, and each time is measured until the prompt is back and
# the Shell is drawn.
#   scripts/bench_flood.sh [runs=20] [limit_seconds=1.0] [extra -key value settings]
#   EGEPY_FLOOD_HIDDEN=10 scripts/bench_flood.sh ...   hide the app 10 s first (App Nap check)
# Prints every run plus fastest / median / slowest, and fails if the app's
# self-check failed or any run took longer than the limit.
set -u
cd "$(dirname "$0")/.."
RUNS="${1:-20}"; LIMIT="${2:-1.0}"
shift $(( $# > 2 ? 2 : $# ))
APP="${EGEPY_APP:-$HOME/Library/Developer/EgePy/build/EgePy.app}"
OUT="$(mktemp -d)/flood.txt"
EGEPY_SELFTEST="$OUT" EGEPY_FLOOD_RUNS="$RUNS" "$APP/Contents/MacOS/EgePy" "$@" >/dev/null 2>&1 &
PID=$!
for _ in $(seq 1 300); do
  [ -f "$OUT" ] && break
  kill -0 $PID 2>/dev/null || break
  sleep 1
done
sleep 1
kill $PID 2>/dev/null
if [ ! -f "$OUT" ]; then echo "STATUS: CRASHED (no report)"; exit 1; fi
Vendor/python/bin/python3 - "$OUT" "$LIMIT" <<'EOF'
import re, statistics, sys
text = open(sys.argv[1], encoding="utf-8").read()
limit = float(sys.argv[2])
status = text.splitlines()[0]
settings = re.search(r"^settings: .*$", text, re.M)
runs = [(float(a), float(b), float(c)) for a, b, c in
        re.findall(r"^flood run \d+: ([\d.]+)s \(output ([\d.]+)s, drawing ([\d.]+)s\)$", text, re.M)]
print(status)
if settings:
    print(settings.group(0))
for i, (t, o, d) in enumerate(runs, 1):
    print("run %2d: %.3f s  (output %.3f s, drawing %.3f s)%s" % (i, t, o, d, "  > LIMIT" if t > limit else ""))
for line in re.findall(r"^FAIL .*$", text, re.M):
    print(line)
if any(l.startswith("slow run") for l in text.splitlines()):
    print("\n".join(l for l in text.splitlines() if l.startswith("slow run")))
if not runs:
    print("FAIL no flood runs measured"); sys.exit(1)
ts = [r[0] for r in runs]
print("300k lines, %d runs: fastest %.3f s, median %.3f s, slowest %.3f s (limit %.1f s)"
      % (len(ts), min(ts), statistics.median(ts), max(ts), limit))
ok = status == "STATUS: OK" and max(ts) <= limit
print("PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
EOF
