"""Beginner-friendly explanations for uncaught exceptions (offline, rule based).

``explain(exc, user_path)`` returns a dict::

    {"kind": "IndexError", "title": "...", "what": "...", "why": "...",
     "fix": ["...", ...], "file": path, "line": 7, "actions": [...]}

What makes it different from a generic explanation: it uses the *actual*
values from the moment of the error. The failing sub-expression is located
with the traceback's column positions (PEP 657), parsed with ``ast`` and only
*safe* parts are evaluated: names, constants, simple arithmetic on numbers,
``len()`` and subscripts of built-in containers. User code (functions,
properties, ``__getitem__``, ``__repr__`` of user classes) is never called.
Inline code is marked with backticks; the app renders it in monospace.
"""

import ast
import builtins
import difflib
import importlib.util
import inspect
import os
import re
import reprlib
import sys
import traceback

_repr = reprlib.Repr()
for _k, _v in dict(maxstring=50, maxlist=6, maxtuple=6, maxdict=4, maxset=6, maxother=50, maxlevel=2).items():
    setattr(_repr, _k, _v)

_SAFE_CONTAINERS = (list, tuple, str, bytes, dict, range)
_SAFE_SCALARS = (int, float, complex, bool, str, bytes, type(None))
_TYPE_WORDS = {"list": "list", "tuple": "tuple", "str": "string", "dict": "dictionary", "range": "range",
               "int": "whole number (int)", "float": "decimal number (float)", "NoneType": "None",
               "bool": "True/False value (bool)", "set": "set", "bytes": "bytes"}
_COMMON_IMPORTS = {"math": "import math", "random": "import random", "os": "import os", "sys": "import sys",
                   "time": "import time", "json": "import json", "datetime": "import datetime",
                   "statistics": "import statistics", "string": "import string", "re": "import re",
                   "turtle": "import turtle", "tkinter": "import tkinter", "csv": "import csv",
                   "np": "import numpy as np", "numpy": "import numpy", "plt": "import matplotlib.pyplot as plt",
                   "pd": "import pandas as pd", "pandas": "import pandas"}
# Packages the "Install …" button may offer. A name not in here is never
# offered for installation: it may be a typo (or a look-alike package).
_KNOWN_PACKAGES = {"numpy", "matplotlib", "pandas", "scipy", "requests", "pygame", "PIL", "cv2", "sklearn",
                   "seaborn", "flask", "django", "bs4", "yaml", "dateutil", "sympy", "plotly", "openpyxl",
                   "pytest", "tqdm", "rich", "colorama", "termcolor", "networkx", "nltk", "serial", "docx",
                   "pptx", "dotenv", "Crypto", "emoji", "pyttsx3", "pyautogui", "kivy", "arcade", "pymunk"}
_PIP_NAMES = {"cv2": "opencv-python", "PIL": "pillow", "sklearn": "scikit-learn", "bs4": "beautifulsoup4",
              "yaml": "pyyaml", "dateutil": "python-dateutil", "Crypto": "pycryptodome", "serial": "pyserial",
              "dotenv": "python-dotenv", "docx": "python-docx", "pptx": "python-pptx", "pygame": "pygame"}
_ATTR_CONFUSIONS = {("list", "add"): "append", ("list", "push"): "append", ("list", "length"): "len(...)",
                    ("str", "length"): "len(...)", ("list", "size"): "len(...)", ("str", "size"): "len(...)",
                    ("dict", "has_key"): "the `in` operator", ("str", "append"): "`+` or an f-string",
                    ("str", "contains"): "the `in` operator", ("list", "contains"): "the `in` operator",
                    ("set", "append"): "add", ("str", "reverse"): "slicing `[::-1]`",
                    ("tuple", "append"): "a list instead (tuples cannot change)"}


def show(v):
    try:
        return _repr.repr(v)
    except Exception:
        return "<%s>" % type(v).__name__


def tword(type_name):
    """Friendly word for a type name: 'str' -> 'string'."""
    return _TYPE_WORDS.get(type_name, type_name)


def word(value):
    return tword(type(value).__name__)


def a_tword(type_name):
    w = tword(type_name)
    if w == "None":
        return "None"
    return ("an " if w[0] in "aeiou" else "a ") + w


def a_word(value):
    return a_tword(type(value).__name__)


def plural(n, one, many=None):
    return "%d %s" % (n, one if n == 1 else (many or one + "s"))


def listing(items, limit=8):
    items = list(items)
    shown = ", ".join(show(i) for i in items[:limit])
    return shown + (" … (+%d more)" % (len(items) - limit) if len(items) > limit else "")


def close(name, candidates, n=3, cutoff=0.72):
    cands = [c for c in candidates if isinstance(c, str) and c != name]
    out = difflib.get_close_matches(name, cands, n=n, cutoff=cutoff)
    lower = [c for c in cands if c.lower() == name.lower() and c not in out]
    return lower + out


