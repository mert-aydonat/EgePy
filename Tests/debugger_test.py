"""Debugger protocol tests (sys.monitoring agent in Resources/Backend).

Run:  Vendor/python/bin/python3 Tests/debugger_test.py
"""
import json
import os
import queue
import threading
import signal
import subprocess
import sys
import tempfile
import textwrap
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PY = os.path.join(ROOT, "Vendor/python/bin/python3")
BACKEND = os.path.join(ROOT, "Resources/Backend/egepy_backend.py")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from egepy_launch import cmd as _launch  # noqa: E402


class Debug:
    def __init__(self, source, breakpoints=(), mode="--debug", conditions=None, watches=None, run_to=None,
                 expressions=False):
        fd, self.path = tempfile.mkstemp(suffix=".py")
        os.write(fd, textwrap.dedent(source).encode())
        os.close(fd)
        args = _launch(PY, BACKEND, mode, self.path)
        if conditions:          # {line: "condition"}; plain lines from `breakpoints`
            entries = list(breakpoints) + [{"line": l, "cond": c} for l, c in conditions.items()]
            args += ["--bp-json", json.dumps({self.path: entries})]
        elif breakpoints:
            args += ["--bp", ",".join(map(str, breakpoints))]
        if watches:
            args += ["--watches-json", json.dumps(watches)]
        if run_to:
            args += ["--run-to-json", json.dumps({"path": self.path, "line": run_to})]
        if expressions:
            args += ["--expressions"]
        self.p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE)
        self.events = []
        self.lines = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.p.stdout:
            self.lines.put(line)
        self.lines.put(None)

    def until(self, pred, timeout=20):
        end = time.time() + timeout
        while time.time() < end:
            try:
                line = self.lines.get(timeout=max(0.01, end - time.time()))
            except queue.Empty:
                break
            if line is None:
                raise AssertionError("backend exited: " + self.p.stderr.read().decode())
            ev = json.loads(line)
            self.events.append(ev)
            if pred(ev):
                return ev
        raise AssertionError("timeout; last events=%r" % self.events[-5:])

    def wait(self, t, timeout=20):
        """`prompt` means the idle REPL prompt; `paused_prompt` the Shell
        prompt shown while the debugger is stopped."""
        if t == "paused_prompt":
            return self.until(lambda e: e["t"] == "prompt" and e.get("paused"), timeout)
        if t == "prompt":
            return self.until(lambda e: e["t"] == "prompt" and not e.get("paused"), timeout)
        return self.until(lambda e: e["t"] == t, timeout)

    def send(self, **cmd):
        self.p.stdin.write((json.dumps(cmd) + "\n").encode())
        self.p.stdin.flush()

    def step(self, cmd):
        self.send(cmd=cmd)
        return self.until(lambda e: e["t"] in ("stopped", "run_end"))

    def text(self):
        return "".join(e["d"] for e in self.events if e["t"] == "out")

    def close(self):
        self.p.kill()
        self.p.wait()
        os.unlink(self.path)


def var(scopes, name, scope=None):
    for s in scopes:
        if scope and s["name"] != scope:
            continue
        for it in s["items"]:
            if it["name"] == name:
                return it
    raise KeyError(name)


def lines(stop):
    return [f["line"] for f in stop["frames"]]


def names(stop):
    return [f["name"] for f in stop["frames"]]


# ---------------------------------------------------------------------------

def test_entry_stop_and_stepping():
    d = Debug("""\
        def add(a, b):
            c = a + b
            return c

        x = 1
        y = add(x, 2)
        z = y * 10
        """)
    s = d.wait("stopped")
    assert s["reason"] == "entry" and lines(s) == [1], s
    s = d.step("step_over"); assert lines(s) == [5], s
    s = d.step("step_over"); assert lines(s) == [6], s
    s = d.step("step_into"); assert lines(s) == [2, 6] and names(s) == ["add", "<module>"], s
    assert var(s["scopes"], "a", "Locals")["value"] == "1"
    s = d.step("step_over"); assert lines(s) == [3, 6], s
    c = var(s["scopes"], "c", "Locals")
    assert c["value"] == "3" and c["changed"], c          # new local since last stop
    s = d.step("step_out"); assert lines(s) == [7], s     # back in caller, after the call
    assert var(s["scopes"], "y")["value"] == "3" and var(s["scopes"], "y")["changed"]
    e = d.step("continue"); assert e["t"] == "run_end", e
    d.close()


