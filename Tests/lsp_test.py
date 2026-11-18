"""Tests for the language process (Resources/Backend/egepy_lsp.py).

Run:  Vendor/python/bin/python3 Tests/lsp_test.py
Uses Vendor/tools (jedi, parso, pyflakes) and, when present, the packages
installed with EgePy's package manager (numpy, matplotlib).
"""
import json
import os
import queue
import statistics
import subprocess
import sys
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PY = os.path.join(ROOT, "Vendor/python/bin/python3")
LSP = os.path.join(ROOT, "Resources/Backend/egepy_lsp.py")
SITE = os.path.expanduser("~/Library/Application Support/EgePy/python/lib/python3.13/site-packages")
HAVE_NUMPY = os.path.isdir(os.path.join(SITE, "numpy"))


class Client:
    def __init__(self):
        env = dict(os.environ, EGEPY_TOOLS=os.path.join(ROOT, "Vendor/tools"), EGEPY_SITE_PACKAGES=SITE)
        self.p = subprocess.Popen([PY, "-I", "-B", "-u", LSP], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, env=env, text=True)
        self.q = queue.Queue()
        self.next_id = 0
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.p.stdout:
            self.q.put(json.loads(line))

    def send(self, method, **params):
        self.next_id += 1
        self.p.stdin.write(json.dumps({"id": self.next_id, "method": method, "params": params}) + "\n")
        self.p.stdin.flush()
        return self.next_id

    def wait(self, rid, timeout=30):
        end = time.time() + timeout
        while time.time() < end:
            msg = self.q.get(timeout=max(0.01, end - time.time()))
            if msg.get("id") == rid:
                if "error" in msg:
                    raise AssertionError(msg["error"] + "\n" + msg.get("trace", ""))
                return msg
        raise AssertionError("timeout waiting for %s" % rid)

    def call(self, method, **params):
        return self.wait(self.send(method, **params))["result"]

    def at(self, method, source, marker="|", path="/tmp/egepy_lsp_test/demo.py"):
        """Request at the position of `marker` in source (marker removed)."""
        i = source.index(marker)
        before = source[:i]
        line = before.count("\n") + 1
        col = len(before) - (before.rfind("\n") + 1)
        return self.call(method, source=source.replace(marker, "", 1), path=path, line=line, column=col)

    def close(self):
        self.p.kill()


def labels(result):
    items = result["items"] if isinstance(result, dict) else result
    return [i["label"] for i in items]


def test_completion(c):
    assert "print" in labels(c.at("complete", "pri|"))
    src = "class Account:\n    def deposit(self, amount):\n        pass\n\nacc = Account()\nacc.|"
    assert "deposit" in labels(c.at("complete", src))
    assert "join" in labels(c.at("complete", "import os\nos.path.|"))
    items = c.at("complete", "def area(width, height):\n    pass\n\narea(wi|")["items"]
    w = [i for i in items if i["label"] == "width="]          # keyword argument suggestion
    assert w and w[0]["kind"] == "param" and w[0].get("insert") == "width=", items[:5]
    # Our own tools are invisible to user code.
    assert not any(l.startswith("jedi") or l.startswith("pyflakes") for l in labels(c.at("complete", "import je|"))), \
        labels(c.at("complete", "import je|"))


def test_resolve_docs(c):
    res = c.at("complete", "import math\nmath.sq|")
    i = labels(res).index("sqrt")
    r = c.call("resolve", gen=res["gen"], index=i)
    assert "sqrt(" in r["detail"] and "square root" in r["doc"].lower(), r
    c.at("complete", "pri|")                                   # a newer list...
    assert c.call("resolve", gen=res["gen"], index=i) is None  # ...makes the old index stale


def test_hover(c):
    src = 'def greet(name):\n    """Say hello to someone."""\n    return "hi " + name\n\ngre|et("Ada")\n'
    h = c.at("hover", src)
    assert "greet(name)" in h["markdown"] and "Say hello" in h["markdown"], h
    assert "*function*" not in h["markdown"], h               # no "function demo" line for the user's own file
    h = c.at("hover", "import math\nmath.sq|rt(2)\n")
    assert "math" in h["markdown"] and "sqrt" in h["markdown"], h


def test_signature(c):
    src = "def box(width, height, depth=1):\n    pass\n\nbox(1, |"
    sigs = c.at("signature", src)
    assert sigs and sigs[0]["active"] == 1, sigs
    label = sigs[0]["label"]
    names = [label[s:e] for s, e in sigs[0]["params"]]
    assert names == ["width", "height", "depth=1"], names