class Context:
    """Where the error happened in the user's code, plus safe evaluation."""

    def __init__(self, exc, user_path, roots=()):
        self.exc = exc
        self.user_path = os.path.abspath(user_path) if user_path else None
        folders = ([os.path.dirname(self.user_path)] if self.user_path else []) + [os.path.abspath(r) for r in roots]
        self.is_user = lambda f: (os.path.abspath(f) == self.user_path) or (
            f.endswith(".py") and "site-packages" not in f and not f.startswith(sys.base_prefix + os.sep)
            and any(os.path.abspath(f).startswith(r + os.sep) for r in folders))
        self.msg = str(exc)
        tb = exc.__traceback__
        self.frames = []
        while tb is not None:
            self.frames.append((tb.tb_frame, tb.tb_lineno))
            tb = tb.tb_next
        self.summary = traceback.extract_tb(exc.__traceback__)
        self.frame = None
        self.fs = None
        for (frame, _), fs in zip(self.frames, self.summary):
            if self.user_path and self.is_user(fs.filename):
                self.frame, self.fs = frame, fs
        if self.frame is None and self.frames:          # not from the user file (REPL etc.)
            self.frame, self.fs = self.frames[-1][0], self.summary[-1]
        self.in_library = bool(self.summary) and self.fs is not self.summary[-1]
        self.line = self.fs.lineno if self.fs else getattr(exc, "lineno", None)
        self.line_text = (self.fs.line or "") if self.fs else ""
        self.segment = self._segment()
        self.expr = self._parse(self.segment) or self._parse(self.line_text.strip())

    def _segment(self):
        """The exact sub-expression that failed (PEP 657), over several lines too."""
        fs = self.fs
        if not fs or fs.colno is None or fs.end_colno is None or fs.end_lineno is None:
            return None
        import linecache
        try:
            lines = [linecache.getline(fs.filename, n).encode("utf-8") for n in range(fs.lineno, fs.end_lineno + 1)]
            if len(lines) == 1:
                return lines[0][fs.colno:fs.end_colno].decode("utf-8")
            text = [lines[0][fs.colno:]] + lines[1:-1] + [lines[-1][:fs.end_colno]]
            return b"".join(text).decode("utf-8").replace("\n", " ")
        except Exception:
            return None

    @staticmethod
    def _parse(text):
        if not text:
            return None
        for mode in ("eval", "exec"):
            try:
                return ast.parse(text, mode=mode)
            except SyntaxError:
                continue
        return None

    def nodes(self, kind):
        if self.expr is None:
            return []
        return [n for n in ast.walk(self.expr) if isinstance(n, kind)]

    @staticmethod
    def src(node):
        try:
            return ast.unparse(node)
        except Exception:
            return "?"

    # -- safe evaluation ------------------------------------------------------
    def lookup(self, name):
        f = self.frame
        if f is not None:
            try:
                if name in f.f_locals:
                    return True, f.f_locals[name]
            except Exception:
                pass
            if name in f.f_globals:
                return True, f.f_globals[name]
        if hasattr(builtins, name):
            return True, getattr(builtins, name)
        return False, None

    def value(self, node, depth=0):
        if depth > 6 or node is None:
            return False, None
        if isinstance(node, ast.Constant):
            return True, node.value
        if isinstance(node, ast.Name):
            return self.lookup(node.id)
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.USub, ast.UAdd)):
            ok, v = self.value(node.operand, depth + 1)
            if ok and isinstance(v, (int, float)) and not isinstance(v, bool):
                return True, -v if isinstance(node.op, ast.USub) else v
        if isinstance(node, ast.BinOp) and isinstance(node.op, (ast.Add, ast.Sub, ast.Mult, ast.FloorDiv, ast.Mod)):
            ok1, a = self.value(node.left, depth + 1)
            ok2, b = self.value(node.right, depth + 1)
            nums = (int, float)
            if ok1 and ok2 and isinstance(a, nums) and isinstance(b, nums) and not isinstance(a, bool) \
                    and not isinstance(b, bool):
                try:
                    return True, {ast.Add: lambda: a + b, ast.Sub: lambda: a - b, ast.Mult: lambda: a * b,
                                  ast.FloorDiv: lambda: a // b, ast.Mod: lambda: a % b}[type(node.op)]()
                except Exception:
                    return False, None
        if isinstance(node, ast.Attribute):
            ok, base = self.value(node.value, depth + 1)
            if ok:
                try:
                    v = inspect.getattr_static(base, node.attr)
                except AttributeError:
                    return False, None
                if isinstance(v, (property, staticmethod, classmethod)) or type(v).__name__ in (
                        "getset_descriptor", "member_descriptor", "method_descriptor", "wrapper_descriptor"):
                    return False, None
                return True, v
        if isinstance(node, ast.Subscript):
            ok, cont = self.value(node.value, depth + 1)
            if ok and type(cont) in _SAFE_CONTAINERS:
                ok2, idx = self.value(node.slice, depth + 1)
                if ok2 and type(idx) in _SAFE_SCALARS:
                    try:
                        return True, cont[idx]
                    except Exception:
                        return False, None
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == "len" \
                and len(node.args) == 1 and not node.keywords:
            ok, v = self.value(node.args[0], depth + 1)
            if ok and type(v) in _SAFE_CONTAINERS + (set, frozenset):
                return True, len(v)
        return False, None

    def described(self, node):
        """'`name` (= value)' when the value is known and is not obvious."""
        ok, v = self.value(node)
        text = "`%s`" % self.src(node)
        if ok and not isinstance(node, ast.Constant):
            text += " (%s)" % show(v)
        return text


# ---------------------------------------------------------------------------
# Rules. Each returns a dict with what / why / fix (+ optional title/actions).
# ---------------------------------------------------------------------------

def r_index(c):
    if "pop from empty list" in c.msg:
        for call in c.nodes(ast.Call):
            if isinstance(call.func, ast.Attribute) and call.func.attr == "pop":
                ok, lst = c.value(call.func.value)
                if not (ok and type(lst) is list and not lst):
                    continue                     # only a real, empty list
                name = c.src(call.func.value)
                return {"what": "You called `%s.pop()`, but the list `%s` is empty — there is nothing to take out."
                                % (name, name),
                        "why": "`pop()` removes and returns the last item. An empty list has no last item.",
                        "fix": ["Check that the list is not empty first: `if %s:`" % name,
                                "Make sure items are added to `%s` before you pop them." % name]}
    for sub in c.nodes(ast.Subscript):
        ok, cont = c.value(sub.value)
        if not ok or not isinstance(cont, (list, tuple, str, range, bytes)):
            continue
        ok2, idx = c.value(sub.slice)
        if not ok2 or not isinstance(idx, int) or isinstance(idx, bool):
            continue
        n = len(cont)
        if -n <= idx < n:
            continue
        name, kind = c.src(sub.value), word(cont)
        idx_src = c.src(sub.slice)
        if n == 0:
            what = "The %s `%s` is empty, so there is no item at index %d" % (kind, name, idx)
        else:
            what = "The %s `%s` has %s (valid indexes 0–%d), but you used index %d" % (
                kind, name, plural(n, "item"), n - 1, idx)
        if not isinstance(sub.slice, ast.Constant):
            what += " (`%s` is %d)" % (idx_src, idx)
        what += "."
        why = "Python counts positions from 0, so in %s with %s the last item is at index %d." % (
            a_word(cont), plural(n, "item"), n - 1) if n else \
            "An empty %s has no items at all, so every index is out of range." % kind
        if idx == n and n:
            why += " Using the length itself as an index is a classic off-by-one mistake."
        fix = ["Use an index from 0 to %d, or `%s[-1]` for the last item." % (n - 1, name)] if n else \
              ["Make sure `%s` gets items before you read from it." % name]
        fix += ["In a loop, go over the items directly (`for item in %s:`) or use `range(len(%s))`." % (name, name),
                "Check the length first: `if %s < len(%s):`" % (idx_src, name)]
        return {"what": what, "why": why, "fix": fix}
    return None                              # not sure which lookup failed: no card


def r_key(c):
    if len(c.exc.args) != 1:
        return None
    key = c.exc.args[0]
    for sub in c.nodes(ast.Subscript):
        ok, d = c.value(sub.value)
        if not ok or type(d) is not dict:
            continue
        ok2, k = c.value(sub.slice)
        if ok2 and (k in d or k != key):
            continue
        if not ok2:
            try:
                if key in d:
                    continue
            except TypeError:
                continue
            k = key
        name = c.src(sub.value)
        keys = list(d.keys())
        what = "The dictionary `%s` has no key %s." % (name, show(k))
        what += " It is empty." if not keys else " Its keys are: %s." % listing(keys)
        fix = []
        if isinstance(k, str):
            m = close(k, keys)
            if m:
                fix.append("Did you mean %s? Keys must match exactly, including capital letters." % show(m[0]))
        fix += ["Use `%s.get(%s)` to get None (or a default value) instead of an error." % (name, show(k)),
                "Or check first: `if %s in %s:`" % (show(k), name),
                "Add the key before reading it: `%s[%s] = value`." % (name, show(k))]
        return {"what": what,
                "why": "Reading `%s[key]` only works for keys that are already in the dictionary." % name,
                "fix": fix}
    return None          # set.remove, dict.pop, os.environ, raise KeyError(...): not a d[key] we can see


def _defined_later(c, name):
    path = c.user_path
    if not path or not os.path.isfile(path) or c.line is None:
        return None
    try:
        with open(path, encoding="utf-8") as f:
            tree = ast.parse(f.read())
    except Exception:
        return None
    def module_level(nodes):
        """Statements at module level (not inside def/class: their names are local there)."""
        for n in nodes:
            yield n
            if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef, ast.Lambda)):
                continue
            for child in ast.iter_child_nodes(n):
                if not isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef, ast.Lambda)):
                    yield from module_level([child])
    for node in module_level(tree.body):
        lineno = getattr(node, "lineno", 0)
        if lineno <= c.line:
            continue
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)) and node.name == name:
            return lineno
        if isinstance(node, ast.Name) and isinstance(node.ctx, ast.Store) and node.id == name:
            return lineno
        if isinstance(node, (ast.Import, ast.ImportFrom)):
            for a in node.names:
                if (a.asname or a.name.split(".")[0]) == name:
                    return lineno
    return None