def test_breakpoints_and_recursion():
    d = Debug("""\
        def fact(n):
            if n <= 1:
                return 1
            return n * fact(n - 1)

        r = fact(5)
        print("r =", r)
        """, breakpoints=[3])
    s = d.wait("stopped")
    assert s["reason"] == "breakpoint" and lines(s) == [3, 4, 4, 4, 4, 6], s
    assert names(s)[:5] == ["fact"] * 5
    # Locals of the outermost fact frame (index 4) via the frame command
    d.send(cmd="frame", frame=4)
    sc = d.wait("scopes")
    assert var(sc["scopes"], "n", "Locals")["value"] == "5", sc
    d.step("continue")
    d.wait("prompt")
    assert "r = 120" in d.text()
    d.close()


def test_step_over_recursive_call_and_out():
    d = Debug("""\
        def f(n):
            if n == 0:
                return 0
            v = f(n - 1)
            return v + n

        print(f(3))
        """, breakpoints=[4])
    s = d.wait("stopped"); assert lines(s) == [4, 7], s          # f(3)
    s = d.step("step_over")                                     # recursive call -> bp in f(2)
    assert lines(s) == [4, 4, 7] and s["reason"] == "breakpoint", s
    d.send(cmd="set_breakpoints", lines=[])
    s = d.step("step_over"); assert lines(s) == [5, 4, 7], s   # whole f(1) chain stepped over
    s = d.step("step_out"); assert lines(s) == [5, 7], s       # back in f(3), line after call
    d.step("continue"); d.wait("prompt")
    assert "6\n" in d.text()
    d.close()


def test_nested_functions_and_closures():
    d = Debug("""\
        def outer(k):
            total = 0
            def inner(x):
                return x * k
            for i in range(3):
                total += inner(i)
            return total

        print(outer(10))
        """, breakpoints=[4])
    s = d.wait("stopped")
    assert names(s) == ["outer.<locals>.inner", "outer", "<module>"], s
    assert var(s["scopes"], "x", "Locals")["value"] == "0"
    d.send(cmd="set_breakpoints", lines=[])
    # Returning lands mid-line 6; the next new line is the loop header (5).
    s = d.step("step_out"); assert lines(s)[0] == 5 and names(s)[0] == "outer", s
    d.step("continue"); d.wait("prompt")
    assert "30\n" in d.text()
    d.close()


def test_classes_and_lazy_children():
    d = Debug("""\
        class Point:
            def __init__(self, x, y):
                self.x = x
                self.y = y
            def norm2(self):
                return self.x ** 2 + self.y ** 2

        p = Point(3, 4)
        big = list(range(1_000_000))
        data = {"a": [1, 2, {"deep": True}], "p": p}
        n = p.norm2()
        """, breakpoints=[11])
    s = d.wait("stopped")
    p = var(s["scopes"], "p")
    assert p["type"] == "Point" and p["ref"], p
    d.send(cmd="children", ref=p["ref"])
    ch = d.wait("children")
    assert [i["name"] for i in ch["items"]] == ["x", "y"] and ch["total"] == 2, ch
    big = var(s["scopes"], "big")
    assert big["count"] == 1_000_000 and len(big["value"]) < 400, big
    t = time.time()
    d.send(cmd="children", ref=big["ref"], start=999_900, count=100)
    ch = d.wait("children")
    assert ch["total"] == 1_000_000 and ch["items"][-1] == {
        "name": "[999999]", "type": "int", "value": "999999", "changed": False} or \
        ch["items"][-1]["value"] == "999999", ch["items"][-1]
    assert time.time() - t < 0.5
    data = var(s["scopes"], "data")
    d.send(cmd="children", ref=data["ref"])
    ch = d.wait("children")
    assert [i["name"] for i in ch["items"]] == ["['a']", "['p']"], ch
    s2 = d.step("step_into")              # into norm2
    assert names(s2)[0] == "Point.norm2", s2
    assert d.step("continue")["t"] == "run_end"
    d.close()


