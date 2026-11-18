"""Debug by Expressions (Resources/Backend/egepy_exprs.py) tests.

Meaning must not change: every program below prints a trace of which
sub-expressions ran, in which order, how many times. Its output (stdout and
stderr, tracebacks included) must be identical between a normal Run, an
expression-mode run that just continues, and an expression-mode run stepped
with F7 at every single expression / line.

Run:  Vendor/python/bin/python3 Tests/expr_test.py
"""
import os
import signal
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from debugger_test import Debug, ProjectDebug, make_project, lines, var  # noqa: E402

TRACE = """\
log = []
def t(x, tag=None):
    log.append(tag if tag is not None else x)
    return x
"""

PROGRAMS = {
    "short_circuit_and_ternary": """
print(t(0, 'a') and t(1, 'b'), t(1, 'c') or t(2, 'd'), t(0, 'e') or t(0, 'f') or t(5, 'g'))
print(t(1, 'x') if t(False, 'c1') else t(2, 'y'), t(3, 'p') if t(True, 'c2') else t(4, 'q'))
print(not t(0, 'not'), -t(3, 'neg'), t(None, 'n') is None)
print(log)
""",
    "chained_comparison": """
print(t(1, 'a') < t(2, 'b') < t(3, 'c'))
print(t(5, 'a2') < t(2, 'b2') < t(9, 'never'))
print(t(1, 'a3') == t(1, 'b3') != t(2, 'c3') in t([2], 'd3'))
print(log)
""",
    "assignment_targets": """
a = [1, 2, 3]
d = {'k': 1}
class O: pass
o = O(); o.v = 1
a[t(1, 'i')] += t(10, 'x')
d[t('k', 'key')] += 1
o.v += t(5, 'ov')
a[t(0, 'j')] = t(99, 'val')
x, *rest = t([1, 2, 3], 'unpack')
(p, q), r = t((1, 2), 'pq'), t(3, 'r')
a[t(0, 's1'):t(2, 's2')] = [7]
o.w = d[t('k', 'key2')] = t(42, 'multi')
del a[t(0, 'del')]
n = 0
n += t(1, 'inc')
n -= -t(2, 'dec')
print(a, d, o.v, o.w, x, rest, p, q, r, n)
print(log)
""",
    "walrus_comprehensions_lambda": """
if (n := t(5, 'n')) > 3:
    print('n', n)
print([y := t(i, 'c') * 2 for i in range(3) if t(i, 'f') != 1], y)
print({k: t(v, 'dv') for k, v in zip('ab', [1, 2])}, {t(i, 's') % 2 for i in range(4)})
g = (t(i, 'g') for i in range(3))
print(next(g), list(g))
print([[t(i * j, 'nested') for j in range(2)] for i in range(2)])
print([v for v in t([3, 1], 'src') if (w := t(v, 'w')) > 1], w)
f = lambda z, w=t(2, 'default'): t(z, 'lz') + w
print(f(1), f(1, 5), (lambda: t('inner', 'il'))())
print(sorted([3, 1, 2], key=lambda q: t(-q, 'key')))
class C:
    base = 10
    vals = [t(i, 'classcomp') for i in range(2)]
print(C.vals)
print(log)
""",
    "f_strings": """
w = 8
n = 3
print(f"{t(3, 'fs')!r:>{t(w, 'width')}}|{t(1.5, 'p'):.{t(2, 'prec')}f}|{n=}|{t('s', 'str')!s}")
print(f"{'nested ' + f'{t(1, \"inner\")}'}", f"{{literal}}", f"{t(2, 'a') + t(3, 'b')}")
print(log)
""",
    "generators_and_yield": """
def gen():
    got = yield t(1, 'y1')
    t(got, 'got')
    yield from t([2, 3], 'yf')
    return t('done', 'ret')
g = gen()
print(next(g)); print(g.send('hello')); print(next(g))
try:
    next(g)
except StopIteration as e:
    print('stop', e.value)
def counter(k):
    i = 0
    while t(i, 'cond') < k:
        yield t(i, 'val')
        i += 1
print(list(counter(3)), sum(t(x, 'genexp') for x in counter(2)))
import asyncio
async def co(v):
    await asyncio.sleep(0)
    return t(v, 'co') * 2
async def main():
    return [await co(1), await co(t(2, 'arg'))]
print(asyncio.run(main()))
print(log)
""",
    "try_except_with_match_classes": """
def risky(v):
    return 10 / t(v, 'div')
for v in (2, 0):
    try:
        print(risky(v))
    except (t(ValueError, 'exc1'), ZeroDivisionError) as e:
        print('caught', type(e).__name__, t(v, 'inexc'))
    else:
        t('else', 'else')
    finally:
        t(v, 'fin')
class Base:
    def hi(self):
        return t('base', 'bhi')
class Kid(Base):
    def hi(self):
        return super().hi() + t('!', 'kid')
print(Kid().hi())
def deco(fn):
    t(fn.__name__, 'deco')
    return fn
@deco
def h(a, *args, k=t(1, 'kw'), **kw):
    return (a, args, k, kw)
print(h(t(1, 'a1'), *t([2, 3], 'star'), **t({'z': 4}, 'dstar')))
counter = 0
def inc():
    global counter
    counter += t(1, 'inc')
inc(); inc()
def outer():
    x = 0
    def inner():
        nonlocal x
        x += t(1, 'nl')
    inner(); inner()
    return x
print(counter, outer())
assert t(True, 'assert'), t('msg', 'never')
match t({'kind': 'pt', 'x': 1}, 'subj'):
    case {'kind': 'pt', 'x': xv} if t(xv, 'guard') > 0:
        print('match', xv)
    case _:
        print('no')
with open(__file__) as fh:
    print(len(t(fh.readline(), 'with')) > 0)
import math
print(t(math.floor(t(2.5, 'fl')), 'outer'), max(*t([1, 5, 2], 'mx')), t('a', 'm').upper())
xa: int = t(3, 'ann')
def annotated(a: int = t(4, 'adef')) -> str:
    return str(a)
print(xa, annotated(), [1, 2, 3][t(1, 'lo'):], {**t({'a': 1}, 'dsplat'), 'b': 2})
print(log)
""",
    "uncaught_error_in_subexpression": """
values = [1, 2]
idx = t(5, 'idx')
print(values[0] + values[idx])
""",
}


