"""Error explanation tests (Resources/Backend/egepy_explain.py via the backend).

Run:  Vendor/python/bin/python3 Tests/explain_test.py
Each case runs a real program in the backend and checks the `explain` event:
the explanation must mention the actual values from the moment of the error.
"""
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from debugger_test import Debug   # noqa: E402


def explain_for(source, mode="--run", input_text=None):
    d = Debug(source, mode=mode)
    try:
        if input_text is not None:
            d.wait("input_request")
            d.send(cmd="input", d=input_text)
        ev = d.wait("explain", timeout=30)
        ev["_path"] = d.path
        ev["_shell"] = d.text()
        return ev
    finally:
        d.close()


def text(ev):
    return " ".join([ev["what"], ev["why"]] + ev["fix"])


def has(ev, *parts):
    t = text(ev)
    missing = [p for p in parts if p not in t]
    assert not missing, "missing %r in:\n%s" % (missing, t)


def no_card(source):
    d = Debug(source, mode="--run")
    try:
        d.wait("run_end")
        assert not any(e["t"] == "explain" for e in d.events), source
    finally:
        d.close()


CASES = {}


def case(fn):
    CASES[fn.__name__] = fn
    return fn


@case
def index_error_with_real_values():
    ev = explain_for("scores = [90, 72, 85, 64, 99]\ni = 5\nprint(scores[i])\n")
    assert ev["kind"] == "IndexError" and ev["line"] == 3
    has(ev, "list `scores` has 5 items, so its valid indexes are 0 to 4", "(`i` is 5)",
        "5 is the length of `scores`")


@case
def index_error_empty_list_and_pop():
    has(explain_for("items = []\nprint(items[0])\n"), "`items` is empty")
    has(explain_for("stack = []\nstack.pop()\n"), "`stack` is an empty list", "`pop()`")


@case
def key_error_lists_keys_and_close_match():
    ev = explain_for("ages = {'Ann': 30, 'Bob': 25}\nprint(ages['bob'])\n")
    # (no "did you mean" of our own: Python gives no suggestion for keys)
    has(ev, "no key 'bob'", "'Ann', 'Bob'", "ages.get('bob', default)")


@case
def name_error_typo_import_and_order():
    # Python's own "Did you mean" / "Did you forget to import" says it all: no card
    no_card("total = 3\nprint(totl)\n")
    no_card("print(math.pi)\n")
    ev = explain_for("print(greeting)\ngreeting = 'hi'\n")
    has(ev, "Line 2 creates `greeting`", "before line 1 uses it")


@case
def unbound_local_mentions_global_value():
    ev = explain_for("count = 10\ndef bump():\n    count = count + 1\nbump()\n")
    assert ev["kind"] == "UnboundLocalError", ev["kind"]
    has(ev, "Inside `bump`", "`count`", "line 3", "global count")


@case
def type_error_str_plus_int():
    ev = explain_for("age = 17\nprint('Age: ' + age)\n")
    has(ev, "`age` (17) is an integer (int)", "str(age)")
    ev = explain_for("n = input('n? ')\nprint(n + 1)\n", input_text="5")
    has(ev, "`n` ('5') is a string (str)", "int(n)")


@case
def type_error_not_callable_shadowed_builtin():
    has(explain_for("list = [1, 2]\nx = list((3, 4))\n"), "hides Python's built-in `list()`")


@case
def type_error_arguments():
    has(explain_for("def area(w, h):\n    return w * h\narea(3)\n"), "`def area(w, h)`", "`area(3)`",
        "missing 1 required positional argument: 'h'")


@case
def value_error_int_conversion_from_input():
    ev = explain_for("age = int(input('Age? '))\n", input_text="abc")
    has(ev, "'abc'", "except ValueError")
    has(explain_for("x = int('3.5')\n"), "`float('3.5')` reads it as 3.5")


@case
def value_error_unpacking_shows_items():
    has(explain_for("point = [1, 2, 3]\nx, y = point\n"), "`x, y` has 2 names", "3 items")


@case
def attribute_error_typo_and_none():
    no_card("names = ['a']\nnames.apend('b')\n")      # Python suggests `append` itself
    no_card("names = ['a']\nnames.size\n")           # the message says it all
    has(explain_for("d = {'size': 3}\nprint(d.size)\n"), "'size' is one of its keys", "`d['size']`")
    has(explain_for("nums = [3, 1]\nnums = nums.sort()\nprint(nums.index(1))\n"), "`nums` is None")
    # "module 'math' has no attribute 'squareroot'" says it all: no card
    no_card("import math\nprint(math.squareroot(4))\n")


