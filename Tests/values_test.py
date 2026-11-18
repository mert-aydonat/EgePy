"""Variables panel and value labels show what repr() shows.

For every corpus program, the debugger is stepped (Step Into) and at each
stop the values it sends for Locals/Globals are compared with repr() of the
very same objects, computed at that moment inside the paused frame (through
the paused Shell, with an expression that assigns nothing). A shown value
must equal repr(value), or - only when that is longer than the panel's
limit - be exactly its beginning followed by "…".

The same is done for Debug by Expressions: when a plain name has just been
evaluated, its value label must be repr() of that name in the frame.

Run:  Vendor/python/bin/python3 Tests/values_test.py [-j 8] [name-filter ...]
"""
import concurrent.futures
import json
import keyword
import os
import queue
import subprocess
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fidelity_test as F  # noqa: E402

MAX_REPR = 300
MAX_STOPS = 120          # per program and mode (enough to see every kind of value)
MARK = "\x1eEGEPY-VALUES"

PROBE = ("__import__('builtins').print(%r + __import__('json').dumps((lambda L, G: "
         "{'Locals': {k: repr(v) for k, v in L.items()}, 'Globals': {k: repr(v) for k, v in G.items()}})"
         "(dict(locals()), dict(globals()))), flush=True)" % MARK)


def matches(shown, real):
    if len(real) <= MAX_REPR:
        return shown == real
    return shown == real[:MAX_REPR] + "…"


def utf16_slice(line, c1, c2):
    """Monaco columns (1-based, UTF-16) -> the Python substring."""
    out, pos = [], 1
    for ch in line:
        if c1 <= pos < c2:
            out.append(ch)
        pos += 2 if ord(ch) > 0xFFFF else 1
    return "".join(out)


class Session:
    def __init__(self, name, source, mode):
        self.dir, self.path = F.fresh_dir(name, source)
        args = [F.PY, "-I", "-B", "-X", "utf8", F.BACKEND, "--debug", self.path]
        if mode == "expr":
            args.append("--expressions")
        self.p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  cwd=self.dir, env=F.env())
        self.q = queue.Queue()
        threading.Thread(target=lambda: [self.q.put(l) for l in self.p.stdout] + [self.q.put(None)],
                         daemon=True).start()
        self.lines = source.splitlines()

    def send(self, **cmd):
        self.p.stdin.write((json.dumps(cmd) + "\n").encode())
        self.p.stdin.flush()

    def next(self, types, timeout=30):
        end = time.time() + timeout
        while True:
            line = self.q.get(timeout=max(0.1, end - time.time()))
            if line is None:
                raise RuntimeError("backend exited")
            ev = json.loads(line)
            if ev["t"] in types:
                return ev

    def probe(self, code):
        """Runs `code` in the paused frame; returns what it printed after MARK."""
        self.send(cmd="exec", d=code)
        out = ""
        while True:
            ev = self.next({"out", "prompt"})
            if ev["t"] == "out" and ev["s"] == "stdout":
                out += ev["d"]
            elif ev["t"] == "prompt" and ev.get("paused"):
                break
        i = out.find(MARK)
        return out[i + len(MARK):].strip() if i >= 0 else None

    def close(self):
        self.p.kill()
        self.p.wait()


def check_program(prog):
    name, source, inputs = prog
    problems, compared = [], 0
    for mode in ("debug", "expr"):
        s = Session(name, source, mode)
        answers = list(inputs)
        stops = 0
        try:
            while stops < MAX_STOPS:
                ev = s.next({"stopped", "input_request", "run_end"})
                if ev["t"] == "run_end":
                    break
                if ev["t"] == "input_request":
                    s.send(cmd="input", d=answers.pop(0)) if answers else s.send(cmd="eof")
                    continue
                stops += 1
                s.next({"prompt"})                    # the paused prompt
                real = json.loads(s.probe(PROBE) or "{}")
                for scope in ev.get("scopes", []):
                    for item in scope["items"]:
                        r = real.get(scope["name"], {}).get(item["name"])
                        if r is None:
                            continue
                        compared += 1
                        if not matches(item["value"], r):
                            problems.append((mode, ev["frames"][0]["line"], scope["name"], item["name"],
                                             r[:120], item["value"][:120]))
                expr = ev.get("expr")
                if mode == "expr" and expr and expr["phase"] == "after" and ev.get("values"):
                    l1, c1, l2, c2 = expr["range"]
                    if l1 == l2 and 0 < l1 <= len(s.lines):
                        text = utf16_slice(s.lines[l1 - 1], c1, c2)
                        if text.isidentifier() and not keyword.iskeyword(text):
                            label = ev["values"][-1]["value"]
                            r = s.probe("__import__('builtins').print(%r + repr(%s), flush=True)" % (MARK, text))
                            if r is not None:
                                compared += 1
                                if not matches(label, r):
                                    problems.append((mode, l1, "label", text, r[:120], label[:120]))
                s.send(cmd="continue" if ev["reason"] == "exception" else "step_into")
        except Exception as ex:                      # noqa: BLE001
            problems.append((mode, 0, "crash", "", "", repr(ex)))
        finally:
            s.close()
    return name, compared, problems


def main(argv):
    jobs, filters = 8, []
    args = list(argv)
    while args:
        a = args.pop(0)
        if a == "-j":
            jobs = int(args.pop(0))
        else:
            filters.append(a)
    progs = [p for p in F.programs() if not filters or any(f in p[0] for f in filters)]
    os.makedirs(F.WORK, exist_ok=True)
    started = time.time()
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        results = list(pool.map(check_program, progs))
    total = sum(c for _, c, _ in results)
    bad = [(n, p) for n, _, p in results if p]
    for name, problems in bad:
        for mode, line, scope, var, real, shown in problems[:6]:
            print("DIFF %-34s %-5s line %-3s %-8s %-12s repr: %s\n%60s shown: %s" % (name, mode, line, scope, var, real, "", shown))
        if len(problems) > 6:
            print("     … %d more in %s" % (len(problems) - 6, name))
    print("%d programs, %d shown values compared with repr(), %.1fs: %d differences in %d programs"
          % (len(results), total, time.time() - started, sum(len(p) for _, p in bad), len(bad)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
