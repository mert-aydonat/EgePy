"""Print flood stress tests of the backend's output path (no app needed).

Every scenario runs ROUNDS rounds (100) and each round must finish within
LIMIT (1 s; 3 s for the stderr scenarios) with exactly the right output - a
stuck round is a deadlock.

Events are read the way the app reads them: a reader thread drains the
backend's pipe into a queue that holds at most 4 MB (EventQueue in
Backend.swift - when it is full the reader stops, and the backend's pipe
fills: backpressure), and the "UI" takes at most 160 KB per 1/60 s frame.
Like the app, the globals are requested at every prompt.

Scenarios (Vendor/python/bin/python3 Tests/flood_test.py [name ...] [-r ROUNDS]):

  stdout        REPL prints 300k lines (C-level sys.stdout)
  slowread      the same, but events are read 160 KB per frame straight from the
                pipe, so the backend's pipes are always full (the old deadlock
                showed up here within ~35 rounds)
  stderr        300k lines to sys.stderr (EgePy's Python writer)
  mixed         300k lines alternating stdout/stderr - order checked line by line
  cwrite        300k os.write(1, ...) calls (C level, bypassing sys.stdout)
  input         a flood, then input(): the prompt, the request and the answer
  interrupt     Ctrl+C (SIGINT) during a flood: KeyboardInterrupt, then the prompt
  debug         Debug, no stops (a fresh process per round)
  debug_bp      Debug, stop at a breakpoint after every flood, then continue
  expr          Debug by Expressions, no stops
  expr_bp       Debug by Expressions, breakpoint after every flood
  testrun       the lab test harness running a test whose program floods
  threads       P2: a thread floods non-stop while two threads hit breakpoints
                (the debugger's stop lock + stdout flushes under it)
  backpressure  P3: the "UI" stops taking events until the backend blocks under
                its channel lock; meanwhile a 300 KB input answer is sent and
                Ctrl+C is pressed; then the UI resumes
  lsp           P4: requests with a large source while nobody reads the
                language process's answers (it blocks under its output lock)

(Found this way: Channel.send() emptied the stdout buffer into the internal
pipe while holding the channel lock, and the pump thread that empties that
pipe waited for the same lock - about one flood in 15-100 froze.)
"""
import collections
import json
import os
import select
import signal
import statistics
import subprocess
import sys
import tempfile
import textwrap
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from egepy_launch import cmd as _launch  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PY = os.path.join(ROOT, "Vendor/python/bin/python3")
BACKEND_DIR = os.environ.get("EGEPY_BACKEND_DIR") or os.path.join(ROOT, "Resources/Backend")
N = 300_000
EXPECTED = "".join("%d\n" % i for i in range(N))
ROUNDS = 100
LIMIT = 1.0
# stderr goes through EgePy's Python writer, which keeps it in order with
# stdout line by line (a stderr flood is rare in real programs): 3 s.
LIMITS = {"stderr": 3.0, "mixed": 3.0}
FRAME, BUDGET, MAX_PENDING = 1 / 60, 160 * 1024, 4 * 1024 * 1024


class Stuck(Exception):
    pass


# --------------------------------------------------------------------------- the app's reading model
class EventQueue:
    """Bounded like Backend.swift's EventQueue (the reader waits above 4 MB)."""

    def __init__(self):
        self.cond = threading.Condition()
        self.items = collections.deque()
        self.pending = 0
        self.closed = False

    def push(self, ev, cost):
        with self.cond:
            while not self.closed and self.pending > MAX_PENDING:
                self.cond.wait()
            self.items.append((ev, cost))
            self.pending += cost
            self.cond.notify_all()

    def take(self, timeout):
        with self.cond:
            if not self.items:
                self.cond.wait(timeout)
            if not self.items:
                return None
            ev, cost = self.items.popleft()
            self.pending -= cost
            self.cond.notify_all()
            return ev, cost

    def close(self):
        with self.cond:
            self.closed = True
            self.cond.notify_all()