def normalize(text, path):
    return text.replace(path, "<file>").replace(os.path.basename(path), "<file>")


def streams(d):
    out = "".join(e["d"] for e in d.events if e["t"] == "out" and e["s"] == "stdout")
    err = "".join(e["d"] for e in d.events if e["t"] == "out" and e["s"] == "stderr")
    return normalize(out, d.path), normalize(err, d.path)


def explains(d):
    return [{k: v for k, v in e.items() if k != "file"} for e in d.events if e["t"] == "explain"]


def run_normal(src):
    d = Debug(src, mode="--run")
    try:
        d.wait("prompt", timeout=30)
        return streams(d), explains(d)
    finally:
        d.close()


def run_expr(src, step_all=False, max_steps=20000):
    """Expression mode; `step_all`: F7 at every stop until the program ends."""
    d = Debug(src, expressions=True)
    stops = []
    try:
        ev = d.until(lambda e: e["t"] in ("stopped", "run_end"))
        steps = 0
        while ev["t"] == "stopped":
            stops.append(ev)
            steps += 1
            assert steps < max_steps, "too many steps"
            cmd = "step_into" if step_all and ev["reason"] != "exception" else "continue"
            ev = d.step(cmd)
        d.wait("prompt", timeout=30)
        return streams(d), explains(d), stops
    finally:
        d.close()


# ---------------------------------------------------------------------------
# 1. Meaning is unchanged (order, exactly once, short-circuits, ...)

def make_equivalence_test(name, body):
    src = TRACE + body

    def test():
        normal, n_explain = run_normal(src)
        cont, c_explain, _ = run_expr(src)
        stepped, s_explain, stops = run_expr(src, step_all=True)
        assert normal[0] or normal[1], "program printed nothing"
        assert cont == normal, "continue run differs:\n%r\n%r" % (cont, normal)
        assert stepped == normal, "stepped run differs:\n%r\n%r" % (stepped, normal)
        assert c_explain == n_explain and s_explain == n_explain, (c_explain, n_explain)
        expr_stops = sum(1 for s in stops if s.get("expr"))
        assert expr_stops > 10, "expression stops expected, got %d" % expr_stops
        print("   %-34s %4d stops, identical output" % (name, len(stops)))
    return test


for _name, _body in PROGRAMS.items():
    globals()["test_same_meaning_" + _name] = make_equivalence_test(_name, _body)


