"""Runner for the explanation test sets (Tests/explain_tricky.py, Tests/explain_normal.py).

A case is  C(name, source, has=[...], no=[...], card=True/False, inputs=[...], files={...}, cat="...")
  card=False                 -> the right answer is no card at all (only the traceback);
  card=None                  -> a card is optional (none is fine); if one is shown, it must
                                meet `has` / `no` like any other;
  has / no                   -> the card's text must contain every `has` string (the real
                                values of the situation) and none of the `no` strings.
Each case runs in its own folder (main.py + `files`), as the app runs a program:
the folder is the working directory, Python's backend is EgePy's real one.

Run:  Vendor/python/bin/python3 Tests/explain_suite.py [tricky|normal|all] [--dump FILE.json] [-j 8]
"""
import concurrent.futures
import json
import os
import queue
import shutil
import subprocess
import sys
import tempfile
import textwrap
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PY = os.path.join(ROOT, "Vendor/python/bin/python3")
BACKEND = os.path.join(ROOT, "Resources/Backend/egepy_backend.py")
WORK = os.path.join(tempfile.gettempdir(), "egepy_explain_cases")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from egepy_launch import cmd as _launch  # noqa: E402


class C:
    def __init__(self, name, source, has=(), no=(), card=True, inputs=(), files=None, cat=""):
        self.name, self.source = name, textwrap.dedent(source).lstrip("\n")
        self.has, self.no, self.card = list(has), list(no), card
        self.inputs, self.files, self.cat = list(inputs), dict(files or {}), cat


def run_case(case):
    """(traceback text, card dict or None) from the real backend."""
    d = os.path.join(WORK, case.name)
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    for rel, text in case.files.items():
        p = os.path.join(d, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w", encoding="utf-8") as f:
            f.write(textwrap.dedent(text).lstrip("\n"))
    path = os.path.join(d, "main.py")
    with open(path, "w", encoding="utf-8") as f:
        f.write(case.source)
    env = {k: v for k, v in os.environ.items() if not k.startswith("PYTHON")}
    p = subprocess.Popen(_launch(PY, BACKEND, "--run", path), stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=d, env=env)
    lines = queue.Queue()
    threading.Thread(target=lambda: [lines.put(l) for l in p.stdout] + [lines.put(None)], daemon=True).start()
    answers, err, card = list(case.inputs), [], None
    deadline = time.time() + 60
    try:
        while True:
            line = lines.get(timeout=max(0.1, deadline - time.time()))
            if line is None:
                break
            ev = json.loads(line)
            if ev["t"] == "out" and ev["s"] == "stderr":
                err.append(ev["d"])
            elif ev["t"] == "input_request":
                msg = {"cmd": "input", "d": answers.pop(0)} if answers else {"cmd": "eof"}
                p.stdin.write((json.dumps(msg) + "\n").encode())
                p.stdin.flush()
            elif ev["t"] == "explain":
                card = ev
            elif ev["t"] == "run_end":
                break
    finally:
        p.kill()
        p.wait()
    return "".join(err).replace(d + os.sep, ""), card


def card_text(card):
    if card is None:
        return None
    return " ".join([card["what"], card["why"]] + card["fix"] + [a.get("label", "") for a in card.get("actions", [])])


def check(case):
    tb, card = run_case(case)
    text = card_text(card)
    problems = []
    if not tb.strip():
        problems.append("the program did not fail")
    if case.card is False and card is not None:
        problems.append("a card was shown, expected none")
    if case.card or (case.card is None and card is not None):
        if card is None:
            problems.append("no card, expected one")
        else:
            problems += ["missing %r" % h for h in case.has if h not in text]
            problems += ["must not say %r" % n for n in case.no if n in text]
    return {"name": case.name, "cat": case.cat, "source": case.source, "files": case.files,
            "inputs": case.inputs, "traceback": tb, "card": None if card is None else
            {k: card[k] for k in ("what", "why", "fix", "actions")},
            "expected_card": case.card, "problems": problems}


def load(which):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    cases = []
    if which in ("tricky", "all"):
        import explain_tricky
        cases += explain_tricky.CASES
    if which in ("normal", "all"):
        import explain_normal
        cases += explain_normal.CASES
    names = [c.name for c in cases]
    assert len(names) == len(set(names)), "duplicate case names"
    return cases


def main(argv):
    which, dump, jobs = "all", None, 8
    args = list(argv)
    while args:
        a = args.pop(0)
        if a == "--dump":
            dump = args.pop(0)
        elif a == "-j":
            jobs = int(args.pop(0))
        else:
            which = a
    cases = load(which)
    os.makedirs(WORK, exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        results = list(pool.map(check, cases))
    bad = [r for r in results if r["problems"]]
    for r in bad:
        print("FAIL %-40s %s" % (r["name"], "; ".join(r["problems"])))
        if r["card"]:
            print("     card: %s" % card_text(r["card"])[:400])
    by_set = {}
    for c, r in zip(cases, results):
        s = by_set.setdefault(c.__module__ if hasattr(c, "__module__") else "", {"n": 0, "cards": 0})
    shown = sum(1 for r in results if r["card"])
    print("%d cases: %d with a card, %d without; %d failed" % (len(results), shown, len(results) - shown, len(bad)))
    if dump:
        with open(dump, "w") as f:
            json.dump(results, f, indent=1, ensure_ascii=False)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