class Session:
    def __init__(self, args, folder, slow_reader=False):
        self.p = subprocess.Popen(_launch(PY, os.path.join(BACKEND_DIR, "egepy_backend.py"), *args),
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  cwd=folder, env={k: v for k, v in os.environ.items() if not k.startswith("PYTHON")})
        self.q = EventQueue()
        self.budget = BUDGET
        self.write_lock = threading.Lock()
        self.slow_reader = slow_reader
        threading.Thread(target=self._reader, daemon=True).start()
        threading.Thread(target=lambda: self.p.stderr.read(), daemon=True).start()

    def _lines(self):
        """The event pipe's lines - read freely like the app's reader thread, or
        (slow_reader) at most 160 KB per frame straight from the pipe, so the
        backend's pipes stay full all the time."""
        if not self.slow_reader:
            yield from self.p.stdout
            return
        fd, buf = self.p.stdout.fileno(), b""
        while True:
            frame = b""
            while len(frame) < BUDGET:                     # up to 160 KB this frame
                ready = select.select([fd], [], [], 0 if frame else 1.0)[0]
                if not ready:
                    break
                data = os.read(fd, BUDGET - len(frame))
                if not data:
                    break
                frame += data
            if not frame:
                if self.p.poll() is not None:
                    return
                continue
            buf += frame
            *lines, buf = buf.split(b"\n")
            for line in lines:
                yield line + b"\n"
            time.sleep(FRAME)

    def _reader(self):
        for line in self._lines():
            try:
                ev = json.loads(line)
            except ValueError:
                if self.q.closed:            # killed by close() in the middle of a line
                    return
                ev = {"t": "_bad_line", "d": line[:200].decode("utf-8", "replace")}
            self.q.push(ev, len(ev["d"].encode()) if ev["t"] == "out" else 64)
        self.q.push({"t": "_eof"}, 0)

    def send(self, **cmd):
        """Returns how long the write took (it blocks while the pipe is full)."""
        data = (json.dumps(cmd) + "\n").encode()
        t0 = time.time()
        with self.write_lock:
            self.p.stdin.write(data)
            self.p.stdin.flush()
        return time.time() - t0

    def until(self, pred, limit, out=None):
        """Takes events at the UI's pace until pred(ev); out collects [(stream, text)]."""
        deadline = time.time() + limit
        while True:
            now = time.time()
            if now >= deadline:
                raise Stuck("no matching event within %.1fs" % limit)
            got = self.q.take(min(FRAME, deadline - now))
            if got is None:
                continue
            ev, cost = got
            self.budget -= cost
            while self.budget <= 0:                     # the UI's per-frame budget
                time.sleep(FRAME)
                self.budget += BUDGET
            if ev["t"] == "_eof":
                raise Stuck("the backend exited")
            if ev["t"] == "_bad_line":
                raise AssertionError("a protocol line was cut: %r" % ev["d"])
            if ev["t"] == "out" and out is not None:
                out.append((ev["s"], ev["d"]))
            if ev["t"] == "prompt" and not ev.get("paused"):
                self.send(cmd="globals")                # like the app
            if pred(ev):
                return ev

    def prompt(self, limit, out=None):
        return self.until(lambda e: e["t"] == "prompt" and not e.get("paused"), limit, out)

    def close(self):
        self.q.close()
        try:
            os.killpg(self.p.pid, signal.SIGKILL)
        except OSError:
            self.p.kill()
        self.p.wait()


def folder_with(source):
    d = tempfile.mkdtemp(prefix="egepy_flood_")
    path = os.path.join(d, "main.py")
    with open(path, "w") as f:
        f.write(textwrap.dedent(source))
    return d, path


def text_of(out, stream=None):
    return "".join(t for s, t in out if stream is None or s == stream)


def check(cond, what):
    if not cond:
        raise AssertionError(what)


# --------------------------------------------------------------------------- scenarios
def repl_rounds(setup, code, verify, rounds, slow_reader=False):
    d, path = folder_with("x = 1\n")
    s = Session(["--run", path], d, slow_reader)
    try:
        s.prompt(15)
        for line in setup:
            s.send(cmd="exec", d=line)
            s.prompt(5)
        for _ in range(rounds):
            out = []
            t0 = time.time()
            s.send(cmd="exec", d=code)
            s.prompt(LIMIT, out)
            yield time.time() - t0
            verify(out)
    finally:
        s.close()


def sc_stdout(rounds):
    def verify(out):
        got = text_of(out, "stdout")
        check(got == EXPECTED, "stdout: %d of %d characters" % (len(got), len(EXPECTED)))
    return repl_rounds([], "_ = [print(i) for i in range(%d)]" % N, verify, rounds)


def sc_slowread(rounds):
    def verify(out):
        got = text_of(out, "stdout")
        check(got == EXPECTED, "slowread: %d of %d characters" % (len(got), len(EXPECTED)))
    return repl_rounds([], "_ = [print(i) for i in range(%d)]" % N, verify, rounds, slow_reader=True)


