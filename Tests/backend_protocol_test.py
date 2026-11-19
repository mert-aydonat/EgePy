"""Protocol tests for Resources/Backend/egepy_backend.py.
Run:  Vendor/python/bin/python3 Tests/backend_protocol_test.py
"""
import json, os, signal, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from egepy_launch import cmd as _launch  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PY = os.path.join(ROOT, "Vendor/python/bin/python3")
BACKEND = os.path.join(ROOT, "Resources/Backend/egepy_backend.py")


class Session:
    def __init__(self, source=None):
        args = _launch(PY, BACKEND)
        if source is not None:
            fd, self.path = tempfile.mkstemp(suffix=".py")
            os.write(fd, source.encode()); os.close(fd)
            args += ["--run", self.path]
        self.p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.events = []

    def until(self, pred, timeout=20):
        end = time.time() + timeout
        while time.time() < end:
            line = self.p.stdout.readline()
            if not line:
                raise AssertionError("backend exited: " + self.p.stderr.read().decode())
            ev = json.loads(line)
            self.events.append(ev)
            if pred(ev):
                return ev
        raise AssertionError("timeout; events=%r" % self.events[-5:])

    def send(self, **cmd):
        self.p.stdin.write((json.dumps(cmd) + "\n").encode()); self.p.stdin.flush()

    def text(self, streams=("stdout", "stderr")):
        return "".join(e["d"] for e in self.events if e["t"] == "out" and e["s"] in streams)

    def close(self):
        self.p.kill(); self.p.wait()


def test_order_and_input():
    s = Session("import sys\nprint('a')\nprint('b', file=sys.stderr)\nprint('c')\n"
                "name = input('Name: ')\nprint('hi', name)\nimport os\nos.system('echo from-child')\n")
    s.until(lambda e: e["t"] == "input_request")
    outs = [(e["s"], e["d"]) for e in s.events if e["t"] == "out"]
    joined = "".join(d for _, d in outs)
    assert joined == "a\nb\nc\nName: ", joined
    merged = []                                   # consecutive chunks of one stream merged
    for stream, data in outs:
        if merged and merged[-1][0] == stream:
            merged[-1] = (stream, merged[-1][1] + data)
        else:
            merged.append((stream, data))
    assert merged == [("stdout", "a\n"), ("stderr", "b\n"), ("stdout", "c\nName: ")], merged
    s.send(cmd="input", d="Mert")
    s.until(lambda e: e["t"] == "prompt")
    assert "hi Mert\n" in s.text(), s.text()
    assert "from-child\n" in s.text(), s.text()
    # REPL keeps the script namespace
    s.send(cmd="exec", d="name * 2")
    s.until(lambda e: e["t"] == "prompt")
    assert "'MertMert'" in s.text(), s.text()
    s.close()


def test_flood_is_coalesced():
    s = Session("for i in range(200000): print(i)\n")
    t = time.time()
    s.until(lambda e: e["t"] == "prompt", timeout=60)
    dt = time.time() - t
    outs = [e for e in s.events if e["t"] == "out"]
    txt = s.text()
    assert txt.endswith("199999\n") and txt.count("\n") == 200000
    assert len(outs) < 2000, len(outs)
    print("   flood: 200k lines in %.2fs, %d messages" % (dt, len(outs)))
    s.close()


def test_traceback_and_interrupt():
    s = Session("def f():\n    1/0\nf()\n")
    s.until(lambda e: e["t"] == "prompt")
    err = s.text(("stderr",))
    assert "ZeroDivisionError" in err and "egepy_backend" not in err, err
    s.send(cmd="exec", d="import time\nwhile True: time.sleep(0.01)")
    s.until(lambda e: e["t"] == "prompt")  # continuation prompt
    s.send(cmd="exec", d="")
    time.sleep(0.5)
    os.killpg(s.p.pid, signal.SIGINT)
    s.until(lambda e: e["t"] == "prompt" and e["p"] == ">>> ")
    assert "KeyboardInterrupt" in s.text(("stderr",))
    s.close()


def test_eof_and_syntax_error():
    s = Session("try:\n    input()\nexcept EOFError:\n    print('got eof')\nx = (\n")
    s.until(lambda e: e["t"] == "prompt")
    assert "SyntaxError" in s.text(("stderr",)) and "got eof" not in s.text()
    s.close()
    s = Session("try:\n    input('> ')\nexcept EOFError:\n    print('got eof')\n")
    s.until(lambda e: e["t"] == "input_request")
    s.send(cmd="eof")
    s.until(lambda e: e["t"] == "prompt")
    assert "got eof" in s.text()
    s.close()


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn(); print("ok", name)
