"""EgePy lab test harness: runs one user program for one test case.

    python3 -I -B -u -X utf8 egepy_testrun.py [--hide-prompts] [--seed VALUE]
            [--input-lines N] [--report REPORT.json] FILE

stdin holds the test's input (one line per ``input()`` call); stdout and
stderr are the program's own. With ``--hide-prompts`` the text passed to
``input()`` (e.g. "Enter a number: ") is not written, so expected outputs
need not contain prompts. ``--seed`` calls ``random.seed(VALUE)`` first (an
int when it looks like one). Running out of input raises EOFError as usual
(programs that read until EOF keep working); the report records how many
input() calls were made versus the N lines given, so the app can say
"the test gave 2 input lines, the program asked for a 3rd" or warn about
unused lines. The report is written as JSON at exit. The traceback of an uncaught exception starts at the
user's code (no harness frames); the exit status is 1 then.
The process makes itself a process group leader so a timeout can kill the
program together with any children it started.
"""

import sys
_STARTUP_MODULES = frozenset(sys.modules)     # what plain `python3 file.py` has loaded

import builtins
import os
import traceback
import types

_THIS = os.path.abspath(__file__)


REPORT = {"input_calls": 0, "input_lines": 0, "uncaught": None}


def _option(argv, name):
    if name in argv:
        i = argv.index(name)
        if i + 1 < len(argv):
            value = argv[i + 1]
            del argv[i:i + 2]
            return value
    return None


def main(argv):
    argv = list(argv)
    seed = _option(argv, "--seed")
    lines = _option(argv, "--input-lines")
    REPORT["input_lines"] = int(lines) if lines and lines.isdigit() else 0
    hide = "--hide-prompts" in argv
    args = [a for a in argv if not a.startswith("--")]
    path = os.path.abspath(args[0])
    try:
        os.setpgid(0, 0)
    except OSError:
        pass

    site_dir = os.environ.get("EGEPY_SITE_PACKAGES")
    if site_dir and os.path.isdir(site_dir):
        # where Python puts a user site: just before the global site-packages
        # (the same as egepy_backend.add_egepy_site - Run and Run in Terminal)
        import site
        before = list(sys.path)
        site.addsitedir(site_dir)
        added = [p for p in sys.path if p not in before]
        rest = [p for p in sys.path if p not in added]
        global_sites = set(site.getsitepackages())
        at = next((i for i, p in enumerate(rest) if p in global_sites), len(rest))
        sys.path[:] = rest[:at] + added + rest[at:]

    stdin = sys.stdin

    def test_input(prompt=""):
        REPORT["input_calls"] += 1
        if not hide:
            sys.stdout.write(str(prompt))
            sys.stdout.flush()
        line = stdin.readline()
        if not line:
            # Python's own message; the app tells the user what happened
            # (from the report: more input() calls than input lines).
            raise EOFError("EOF when reading a line")
        return line[:-1] if line.endswith("\n") else line

    builtins.input = test_input
    # Plain Python's recursion budget for the program (this harness's own
    # frames are added; the program sees and sets its own view of the limit).
    real_get, real_set = sys.getrecursionlimit, sys.setrecursionlimit
    depth, f = 0, sys._getframe()
    while f is not None:
        depth += 1
        f = f.f_back
    offset = depth          # exec's <module> frame sits on top of these
    real_set(real_get() + offset)
    sys.getrecursionlimit = lambda: real_get() - offset
    sys.setrecursionlimit = lambda n: real_set(n + offset)
    if seed is not None:
        import random
        s = seed.strip()
        random.seed(int(s) if s.lstrip("-").isdigit() else s)
    sys.argv = [path]
    sys.path.insert(0, os.path.realpath(os.path.dirname(path)))   # as `python3 file.py` does
    # The program's own random.py (etc.) is imported like in plain Python,
    # even if this harness loaded that module name for itself.
    folder = os.path.dirname(path)
    own = {e[:-3] for e in os.listdir(folder) if e.endswith(".py")} | \
          {e for e in os.listdir(folder) if os.path.isfile(os.path.join(folder, e, "__init__.py"))}
    for n in own:
        if n in sys.modules and n not in _STARTUP_MODULES:
            for m in [m for m in sys.modules if m == n or m.startswith(n + ".")]:
                del sys.modules[m]
    module = types.ModuleType("__main__")
    module.__dict__.update({"__builtins__": builtins, "__file__": path, "__cached__": None,
                            "__loader__": None, "__spec__": None, "__package__": None})
    sys.modules["__main__"] = module
    try:
        with open(path, "rb") as f:
            code = compile(f.read(), path, "exec", dont_inherit=True)
        exec(code, module.__dict__)
    except SystemExit as e:
        sys.stdout.flush()
        c = e.code
        if c is None or c == 0:
            return 0
        if not isinstance(c, int):
            sys.stderr.write("%s\n" % (c,))
            return 1
        return c
    except BaseException as e:      # noqa: B902
        sys.stdout.flush()
        REPORT["uncaught"] = type(e).__name__
        tb = e.__traceback__
        while tb is not None and os.path.abspath(tb.tb_frame.f_code.co_filename) == _THIS:
            tb = tb.tb_next
        te = traceback.TracebackException(type(e), e, tb)
        # (input() is the harness's: its frame is not the user's business)
        def strip(t):
            t.stack = traceback.StackSummary.from_list([f for f in t.stack if os.path.abspath(f.filename) != _THIS])
            for sub in (t.__cause__, t.__context__):
                if sub is not None:
                    strip(sub)
        strip(te)
        sys.stderr.write("".join(te.format()))
        return 1
    sys.stdout.flush()
    return 0


if __name__ == "__main__":
    report = _option(sys.argv, "--report")
    status = main(sys.argv[1:])
    if report:
        try:
            import json
            with open(report, "w") as f:
                json.dump(REPORT, f)
        except Exception:
            pass
    try:
        sys.stdout.flush()
    except Exception:
        pass
    os._exit(status)