def r_unbound(c):
    m = re.search(r"local variable '(\w+)'", c.msg)
    if not m or c.frame is None:
        return None
    name = m.group(1)
    code = c.frame.f_code
    if name not in code.co_varnames + code.co_cellvars:
        return None
    fn = code.co_name
    import dis
    deleted = any(i.opname.startswith("DELETE") and i.argval == name for i in dis.get_instructions(code))
    if deleted:
        return {"what": "Inside `%s`, the variable `%s` is read after it was removed with `del %s`." % (fn, name, name),
                "why": "`del` takes the name away; reading it again needs a new value first.",
                "fix": ["Give `%s` a new value before reading it again, or remove the `del`." % name]}
    has_global = c.frame is not None and name in c.frame.f_globals
    what = "Inside `%s`, the variable `%s` is read before it has been given a value." % (fn, name)
    why = ("Because `%s` is assigned somewhere inside `%s`, Python treats it as a *local* variable for the "
           "whole function — even on lines before that assignment." % (name, fn))
    fix = ["Give `%s` a value at the start of the function, before you use it." % name]
    if has_global:
        why += " The global `%s` (currently %s) is not used inside the function." % (
            name, show(c.frame.f_globals[name]))
        fix.insert(0, "If you meant the global `%s`, add `global %s` as the first line of `%s`." % (name, name, fn))
        fix.append("Better: pass `%s` in as a parameter and `return` the new value." % name)
    return {"what": what, "why": why, "fix": fix}