def sc_stderr(rounds):
    def verify(out):
        got = text_of(out, "stderr")
        check(got == EXPECTED and not text_of(out, "stdout"), "stderr: %d of %d characters" % (len(got), len(EXPECTED)))
    return repl_rounds(["import sys"], "_ = [print(i, file=sys.stderr) for i in range(%d)]" % N, verify, rounds)


def verify_alternating(out):
    """Even numbers on stderr, odd on stdout - every line whole, in order."""
    check(text_of(out) == EXPECTED, "mixed: the merged text differs")
    partial, partial_stream = "", None
    for stream, text in out:
        parts = text.split("\n")
        if partial and partial_stream != stream:
            raise AssertionError("mixed: a line was split between stdout and stderr")
        parts[0] = partial + parts[0]
        for line in parts[:-1]:
            want = "stderr" if int(line) % 2 == 0 else "stdout"
            check(stream == want, "mixed: %s on %s" % (line, stream))
        partial = parts[-1]
        partial_stream = stream if partial else None


def sc_mixed(rounds):
    return repl_rounds(["import sys"], "_ = [print(i, file=sys.stderr if i %% 2 == 0 else sys.stdout) for i in range(%d)]"
                       % N, verify_alternating, rounds)


def sc_cwrite(rounds):
    def verify(out):
        check(text_of(out, "stdout") == EXPECTED, "os.write: %d characters" % len(text_of(out, "stdout")))
    return repl_rounds(["import os"], "_ = [os.write(1, b'%%d\\n' %% i) for i in range(%d)]" % N, verify, rounds)


def sc_input(rounds):
    d, path = folder_with("x = 1\n")
    s = Session(["--run", path], d)
    try:
        s.prompt(15)
        for _ in range(rounds):
            out = []
            t0 = time.time()
            s.send(cmd="exec", d="_ = [print(i) for i in range(%d)]; name = input('name: ')" % N)
            ev = s.until(lambda e: e["t"] == "input_request", LIMIT, out)
            check(text_of(out, "stdout") == EXPECTED + "name: " and ev.get("prompt") == "name: ",
                  "input: output before the request")
            s.send(cmd="input", d="ada")
            s.prompt(LIMIT, out)
            yield time.time() - t0
    finally:
        s.close()


def sc_interrupt(rounds):
    d, path = folder_with("x = 1\n")
    s = Session(["--run", path], d)
    try:
        s.prompt(15)
        for _ in range(rounds):
            out = []
            s.send(cmd="exec", d="_ = [print(i) for i in range(100_000_000)]")
            s.until(lambda e: e["t"] == "out", 5, out)
            time.sleep(0.05)
            t0 = time.time()
            os.killpg(s.p.pid, signal.SIGINT)
            s.prompt(LIMIT, out)
            yield time.time() - t0
            check("KeyboardInterrupt" in text_of(out, "stderr"), "interrupt: no KeyboardInterrupt")
    finally:
        s.close()


FLOOD = "for i in range(%d): print(i)\n" % N


def fresh_rounds(extra, rounds):
    """A new debug session per round; it stops at the first line (like the
    app's Debug without breakpoints), then runs to the end."""
    d, path = folder_with(FLOOD)
    args = ["--debug", path] + extra
    for _ in range(rounds):
        t0 = time.time()
        s = Session(args, d)
        try:
            out = []
            ev = s.until(lambda e: e["t"] in ("stopped", "run_end"), LIMIT, out)
            if ev["t"] == "stopped":
                check(ev.get("reason") == "entry", "debug: stopped for %r" % ev.get("reason"))
                s.send(cmd="continue")
                ev = s.until(lambda e: e["t"] == "run_end", LIMIT, out)
            dt = time.time() - t0
            check(ev.get("exit") == 0 and text_of(out, "stdout") == EXPECTED,
                  "%s: exit %s, %d characters" % (args, ev.get("exit"), len(text_of(out, "stdout"))))
        finally:
            s.close()
        yield dt


def sc_debug(rounds):
    return fresh_rounds([], rounds)


def sc_expr(rounds):
    return fresh_rounds(["--expressions"], rounds)


def bp_rounds(extra, rounds):
    d, path = folder_with("for r in range(%d):\n    for i in range(%d): print(i)\n    mark = r\n" % (rounds, N))
    s = Session(["--debug", path, "--bp-json", json.dumps({path: [3]})] + extra, d)
    try:
        out = []
        s.until(lambda e: e["t"] == "stopped", 15, out)
        for r in range(rounds):
            check(text_of(out, "stdout") == EXPECTED, "breakpoint round %d: %d characters" % (r, len(text_of(out))))
            out = []
            t0 = time.time()
            s.send(cmd="continue")
            ev = s.until(lambda e: e["t"] in ("stopped", "run_end"), LIMIT, out)
            yield time.time() - t0
            if r < rounds - 1:
                check(ev["t"] == "stopped" and ev["frames"][0]["line"] == 3, "breakpoint: %r" % ev.get("t"))
    finally:
        s.close()