@case
def zero_division_names_divisor():
    ev = explain_for("marks = []\navg = sum(marks) / len(marks)\n")
    has(ev, "`len(marks)` is 0", "`marks` is empty")
    has(explain_for("total = 10\ncount = 0\nprint(total / count)\n"), "`count` is 0", "if count != 0:")


@case
def syntax_and_indentation_errors():
    ev = explain_for("if x > 3\n    print(x)\n")
    assert ev["kind"] == "SyntaxError" and ev["line"] == 1, ev
    has(ev, "must end with a colon")
    ev = explain_for("def f():\nreturn 1\n")
    assert ev["kind"] == "IndentationError" and ev["line"] == 2, ev
    has(ev, "must be indented")
    has(explain_for("print('hi'\n"), "never closed" if False else "closing bracket")
    has(explain_for("x = 5\nif x = 5:\n    pass\n"), "`==`")


@case
def recursion_error_shows_last_arguments():
    ev = explain_for("def countdown(n):\n    if n == 0:\n        return\n    countdown(n - 2)\ncountdown(5)\n")
    has(ev, "`countdown` called itself again and again", "In the last call, n = ", "1000")


@case
def file_not_found_lists_folder():
    folder = tempfile.mkdtemp()
    open(os.path.join(folder, "scores.csv"), "w").close()       # (macOS ignores case, so use another name)
    src = "import os\nos.chdir(%r)\nopen('score.csv')\n" % folder
    # (no "did you mean" of our own; the folder's real contents are listed)
    has(explain_for(src), "no file or folder 'score.csv'", "'scores.csv'")


@case
def module_not_found_offers_package_manager():
    ev = explain_for("import cv2\n")
    has(ev, "`cv2` is not installed", "Manage Packages", "opencv-python")
    assert ev["actions"] and ev["actions"][0]["action"] == "packages" and ev["actions"][0]["arg"] == "opencv-python"
    ev = explain_for("import randm\n")
    has(ev, "no module `randm`")
    assert "Install" not in text(ev) and "random`?" not in text(ev), text(ev)


@case
def explanation_never_runs_user_code():
    src = (
        "class Box:\n"
        "    @property\n"
        "    def size(self):\n"
        "        print('PROPERTY RAN')\n"
        "        return 3\n"
        "    def __getitem__(self, i):\n"
        "        print('GETITEM RAN')\n"
        "        raise IndexError('box index')\n"
        "    def __repr__(self):\n"
        "        print('REPR RAN')\n"
        "        return 'Box()'\n"
        "b = Box()\n"
        "print(b[b.size])\n")
    # The explanation step must not call the property, __getitem__ or
    # __repr__ again. (A user class can't be checked safely, so there is no
    # card here at all - that is right too.)
    d = Debug(src, mode="--run")
    try:
        d.wait("run_end", timeout=30)
        shell = d.text()
        assert not any(e["t"] == "explain" for e in d.events), "card for an uncheckable user class"
    finally:
        d.close()
    assert shell.count("GETITEM RAN") == 1 and shell.count("PROPERTY RAN") == 1 and "REPR RAN" not in shell, shell


@case
def library_raised_error_points_to_user_line():
    # shutil.copy raises FileNotFoundError from inside shutil.py: the card
    # points to the user's line.
    ev = explain_for("import shutil\nshutil.copy('no_such_source.txt', 'b.txt')\n")
    assert ev["line"] == 2, ev
    has(ev, "no_such_source.txt", "raised inside `shutil.py`", "line 2 of your code")


@case
def debug_mode_sends_explanation_before_post_mortem():
    d = Debug("nums = [1, 2]\nprint(nums[2])\n", breakpoints=[99])
    try:
        ev = d.wait("explain")
        stop = d.wait("stopped")
        assert stop["reason"] == "exception" and "has 2 items" in ev["what"], (ev, stop)
    finally:
        d.close()


if __name__ == "__main__":
    only = sys.argv[1:]
    failed = 0
    for name, fn in CASES.items():
        if only and name not in only:
            continue
        try:
            fn()
            print("ok  ", name)
        except Exception as e:
            failed += 1
            print("FAIL", name, "-", str(e)[:900])
    sys.exit(1 if failed else 0)
