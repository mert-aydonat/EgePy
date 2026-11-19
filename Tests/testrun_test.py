"""Lab test harness tests (Resources/Backend/egepy_testrun.py).

Run:  Vendor/python/bin/python3 Tests/testrun_test.py
"""
import json
import os
import subprocess
import sys
import tempfile
import textwrap
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PY = os.path.join(ROOT, "Vendor/python/bin/python3")
HARNESS = os.path.join(ROOT, "Resources/Backend/egepy_testrun.py")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from egepy_launch import cmd as _launch  # noqa: E402


def run(source, lines=(), hide=True, seed=None, timeout=10, files=None):
    folder = tempfile.mkdtemp(prefix="egepy_lab_")
    for name, text in (files or {}).items():
        with open(os.path.join(folder, name), "w") as f:
            f.write(textwrap.dedent(text))
    path = os.path.join(folder, "lab.py")
    with open(path, "w") as f:
        f.write(textwrap.dedent(source))
    report = os.path.join(folder, "report.json")
    args = _launch(PY, HARNESS, "--input-lines", str(len(lines)), "--report", report, unbuffered=True)
    if hide:
        args.append("--hide-prompts")
    if seed is not None:
        args += ["--seed", str(seed)]
    args.append(path)
    p = subprocess.run(args, input="".join(l + "\n" for l in lines), capture_output=True, text=True,
                       timeout=timeout, cwd=folder)
    with open(report) as f:
        rep = json.load(f)
    return p.returncode, p.stdout, p.stderr, rep


ADD = """\
a = int(input("First: "))
b = int(input("Second: "))
print("Sum:", a + b)
"""


def test_prompts_hidden_or_shown():
    code, out, err, rep = run(ADD, ["2", "3"])
    assert (code, out, err) == (0, "Sum: 5\n", ""), (code, out, err)
    assert rep == {"input_calls": 2, "input_lines": 2, "uncaught": None}, rep
    code, out, _, _ = run(ADD, ["2", "3"], hide=False)
    assert out == "First: Second: Sum: 5\n", repr(out)


def test_input_overrun_is_reported():
    code, out, err, rep = run(ADD, ["2"])
    assert code == 1 and rep["uncaught"] == "EOFError" and rep["input_calls"] == 2 and rep["input_lines"] == 1, rep
    assert "egepy_testrun" not in err and 'line 2, in <module>' in err, err


def test_reading_until_eof_still_works():
    src = """\
    total = 0
    while True:
        try:
            total += int(input())
        except EOFError:
            break
    print(total)
    """
    code, out, _, rep = run(src, ["1", "2", "3"])
    assert (code, out) == (0, "6\n") and rep["uncaught"] is None and rep["input_calls"] == 4, (code, out, rep)


def test_unused_input_lines_counted():
    _, _, _, rep = run(ADD, ["2", "3", "4"])
    assert rep["input_calls"] == 2 and rep["input_lines"] == 3, rep


def test_seed():
    src = "import random\nprint(random.randint(1, 6), random.randint(1, 6))\n"
    assert run(src, seed=1)[1] == "2 5\n"
    assert run(src, seed="abc")[1] == "5 4\n"
    assert run(src, seed=1)[1] == run(src, seed=1)[1]


def test_errors_exit_status_and_clean_traceback():
    code, out, err, rep = run("print('before')\nx = int('abc')\n")
    assert code == 1 and out == "before\n" and rep["uncaught"] == "ValueError", (code, out, rep)
    assert err.startswith("Traceback") and "egepy_testrun" not in err and "line 2" in err, err
    assert run("import sys\nsys.exit(3)\n")[0] == 3
    assert run("import sys\nsys.exit()\n")[0] == 0
    code, _, err, _ = run("raise SystemExit('bye')\n")
    assert code == 1 and err == "bye\n", (code, err)


def test_program_environment():
    code, out, err, _ = run("""\
        import sys, os, helper
        print(os.path.basename(sys.argv[0]), helper.VALUE, __name__, os.path.basename(os.getcwd()).startswith("egepy_lab_"))
        print(sys.stdin.read().split())
        """, ["a", "b"], files={"helper.py": "VALUE = 42\n"})
    assert out == "lab.py 42 __main__ True\n['a', 'b']\n", (out, err)


def test_process_group_for_timeouts():
    # The harness leads its own process group, so the app can kill the
    # program and any children it started with one kill(-pid).
    code, out, _, _ = run("import os\nprint(os.getpgrp() == os.getpid())\n")
    assert out == "True\n", out


if __name__ == "__main__":
    failed = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            try:
                fn()
                print("ok  ", name)
            except Exception as e:
                failed += 1
                print("FAIL", name, "-", repr(e)[:600])
    sys.exit(1 if failed else 0)