def test_generator_stepping():
    d = Debug("""\
        def gen(n):
            for i in range(n):
                yield i * i

        out = []
        for v in gen(3):
            out.append(v)
        print(out)
        """, breakpoints=[3])
    s = d.wait("stopped"); assert names(s) == ["gen", "<module>"], s
    s = d.step("step_over")               # yield -> back to the consumer loop
    assert names(s) == ["<module>"] and lines(s) == [7], s
    s = d.step("continue")                # next yield hits the breakpoint again
    assert s["t"] == "stopped" and lines(s)[0] == 3
    assert var(s["scopes"], "i", "Locals")["value"] == "1"
    d.send(cmd="set_breakpoints", lines=[])
    d.step("continue"); d.wait("prompt")
    assert "[0, 1, 4]" in d.text()
    d.close()


def test_uncaught_exception_post_mortem():
    d = Debug("""\
        def divide(a, b):
            ratio = a / b
            return ratio

        def run():
            values = [4, 2, 0]
            return [divide(10, v) for v in values]

        run()
        """, breakpoints=[99])
    s = d.wait("stopped")
    assert s["reason"] == "exception" and "ZeroDivisionError" in s["exception"], s
    assert lines(s) == [2, 7, 9] and names(s)[0] == "divide", s
    assert var(s["scopes"], "b", "Locals")["value"] == "0"
    assert "ZeroDivisionError" in d.text()          # traceback printed in the Shell first
    d.step("continue"); d.wait("prompt")
    d.close()


def test_input_while_debugging():
    d = Debug("""\
        name = input("Name? ")
        greeting = "hi " + name
        print(greeting)
        """, breakpoints=[2])
    d.wait("input_request")
    d.send(cmd="input", d="Mert")
    s = d.wait("stopped")
    assert lines(s) == [2] and var(s["scopes"], "name")["value"] == "'Mert'", s
    d.step("continue"); d.wait("prompt")
    assert "hi Mert" in d.text()
    d.close()


def test_infinite_loop_pause_breakpoint_and_stop():
    d = Debug("""\
        import time
        n = 0
        while True:
            n += 1
            if n % 1000 == 0:
                time.sleep(0.001)
        """, breakpoints=[99])
    time.sleep(0.4)
    d.send(cmd="pause")                       # pause a running loop
    s = d.wait("stopped")
    assert s["reason"] == "pause" and lines(s)[0] in (3, 4, 5, 6), s
    d.send(cmd="set_breakpoints", lines=[4])
    s = d.step("continue")
    assert s["t"] == "stopped" and s["reason"] == "breakpoint" and lines(s) == [4], s
    d.send(cmd="set_breakpoints", lines=[])
    d.send(cmd="continue")
    d.wait("resumed")
    time.sleep(0.3)
    os.killpg(d.p.pid, signal.SIGKILL)        # what the app's Stop does
    d.p.wait(timeout=5)
    assert d.p.returncode == -signal.SIGKILL
    os.unlink(d.path)


def test_globals_after_normal_run():
    d = Debug("""\
        items = [1, 2, 3]
        def helper(): pass
        """, mode="--run")
    d.wait("prompt")
    d.send(cmd="globals")
    sc = d.wait("scopes")
    names_ = [i["name"] for i in sc["scopes"][0]["items"]]
    assert names_ == ["items", "helper"], names_       # dunders hidden
    d.send(cmd="exec", d="items.append(4)")
    d.wait("prompt")
    d.send(cmd="globals")
    sc = d.wait("scopes")
    it = var(sc["scopes"], "items")
    assert it["changed"] and it["count"] == 4, it
    d.close()


def test_stdlib_is_never_instrumented():
    d = Debug("""\
        import json, textwrap
        s = json.dumps({"a": [1, 2]})
        t = textwrap.shorten("hello world " * 10, 20)
        done = True
        """)
    s = d.wait("stopped")                 # entry
    seen = set()
    while True:
        s = d.step("step_into")
        if s["t"] != "stopped":
            break
        seen.update(f["file"] for f in s["frames"])
    assert seen == {os.path.basename(d.path)}, seen
    d.close()


def make_project(files):
    """Creates a temp folder with the given {relative path: source}."""
    root = tempfile.mkdtemp(prefix="egepy_proj_")
    for rel, src in files.items():
        full = os.path.join(root, rel)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w") as f:
            f.write(textwrap.dedent(src))
    return root


