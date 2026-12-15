#!/bin/bash
# Every EgePy test, in one go (run at the end of every stage):
#   scripts/test_all.sh            all suites + the in-app self-test (Learning and Pro)
#   scripts/test_all.sh --quick    without the in-app self-test
#   scripts/test_all.sh --tsan     only the Thread Sanitizer run: builds build/EgePy-TSan.app,
#                                  runs both self-tests and the app's flood scenarios on it;
#                                  any TSan report fails (time limits 10 s: TSan is slow)
# Prints one line per suite and exits non-zero if anything failed.
set -u
cd "$(dirname "$0")/.."
PY=Vendor/python/bin/python3
QUICK=0; TSAN=0
[ "${1:-}" = "--quick" ] && QUICK=1
[ "${1:-}" = "--tsan" ] && TSAN=1
LOG="$(mktemp -d)"
# Display and system awake for the whole run: with the display off every
# window counts as not visible and WebKit stops drawing the editor.
caffeinate -d -i -w $$ &
failed=0

run() {   # name, command...
  local name="$1"; shift
  local start=$SECONDS
  if "$@" > "$LOG/$name.txt" 2>&1; then
    printf "PASS %-26s %4ss  %s\n" "$name" "$((SECONDS - start))" "$(grep -E '^[0-9]+ programs|cases,|stops|passed|^300k lines|rounds of|runs: fastest|scenarios x' "$LOG/$name.txt" | tail -1)"
  else
    failed=$((failed + 1))
    printf "FAIL %-26s %4ss  (log: %s)\n" "$name" "$((SECONDS - start))" "$LOG/$name.txt"
    grep -E "FAIL|DIFF|Error" "$LOG/$name.txt" | head -8 | sed 's/^/       /'
  fi
}

tsan_reports() {   # no file written by TSan (log_path) = no data race seen
  local n
  n=$(ls "$LOG/tsan" 2>/dev/null | wc -l | tr -d ' ')
  if [ "$n" = 0 ]; then echo "passed: no ThreadSanitizer report"; return 0; fi
  for f in "$LOG"/tsan/*; do echo "== $f"; grep -E "WARNING: ThreadSanitizer|^    #[0-3] " "$f" | head -12; done
  return 1
}

if [ $TSAN = 1 ]; then
  scripts/build.sh --tsan > "$LOG/build_tsan.txt" 2>&1 || { echo "FAIL build --tsan (log: $LOG/build_tsan.txt)"; exit 1; }
  mkdir -p "$LOG/tsan"
  export EGEPY_APP="$HOME/Library/Developer/EgePy/build/EgePy-TSan.app"
  export TSAN_OPTIONS="log_path=$LOG/tsan/report halt_on_error=0"
  export EGEPY_FLOOD_LIMIT=10
  run tsan_selftest_learning  scripts/selftest.sh
  run tsan_selftest_pro_dark  scripts/selftest.sh -assistMode pro -appearance dark -shellMaxLines 5000 -clearShellOnRun YES
  for m in repl stop bp_stop bp_input halfline; do
    run "tsan_flood_$m"       env EGEPY_FLOOD_MODE=$m scripts/bench_flood.sh 100 10
  done
  run tsan_reports            tsan_reports
  if [ $failed = 0 ]; then echo "ALL PASSED (Thread Sanitizer)"; else echo "$failed suite(s) FAILED (Thread Sanitizer)"; fi
  [ $failed = 0 ]
  exit
fi

run repo_health        bash Tests/repo_health.sh
run backup             bash Tests/backup_test.sh
run backend_protocol   $PY Tests/backend_protocol_test.py
run debugger           $PY Tests/debugger_test.py
run expressions        $PY Tests/expr_test.py
run output_modes       $PY Tests/output_test.py
run flood_stress       $PY Tests/flood_test.py          # 15 scenarios x 100 floods: none stuck, each <= 1 s (stderr 3 s)
run fidelity_corpus    $PY Tests/fidelity_test.py        # python3 vs every EgePy path, Tests/corpus
run values_vs_repr     $PY Tests/values_test.py          # Variables / value labels == repr()
run explain            $PY Tests/explain_test.py
run explain_sets       $PY Tests/explain_suite.py all     # 470 tricky + normal cases: no wrong cards
run lab_harness        $PY Tests/testrun_test.py
run language           $PY Tests/lsp_test.py
run crash_restore      bash Tests/crash_restore_test.sh
if [ $QUICK = 0 ]; then
  run selftest_learning  scripts/selftest.sh
  run selftest_pro_dark  scripts/selftest.sh -assistMode pro -appearance dark -shellMaxLines 5000 -clearShellOnRun YES
  run shell_flood        scripts/bench_flood.sh 100 1.0  # the app: 300k printed lines, 100 times, each <= 1 s
  for m in stop bp_stop bp_input halfline; do          # Stop / backpressure / half protocol line, 100 each
    run "app_flood_$m"   env EGEPY_FLOOD_MODE=$m scripts/bench_flood.sh 100 1.0
  done
  run app_sleep_sim      env EGEPY_FLOOD_MODE=sleepsim scripts/bench_flood.sh 5 1.0   # frozen 5 s like sleep: flood / input() / paused
  run first_launch       bash Tests/first_launch_test.sh      # a new user: empty settings and state
  run big_file           scripts/app_check.sh bigfile         # 5,000 lines: typing, completion, live errors
  run many_tabs          bash -c 'ulimit -Sn 256 && scripts/app_check.sh manytabs'   # 120 file tabs from a 256-file start: descriptors measured
  run long_session       scripts/app_check.sh longsession     # 200 Runs + 100 Debug sessions: memory
fi

if [ $failed = 0 ]; then echo "ALL PASSED"; else echo "$failed suite(s) FAILED"; fi
[ $failed = 0 ]