def sc_debug_bp(rounds):
    return bp_rounds([], rounds)


def sc_expr_bp(rounds):
    return bp_rounds(["--expressions"], rounds)


def sc_testrun(rounds):
    d, path = folder_with(FLOOD)
    harness = os.path.join(BACKEND_DIR, "egepy_testrun.py")
    for _ in range(rounds):
        report = os.path.join(d, "report.json")
        t0 = time.time()
        p = subprocess.run(_launch(PY, harness, "--input-lines", "0", "--report", report, path, unbuffered=True),
                           capture_output=True, text=True, cwd=d, timeout=30)
        dt = time.time() - t0
        check(p.returncode == 0 and p.stdout == EXPECTED, "testrun: exit %d, %d characters" % (p.returncode, len(p.stdout)))
        yield dt


def sc_threads(rounds):
    src = """\
    import threading
    done = False
    def flood():                  # ~2 MB/s: the UI keeps up, so stop times are not backlog
        import time
        k = 0
        while not done:
            for _ in range(200):
                print(k)
                k += 1
            time.sleep(0.001)
    def other():
        for r in range(%d):
            other_mark = r
    f = threading.Thread(target=flood, name="flood")
    o = threading.Thread(target=other, name="other")
    f.start()
    o.start()
    for r in range(%d):
        main_mark = r
    o.join()
    done = True
    f.join()
    """ % (rounds, rounds)
    d, path = folder_with(src)
    lines = textwrap.dedent(src).splitlines()
    bps = [i + 1 for i, l in enumerate(lines) if l.strip().startswith(("other_mark", "main_mark"))]
    s = Session(["--debug", path, "--bp-json", json.dumps({path: bps})], d)
    try:
        out = []
        s.until(lambda e: e["t"] == "stopped", 15, out)
        stops = 1
        while True:
            t0 = time.time()
            s.send(cmd="continue")
            ev = s.until(lambda e: e["t"] in ("stopped", "run_end"), LIMIT, out)
            yield time.time() - t0
            if ev["t"] == "run_end":
                break
            stops += 1
        check(stops == 2 * rounds, "threads: %d stops, expected %d" % (stops, 2 * rounds))
        nums = text_of(out, "stdout").split("\n")[:-1]
        check(nums == [str(i) for i in range(len(nums))] and len(nums) > 1000,
              "threads: the flood thread's lines are not 0..%d in order" % len(nums))
    finally:
        s.close()


def sc_backpressure(rounds):
    """P3. The UI stops taking events: the reader fills its 4 MB and waits, the
    backend's pump thread then blocks writing to the event pipe *while holding
    the channel lock*, and the program blocks on its stdout pipe. While that
    lasts, a 300 KB input answer is written (the command reader must still take
    it) and, every other round, Ctrl+C is pressed. Then the UI resumes; the
    round's time is how long the rest takes beyond showing the backlog."""
    d, path = folder_with("x = 1\n")
    s = Session(["--run", path], d)
    lines = 800_000
    big = "A" * 300_000
    try:
        s.prompt(15)
        for r in range(rounds):
            out = []
            interrupt = r % 2 == 1
            s.send(cmd="exec", d="_ = [print(i) for i in range(%d)]; name = input('name: '); print(len(name))" % lines)
            s.until(lambda e: e["t"] == "out", 5, out)
            deadline = time.time() + 5
            while s.q.pending <= MAX_PENDING and time.time() < deadline:   # UI paused: queue fills up
                time.sleep(0.005)
            check(s.q.pending > MAX_PENDING, "backpressure: the queue never filled")
            time.sleep(0.05)                                                # the backend now waits
            wrote = s.send(cmd="input", d=big)
            check(wrote < LIMIT, "backpressure: a 300 KB command took %.2fs to write" % wrote)
            if interrupt:
                os.killpg(s.p.pid, signal.SIGINT)
            backlog = s.q.pending / (BUDGET / FRAME)                       # time the UI needs to show it
            t0 = time.time()                                                # UI resumes
            s.prompt(LIMIT + backlog + 1, out)
            dt = time.time() - t0 - backlog
            if interrupt:
                check("KeyboardInterrupt" in text_of(out, "stderr"), "backpressure: no KeyboardInterrupt")
                if "name: " in text_of(out, "stdout"):          # Ctrl+C came after input() took the answer
                    pass
                more = []
                s.send(cmd="exec", d="print('after')")
                s.prompt(LIMIT, more)
                check(text_of(more, "stdout") == "after\n", "backpressure: REPL after Ctrl+C: %r" % text_of(more)[:80])
            else:
                got = text_of(out, "stdout")
                check(got.endswith("name: 300000\n") and got.startswith("0\n1\n"),
                      "backpressure: output/answer wrong (%d characters)" % len(got))
            yield dt
    finally:
        s.close()