def test_before_after_pairs_once_in_order():
    """Every `before` is followed by exactly one `after` of the same range
    (unless an exception unwinds it); short-circuited parts never appear."""
    src = TRACE + "r = t(0, 'a') and t(1, 'skip')\nz = t(1, 'b') < t(2, 'c') < t(3, 'd')\n"
    _, _, stops = run_expr(src, step_all=True)
    seq = [(s["expr"]["phase"], tuple(s["expr"]["range"])) for s in stops
           if s.get("expr") and s["frames"][0]["name"] == "<module>"]
    stack = []
    for phase, rng in seq:
        if phase == "before":
            stack.append(rng)
        else:
            assert stack and stack.pop() == rng, (phase, rng, stack)
    assert not stack, stack
    # the right side of `and` (t(1, 'skip'), line 5) is never evaluated
    assert not any(r[0] == 5 and r[1] >= 18 for _, r in seq), seq
    befores = [r for p, r in seq if p == "before" and r[0] == 6]
    assert len(befores) == len(set(befores)), "a sub-expression ran twice: %r" % befores


# ---------------------------------------------------------------------------
# 2. Recursion depth is unchanged

RECURSION = """\
import sys
def fact(n):
    return 1 if n <= 1 else n * fact(n - 1)
print(len(str(fact(900))))
def depth(n):
    return 0 if n == 0 else 1 + depth(n - 1)
best = 0
for k in range(980, 1000):
    try:
        depth(k)
        best = k
    except RecursionError:
        break
print("max depth", best)
"""


def test_recursion_limit_unchanged():
    normal, _ = run_normal(RECURSION)
    cont, _, _ = run_expr(RECURSION)
    assert cont == normal, (cont, normal)
    assert normal[0].startswith("2270\n"), normal       # fact(900) has 2270 digits
    # Stopped 900 levels deep, step by expressions, then continue.
    d = Debug(RECURSION, expressions=True, conditions={3: "n == 1"})
    s = d.wait("stopped")
    assert len(s["frames"]) == 901, len(s["frames"])
    for _ in range(6):
        s = d.step("step_into")
        assert s["t"] == "stopped", s
    d.step("continue")
    d.wait("prompt", timeout=30)
    assert streams(d) == normal, (streams(d), normal)
    d.close()
    print("   " + normal[0].strip().replace("\n", ", "))


# ---------------------------------------------------------------------------
# 3. Errors: the failing sub-expression, clean tracebacks, same explanation

def test_error_marks_failing_subexpression():
    src = "values = [1, 2]\nidx = 5\nprint(values[0] + values[idx])\n"
    for expressions in (True, False):
        d = Debug(src, expressions=expressions)
        d.wait("stopped")
        s = d.step("continue")
        assert s["reason"] == "exception", s
        assert s["error_range"]["range"] == [3, 19, 3, 30], s["error_range"]    # values[idx]
        assert s["error_range"]["path"] == d.path
        err = streams(d)[1]
        assert "egepy" not in err and "__egepy" not in err, err
        d.step("continue")
        d.close()
    # Error inside a call nested in an expression: innermost user frame.
    src2 = "def conv(s):\n    return int(s) * 2\n\ntotal = 1 + conv('x')\n"
    d = Debug(src2, expressions=True)
    d.wait("stopped")
    s = d.step("continue")
    assert s["error_range"]["range"] == [2, 12, 2, 18], s["error_range"]          # int(s)
    d.close()


def test_traceback_and_explanation_identical_while_stepping():
    src = TRACE + PROGRAMS["uncaught_error_in_subexpression"]
    normal, n_explain = run_normal(src)
    stepped, s_explain, _ = run_expr(src, step_all=True)
    assert "IndexError" in normal[1] and "~~~~~~^^^^^" in normal[1], normal[1]
    assert stepped == normal and s_explain == n_explain, (stepped, normal)


# ---------------------------------------------------------------------------
# 4. F7 enters the user's own functions (and modules), never library code

def test_step_into_own_functions_not_library():
    src = """\
import json
def square(v):
    return v * v
def to_json(o):
    return {"sq": square(o.n)}
class P:
    n = 3
data = sorted([3, 1, 2], key=square)
text = json.dumps(P(), default=to_json)
print(data, text)
"""
    stepped, _, stops = run_expr(src, step_all=True)
    names = {s["frames"][0]["name"] for s in stops}
    assert {"square", "to_json"} <= names, names
    assert all(f["path"].endswith(".py") and f["path"] == stops[0]["frames"][0]["path"]
               for s in stops for f in s["frames"]), "stopped outside the user's file"
    assert stepped[0] == "[1, 2, 3] {\"sq\": 9}\n", stepped


