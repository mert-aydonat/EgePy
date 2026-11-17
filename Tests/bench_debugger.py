"""Debugger overhead benchmark: a 10**7-iteration loop under Run vs Debug.

Run:  Vendor/python/bin/python3 Tests/bench_debugger.py
"""
import os, re, statistics, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from debugger_test import Debug, PY

SOURCE = """\
import time

def unused():
    return 0                      # line 4

def work(n):
    t0 = time.perf_counter()      # line 7
    total = 0
    for i in range(n):
        total += i
    return total, time.perf_counter() - t0

result, seconds = work(10_000_000)
print("LOOP %.3f" % seconds)      # line 14
"""


def timed(mode, bps=(), stop_first=False):
    d = Debug(SOURCE, breakpoints=bps, mode=mode)
    try:
        if mode == "--debug" and (stop_first or not bps):
            d.wait("stopped", timeout=60)
            d.send(cmd="continue")
        d.until(lambda e: e["t"] == "stopped" or (e["t"] == "out" and "LOOP" in e["d"]), timeout=120)
        if d.events[-1]["t"] == "stopped":       # breakpoint after the loop
            d.send(cmd="continue")
        d.wait("prompt", timeout=60)
        return float(re.search(r"LOOP ([\d.]+)", d.text()).group(1))
    finally:
        d.close()


def plain():
    import tempfile
    fd, path = tempfile.mkstemp(suffix=".py"); os.write(fd, SOURCE.encode()); os.close(fd)
    out = subprocess.run([PY, "-I", path], capture_output=True, text=True).stdout
    os.unlink(path)
    return float(re.search(r"LOOP ([\d.]+)", out).group(1))


CASES = [
    ("plain python3 (no IDE)", plain),
    ("Run", lambda: timed("--run")),
    ("Debug, no breakpoints", lambda: timed("--debug")),
    ("Debug, bp in uncalled function", lambda: timed("--debug", [4])),
    ("Debug, bp in same function", lambda: timed("--debug", [7], stop_first=False)),
    ("Debug, bp after the loop", lambda: timed("--debug", [14])),
]

ROUNDS = 7

if __name__ == "__main__":
    # Interleave the cases round by round so CPU frequency / core placement
    # drift affects all of them equally; report the median per case.
    results = {name: [] for name, _ in CASES}
    for _ in range(ROUNDS):
        for name, fn in CASES:
            results[name].append(fn())
    base = statistics.median(results["Run"])
    for name, _ in CASES:
        med = statistics.median(results[name])
        print("%-34s median %.3f s  min %.3f s  (%+.1f%% vs Run)"
              % (name, med, min(results[name]), (med / base - 1) * 100))