def sc_lsp(rounds):
    """P4. 20 completion requests with a 100 KB source each are written while
    nobody reads the answers: the server blocks writing them under its output
    lock, but its reader thread must keep taking requests."""
    site = tempfile.mkdtemp(prefix="egepy_flood_site_")
    env = dict(os.environ, EGEPY_TOOLS=os.path.join(ROOT, "Vendor/tools"), EGEPY_SITE_PACKAGES=site)
    p = subprocess.Popen([PY, "-I", "-B", "-u", os.path.join(BACKEND_DIR, "egepy_lsp.py")], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env)
    source = "".join("value_%d = %d\n" % (i, i) for i in range(6000)) + "valu"
    lines = source.count("\n") + 1
    answers = collections.deque()
    reading = threading.Event()
    reading.set()

    def reader():
        for line in p.stdout:
            reading.wait()
            answers.append(json.loads(line))
    threading.Thread(target=reader, daemon=True).start()
    rid = 0
    try:
        for _ in range(rounds):
            reading.clear()                        # nobody reads the answers
            t0 = time.time()
            ids = []
            for _ in range(20):
                rid += 1
                ids.append(rid)
                p.stdin.write((json.dumps({"id": rid, "method": "complete", "params": {
                    "source": source, "line": lines, "column": 4, "path": "/tmp/egepy_flood_lsp.py"}}) + "\n").encode())
                p.stdin.flush()
            wrote = time.time() - t0
            check(wrote < LIMIT, "lsp: 2 MB of requests took %.2fs to write" % wrote)
            time.sleep(0.05)
            t1 = time.time()
            reading.set()
            want = set(ids)
            while want and time.time() - t1 < LIMIT:
                while answers:
                    want.discard(answers.popleft().get("id"))
                time.sleep(0.002)
            check(not want, "lsp: %d of 20 answers missing" % len(want))
            yield max(wrote, time.time() - t1)
    finally:
        p.kill()
        p.wait()


SCENARIOS = {
    "stdout": sc_stdout, "slowread": sc_slowread, "stderr": sc_stderr, "mixed": sc_mixed, "cwrite": sc_cwrite, "input": sc_input,
    "interrupt": sc_interrupt, "debug": sc_debug, "debug_bp": sc_debug_bp, "expr": sc_expr, "expr_bp": sc_expr_bp,
    "testrun": sc_testrun, "threads": sc_threads, "backpressure": sc_backpressure, "lsp": sc_lsp,
}


def run(name, rounds):
    global LIMIT
    LIMIT = LIMITS.get(name, 1.0)
    times, problem = [], None
    t_start = time.time()
    try:
        for dt in SCENARIOS[name](rounds):
            times.append(dt)
            if dt > LIMIT:
                problem = "round %d took %.3fs (limit %.1fs)" % (len(times), dt, LIMIT)
                break
    except (Stuck, AssertionError) as e:
        problem = "round %d: %s" % (len(times) + 1, e)
    stats = ("fastest %.3f s, median %.3f s, slowest %.3f s" % (min(times), statistics.median(times), max(times))
             if times else "no round finished")
    print("%-4s %-13s %3d rounds  %s  (%.0fs)%s" % ("FAIL" if problem else "ok", name, len(times), stats,
                                                   time.time() - t_start, "\n     " + problem if problem else ""))
    sys.stdout.flush()
    return problem is None


def main(argv):
    rounds, names = ROUNDS, []
    args = list(argv)
    while args:
        a = args.pop(0)
        if a == "-r":
            rounds = int(args.pop(0))
        else:
            names.append(a)
    unknown = [n for n in names if n not in SCENARIOS]
    if unknown:
        print("unknown scenario(s): %s; known: %s" % (", ".join(unknown), ", ".join(SCENARIOS)))
        return 2
    names = names or list(SCENARIOS)
    failed = [n for n in names if not run(n, rounds)]
    print("%d scenarios x %d rounds (limit 1 s per round, stderr 3 s): %s" % (len(names), rounds,
                                                               "all passed" if not failed else "FAILED: " + ", ".join(failed)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