class ProjectDebug(Debug):
    """Debug session of `main` inside a folder, with per-file breakpoints."""

    def __init__(self, root, main, bp_map=None, mode="--debug"):
        self.path = os.path.join(root, main)
        args = _launch(PY, BACKEND, mode, self.path)
        if bp_map:
            args += ["--bp-json", json.dumps({os.path.join(root, k): v for k, v in bp_map.items()})]
        self.p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  cwd=root)
        self.events = []
        self.lines = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()

    def close(self):
        self.p.kill()
        self.p.wait()


PROJECT = {
    "main.py": """\
        import helper
        from pkg import util

        total = helper.add(2, 3)
        print("total", total, util.double(total))
        """,
    "helper.py": """\
        def add(a, b):
            s = a + b
            return s
        """,
    "pkg/__init__.py": "",
    "pkg/util.py": """\
        def double(x):
            return x * 2
        """,
}


def test_breakpoint_in_imported_module():
    root = make_project(PROJECT)
    d = ProjectDebug(root, "main.py", {"helper.py": [2]})
    s = d.wait("stopped")
    assert s["reason"] == "breakpoint", s
    assert [f["file"] for f in s["frames"]] == ["helper.py", "main.py"] and lines(s) == [2, 4], s
    assert os.path.realpath(s["frames"][0]["path"]) == os.path.realpath(os.path.join(root, "helper.py")), s["frames"][0]
    assert var(s["scopes"], "a", "Locals")["value"] == "2"
    # Add a breakpoint in a sub-package file while paused, then continue to it.
    d.send(cmd="set_breakpoints", files={os.path.join(root, "pkg/util.py"): [2]})   # (unresolved path, like the app's)
    s = d.step("continue")
    assert s["t"] == "stopped" and s["frames"][0]["file"] == "util.py" and lines(s)[0] == 2, s
    assert var(s["scopes"], "x", "Locals")["value"] == "5"
    d.send(cmd="set_breakpoints", files={})
    d.step("continue")
    d.wait("prompt")
    assert "total 5 10" in d.text()
    d.close()


def test_step_into_imported_module():
    root = make_project(PROJECT)
    d = ProjectDebug(root, "main.py", {"main.py": [4]})
    s = d.wait("stopped")
    assert lines(s) == [4], s
    s = d.step("step_into")
    assert s["frames"][0]["file"] == "helper.py" and lines(s)[0] == 2, s
    s = d.step("step_out")
    assert s["frames"][0]["file"] == "main.py" and lines(s)[0] == 5, s
    d.step("continue")
    d.close()


def test_post_mortem_and_explanation_in_module():
    root = make_project({
        "main.py": "import calc\nprint(calc.ratio(3, 0))\n",
        "calc.py": "def ratio(a, b):\n    return a / b\n",
    })
    d = ProjectDebug(root, "main.py", {"main.py": [99]})
    ev = d.wait("explain")
    assert ev["line"] == 2 and ev["file"].endswith("calc.py") and "`b` is 0" in ev["what"], ev
    s = d.wait("stopped")
    assert s["reason"] == "exception" and [f["file"] for f in s["frames"]] == ["calc.py", "main.py"], s
    d.step("continue")
    d.close()


def test_multi_file_overhead_stays_low():
    root = make_project({
        "main.py": """\
            import time, json, helper2
            t = time.perf_counter()
            helper2.spin(3_000_000)
            json.dumps(list(range(1000)))
            print("SPIN %.3f" % (time.perf_counter() - t))
            """,
        "helper2.py": "def spin(n):\n    total = 0\n    for i in range(n):\n        total += i\n    return total\n",
    })
    times = {}
    for mode, bps in (("--run", None), ("--debug", {"main.py": [5]})):
        d = ProjectDebug(root, "main.py", bps, mode=mode)
        d.until(lambda e: e["t"] == "stopped" or (e["t"] == "out" and "SPIN" in e["d"]), timeout=60)
        if d.events[-1]["t"] == "stopped":
            d.send(cmd="continue")
        d.wait("prompt", timeout=60)
        times[mode] = float(d.text().split("SPIN ")[1].split()[0])
        d.close()
    print("   3M-iteration loop in an imported module: run %.3fs, debug %.3fs" % (times["--run"], times["--debug"]))
    assert times["--debug"] < times["--run"] * 1.5 + 0.05, times


