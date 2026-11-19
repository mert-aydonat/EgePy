"""Differential test: EgePy must behave exactly like plain Python.

Every program in Tests/corpus (NNN_name.py, input lines in NNN_name.in) is
run with plain python3 (the same embedded interpreter, nothing of EgePy
loaded) and through every EgePy path:

    run              Run
    debug            Debug, continue at every stop
    debug-step-over  Debug, Step Over at every stop until the end
    debug-step-into  Debug, Step Into at every stop until the end
    expr             Debug by Expressions, continue
    expr-step        Debug by Expressions, Step Into at every stop
    tests            the lab test runner's harness (prompts shown)

stdout, stderr and the exit status must be identical, byte for byte. Each
program runs in a fresh folder at the same path every time (so paths in
tracebacks match and files written by one run do not leak into the next).

Run:  Vendor/python/bin/python3 Tests/fidelity_test.py [-j 8] [name-filter ...]
      (writes a report to $TMPDIR/egepy_fidelity_report.json)
"""
import concurrent.futures
import difflib
import json
import os
import queue
import shutil
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PY = os.path.join(ROOT, "Vendor/python/bin/python3")
BACKEND = os.path.join(ROOT, "Resources/Backend/egepy_backend.py")
HARNESS = os.path.join(ROOT, "Resources/Backend/egepy_testrun.py")
CORPUS = os.path.join(ROOT, "Tests/corpus")
WORK = os.path.join(tempfile.gettempdir(), "egepy_fidelity")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from egepy_launch import cmd as _launch  # noqa: E402

MODES = ["run", "debug", "debug-step-over", "debug-step-into", "expr", "expr-step", "tests"]
TIMEOUT = 120


def env():
    e = {k: v for k, v in os.environ.items() if not k.startswith("PYTHON")}
    e["EGEPY"] = "1"
    return e


def programs():
    """(name, source, inputs). A folder NNN_name/ is a program with more files:
    its main.py runs (input in main.in), the other files sit next to it."""
    out = []
    for f in sorted(os.listdir(CORPUS)):
        full = os.path.join(CORPUS, f)
        if f.endswith(".py"):
            base = f[:-3]
            inp = os.path.join(CORPUS, base + ".in")
            inputs = open(inp, encoding="utf-8").read().splitlines() if os.path.exists(inp) else []
            out.append((base, open(full, encoding="utf-8").read(), inputs))
        elif os.path.isdir(full) and os.path.exists(os.path.join(full, "main.py")):
            inp = os.path.join(full, "main.in")
            inputs = open(inp, encoding="utf-8").read().splitlines() if os.path.exists(inp) else []
            out.append((f, open(os.path.join(full, "main.py"), encoding="utf-8").read(), inputs))
    return out


def fresh_dir(name, source):
    d = os.path.join(WORK, name)
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    extra = os.path.join(CORPUS, name)
    if os.path.isdir(extra):                       # companion files of a folder program
        for e in os.listdir(extra):
            if e not in ("main.py", "main.in") and not e.startswith("."):
                src = os.path.join(extra, e)
                (shutil.copytree if os.path.isdir(src) else shutil.copy)(src, os.path.join(d, e))
    path = os.path.join(d, "program.py" if not os.path.isdir(extra) else "main.py")
    with open(path, "w", encoding="utf-8") as f:
        f.write(source)
    return d, path


def plain(name, source, inputs):
    d, path = fresh_dir(name, source)
    p = subprocess.run([PY, "-B", path], input="".join(i + "\n" for i in inputs).encode(),
                       capture_output=True, cwd=d, env=env(), timeout=TIMEOUT)
    return p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace"), p.returncode


def harness(name, source, inputs):
    d, path = fresh_dir(name, source)
    p = subprocess.run(_launch(PY, HARNESS, "--input-lines", str(len(inputs)), path, unbuffered=True),
                       input="".join(i + "\n" for i in inputs).encode(), capture_output=True, cwd=d,
                       env=env(), timeout=TIMEOUT)
    return p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace"), p.returncode