def test_definition(c):
    src = "def helper():\n    return 1\n\nx = hel|per()\n"
    d = c.at("definition", src)
    assert d and d[0]["line"] == 1 and "source" not in d[0], d
    d = c.at("definition", "import os\nos.path.jo|in('a', 'b')\n")
    assert d and d[0]["path"] and d[0]["path"].endswith(".py") and "def join" in d[0]["source"], \
        (d[0]["path"] if d else d)


def test_lint(c):
    src = "import os\nimport sys\n\ndef f():\n    unused = 1\n    return undefined_name\n\nprint(sys.argv)\n"
    items = c.call("lint", source=src, path="/tmp/x.py")
    codes = {i["code"]: i for i in items}
    assert codes["UnusedImport"]["line"] == 1 and codes["UnusedImport"]["unnecessary"], items
    assert codes["UnusedImport"]["column"] == 7 and codes["UnusedImport"]["endColumn"] == 9, codes["UnusedImport"]
    assert codes["UnusedVariable"]["line"] == 5 and codes["UnusedVariable"]["unnecessary"]
    u = codes["UndefinedName"]
    assert u["severity"] == "error" and u["line"] == 6 and u["column"] == 11 and u["endColumn"] == 25, u
    syn = c.call("lint", source="def f(:\n    pass\n", path="/tmp/x.py")
    assert syn and syn[0]["code"] == "SyntaxError" and syn[0]["severity"] == "error", syn
    assert c.call("lint", source="print('ok')\n", path="/tmp/x.py") == []


def test_superseded_requests(c):
    big = "\n".join("v%d = %d" % (i, i) for i in range(3000)) + "\n"
    c.send("lint", source=big, path="/tmp/big.py")          # keeps the worker busy
    ids = [c.send("complete", source="pri", path="/tmp/s.py", line=1, column=3) for _ in range(5)]
    msgs = [c.wait(i) for i in ids]
    assert msgs[-1].get("result") is not None and "print" in labels(msgs[-1]["result"])
    assert any(m.get("cancelled") for m in msgs[:-1]), msgs


def test_numpy_and_latency(c):
    # A realistic ~150-line file; completions at many positions.
    body = []
    for i in range(30):
        body.append("def func_%d(values, factor=2):\n    total = 0\n    for v in values:\n"
                    "        total += v * factor\n    return total\n" % i)
    head = "import os\nimport math\n" + ("import numpy as np\n" if HAVE_NUMPY else "")
    src = head + "\n".join(body) + "\n"
    probes = ["math.|", "os.path.|", "func_1|", "'abc'.|", "[1, 2].|"]
    if HAVE_NUMPY:
        probes += ["np.|", "np.linalg.|", "np.zeros(3).|"]
    for p in probes:                                           # warm-up pass
        c.at("complete", src + p)
    wall, server = [], []
    for _ in range(6):
        for p in probes:
            t = time.perf_counter()
            i = c.send("complete", **_params(src + p))
            m = c.wait(i)
            wall.append((time.perf_counter() - t) * 1000)
            server.append(m["ms"])
    if HAVE_NUMPY:
        assert "array" in labels(c.at("complete", src + "np.ar|"))
    p50, p95 = statistics.median(wall), sorted(wall)[int(len(wall) * 0.95) - 1]
    print("   completion latency (%d requests, %s): p50 %.1f ms, p95 %.1f ms, max %.1f ms (server p50 %.1f ms)"
          % (len(wall), "numpy included" if HAVE_NUMPY else "no numpy", p50, p95, max(wall),
             statistics.median(server)))
    assert p50 < 100, "median completion %.1f ms" % p50


def _params(src_with_marker):
    i = src_with_marker.index("|")
    before = src_with_marker[:i]
    return {"source": src_with_marker.replace("|", "", 1), "path": "/tmp/egepy_lsp_test/lat.py",
            "line": before.count("\n") + 1, "column": len(before) - (before.rfind("\n") + 1)}


if __name__ == "__main__":
    only = sys.argv[1:]
    client = Client()
    failed = 0
    try:
        for name, fn in list(globals().items()):
            if name.startswith("test_") and (not only or name in only):
                try:
                    fn(client)
                    print("ok  ", name)
                except Exception as e:
                    failed += 1
                    print("FAIL", name, "-", repr(e)[:700])
    finally:
        client.close()
    sys.exit(1 if failed else 0)