def r_name(c):
    name = getattr(c.exc, "name", None)
    if not name:
        m = re.search(r"name '(\w+)' is not defined", c.msg)
        if not m:
            return None
        name = m.group(1)
    if "free variable" in c.msg:
        fn = c.frame.f_code.co_name if c.frame else "the inner function"
        return {"what": "`%s` uses `%s` from the function around it, but `%s` has no value yet when `%s` runs."
                        % (fn, name, name, fn),
                "why": "A variable of the outer function only exists once its line has run; here the inner "
                       "function is called before that.",
                "fix": ["Give `%s` its value before calling `%s`." % (name, fn)]}
    what = "Python doesn't know the name `%s` at this point." % name
    why = ("A name has to be created first — by assigning to it, `def`, `class` or `import` — and the spelling, "
           "including capital letters, must match exactly.")
    fix = []
    later = _defined_later(c, name)
    if name in _COMMON_IMPORTS and not later:
        fix.append("Did you forget `%s` at the top of the file?" % _COMMON_IMPORTS[name])
    names = set(dir(builtins))
    if c.frame is not None:
        try:
            names |= set(c.frame.f_locals) | set(c.frame.f_globals)
        except Exception:
            pass
    for m in close(name, names):
        if not m.startswith("_"):
            fix.append("Did you mean `%s`?" % m)
            break
    if later:
        what += " It is created later in the file (line %d), but this line runs first." % later
        fix.append("Move the code that creates `%s` (line %d) above line %d." % (name, later, c.line or 0))
    if name.isalpha() and not fix:
        fix.append("If you meant the text %s, put it in quotes: `%s`." % (name, show(name)))
    fix.append("Check that `%s` is created before this line runs (and not only inside another function)." % name)
    return {"what": what, "why": why, "fix": fix}


def _binop_with(c, ops):
    for b in c.nodes(ast.BinOp):
        if isinstance(b.op, ops):
            return b
    return None


def _is_type(c, node, type_name):
    ok, v = c.value(node)
    return ok and type(v).__name__ == type_name


def _failing_binop(c, sym, ltype, rtype):
    """The operation the message is about: its operator and both operand
    types must match (an `x += y` statement too). None when not certain."""
    ops = {"+": ast.Add, "-": ast.Sub, "*": ast.Mult, "/": ast.Div, "//": ast.FloorDiv, "%": ast.Mod,
           "**": ast.Pow, "@": ast.MatMult}
    aug = sym.endswith("=") and sym[:-1] in ops
    op = ops.get(sym[:-1] if aug else sym)
    if op is None:
        return None
    found = []
    stmt = c._parse(c.line_text.strip()) if aug else None
    for node in (ast.walk(stmt) if aug and stmt else c.nodes(ast.BinOp)):
        if aug and isinstance(node, ast.AugAssign) and isinstance(node.op, op):
            left, right = node.target, node.value
        elif not aug and isinstance(node, ast.BinOp) and isinstance(node.op, op):
            left, right = node.left, node.right
        else:
            continue
        if _is_type(c, left, ltype) and _is_type(c, right, rtype):
            found.append(ast.BinOp(left=left, op=op(), right=right))
    return found[0] if len(found) == 1 else None