# -- Stage 4: advanced debugger ---------------------------------------------

def watch(items, expr):
    for it in items:
        if it["name"] == expr:
            return it
    raise KeyError(expr)


def test_conditional_breakpoint():
    d = Debug("""\
        total = 0
        for i in range(1000):
            total += i
        print("done", total)
        """, conditions={3: "i == 500"})
    s = d.wait("stopped")
    assert s["reason"] == "breakpoint" and lines(s) == [3], s
    assert var(s["scopes"], "i")["value"] == "500", s
    # Condition still checked after continuing: i == 500 never happens again.
    e = d.step("continue")
    assert e["t"] == "run_end", e
    assert "done 499500" in d.text()
    d.close()


def test_conditional_breakpoint_in_function_and_changed_live():
    d = Debug("""\
        def f(n):
            k = n * 2
            return k

        out = [f(x) for x in range(50)]
        print(sum(out))
        """, conditions={2: "n % 20 == 19"})
    s = d.wait("stopped")
    assert var(s["scopes"], "n", "Locals")["value"] == "19", s
    # Replace the condition while paused; the next stop honours the new one.
    d.send(cmd="set_breakpoints", files={d.path: [{"line": 2, "cond": "n == 45"}]})
    s = d.step("continue")
    assert s["t"] == "stopped" and var(s["scopes"], "n", "Locals")["value"] == "45", s
    d.send(cmd="set_breakpoints", files={d.path: [2]})          # now unconditional
    s = d.step("continue")
    assert var(s["scopes"], "n", "Locals")["value"] == "46", s
    d.send(cmd="set_breakpoints", files={})
    d.step("continue")
    d.wait("prompt")
    assert "2450" in d.text()
    d.close()


def test_condition_errors_stop_with_a_message():
    d = Debug("""\
        for i in range(3):
            x = i
        y = 1
        """, conditions={2: "undefined_thing > 1", 3: "i ==="})
    s = d.wait("stopped")
    assert lines(s) == [2] and "NameError" in s["message"] and "undefined_thing" in s["message"], s
    d.send(cmd="set_breakpoints", files={d.path: [{"line": 3, "cond": "i ==="}]})
    s = d.step("continue")
    assert lines(s) == [3] and "SyntaxError" in s["message"], s
    d.step("continue")
    d.close()


def test_watches_follow_stops_frames_and_idle():
    d = Debug("""\
        data = [1, 2, 3]
        def g(a):
            b = a + 1
            return b
        r = g(10)
        data.append(r)
        """, breakpoints=[4], watches=["data", "b * 2", "missing"])
    s = d.wait("stopped")
    w = s["watches"]
    assert watch(w, "b * 2")["value"] == "22", w
    assert watch(w, "missing")["error"] and "NameError" in watch(w, "missing")["value"], w
    data = watch(w, "data")
    assert data["value"] == "[1, 2, 3]" and data.get("ref"), data
    d.send(cmd="children", ref=data["ref"], start=0, count=10)   # watch values expand like variables
    ch = d.wait("children")
    assert [i["value"] for i in ch["items"]] == ["1", "2", "3"], ch
    # Caller frame: `b` does not exist there.
    d.send(cmd="frame", frame=1)
    sc = d.wait("scopes")
    assert watch(sc["watches"], "b * 2")["error"], sc["watches"]
    # The list changes while paused (Watches panel edit).
    d.send(cmd="set_watches", exprs=["a"])
    d.send(cmd="watch", frame=0)
    ev = d.wait("watches")
    assert [i["value"] for i in ev["items"]] == ["10"], ev
    d.send(cmd="set_watches", exprs=["data", "len(data)"])
    d.step("continue")
    d.wait("prompt")
    d.send(cmd="globals")                                       # idle: evaluated in __main__
    sc = d.wait("scopes")
    assert watch(sc["watches"], "len(data)")["value"] == "4", sc["watches"]
    assert watch(sc["watches"], "data")["changed"], sc["watches"]
    d.close()