def backend(name, source, inputs, mode):
    """Drives the real backend like the app does: answers input() from the
    test's lines (EOF when they run out) and steps/continues at every stop."""
    d, path = fresh_dir(name, source)
    args = _launch(PY, BACKEND, "--run" if mode == "run" else "--debug", path)
    if mode.startswith("expr"):
        args.append("--expressions")
    step = {"debug": "continue", "expr": "continue", "debug-step-over": "step_over",
            "debug-step-into": "step_into", "expr-step": "step_into"}.get(mode)
    p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                         cwd=d, env=env())
    lines = queue.Queue()
    threading.Thread(target=lambda: [lines.put(l) for l in p.stdout] + [lines.put(None)], daemon=True).start()

    def send(**cmd):
        p.stdin.write((json.dumps(cmd) + "\n").encode())
        p.stdin.flush()

    out, err, answers, stops, exit_code = [], [], list(inputs), 0, None
    deadline = time.time() + TIMEOUT
    try:
        while True:
            line = lines.get(timeout=max(0.1, deadline - time.time()))
            if line is None:
                raise RuntimeError("backend exited: " + p.stderr.read().decode()[-500:])
            ev = json.loads(line)
            t = ev["t"]
            if t == "out":
                (out if ev["s"] == "stdout" else err if ev["s"] == "stderr" else []).append(ev["d"])
            elif t == "input_request":
                if answers:
                    send(cmd="input", d=answers.pop(0))
                else:
                    send(cmd="eof")
            elif t == "stopped":
                stops += 1
                if stops > 400000:
                    raise RuntimeError("too many stops")
                send(cmd="continue" if ev["reason"] == "exception" else step)
            elif t == "run_end":
                exit_code = ev.get("exit")
                break
    finally:
        p.kill()
        p.wait()
    return "".join(out), "".join(err), exit_code, stops


def compare(expected, got):
    """[(field, expected, got)] for every field that differs."""
    diffs = []
    for field, e, g in zip(("stdout", "stderr", "exit"), expected, got):
        if e != g:
            diffs.append((field, e, g))
    return diffs


def check_program(prog, modes):
    name, source, inputs = prog
    expected = plain(name, source, inputs)
    result = {"name": name, "exit": expected[2], "modes": {}, "diffs": []}
    for mode in modes:
        try:
            if mode == "tests":
                got, stops = harness(name, source, inputs), 0
            else:
                *got, stops = backend(name, source, inputs, mode)
            result["modes"][mode] = stops
            for field, e, g in compare(expected, tuple(got)):
                result["diffs"].append({"mode": mode, "field": field, "expected": e, "got": g})
        except Exception as ex:          # noqa: BLE001
            result["diffs"].append({"mode": mode, "field": "crash", "expected": "", "got": repr(ex)})
    return result


def short_diff(e, g):
    if isinstance(e, int) or isinstance(g, int) or e is None or g is None:
        return "    expected %r, got %r" % (e, g)
    lines = list(difflib.unified_diff(str(e).splitlines(True), str(g).splitlines(True), "python3", "egepy", n=1))
    text = "".join(lines[2:]) if lines else "    (same lines; whitespace/newline at end differs: %r vs %r)" % (e[-20:], g[-20:])
    return "\n".join("    " + l for l in text.rstrip("\n").split("\n")[:14])


def main(argv):
    jobs = 8
    filters = []
    args = list(argv)
    while args:
        a = args.pop(0)
        if a == "-j":
            jobs = int(args.pop(0))
        else:
            filters.append(a)
    progs = [p for p in programs() if not filters or any(f in p[0] for f in filters)]
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    started = time.time()
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        results = list(pool.map(lambda p: check_program(p, MODES), progs))
    took = time.time() - started
    bad = [r for r in results if r["diffs"]]
    stops = sum(sum(r["modes"].values()) for r in results)
    for r in bad:
        for d in r["diffs"]:
            print("DIFF %-36s %-16s %s" % (r["name"], d["mode"], d["field"]))
            print(short_diff(d["expected"], d["got"]))
    report = os.path.join(tempfile.gettempdir(), "egepy_fidelity_report.json")
    with open(report, "w") as f:
        json.dump(results, f, indent=1, ensure_ascii=False)
    n_diffs = sum(len(r["diffs"]) for r in results)
    print("%d programs × %d EgePy paths, %d debugger stops, %.1fs: %d differences in %d programs"
          % (len(results), len(MODES), stops, took, n_diffs, len(bad)))
    print("report:", report)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