def r_type(c):
    msg = c.msg
    m = re.search(r"unsupported operand type\(s\) for (\S+): '(\w+)' and '(\w+)'", msg) or \
        re.search(r'can only concatenate (\w+) \(not "(\w+)"\) to \w+', msg)
    if m:
        if m.lastindex == 3:
            sym, ltype, rtype = m.group(1), m.group(2), m.group(3)
        else:
            sym, ltype, rtype = "+", m.group(1), m.group(2)
        b = _failing_binop(c, sym, ltype, rtype)
        if b is not None:
            okl, lv = c.value(b.left)
            okr, rv = c.value(b.right)
            left = "`%s` is %s%s" % (c.src(b.left), a_word(lv) if okl else "a value",
                                     " (%s)" % show(lv) if okl and not isinstance(b.left, ast.Constant) else "")
            right = "`%s` is %s%s" % (c.src(b.right), a_word(rv) if okr else "a value",
                                      " (%s)" % show(rv) if okr and not isinstance(b.right, ast.Constant) else "")
            what = "In `%s`, %s and %s. Python can't use `%s` on these two types together." % (
                c.src(b), left, right, sym)
            fix = []
            types_ = {type(lv).__name__ if okl else "", type(rv).__name__ if okr else ""}
            if types_ == {"str", "int"} or types_ == {"str", "float"}:
                text_side = b.left if okl and isinstance(lv, str) else b.right
                num_side = b.right if text_side is b.left else b.left
                to_text = "To build text, convert the number: `str(%s)`, or use an f-string: `f\"...{%s}\"`." \
                    % (c.src(num_side), c.src(num_side))
                to_num = "To calculate, convert the text to a number: `int(%s)` or `float(%s)`." \
                    % (c.src(text_side), c.src(text_side))
                fix = [to_num, to_text] if isinstance(num_side, ast.Constant) else [to_text, to_num]
                why = ("Text (str) and numbers are different types. `\"5\" + 3` is ambiguous, so Python refuses "
                       "instead of guessing. Remember that `input()` always returns text.")
            elif "NoneType" in types_:
                why = "One side is None — often the result of a function that has no `return` statement."
                fix = ["Make sure the function you called returns a value with `return`."]
            else:
                why = "This operation is not defined for %s and %s." % (
                    a_word(lv) if okl else "that value", a_word(rv) if okr else "that value")
                fix = ["Convert one side so both have a type that supports `%s`." % sym]
            return {"what": what, "why": why, "fix": fix}
        return None
    m = re.search(r"can't multiply sequence by non-int of type '(\w+)'", msg)
    if m:
        for b in c.nodes(ast.BinOp):
            if not isinstance(b.op, ast.Mult):
                continue
            okl, lv = c.value(b.left)
            okr, rv = c.value(b.right)
            for seq_node, seq, num_node, num in ((b.left, lv, b.right, rv), (b.right, rv, b.left, lv)):
                if okl and okr and isinstance(seq, (str, list, tuple)) and type(num).__name__ == m.group(1):
                    return {"what": "`%s` repeats %s, but `%s` is %s (%s), not a whole number."
                                    % (c.src(b), a_word(seq), c.src(num_node), a_word(num), show(num)),
                            "why": "A list or text can only be repeated a whole number of times.",
                            "fix": ["Use a whole number: `int(%s)`." % c.src(num_node)]}
        return None
    m = re.search(r"'(\w+)' object is not subscriptable", msg)
    if m:
        sub = [s for s in c.nodes(ast.Subscript) if _is_type(c, s.value, m.group(1))]
        if not sub:
            return None
        target = "`%s`" % c.src(sub[0].value) if m.group(1) == "NoneType" else c.described(sub[0].value)
        what = "%s is %s, and you can't use `[...]` on it." % (target[0].upper() + target[1:], a_tword(m.group(1)))
        fix = ["Only lists, tuples, strings, dictionaries and similar containers support `[index]`."]
        why = "Square brackets look something up inside a container; %s is not a container." % a_tword(m.group(1))
        if m.group(1) == "NoneType":
            why = "The value is None — usually because a function didn't `return` anything."
            fix.insert(0, "Check where this value comes from; add a `return` to that function.")
        return {"what": what, "why": why, "fix": fix}
    m = re.search(r"'(\w+)' object is not callable", msg)
    if m:
        calls = [n for n in c.nodes(ast.Call) if _is_type(c, n.func, m.group(1))]
        if not calls:
            return None
        target = calls[0].func
        name = c.src(target)
        what = "`%s` is %s, not a function, so it can't be called with `( )`." % (name, a_tword(m.group(1)))
        fix = []
        if isinstance(target, ast.Name) and hasattr(builtins, target.id):
            fix.append("You created a variable called `%s`, which hides Python's built-in `%s()`. "
                       "Rename your variable (e.g. `my_%s`)." % (target.id, target.id, target.id))
        fix.append("If you meant multiplication, write `*` explicitly: `2 * (x + 1)`, not `2(x + 1)`.")
        return {"what": what, "why": "Only functions (and classes) can be called with parentheses.", "fix": fix}
    m = re.search(r"'(\w+)' object is not iterable", msg)
    if m:
        fix = ["To repeat something N times, loop over `range(N)`." if m.group(1) in ("int", "float") else
               "Loop over a list, string, range or other collection instead."]
        return {"what": "You tried to loop over %s, which is not a collection of items." % a_tword(m.group(1)),
                "why": "`for ... in x` needs `x` to contain items (a list, string, range, …).", "fix": fix}
    m = re.search(r"(\w+)\(\) (takes|missing|got)", msg)
    if m:
        fname = m.group(1)
        ok, fn = c.lookup(fname)
        sig = ""
        if ok and callable(fn):
            try:
                sig = "%s%s" % (fname, inspect.signature(fn))
            except (TypeError, ValueError):
                sig = ""
        what = "The call doesn't match the definition of `%s()`: %s." % (
            fname, re.sub(r"^[\w.]+\(\) ", "", msg))
        fix = ["Compare the call with the definition%s." % (": `%s`" % sig if sig else "")]
        if "self" in sig:
            fix.append("For a method, call it on an object (`obj.%s(...)`); `self` is filled in automatically."
                       % fname)
        return {"what": what, "why": "A function must get exactly the arguments its `def` line asks for.",
                "fix": fix}
    m = re.search(r"'([<>=!]+)' not supported between instances of '(\w+)' and '(\w+)'", msg)
    if m:
        a, b = m.group(2), m.group(3)
        numbers = {"int", "float"}
        if {a, b} & {"str"} and {a, b} & numbers:
            why = "Python can't tell whether a number is bigger than a piece of text. Note that `input()` returns text."
            fix = ["Convert text to a number before comparing: `int(...)` or `float(...)`."]
        else:
            why = "`%s` only works between values that can be ordered against each other; %s and %s can't." % (
                m.group(1), a_tword(a), a_tword(b))
            fix = ["Compare values of the same type."]
        return {"what": "You compared %s with %s using `%s`." % (a_tword(a), a_tword(b), m.group(1)),
                "why": why, "fix": fix}
    m = re.search(r"object of type '(\w+)' has no len\(\)", msg)
    if m:
        fix = ["To count digits of a number, use `len(str(number))`."] if m.group(1) == "int" else \
            ["Check where this value comes from; only collections have a length."]
        if m.group(1) == "NoneType":
            fix = ["The value is None — often a function without `return`. Check where it comes from."]
        return {"what": "`len()` was used on %s, which has no length." % a_tword(m.group(1)),
                "why": "Only collections (lists, strings, dictionaries, …) have a length.", "fix": fix}
    return None


