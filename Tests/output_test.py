"""Output fidelity across run modes.

Every program below writes output in a way that is easy to get wrong:
print(end=/sep=/flush=), sys.stdout.write without a newline, stdout and
stderr interleaved mid-line, input() prompts, recursion, unicode, an error
after a partial line. Its ordered output (stdout/stderr chunks, merged) must
be identical in:

    run                    normal Run
    debug                  Debug, continue at every stop
    debug-step-into        Debug, Step Into at every stop until the end
    debug-step-over        Debug, Step Over at every stop until the end
    expr                   Debug by Expressions, continue
    expr-step              Debug by Expressions, Step Into (every expression)

This checks the backend's output stream. What the Shell then *shows* is
checked by the app's self-test (outputFidelityScenario in SelfTest.swift)
with the same programs.

Run:  Vendor/python/bin/python3 Tests/output_test.py
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from debugger_test import Debug  # noqa: E402

# Shared with the app's self-test: Tests/output_corpus.json
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "output_corpus.json"), encoding="utf-8") as _f:
    PROGRAMS = {p["name"]: (p["source"], p["inputs"]) for p in json.load(_f)}

MODES = {
    "run": ("--run", False, None),
    "debug": ("--debug", False, "continue"),
    "debug-step-into": ("--debug", False, "step_into"),
    "debug-step-over": ("--debug", False, "step_over"),
    "expr": ("--debug", True, "continue"),
    "expr-step": ("--debug", True, "step_into"),
}


def merged_output(d):
    """[(stream, text)], consecutive chunks of one stream merged."""
    out = []
    for e in d.events:
        if e["t"] != "out" or e["s"] not in ("stdout", "stderr"):
            continue
        text = e["d"].replace(d.path, "<file>")
        if out and out[-1][0] == e["s"]:
            out[-1] = (e["s"], out[-1][1] + text)
        else:
            out.append((e["s"], text))
    return out


def run(source, inputs, mode):
    flag, expressions, step = MODES[mode]
    d = Debug(source, mode=flag, expressions=expressions)
    answers = list(inputs)
    stops = 0
    try:
        while True:
            e = d.until(lambda e: e["t"] in ("stopped", "input_request", "run_end"), timeout=60)
            if e["t"] == "run_end":
                break
            if e["t"] == "input_request":
                d.send(cmd="input", d=answers.pop(0))
                continue
            stops += 1
            assert stops < 5000, "too many stops"
            d.send(cmd="continue" if e["reason"] == "exception" else step)
        d.wait("prompt", timeout=30)
        return merged_output(d), stops
    finally:
        d.close()


def make_test(name):
    source, inputs = PROGRAMS[name]

    def test():
        expected, _ = run(source, inputs, "run")
        assert expected, "no output"
        report = []
        for mode in MODES:
            if mode == "run":
                continue
            got, stops = run(source, inputs, mode)
            assert got == expected, "%s differs from Run:\n  run:  %r\n  %s: %r" % (mode, expected, mode, got)
            report.append("%s %d" % (mode, stops))
        print("   %-28s same in all modes (stops: %s)" % (name, ", ".join(report)))
    return test


for _name in PROGRAMS:
    globals()["test_output_" + _name] = make_test(_name)


HARNESS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "Resources/Backend/egepy_testrun.py")


def harness(source, inputs, hide):
    import subprocess, tempfile
    folder = tempfile.mkdtemp(prefix="egepy_out_")
    path = os.path.join(folder, "prog.py")
    with open(path, "w", encoding="utf-8") as f:
        f.write(source)
    from egepy_launch import cmd as _launch
    args = _launch(os.path.join(os.path.dirname(HARNESS), "..", "..", "Vendor/python/bin/python3"), HARNESS,
                   "--input-lines", str(len(inputs)), *(["--hide-prompts"] if hide else []), path, unbuffered=True)
    p = subprocess.run(args, input="".join(i + "\n" for i in inputs), capture_output=True, text=True, timeout=30)
    return p.stdout


def test_lab_harness_matches_run():
    """A lab test of a program sees exactly the stdout of a normal Run - with
    prompts, or without them the way "Save Last Run as Test" removes them
    (the prompt text sent with each input_request is cut off the output)."""
    for name, (source, inputs) in PROGRAMS.items():
        d = Debug(source, mode="--run")
        answers = list(inputs)
        stdout, without = "", ""
        while True:
            e = d.until(lambda e: e["t"] in ("out", "input_request", "run_end"), timeout=30)
            if e["t"] == "run_end":
                break
            if e["t"] == "out" and e["s"] == "stdout":
                stdout += e["d"]
                without += e["d"]
            elif e["t"] == "input_request":
                p = e.get("prompt", "")
                if p and without.endswith(p):
                    without = without[:-len(p)]
                d.send(cmd="input", d=answers.pop(0))
        d.close()
        shown, hidden = harness(source, inputs, False), harness(source, inputs, True)
        assert shown == stdout, "%s: harness (prompts shown) %r != Run %r" % (name, shown, stdout)
        assert hidden == without, "%s: harness (prompts hidden) %r != Run minus prompts %r" % (name, hidden, without)
    print("   lab harness output = Run output for all %d programs (prompts shown and hidden)" % len(PROGRAMS))


if __name__ == "__main__":
    failed = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            try:
                fn()
                print("ok  ", name)
            except Exception as e:
                failed += 1
                print("FAIL", name, "-", str(e)[:1500])
    sys.exit(1 if failed else 0)