def test_step_into_own_module():
    root = make_project({
        "main.py": "import helper\nprint(helper.add(2, 3) * 10)\n",
        "helper.py": "def add(a, b):\n    s = a + b\n    return s\n",
    })
    d = ProjectDebug(root, "main.py")
    d.p.kill()
    d.p.wait()
    import subprocess, queue, threading
    from debugger_test import PY, BACKEND
    d.p = subprocess.Popen([PY, "-I", "-B", "-X", "utf8", BACKEND, "--debug", d.path, "--expressions"],
                           stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=root)
    d.events, d.lines = [], queue.Queue()
    threading.Thread(target=d._read, daemon=True).start()
    ev = d.wait("stopped")
    seen = []
    while ev["t"] == "stopped":
        if ev.get("expr"):
            seen.append((ev["frames"][0]["file"], ev["expr"]["path"].endswith(ev["frames"][0]["file"])))
        ev = d.step("step_into")
    assert ("helper.py", True) in seen, seen
    assert "50" in d.text()
    d.close()


# ---------------------------------------------------------------------------
# 5. Value labels use the safe repr (bounded size and time)

def test_value_labels_are_safe():
    src = """\
class Bad:
    def __repr__(self):
        raise ValueError("no repr")
class Slow:
    def __repr__(self):
        while True:
            pass
b = Bad()
s = Slow()
big = list(range(100000))
mixed = [1, Bad()]
print("ok", type(b).__name__, type(s).__name__, len(big))
"""
    d = Debug(src, expressions=True)
    ev = d.wait("stopped")
    values = {}
    started = time.time()
    while ev["t"] == "stopped":
        for v in ev.get("values", []):
            values[v["range"][0]] = v["value"]
        ev = d.step("step_into")
    took = time.time() - started
    assert values[8] == "<repr failed: ValueError>", values
    assert values[9] == "<repr took too long>", values
    assert len(values[10]) <= 301 and values[10].startswith("[0, 1, 2"), values[10]
    # repr([1, Bad()]) itself raises: nothing true to show but the reason
    assert values[11] == "<repr failed: ValueError>", values[11]
    assert "ok Bad Slow 100000" in d.text()
    assert took < 15, took
    d.close()


# ---------------------------------------------------------------------------
# 6. input() in the middle of an expression; Stop and Ctrl+C while waiting

def test_input_inside_expression():
    src = "n = int(input('n? '))\nprint(n * 2)\n"
    d = Debug(src, expressions=True)
    ev = d.wait("stopped")
    while not (ev["t"] == "input_request"):
        d.send(cmd="step_into")
        ev = d.until(lambda e: e["t"] in ("stopped", "input_request"))
    d.send(cmd="input", d="21")
    ev = d.wait("stopped")
    assert ev["expr"]["phase"] == "after" and ev["values"][-1]["value"] == "'21'", ev
    ev = d.step("step_into")
    assert ev["values"][-1]["value"] == "21", ev                    # int(...) finished
    d.step("continue")
    d.wait("prompt")
    assert "n? 21\n42\n" in d.text() or "42" in d.text(), d.text()
    d.close()
    # Stop (kill) while input() waits in expression mode
    d = Debug(src, expressions=True)
    d.wait("stopped")
    d.send(cmd="continue")
    d.wait("input_request")
    d.p.kill()
    assert d.p.wait(timeout=5) != 0
    d.close() if False else os.unlink(d.path)
    # Ctrl+C while input() waits: same traceback as a normal run
    tracebacks = []
    for expressions in (False, True):
        d = Debug(src, mode="--debug", expressions=expressions)
        d.wait("stopped")
        d.send(cmd="continue")
        d.wait("input_request")
        d.p.send_signal(signal.SIGINT)
        d.wait("prompt")
        tracebacks.append(streams(d)[1])
        d.close()
    assert "KeyboardInterrupt" in tracebacks[0] and tracebacks[0] == tracebacks[1], tracebacks
    assert "__egepy" not in tracebacks[1]


def test_continue_from_inside_a_stepped_call():
    src = "def tax(p):\n    return p * 0.18\n\ntotal = 10 * 3 + tax(10)\nprint('total', total)\n"
    d = Debug(src, expressions=True)
    s = d.wait("stopped")
    while s["frames"][0]["name"] != "tax":
        s = d.step("step_into")
    e = d.step("continue")
    assert e["t"] == "run_end", e
    assert "total 31.8" in d.text()
    d.close()


def test_normal_debug_is_not_instrumented():
    d = Debug("x = 1\ny = x + 1\n")
    d.wait("stopped")
    s = d.step("step_into")
    assert "expr" not in s and "values" not in s, s
    d.step("continue")
    d.close()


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
                print("FAIL", name, "-", repr(e)[:900])
    sys.exit(1 if failed else 0)