def r_value(c):
    msg = c.msg
    m = re.search(r"invalid literal for int\(\) with base \d+: (.*)$", msg)
    if m:
        text = m.group(1)
        what = "`int()` can only turn text that looks like a whole number into a number, but it got %s." % text
        fix = []
        if text in ("''", '""'):
            what = "`int()` got empty text '' — nothing was typed (maybe Enter was pressed right away)."
        elif "." in text:
            fix.append("The text has a decimal point; use `float(...)` instead of `int(...)`.")
        fix += ["Check the text first: `if text.isdigit():`",
                "Or catch the mistake: `try: n = int(text)` / `except ValueError: ...` and ask again."]
        return {"what": what, "why": "If the text came from `input()`, the user typed something that is not a "
                                     "whole number.", "fix": fix}
    m = re.search(r"could not convert string to float: (.*)$", msg)
    if m:
        return {"what": "`float()` got %s, which is not a number." % m.group(1),
                "why": "Only text like `3.14` or `42` can become a float. Note: use a dot, not a comma.",
                "fix": ["Use `.replace(',', '.')` if the input uses a decimal comma.",
                        "Catch bad input with `try` / `except ValueError`."]}
    m = re.search(r"(too many|not enough) values to unpack \(expected (\d+)(?:, got (\d+))?\)", msg)
    if m:
        expected = int(m.group(2))
        got = m.group(3)
        rhs = None
        stmt = c._parse(c.line_text.strip())
        found = [n for n in ast.walk(stmt) if isinstance(n, (ast.Assign, ast.For))] if stmt else []
        for node in found:
            rhs = node.value if isinstance(node, ast.Assign) else node.iter
            break
        detail = ""
        if rhs is not None and not isinstance(rhs, ast.Tuple):
            ok, v = c.value(rhs)
            if ok and hasattr(v, "__len__") and type(v) in _SAFE_CONTAINERS:
                detail = " `%s` has %s: %s." % (c.src(rhs), plural(len(v), "item"), show(v))
        what = "The left side expects %s, but the right side %s.%s" % (
            plural(expected, "value"), "has %s" % got if got else ("has more" if m.group(1) == "too many" else
                                                                   "has fewer"), detail)
        return {"what": what, "why": "When you write `a, b = something`, `something` must contain exactly as "
                                     "many items as there are names on the left.",
                "fix": ["Make the number of names on the left match the number of items.",
                        "If the size can vary, take the parts separately (`parts = ...; a = parts[0]`)."]}
    if "math domain error" in msg:
        for call in c.nodes(ast.Call):
            fn = c.src(call.func)
            if call.args:
                ok, v = c.value(call.args[0])
                if ok:
                    return {"what": "`%s()` got %s, which is outside the values it accepts." % (fn, show(v)),
                            "why": "For example, `math.sqrt()` needs a number ≥ 0 and `math.log()` a number > 0.",
                            "fix": ["Check the value before calling: `if x >= 0:`"]}
        return {"what": "A math function got a value it can't handle.",
                "why": "`math.sqrt()` needs a number ≥ 0; `math.log()` needs a number > 0.",
                "fix": ["Check the value before calling the function."]}
    m = re.search(r"list\.(remove|index)\(x\): x not in list|(.+) is not in list", msg)
    if m:
        for call in c.nodes(ast.Call):
            if isinstance(call.func, ast.Attribute) and call.func.attr in ("remove", "index"):
                ok, lst = c.value(call.func.value)
                okx, x = c.value(call.args[0]) if call.args else (False, None)
                if ok and type(lst) is list and okx and x not in lst:
                    return {"what": "%s is not in the list `%s`, which contains: %s." % (
                                show(x) if okx else "The value", c.src(call.func.value), listing(lst)),
                            "why": "`.%s()` only works for a value that is actually in the list." % call.func.attr,
                            "fix": ["Check first: `if %s in %s:`" % (c.src(call.args[0]), c.src(call.func.value))]}
    return None


def r_attribute(c):
    name = getattr(c.exc, "name", None)
    obj = getattr(c.exc, "obj", None)
    msg = c.msg
    if "partially initialized module" in msg:
        m = re.search(r"module '(\w+)'", msg)
        mod = m.group(1) if m else None
        # Only when the user's own file really hides Python's module of that name.
        folder = os.path.dirname(c.user_path) if c.user_path else None
        if not mod or mod not in getattr(sys, "stdlib_module_names", ()) or not folder \
                or not os.path.exists(os.path.join(folder, mod + ".py")):
            return None
        return {"what": "The module `%s` is only half loaded." % mod,
                "why": "Most likely your own file is called `%s.py`, so `import %s` imports your file instead of "
                       "Python's module." % (mod, mod),
                "fix": ["Rename your file (for example to `my_%s.py`)." % mod]}
    target = None
    for at in c.nodes(ast.Attribute):
        if at.attr == name:
            target = at.value
            break
    if not name:
        return None                                  # raise AttributeError(...) by hand
    if target is not None:
        ok, v = c.value(target)
        if ok and v is not obj:
            target = None                            # another `.name` on the line
    who = "`%s`" % c.src(target) if target is not None else "The value"
    if obj is None and "NoneType" not in msg:
        return None
    if obj is None and "NoneType" in msg:
        return {"what": "%s is None, so it has no `.%s`." % (who, name),
                "why": "None usually comes from a function without `return`. Watch out: list methods like "
                       "`.sort()`, `.append()` and `.reverse()` change the list and return None.",
                "fix": ["Don't assign the result of `.sort()` / `.append()`; call them on their own line.",
                        "Make sure the function that produced %s returns a value." % who]}
    tname = type(obj).__name__
    fix = []
    if isinstance(obj, type(sys)):
        cands = [n for n in dir(obj) if not n.startswith("_")]
        what = "The module `%s` has no `%s`." % (obj.__name__, name)
    else:
        cands = [n for n in dir(type(obj)) if not n.startswith("_")]
        try:
            cands += list(vars(obj))
        except TypeError:
            pass
        what = "%s is %s, and %s has no attribute or method `%s`." % (who, a_word(obj), word(obj), name)
    conf = _ATTR_CONFUSIONS.get((tname, name))
    if conf:
        fix.append("For %s, use %s." % (a_word(obj), conf if " " in conf or "(" in conf else "`.%s()`" % conf))
    for m in close(name, cands):
        fix.append("Did you mean `.%s`?" % m)
        break
    fix.append("Check the spelling; `dir(%s)` lists everything that is available." % (
        c.src(target) if target is not None else "value"))
    return {"what": what, "why": "Each type has its own set of methods; `.%s` isn't one of them." % name,
            "fix": fix}