def test_run_to_cursor():
    d = Debug("""\
        def h(n):
            s = 0
            for i in range(n):

                s += i
            return s

        print(h(5), h(3))
        """)
    s = d.wait("stopped")
    assert s["reason"] == "entry"
    d.send(cmd="run_to", path=d.path, line=4)                  # blank line -> snaps to 5
    s = d.until(lambda e: e["t"] in ("stopped", "run_end"))
    assert s["reason"] == "cursor" and lines(s) == [5, 8], s
    assert var(s["scopes"], "i", "Locals")["value"] == "0", s
    e = d.step("continue")                                     # one-shot: no more stops
    assert e["t"] == "run_end", e
    assert "10 3" in d.text()
    d.close()


def test_run_to_cursor_from_start_skips_entry_stop():
    d = Debug("""\
        a = 1
        b = 2
        c = a + b
        """, run_to=3)
    s = d.wait("stopped")
    assert s["reason"] == "cursor" and lines(s) == [3], s
    assert var(s["scopes"], "b")["value"] == "2"
    d.step("continue")
    d.close()


def test_shell_runs_in_paused_frame():
    d = Debug("""\
        def area(w, h):
            result = w * h
            return result

        print("area", area(3, 4))
        """, breakpoints=[2])
    s = d.wait("stopped")
    p = d.wait("paused_prompt")
    assert p["p"] == ">>> ", p
    d.send(cmd="exec", d="w * 100")
    sc = d.wait("scopes")
    assert "300" in d.text(), d.text()
    d.wait("paused_prompt")
    d.send(cmd="exec", d="h = 10")                              # writes reach the real local
    sc = d.wait("scopes")
    h = var(sc["scopes"], "h", "Locals")
    assert h["value"] == "10" and h["changed"], h
    d.wait("paused_prompt")
    d.send(cmd="exec", d="print('still', h)")                   # highlight is relative to the stop
    sc = d.wait("scopes")
    assert var(sc["scopes"], "h", "Locals")["changed"], sc
    d.wait("paused_prompt")
    d.send(cmd="exec", d="for k in range(2):")                  # continuation lines
    assert d.wait("paused_prompt")["p"] == "... "
    d.send(cmd="exec", d="    print('k', k)")
    d.wait("paused_prompt")
    d.send(cmd="exec", d="")
    d.wait("paused_prompt")
    assert "k 0\nk 1" in d.text(), d.text()
    d.send(cmd="exec", d="1 / 0")                               # errors don't end the session
    d.wait("paused_prompt")
    assert "ZeroDivisionError" in d.text()
    d.send(cmd="exec", d="exit()")
    d.wait("paused_prompt")
    assert "ignored while the debugger is paused" in d.text()
    # Frame 1 (<module>) is selected: names resolve there.
    d.send(cmd="frame", frame=1)
    d.wait("scopes")
    d.send(cmd="exec", d="print('mod', area.__name__)")
    d.wait("paused_prompt")
    assert "mod area" in d.text()
    e = d.step("continue")
    d.wait("prompt")
    assert "area 30" in d.text(), d.text()                      # 3 * 10, not 3 * 4
    d.close()


def test_ctrl_c_at_paused_prompt_keeps_session():
    d = Debug("""\
        x = 1
        y = 2
        """)
    d.wait("stopped")
    d.wait("paused_prompt")
    d.p.send_signal(signal.SIGINT)
    d.wait("paused_prompt")
    assert "KeyboardInterrupt" in d.text()
    s = d.step("step_over")
    assert s["t"] == "stopped" and lines(s) == [2], s
    d.step("continue")
    d.close()


def test_conditional_breakpoint_overhead():
    """A conditional breakpoint inside a hot loop: one callback + eval per
    iteration, nothing elsewhere. Compared with a settrace debugger (bdb)."""
    src = """\
        import time
        t = time.perf_counter()
        total = 0
        for i in range(1_000_000):
            total += i
        print("COND %.3f" % (time.perf_counter() - t))
        """
    d = Debug(src, conditions={5: "i == -1"})
    d.wait("prompt", timeout=120)
    t = float(d.text().split("COND ")[1].split()[0])
    d.close()
    print("   1M iterations, conditional breakpoint inside the loop: %.3fs" % t)
    assert t < 3.0, t


