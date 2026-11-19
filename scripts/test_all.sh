#!/bin/bash
# Every EgePy test, in one go (run at the end of every stage):
#   scripts/test_all.sh            all suites + the in-app self-test (Learning and Pro)
#   scripts/test_all.sh --quick    without the in-app self-test
# Prints one line per suite and exits non-zero if anything failed.
set -u
cd "$(dirname "$0")/.."
PY=Vendor/python/bin/python3
QUICK=0
[ "${1:-}" = "--quick" ] && QUICK=1
LOG="$(mktemp -d)"
failed=0

run() {   # name, command...
  local name="$1"; shift
  local start=$SECONDS
  if "$@" > "$LOG/$name.txt" 2>&1; then
    printf "PASS %-26s %4ss  %s\n" "$name" "$((SECONDS - start))" "$(grep -E '^[0-9]+ programs|cases,|stops|passed|^300k lines|rounds of' "$LOG/$name.txt" | tail -1)"
  else
    failed=$((failed + 1))
    printf "FAIL %-26s %4ss  (log: %s)\n" "$name" "$((SECONDS - start))" "$LOG/$name.txt"
    grep -E "FAIL|DIFF|Error" "$LOG/$name.txt" | head -8 | sed 's/^/       /'
  fi
}

run repo_health        bash Tests/repo_health.sh
run backup             bash Tests/backup_test.sh
run backend_protocol   $PY Tests/backend_protocol_test.py
run debugger           $PY Tests/debugger_test.py
run expressions        $PY Tests/expr_test.py
run output_modes       $PY Tests/output_test.py
run flood_deadlock     $PY Tests/flood_test.py          # 100 floods read at the app's pace: none may get stuck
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
  run shell_flood        scripts/bench_flood.sh 20 1.0   # 300k printed lines, 20 times: each must take <= 1 s
fi

if [ $failed = 0 ]; then echo "ALL PASSED"; else echo "$failed suite(s) FAILED"; fi
[ $failed = 0 ]