def r_zero(c):
    if "cannot be raised to a negative power" in c.msg:
        return {"what": "0 was raised to a negative power: `0 ** -n` means `1 / 0 ** n`, a division by zero.",
                "why": "A negative power is a division, and 0 can't be divided by.",
                "fix": ["Check that the base is not 0 before using a negative power."]}
    if "by zero" not in c.msg:
        return None                                  # raise ZeroDivisionError(...) by hand
    for b in c.nodes(ast.BinOp):
        if not isinstance(b.op, (ast.Div, ast.FloorDiv, ast.Mod)):
            continue
        ok, v = c.value(b.right)
        if not (ok and isinstance(v, (int, float)) and v == 0):
            continue
        what = "In `%s`, you divided by `%s`, which is 0." % (c.src(b), c.src(b.right)) if ok else \
            "In `%s`, the divisor `%s` is 0." % (c.src(b), c.src(b.right))
        fix = ["Check before dividing: `if %s != 0:`" % c.src(b.right)]
        r = b.right
        if isinstance(r, ast.Call) and isinstance(r.func, ast.Name) and r.func.id == "len" and r.args:
            what += " `%s` is empty." % c.src(r.args[0])
            fix.insert(0, "`%s` has no items — handle the empty case (e.g. an average of nothing)." % c.src(r.args[0]))
        return {"what": what, "why": "Dividing by zero has no answer in mathematics, so Python stops.", "fix": fix}
    if c.segment and re.match(r"\s*divmod\(", c.segment):
        return {"what": "`divmod()` divides, and its second number is 0.",
                "why": "Dividing by zero has no answer, so Python stops.",
                "fix": ["Check that the divisor is not 0 before calling `divmod()`."]}
    return None


def r_recursion(c):
    if not c.msg.startswith("maximum recursion depth exceeded"):
        return None
    names = [fs.name for fs in c.summary if c.user_path and c.is_user(fs.filename)]
    if len(names) < 50:
        return None                                  # not a recursion in the user's own code
    tail = names[-60:]
    funcs = sorted(set(tail), key=tail.index)
    if len(funcs) > 1:
        return {"what": "The functions %s kept calling each other — %s deep — until Python stopped them."
                        % (", ".join("`%s`" % f for f in funcs[:-1]) + " and `%s`" % funcs[-1],
                           plural(len(names), "call")),
                "why": "Functions that call each other also need a *base case* that stops the chain, and every "
                       "call must get closer to it. Here it never reached it.",
                "fix": ["Check the stopping condition in each of these functions.",
                        "Make sure the argument changes towards that condition on every call."]}
    top = funcs[0]
    count = names.count(top)
    args = ""
    if c.frame is not None and c.frame.f_code.co_name == top:
        code = c.frame.f_code
        params = code.co_varnames[:code.co_argcount]
        try:
            args = ", ".join("%s = %s" % (p, show(c.frame.f_locals[p])) for p in params[:4] if p in c.frame.f_locals)
        except Exception:
            args = ""
    what = "The function `%s` kept calling itself — %s deep — until Python stopped it." % (top, plural(count, "call"))
    if args:
        what += " In the last call: %s." % args
    return {"what": what,
            "why": "A recursive function needs a *base case* that stops it, and every call must get closer to "
                   "that base case. Here it never reached it.",
            "fix": ["Check the base case (e.g. `if n <= 0: return ...` instead of `if n == 0:`).",
                    "Make sure each call changes the argument towards the base case (e.g. `n - 1`)."]}


def r_file_not_found(c):
    fn = getattr(c.exc, "filename", None)
    if not fn:
        return None
    cwd = os.getcwd()
    what = "There is no file %s." % show(fn)
    fix = []
    if isinstance(fn, str) and not os.path.isabs(fn):
        what = "There is no file %s in the folder your program runs in (`%s`)." % (show(fn), cwd)
        try:
            files = sorted(os.listdir(cwd))
        except OSError:
            files = []
        m = close(os.path.basename(fn), files, cutoff=0.6)
        if m:
            fix.append("Did you mean %s? (that file exists there)" % show(m[0]))
        elif files:
            visible = [f for f in files if not f.startswith(".")]
            if visible:
                fix.append("Files in that folder: %s." % listing(visible, 8))
    if c.user_path and os.path.abspath(cwd) == os.path.dirname(c.user_path):
        fix.append("Put the file next to your .py file — EgePy runs your program in that folder.")
    else:
        fix.append("Relative names are looked up in `%s`, the folder the program is running in now: put the "
                   "file there or use its full path." % cwd)
    fix.append("Or use the full path, e.g. `/Users/you/Documents/%s`." % (os.path.basename(fn) if isinstance(fn, str)
                                                                         else "data.txt"))
    return {"what": what, "why": "Relative file names are looked up in the current folder; spelling and file "
                                 "extensions (.txt, .csv) must match exactly.", "fix": fix}


def r_module(c):
    name = getattr(c.exc, "name", None) or ""
    if not name:
        return None
    top = name.split(".")[0]
    stdlib = getattr(sys, "stdlib_module_names", set())
    if top in stdlib:
        return {"what": "Python has a module `%s`, but not `%s`." % (top, name),
                "why": "The part after the dot is not a submodule of `%s`." % top,
                "fix": ["Check the spelling of `%s`." % name]}
    m = close(top, stdlib, cutoff=0.8)
    if m:
        return {"what": "There is no module called `%s`." % top,
                "why": "Module names must be spelled exactly.",
                "fix": ["Did you mean `import %s`?" % m[0]]}
    near = close(top, sorted(_KNOWN_PACKAGES), cutoff=0.8)
    if top not in _KNOWN_PACKAGES:
        # Possibly a typo: never offer to install an unknown (maybe look-alike) name.
        fix = ["Check the spelling."]
        actions = []
        if near:
            fix.insert(0, "Did you mean `import %s`?" % near[0])
            installed = importlib.util.find_spec(near[0]) is not None
            if not installed:
                pip = _PIP_NAMES.get(near[0], near[0])
                fix.append("`%s` is a package; Tools → Manage Packages… installs it." % pip)
                actions = [{"label": "Install %s…" % pip, "action": "packages", "arg": pip}]
        return {"what": "There is no module called `%s`: it is not part of Python and not installed." % top,
                "why": "Module names must be spelled exactly.", "fix": fix, "actions": actions}
    pip_name = _PIP_NAMES.get(top, top)
    return {"what": "The module `%s` is not installed." % top,
            "why": "`%s` is not part of Python itself; it is a separate package that has to be installed first."
                   % top,
            "fix": ["Open Tools → Manage Packages… and install `%s`." % pip_name,
                    "Then run your program again."],
            "actions": [{"label": "Install %s…" % pip_name, "action": "packages", "arg": pip_name}]}


