"""Tricky error programs (Tests/explain_cases.py): every explanation card
is either right about the situation or not shown at all.

Run:  Vendor/python/bin/python3 Tests/explain_cases_test.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from debugger_test import Debug  # noqa: E402
from explain_cases import CASES  # noqa: E402


def card(source, inputs):
    d = Debug(source, mode="--run")
    answers = list(inputs)
    try:
        while True:
            e = d.until(lambda e: e["t"] in ("input_request", "run_end"), timeout=30)
            if e["t"] == "run_end":
                break
            d.send(cmd="input", d=answers.pop(0)) if answers else d.send(cmd="eof")
        cards = [e for e in d.events if e["t"] == "explain"]
        return cards[0] if cards else None
    finally:
        d.close()


def main():
    wrong = 0
    for name, source, inputs, expect in CASES:
        c = card(source, inputs)
        text = None if c is None else " ".join([c["what"], c["why"]] + c["fix"] +
                                               [a.get("label", "") for a in c.get("actions", [])])
        if expect is None:
            ok = c is None
        else:
            ok = c is not None and all(h in text for h in expect["has"]) and not any(n in text for n in expect["not"])
        print("ok  " if ok else "FAIL", name, "" if ok else "- card: %s / expected: %s" % ((text or "(none)")[:300], expect))
        wrong += not ok
    print("%d cases, %d wrong" % (len(CASES), wrong))
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
