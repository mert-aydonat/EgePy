"""Debugger overhead benchmark: a 10**7-iteration loop under Run vs Debug,
plus a conditional breakpoint inside a 10**6-iteration loop (EgePy's
sys.monitoring vs a sys.settrace debugger - bdb, what pdb uses).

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


COND_SOURCE = """\
import time

def work(n):
    t0 = time.perf_counter()      # line 4
    total = 0
    for i in range(n):
        total += i                # line 7: breakpoint, condition i == -1 (never true)
    return total, time.perf_counter() - t0

result, seconds = work(1_000_000)
print("LOOP %.3f" % seconds)
"""


def cond_egepy():
    d = Debug(COND_SOURCE, conditions={7: "i == -1"})
    try:
        d.wait("prompt", timeout=120)
        return float(re.search(r"LOOP ([\d.]+)", d.text()).group(1))
    finally:
        d.close()


def expr_mode():
    d = Debug(COND_SOURCE, expressions=True)
    try:
        d.wait("stopped", timeout=60)
        d.send(cmd="continue")
        d.wait("prompt", timeout=120)
        return float(re.search(r"LOOP ([\d.]+)", d.text()).group(1))
    finally:
        d.close()


def cond_run():
    d = Debug(COND_SOURCE, mode="--run")
    try:
        d.wait("prompt", timeout=120)
        return float(re.search(r"LOOP ([\d.]+)", d.text()).group(1))
    finally:
        d.close()


BDB_DRIVER = """\
import bdb, sys
path = sys.argv[1]
class D(bdb.Bdb):
    def user_line(self, frame):
        pass
d = D()
d.set_break(path, 7, cond="i == -1")
src = open(path).read()
d.run(compile(src, path, "exec"), {"__name__": "__main__"})
"""


def cond_bdb():
    import tempfile
    fd, path = tempfile.mkstemp(suffix=".py"); os.write(fd, COND_SOURCE.encode()); os.close(fd)
    out = subprocess.run([PY, "-I", "-c", BDB_DRIVER, path], capture_output=True, text=True).stdout
    os.unlink(path)
    return float(re.search(r"LOOP ([\d.]+)", out).group(1))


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

COND_CASES = [
    ("Run (10^6 loop)", cond_run),
    ("EgePy debug, conditional bp in loop", cond_egepy),
    ("bdb/pdb-style settrace, same bp", cond_bdb),
    ("Debug by Expressions, no stops", expr_mode),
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
    print()
    cond = {name: [] for name, _ in COND_CASES}
    for _ in range(3):
        for name, fn in COND_CASES:
            cond[name].append(fn())
    for name, _ in COND_CASES:
        print("%-38s median %.3f s" % (name, statistics.median(cond[name])))