def r_syntax(c):
    e = c.exc
    msg = getattr(e, "msg", str(e)) or ""
    text = (getattr(e, "text", "") or "").rstrip("\n")
    line = getattr(e, "lineno", None)
    stripped = text.strip()
    rules = [
        (r"expected ':'", "A line that starts a block (`if`, `for`, `while`, `def`, `class`, `else`, …) must end "
                          "with a colon `:`.", "Add `:` at the end of line %s." % line),
        (r"was never closed", "An opening bracket — `(`, `[` or `{` — has no matching closing bracket.",
         "Add the missing closing bracket; the editor highlights matching pairs."),
        (r"unmatched '(.)'", "There is a closing bracket without a matching opening one.",
         "Remove the extra bracket or add the opening one."),
        (r"unterminated (triple-quoted )?string literal", "A piece of text was started with a quote but not "
                                                          "closed.", "Add the matching closing quote."),
        (r"Perhaps you forgot a comma", "Two values are next to each other without a comma between them.",
         "Separate items with commas: `[1, 2, 3]`, `print(a, b)`."),
        (r"Maybe you meant '==' or ':=' instead of '='", "A single `=` *stores* a value; to *compare* use `==`.",
         "Write `==` in conditions: `if x == 5:`."),
        (r"cannot assign to", "The left side of `=` must be a variable name (or an item/attribute), not an "
                              "expression or function call.", "Put the name on the left: `total = a + b`."),
        (r"Missing parentheses in call to 'print'", "In Python 3, `print` is a function.",
         "Write `print(...)` with parentheses."),
        (r"invalid character", "The line contains a character Python doesn't accept — often “curly quotes” "
                               "copied from a document.", "Retype the quotes as plain `\"` or `'`."),
        (r"invalid decimal literal", "A name or number is written in a way Python can't read — names can't "
                                     "start with a digit.", "Rename it so it starts with a letter: `place_2nd`."),
        (r"'return' outside function", "`return` can only be used inside a `def`.",
         "Indent the line into the function, or remove `return`."),
        (r"expected an indented block", "After a line ending with `:`, the next line must be indented.",
         "Indent the block with 4 spaces (press Tab)."),
        (r"unindent does not match any outer indentation level", "This line's indentation doesn't line up with "
                                                                 "any line above it.",
         "Use exactly the same indentation as the block it belongs to (multiples of 4 spaces)."),
        (r"unexpected indent", "This line is indented although it doesn't start a new block.",
         "Remove the extra spaces at the start of the line."),
        (r"inconsistent use of tabs and spaces", "Tabs and spaces are mixed in the indentation.",
         "Use only spaces (EgePy inserts 4 spaces when you press Tab)."),
    ]
    why, fix = None, None
    for pattern, w, f in rules:
        if re.search(pattern, msg):
            why, fix = w, f
            break
    kind = type(e).__name__
    what = "Python couldn't read line %s%s: %s." % (line, " (`%s`)" % stripped if stripped else "", msg)
    if why is None:
        why = "The code breaks Python's grammar rules, so the program couldn't even start."
        fix = "Look at the marked spot and the line just before it — the real mistake is often one line earlier."
    if kind == "SyntaxError" and why and "Python" not in why:
        why += " Syntax errors are found before the program runs, so nothing was executed."
    return {"what": what, "why": why, "fix": [fix], "line": line}


def r_generic(c):
    kind = type(c.exc).__name__
    return {"what": "Python stopped with %s: %s" % (kind, c.msg or "(no message)"),
            "why": "This kind of error is not explained in detail yet.",
            "fix": ["Read the last line of the traceback above and look at the marked line in your code."]}


# (No catch-all rule: an error no rule is sure about gets no card - the
# traceback alone is better than a vague or wrong explanation.)

RULES = [
    (UnboundLocalError, r_unbound), (NameError, r_name), (IndexError, r_index), (KeyError, r_key),
    (ZeroDivisionError, r_zero), (RecursionError, r_recursion), (FileNotFoundError, r_file_not_found),
    (ModuleNotFoundError, r_module), (IndentationError, r_syntax), (SyntaxError, r_syntax),
    (AttributeError, r_attribute), (TypeError, r_type), (ValueError, r_value),
]


def explain(exc, user_path=None, roots=()):
    """The explanation dict, or None when no rule is sure (never raises)."""
    try:
        c = Context(exc, user_path, roots)
        result = None
        for cls, rule in RULES:
            if isinstance(exc, cls):
                result = rule(c)
                break
        if result is None:
            return None
        kind = type(exc).__name__
        title = "%s: %s" % (kind, c.msg) if c.msg else kind
        out = {"kind": kind, "title": title[:200], "what": result["what"], "why": result["why"],
               "fix": result.get("fix", []), "actions": result.get("actions", [])}
        line = result.get("line") or c.line
        if isinstance(exc, SyntaxError):
            out["file"] = getattr(exc, "filename", None) or user_path
        else:
            out["file"] = c.fs.filename if c.fs else user_path
        out["line"] = line
        if c.in_library and c.summary:
            lib = c.summary[-1]
            out["what"] += " (The error was raised inside `%s`, called from line %s of your code.)" % (
                os.path.basename(lib.filename), c.line)
        return out
    except Exception:           # an explanation must never break error reporting
        return None