# -- Threads ----------------------------------------------------------------

TWO_THREADS = """\
import threading, time
def worker():
    for i in range(5):
        time.sleep(0.01)
        x = i * 2
t = threading.Thread(target=worker, name="worker-1")
t.start()
for j in range(5):
    time.sleep(0.01)
    y = j + 1
t.join()
print("end", y)
"""


def test_stepping_follows_the_stepped_thread():
    d = Debug(TWO_THREADS)
    s = d.wait("stopped")
    names = set()
    while s["t"] == "stopped":
        names.add((s["frames"][0]["name"], s.get("thread")))
        s = d.step("step_into")
    assert names == {("<module>", None)}, names        # never jumps into the worker
    assert "end 5" in d.text()
    d.close()


def test_breakpoint_in_another_thread():
    d = Debug(TWO_THREADS, breakpoints=[5])
    s = d.wait("stopped")
    assert s["thread"] == "worker-1" and s["frames"][0]["name"] == "worker", s
    assert var(s["scopes"], "i", "Locals")["value"] == "0"
    s = d.step("step_over")                             # stepping stays in that thread
    assert s["thread"] == "worker-1" and s["frames"][0]["name"] == "worker", s
    seen = 1
    while True:
        s = d.step("continue")
        if s["t"] != "stopped":
            break
        assert s["thread"] == "worker-1" and lines(s)[0] == 5, s
        seen += 1
    assert seen == 5 and "end 5" in d.text(), (seen, d.text())
    d.close()


def test_two_threads_on_one_breakpoint_take_turns():
    d = Debug("""\
        import threading
        def work(n):
            r = n * n
            return r
        ts = [threading.Thread(target=work, args=(k,), name="w%d" % k) for k in range(3)]
        for t in ts: t.start()
        for t in ts: t.join()
        print("joined")
        """, breakpoints=[3])
    stopped = []
    while True:
        s = d.until(lambda e: e["t"] in ("stopped", "run_end"), timeout=20)
        if s["t"] == "run_end":
            break
        stopped.append(s.get("thread"))
        d.send(cmd="continue")
    assert sorted(stopped) == ["w0", "w1", "w2"], stopped
    assert "joined" in d.text()
    d.close()


def test_output_of_other_threads_while_paused():
    d = Debug("""\
        import threading, time
        def chatter():
            for i in range(3):
                print("t", i, sep="", end=" ")
                time.sleep(0.05)
        t = threading.Thread(target=chatter)
        t.start()
        t.join()
        print("end")
        """, breakpoints=[8])
    s = d.wait("stopped")                              # main paused on t.join()...
    time.sleep(0.4)                                     # ...while the thread prints
    d.step("continue")
    d.wait("prompt")
    assert d.text().replace("\n", "") == "t0 t1 t2 end", repr(d.text())
    d.close()


def test_exact_repr_prefix_of_huge_values():
    """Huge values are not repr()'d whole, yet what is shown is exactly the
    beginning of repr() (and repr() itself when it fits)."""
    import importlib.util
    spec = importlib.util.spec_from_file_location("dbg", os.path.join(ROOT, "Resources/Backend/egepy_debugger.py"))
    dbg = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(dbg)
    big = list(range(5000))
    cases = [big, tuple(big), {i: str(i) for i in range(3000)}, set(range(4000)), frozenset(range(4000)),
             [[1, 2]] * 2000, ["x" * 500] * 1500, {"k": big}, "a" * 200000, ("it's " * 50000),
             ('say "hi" ' + "it's ") * 20000, ('"quoted" ' * 30000), "é\n\t" * 60000, [3, 1, 2], {"b": 1, "a": 2}]
    for v in cases:
        full = repr(v)
        got = dbg.exact_repr(v, 300)
        assert len(got) >= min(300, len(full)), (type(v), len(got))
        assert full.startswith(got[:300]) and (len(full) > 300 or got == full), (type(v), got[:80], full[:80])


if __name__ == "__main__":
    only = sys.argv[1:]
    failed = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_") and (not only or name in only):
            try:
                fn()
                print("ok  ", name)
            except Exception as e:
                failed += 1
                print("FAIL", name, "-", repr(e)[:600])
    sys.exit(1 if failed else 0)
