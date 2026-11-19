"""Print flood stress test of the backend's output path (no app needed).

The REPL prints 300k lines, many rounds in a row, while this test reads the
event pipe the way the app does: at most 160 KB per 1/60 s frame (so the
backend's pipes really fill up), and asking for the globals at every prompt
like the app. Every round must end with all output followed by the prompt,
within ROUND_LIMIT seconds; a stuck round is a deadlock in the output path.

(Found this way: Channel.send() emptied the stdout buffer into the internal
pipe while holding the channel lock, and the pump thread that empties that
pipe waited for the same lock - about one flood in 15-100 froze.)

Run:  Vendor/python/bin/python3 Tests/flood_test.py [rounds=100] [backend_dir]
"""
import json
import os
import select
import statistics
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from egepy_launch import cmd as _launch  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PY = os.path.join(ROOT, "Vendor/python/bin/python3")
LINES = 300_000
EXPECTED = sum(len(str(i)) + 1 for i in range(LINES))
ROUND_LIMIT = 10.0
FRAME, BUDGET = 1 / 60, 160 * 1024


class Backend:
    def __init__(self, backend_dir):
        folder = tempfile.mkdtemp(prefix="egepy_flood_")
        path = os.path.join(folder, "main.py")
        with open(path, "w") as f:
            f.write("x = 1\n")
        self.p = subprocess.Popen(_launch(PY, os.path.join(backend_dir, "egepy_backend.py"), "--run", path),
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd=folder,
                                  env={k: v for k, v in os.environ.items() if not k.startswith("PYTHON")})
        self.fd = self.p.stdout.fileno()
        self.buf = b""

    def send(self, **cmd):
        self.p.stdin.write((json.dumps(cmd) + "\n").encode())
        self.p.stdin.flush()

    def events(self, deadline):
        """Events, read like the app reads them (a budget per frame)."""
        while time.time() < deadline:
            while b"\n" in self.buf:
                line, self.buf = self.buf.split(b"\n", 1)
                yield json.loads(line)
            frame_start = time.time()
            ready, _, _ = select.select([self.fd], [], [], max(0.0, min(FRAME, deadline - frame_start)))
            if ready:
                data = os.read(self.fd, BUDGET)
                if not data:
                    return
                self.buf += data
                time.sleep(max(0.0, FRAME - (time.time() - frame_start)))

    def until_prompt(self, limit):
        out = []
        for ev in self.events(time.time() + limit):
            if ev["t"] == "out" and ev["s"] == "stdout":
                out.append(ev["d"])
            elif ev["t"] == "prompt":
                self.send(cmd="globals")              # like the app, at every prompt
                return ev["p"], "".join(out)
        return None, "".join(out)

    def close(self):
        self.p.kill()
        self.p.wait()


def main(argv):
    rounds = int(argv[0]) if argv else 100
    backend_dir = argv[1] if len(argv) > 1 else os.path.join(ROOT, "Resources/Backend")
    b = Backend(backend_dir)
    times, failed = [], None
    try:
        prompt, _ = b.until_prompt(15)
        assert prompt == ">>> ", "no first prompt"
        for i in range(1, rounds + 1):
            b.send(cmd="exec", d="for i in range(%d): print(i)" % LINES)
            prompt, _ = b.until_prompt(ROUND_LIMIT)
            if prompt != "... ":
                failed = "round %d: no '... ' prompt" % i
                break
            t0 = time.time()
            b.send(cmd="exec", d="")
            prompt, out = b.until_prompt(ROUND_LIMIT)
            dt = time.time() - t0
            times.append(dt)
            if prompt != ">>> " or len(out) != EXPECTED or not out.endswith("%d\n" % (LINES - 1)):
                failed = "round %d: stuck after %.1fs - got %d of %d characters, prompt %r" % (
                    i, dt, len(out), EXPECTED, prompt)
                break
    finally:
        b.close()
    if times:
        print("%d rounds of %d lines (read at the app's pace): fastest %.3f s, median %.3f s, slowest %.3f s"
              % (len(times), LINES, min(times), statistics.median(times), max(times)))
    if failed:
        print("FAIL", failed)
        return 1
    print("passed: no round got stuck")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
