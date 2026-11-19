"""Error explanations for beginners - shown only when they are certainly right.

``explain(exc, user_path, roots)`` returns ``None`` or a card::

    {"kind": "IndexError", "title": "...", "what": "...", "why": "...",
     "fix": ["...", ...], "file": path, "line": 7, "actions": [...]}

Principle: a card appears only if every statement in it is verified. A
missing card is acceptable, a wrong one is not.

How it is verified (structure, not traceback text):

* **Who raised it.** The innermost frame and the instruction it was executing
  (``tb_lasti`` -> ``dis``). An exception thrown by a ``raise`` statement in
  the user's code is the user's own - no card. One raised inside library code
  gets no card either, except a missing file (its name is a structured fact).
* **Where.** The failing instruction's source position (``co_positions``,
  PEP 657) must match exactly one AST node of the kind that instruction
  executes (a subscript for BINARY_SUBSCR, a call for CALL, ...).
* **Values.** Only values that can be read without running user code:
  names, constants, plain arithmetic on numbers, ``len()`` and items of
  built-in containers (exact built-in types only). Everything a card says
  about a value is that value, at the moment of the error, and has to agree
  with Python's own message (the exception's ``args``, ``name``, ``obj``).
* **No guessing.** No "did you mean" of our own: Python's own suggestion is
  quoted when it gives one. Nothing a card says contradicts Python's message.

Rules that could not be made reliable were left out (list at the end).
Inline code is marked with backticks; the app renders it in monospace.
"""

import ast
import builtins
import dis
import importlib.util
import inspect
import linecache
import math
import os
import re
import sys
import types

MAX_SHOW = 60

# Packages the "Install …" button may offer: real, well-known PyPI packages
# whose import name is exactly this. Any other missing module is never
# offered for installation (it may be a typo, or a look-alike package).
_KNOWN_PACKAGES = {"numpy": "numpy", "matplotlib": "matplotlib", "pandas": "pandas", "scipy": "scipy",
                   "requests": "requests", "pygame": "pygame", "PIL": "pillow", "cv2": "opencv-python",
                   "sklearn": "scikit-learn", "seaborn": "seaborn", "flask": "flask", "django": "django",
                   "bs4": "beautifulsoup4", "yaml": "pyyaml", "sympy": "sympy", "plotly": "plotly",
                   "openpyxl": "openpyxl", "pytest": "pytest", "tqdm": "tqdm", "rich": "rich",
                   "colorama": "colorama", "termcolor": "termcolor", "networkx": "networkx", "nltk": "nltk",
                   "emoji": "emoji", "pyautogui": "pyautogui", "arcade": "arcade", "pymunk": "pymunk"}

_RAISE_OPS = {"RAISE_VARARGS", "RERAISE"}

# Exact built-in types whose values may be read and described.
_PLAIN = (int, float, complex, bool, str, bytes, type(None))
_CONTAINERS = (list, tuple, str, bytes, dict, range, set, frozenset)

_TYPE_WORDS = {int: "an integer (int)", float: "a decimal number (float)", str: "a string (str)",
               bool: "a True/False value (bool)", list: "a list", tuple: "a tuple", dict: "a dictionary (dict)",
               set: "a set", frozenset: "a frozenset", range: "a range", bytes: "bytes", complex: "a complex number"}


# -- wording helpers ---------------------------------------------------------

def show(v):
    """The value exactly as repr() shows it (cut at the end when long)."""
    try:
        r = repr(v)
    except Exception:
        return None
    return r if len(r) <= MAX_SHOW else r[:MAX_SHOW] + "…"


def kind_of(v):
    if v is None:
        return "None"
    return _TYPE_WORDS.get(type(v))


def plural(n, one, many=None):
    return "%d %s" % (n, one if n == 1 else (many or one + "s"))


def code(text):
    return "`%s`" % text


# -- the failure, located structurally ---------------------------------------

class _Unsure(Exception):
    """A precondition could not be verified: no card."""


def need(condition):
    if not condition:
        raise _Unsure()


class Failure:
    def __init__(self, exc, user_path, roots):
        self.exc = exc
        self.user_path = os.path.realpath(user_path) if user_path else None
        self._folders = ([os.path.dirname(self.user_path)] if self.user_path else []) + \
            [os.path.realpath(r) for r in roots or ()]
        self.msg = str(exc)
        self.frames = []          # [(frame, lineno, lasti)] outermost first
        tb = exc.__traceback__
        while tb is not None:
            self.frames.append((tb.tb_frame, tb.tb_lineno, tb.tb_lasti))
            tb = tb.tb_next
        self.user = [i for i, (fr, _, _) in enumerate(self.frames) if self.is_user(fr.f_code.co_filename)]
        inner = self.frames[-1] if self.frames else None
        # Raised by a `raise` statement (in whatever code is innermost)?
        self.by_raise = inner is not None and _opname(inner[0].f_code, inner[2]) in _RAISE_OPS
        # The user's frame closest to the error.
        self.ui = self.user[-1] if self.user else None
        self.in_library = self.ui is not None and self.ui != len(self.frames) - 1
        if self.ui is not None:
            self.frame, self.line, self.lasti = self.frames[self.ui]
            self.code = self.frame.f_code
            self.op = _opname(self.code, self.lasti)
            self.pos = _position(self.code, self.lasti)
        else:
            self.frame = self.code = self.op = self.pos = self.lasti = None
            self.line = None

    def is_user(self, filename):
        if not filename or filename.startswith("<"):
            return False
        ap = os.path.realpath(filename)
        if ap == self.user_path:
            return True
        return ap.endswith(".py") and "site-packages" not in ap and not ap.startswith(sys.base_prefix + os.sep) \
            and any(ap.startswith(d + os.sep) for d in self._folders)

    def node(self, *kinds):
        """The one AST node the failing instruction executes."""
        need(self.code is not None and self.pos is not None)
        found = [n for n in _nodes_at(self.code.co_filename, self.pos) if isinstance(n, kinds)]
        need(len(found) == 1)
        return found[0]

    def src(self, node):
        """The code exactly as the user wrote it (one line, at most 80 characters)."""
        text = None
        if self.code is not None:
            try:
                text = ast.get_source_segment("".join(linecache.getlines(self.code.co_filename)), node)
            except Exception:
                text = None
        if text is None:
            try:
                text = ast.unparse(node)
            except Exception:
                raise _Unsure()
        need("\n" not in text and len(text) <= 80)
        return text

    # -- reading values without running user code ---------------------------
    def lookup(self, name):
        fr = self.frame
        need(fr is not None)
        loc = fr.f_locals
        if fr.f_code.co_name != "<module>" and name in loc:
            return loc[name]
        if name in fr.f_globals:
            return fr.f_globals[name]
        if name in loc:
            return loc[name]
        if hasattr(builtins, name):
            return getattr(builtins, name)
        raise _Unsure()

    def value(self, node, depth=0):
        """The node's value right now - or _Unsure."""
        need(depth < 8)
        if isinstance(node, ast.Constant):
            return node.value
        if isinstance(node, ast.Name):
            return self.lookup(node.id)
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.USub, ast.UAdd)):
            v = self.value(node.operand, depth + 1)
            need(type(v) in (int, float))
            return -v if isinstance(node.op, ast.USub) else v
        if isinstance(node, ast.BinOp) and isinstance(node.op, (ast.Add, ast.Sub, ast.Mult, ast.FloorDiv, ast.Mod)):
            a, b = self.value(node.left, depth + 1), self.value(node.right, depth + 1)
            need(type(a) in (int, float) and type(b) in (int, float))
            try:
                return {ast.Add: lambda: a + b, ast.Sub: lambda: a - b, ast.Mult: lambda: a * b,
                        ast.FloorDiv: lambda: a // b, ast.Mod: lambda: a % b}[type(node.op)]()
            except Exception:
                raise _Unsure()
        if isinstance(node, ast.Subscript):
            cont = self.value(node.value, depth + 1)
            need(type(cont) in (list, tuple, str, dict, range))
            idx = self.value(node.slice, depth + 1)
            need(type(idx) in (int, str, bool, type(None), float))
            try:
                return cont[idx]
            except Exception:
                raise _Unsure()
        if isinstance(node, ast.Attribute):
            base = self.value(node.value, depth + 1)
            need(isinstance(base, types.ModuleType) and node.attr in vars(base))   # module attributes only
            return vars(base)[node.attr]
        if isinstance(node, (ast.List, ast.Tuple, ast.Set)) and isinstance(getattr(node, "ctx", ast.Load()), ast.Load):
            need(len(node.elts) <= 50 and not any(isinstance(e, ast.Starred) for e in node.elts))
            items = [self.value(e, depth + 1) for e in node.elts]
            need(all(type(x) in _PLAIN + (list, tuple) for x in items))
            if isinstance(node, ast.Set):
                need(all(type(x) in _PLAIN for x in items))
                return set(items)
            return list(items) if isinstance(node, ast.List) else tuple(items)
        if isinstance(node, ast.Dict):
            need(len(node.keys) <= 50 and None not in node.keys)
            keys = [self.value(k, depth + 1) for k in node.keys]
            need(all(type(k) in _PLAIN for k in keys))
            return dict(zip(keys, [self.value(v, depth + 1) for v in node.values]))
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == "len" \
                and len(node.args) == 1 and not node.keywords:
            need(self.lookup("len") is builtins.len)
            v = self.value(node.args[0], depth + 1)
            need(type(v) in _CONTAINERS)
            return len(v)
        raise _Unsure()

    def known(self, node):
        try:
            return True, self.value(node)
        except _Unsure:
            return False, None

    def named(self, node):
        """'`scores`' plus ' (= its value)' when the source text isn't the value itself."""
        text = code(self.src(node))
        ok, v = self.known(node)
        if ok and not isinstance(node, ast.Constant):
            s = show(v)
            need(s is not None)
            if s != self.src(node):          # `-3` (-3) says nothing new
                text += " (%s)" % s
        return text


def _opname(code_obj, lasti):
    try:
        for ins in dis.get_instructions(code_obj):
            if ins.offset == lasti:
                return ins.opname
    except Exception:
        pass
    return None


def _position(code_obj, lasti):
    try:
        pos = list(code_obj.co_positions())[lasti // 2]
    except Exception:
        return None
    if None in pos:
        return None
    return pos      # (line, end_line, col, end_col) - UTF-8 byte columns, like ast


_INDEX = {}
_TREES = {}


def _tree(filename):
    """The file's AST - one per file, so nodes found in different ways are the same objects."""
    if filename not in _TREES:
        text = "".join(linecache.getlines(filename))
        need(text)
        try:
            _TREES[filename] = ast.parse(text, filename)
        except SyntaxError:
            raise _Unsure()
    return _TREES[filename]


def _nodes_at(filename, pos):
    index = _INDEX.get(filename)
    if index is None:
        index = {}
        for n in ast.walk(_tree(filename)):
            if hasattr(n, "lineno") and getattr(n, "end_col_offset", None) is not None:
                index.setdefault((n.lineno, n.end_lineno, n.col_offset, n.end_col_offset), []).append(n)
        _INDEX[filename] = index
    return index.get(tuple(pos), [])


def _is_builtin(f, node, obj):
    """`node` names the built-in `obj` here (not a user variable of that name)."""
    return isinstance(node, ast.Name) and f.known(node) == (True, obj)


def _python_suggestion(f, wrong_name):
    """The suggestion Python's own traceback shows for this error ("Did you
    mean: 'x'?", "Did you forget to import 'x'?"), taken from the very text
    the traceback prints - never one of our own."""
    import traceback
    try:
        te = traceback.TracebackException(type(f.exc), f.exc, f.exc.__traceback__, lookup_lines=False)
        last = "".join(te.format_exception_only()).strip().splitlines()[-1]
    except Exception:
        return None
    m = re.search(r"\. Did you mean: '([^']+)'\?$", last)
    if m:
        return "Python itself suggests: did you mean %s?" % code(m.group(1))
    m = re.search(r"\. Did you forget to import '([^']+)'\?$", last)
    if m:
        return "Python itself suggests: did you forget to import %s?" % code(m.group(1))
    return None


def _plain(x):
    return type(x) in _PLAIN or (type(x) is tuple and all(_plain(i) for i in x))


def _plain_items(container):
    """All items (keys) are plain values (or tuples of them): `in` runs no user code."""
    try:
        return len(container) <= 100_000 and all(_plain(x) for x in container)
    except Exception:
        return False


# ---------------------------------------------------------------------------
# Rules. Each starts with its preconditions (need(...)); any failure = no card.
# ---------------------------------------------------------------------------

def r_index(f):
    need(not f.in_library)
    if f.op == "CALL":                                     # lst.pop() / lst.pop(i)
        call = f.node(ast.Call)
        need(isinstance(call.func, ast.Attribute) and call.func.attr == "pop" and not call.keywords)
        lst = f.value(call.func.value)
        need(type(lst) is list)
        name = f.src(call.func.value)
        if not call.args:
            need(f.msg == "pop from empty list" and not lst)
            return {"what": "%s is an empty list, so %s has no item to remove." % (code(name), code("pop()")),
                    "why": "`pop()` removes and returns the last item of a list; an empty list has none.",
                    "fix": ["Check that the list is not empty before calling `pop()`: %s" % code("if %s:" % name)]}
        need(len(call.args) == 1 and f.msg == "pop index out of range")
        i = f.value(call.args[0])
        n = len(lst)
        need(type(i) is int and not -n <= i < n)
        if n == 0:
            what = "%s is empty, so there is no item at index %d to remove." % (code(name), i)
        else:
            what = "%s has %s, so the indexes that exist are 0 to %d (or -%d to -1), but %s asks for index %d." % (
                code(name), plural(n, "item"), n - 1, n, code("%s.pop(%s)" % (name, f.src(call.args[0]))), i)
        return {"what": what, "why": "`pop(i)` removes the item at index `i`, which must exist.",
                "fix": ["Use an index from 0 to %d." % (n - 1) if n else "Add items to the list first."]}
    need(f.op in ("BINARY_SUBSCR", "STORE_SUBSCR", "DELETE_SUBSCR"))
    sub = f.node(ast.Subscript)
    need(not isinstance(sub.slice, ast.Slice))
    cont = f.value(sub.value)
    expected = {list: "list index out of range", tuple: "tuple index out of range",
                str: "string index out of range", range: "range object index out of range"}
    need(type(cont) in expected)
    if f.op in ("STORE_SUBSCR", "DELETE_SUBSCR"):
        need(type(cont) is list and f.msg == "list assignment index out of range")
    else:
        need(f.msg == expected[type(cont)])
    idx = f.value(sub.slice)
    need(type(idx) is int)
    n = len(cont)
    need(not -n <= idx < n)
    name = f.src(sub.value)
    noun = {list: "list", tuple: "tuple", str: "string", range: "range"}[type(cont)]
    idx_note = "" if isinstance(sub.slice, ast.Constant) or f.src(sub.slice) == repr(idx) \
        else " (%s is %d)" % (code(f.src(sub.slice)), idx)
    if n == 0:
        what = "The %s %s is empty, so it has no item at index %d%s." % (noun, code(name), idx, idx_note)
        why = "An empty %s has no positions at all, so every index is out of range." % noun
        fix = ["Make sure %s has items before you use an index." % code(name)]
        if f.op == "STORE_SUBSCR":
            fix = ["To add an item to the list, use %s." % code("%s.append(...)" % name)]
    else:
        what = ("The %s %s has %s, so its valid indexes are 0 to %d (or -%d to -1 counting from the end). "
                "The index used here is %d%s." % (noun, code(name), plural(n, "item"), n - 1, n, idx, idx_note))
        why = "Python counts positions from 0: the first item is at index 0 and the last one at index %d." % (n - 1)
        if idx == n:
            why += " %d is the length of %s, one more than its last index." % (n, code(name))
        fix = ["Use an index from 0 to %d, or %s for the last item." % (n - 1, code("%s[-1]" % name))]
        if f.op == "STORE_SUBSCR":
            fix.append("To add a new item at the end, use %s." % code("%s.append(...)" % name))
    if isinstance(sub.value, (ast.List, ast.Tuple, ast.Constant)):     # written right here: always the same
        if n == 0:
            fix = ["%s is written directly in the code and is always empty, so this line fails every time it "
                   "runs: change this line." % code(name)]
        else:
            fix = ["%s is written directly in the code, so it always has %s: use an index from 0 to %d." % (
                code(name), plural(n, "item"), n - 1)]
    return {"what": what, "why": why, "fix": fix}


def _same_key(a, b):
    if a is b:
        return True
    if type(a) is tuple and type(b) is tuple:
        return len(a) == len(b) and all(_same_key(x, y) for x, y in zip(a, b))
    return type(a) in _PLAIN and type(a) is type(b) and a == b


def r_key(f):
    need(not f.in_library and len(f.exc.args) == 1)
    key = f.exc.args[0]
    shown_key = show(key)
    need(shown_key is not None)
    if f.op == "CALL":                                     # d.pop(k) without default / s.remove(x)
        call = f.node(ast.Call)
        need(isinstance(call.func, ast.Attribute) and len(call.args) == 1 and not call.keywords)
        obj = f.value(call.func.value)
        need(_same_key(f.value(call.args[0]), key))
        name, arg = f.src(call.func.value), f.src(call.args[0])
        if call.func.attr == "pop" and type(obj) is dict:
            need(type(key) in _PLAIN and _plain_items(obj) and key not in obj)
            return {"what": "The dictionary %s has no key %s, so %s can't remove it." % (
                        code(name), shown_key, code("%s.pop(%s)" % (name, arg))),
                    "why": "`pop(key)` without a default value only works for a key that is in the dictionary.",
                    "fix": ["With a default, you get that instead of an error: %s." % code(
                        "%s.pop(%s, None)" % (name, arg))]}
        if call.func.attr == "remove" and type(obj) is set:
            need(type(key) in _PLAIN and _plain_items(obj) and key not in obj)
            return {"what": "The set %s does not contain %s, so %s can't remove it." % (
                        code(name), shown_key, code("%s.remove(%s)" % (name, arg))),
                    "why": "`remove(x)` only works for a value that is in the set.",
                    "fix": ["%s removes a value if it is there and does nothing otherwise." % code(
                        "%s.discard(%s)" % (name, arg))]}
        raise _Unsure()
    need(f.op in ("BINARY_SUBSCR", "DELETE_SUBSCR"))
    sub = f.node(ast.Subscript)
    d = f.value(sub.value)
    need(type(d) is dict and type(key) in _PLAIN + (tuple,) and _plain_items(d))
    if type(key) is tuple:
        need(all(type(x) in _PLAIN for x in key))
    try:
        need(key not in d)
    except TypeError:
        raise _Unsure()
    ok, k = f.known(sub.slice)
    if ok:
        need(_same_key(k, key))
    name, ktext = f.src(sub.value), f.src(sub.slice)
    keys = list(d)
    if keys:
        shown = [show(x) for x in keys[:8]]
        need(None not in shown)
        has = "Its keys are: %s." % ", ".join(shown) + (" … and %d more." % (len(keys) - 8) if len(keys) > 8 else "")
    else:
        has = "It is empty."
    if f.op == "DELETE_SUBSCR":
        return {"what": "The dictionary %s has no key %s, so %s can't delete it. %s" % (
                    code(name), shown_key, code("del %s[%s]" % (name, ktext)), has),
                "why": "`del d[key]` only works for a key that is in the dictionary.",
                "fix": ["Check first: %s" % code("if %s in %s:" % (ktext, name))]}
    what = "The dictionary %s has no key %s. %s" % (code(name), shown_key, has)
    why = "%s only works for a key that is already in the dictionary." % code("%s[key]" % name)
    # The same value as a key of another type: '1' (text) vs 1 (number).
    twin = None
    if type(key) is str:
        twin = next((k for k in keys if type(k) is int and str(k) == key), None)
    elif type(key) is int:
        twin = next((k for k in keys if type(k) is str and k == str(key)), None)
    if twin is not None:
        conv = "int" if type(key) is str else "str"
        why += " %s and %s are different keys: one is %s, the other %s." % (
            shown_key, show(twin), kind_of(key), kind_of(twin))
        if isinstance(sub.slice, ast.Constant):
            fix = ["Write the key the way the dictionary has it: %s." % code("%s[%s]" % (name, show(twin)))]
        else:
            fix = ["Convert the key to the type the dictionary uses: %s." % code("%s[%s(%s)]" % (name, conv, ktext))]
        return {"what": what, "why": why, "fix": fix}
    # counts[w] += 1 on a key that is not there yet
    augs = [n for n in _nodes_on_line(f) if isinstance(n, ast.AugAssign) and isinstance(n.target, ast.Subscript)
            and (n.target.lineno, n.target.end_lineno, n.target.col_offset, n.target.end_col_offset)
            == tuple(f.pos)]
    if augs and isinstance(augs[0].op, ast.Add) and type(f.known(augs[0].value)[1]) is int \
            and f.known(augs[0].value)[0]:
        aug = augs[0]
        return {"what": "%s first reads %s, but the dictionary %s has no key %s yet. %s" % (
                    code(f.src(aug)), code(f.src(aug.target)), code(name), shown_key, has),
                "why": "`+=` changes a value that is already stored; it does not create a missing key.",
                "fix": ["Start from 0 when the key is missing: %s." % code("%s = %s.get(%s, 0) + %s" % (
                    f.src(aug.target), name, ktext, f.src(aug.value)))]}
    return {"what": what, "why": why,
            "fix": ["%s gives the default value you choose instead of an error when the key is missing." % code(
                        "%s.get(%s, default)" % (name, ktext)),
                    "Or check first: %s" % code("if %s in %s:" % (ktext, name))]}


_DYNAMIC = {"globals", "exec", "vars", "setattr", "__builtins__", "builtins"}


class _NameFacts:
    """Where the program binds or deletes one name, read from its AST.
    `binds`/`dels` are (scope, line); scope is None for module level, else the
    FunctionDef / ClassDef / comprehension node. `unsure` = something too
    subtle for a certain statement (global, walrus, except-as, star import...)."""

    def __init__(self, tree, name):
        self.name, self.binds, self.dels, self.unsure = name, [], [], False
        self.top_dels = [s.lineno for s in tree.body if isinstance(s, ast.Delete)
                         and any(isinstance(t, ast.Name) and t.id == name for t in s.targets)]
        self._visit(tree, None)

    def _args(self, args):
        return args.posonlyargs + args.args + args.kwonlyargs + [a for a in (args.vararg, args.kwarg) if a]

    def _visit(self, node, scope):
        name = self.name
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            if node.name == name:
                self.binds.append((scope, node.lineno))
            for x in node.decorator_list + node.args.defaults + [d for d in node.args.kw_defaults if d]:
                self._visit(x, scope)
            for a in self._args(node.args):
                if a.arg == name:
                    self.binds.append((node, node.lineno))
            for s in node.body:
                self._visit(s, node)
            return
        if isinstance(node, ast.Lambda):
            for x in node.args.defaults + [d for d in node.args.kw_defaults if d]:
                self._visit(x, scope)
            if any(a.arg == name for a in self._args(node.args)):
                self.unsure = True
            self._visit(node.body, node)
            return
        if isinstance(node, ast.ClassDef):
            if node.name == name:
                self.binds.append((scope, node.lineno))
            for x in node.bases + [k.value for k in node.keywords] + node.decorator_list:
                self._visit(x, scope)
            for s in node.body:
                self._visit(s, node)
            return
        if isinstance(node, (ast.ListComp, ast.SetComp, ast.DictComp, ast.GeneratorExp)):
            gens = node.generators
            self._visit(gens[0].iter, scope)            # the first iterable runs outside
            for i, g in enumerate(gens):
                self._visit(g.target, node)
                if i:
                    self._visit(g.iter, node)
                for c in g.ifs:
                    self._visit(c, node)
            for part in ((node.key, node.value) if isinstance(node, ast.DictComp) else (node.elt,)):
                self._visit(part, node)
            return
        if isinstance(node, ast.Name):
            if node.id == name and isinstance(node.ctx, ast.Store):
                self.binds.append((scope, node.lineno))
            elif node.id == name and isinstance(node.ctx, ast.Del):
                self.dels.append((scope, node.lineno))
            elif node.id in _DYNAMIC:
                self.unsure = True
        elif isinstance(node, (ast.Import, ast.ImportFrom)):
            for a in node.names:
                if a.name == "*" or a.name.split(".")[0] in _DYNAMIC:
                    self.unsure = True
                elif (a.asname or a.name.split(".")[0]) == name:
                    self.binds.append((scope, node.lineno))
        elif isinstance(node, (ast.Global, ast.Nonlocal)) and name in node.names:
            self.unsure = True
        elif isinstance(node, ast.ExceptHandler) and node.name == name:
            self.unsure = True
        elif isinstance(node, ast.NamedExpr) and isinstance(node.target, ast.Name) and node.target.id == name:
            self.unsure = True
        elif isinstance(node, (ast.MatchAs, ast.MatchStar)) and node.name == name:
            self.unsure = True
        elif isinstance(node, ast.MatchMapping) and node.rest == name:
            self.unsure = True
        elif isinstance(node, ast.Attribute) and node.attr in ("__dict__", "modules"):
            self.unsure = True
        for child in ast.iter_child_nodes(node):
            self._visit(child, scope)


def _inside(node, outer):
    a = (node.lineno, node.col_offset)
    return (outer.lineno, outer.col_offset) <= a and \
        (node.end_lineno, node.end_col_offset) <= (outer.end_lineno, outer.end_col_offset)


def r_name(f):
    need(not f.in_library and not f.by_raise)
    name = getattr(f.exc, "name", None)
    need(isinstance(name, str) and name.isidentifier())
    if f.op == "LOAD_DEREF":                               # free variable of an inner function
        need(name in f.code.co_freevars and f.msg == "cannot access free variable %r where it is not associated "
                                                       "with a value in enclosing scope" % name)
        q = f.code.co_qualname
        need(".<locals>." in q)
        outer, inner = q.rsplit(".<locals>.", 1)[0].split(".")[-1], f.code.co_name
        need(outer.isidentifier() and inner.isidentifier())
        return {"what": "%s uses %s, a variable of the function %s around it, but at this moment %s has no "
                        "value yet." % (code(inner), code(name), code(outer), code(name)),
                "why": "A variable of %s exists only after the line that assigns it has run, and %s runs before "
                       "that line." % (code(outer), code(inner)),
                "fix": ["Assign %s in %s before %s is called." % (code(name), code(outer), code(inner))]}
    need(f.op in ("LOAD_NAME", "LOAD_GLOBAL"))
    node = f.node(ast.Name)
    need(node.id == name and re.fullmatch(r"name %s is not defined(\. Did you mean: '[^']+'\?|"
                                          r"\. Did you forget to import '[^']+'\?)?" % re.escape(repr(name)), f.msg))
    # Python's own "did you mean" is in the traceback already; a card is shown only
    # when there is a verified cause to add to it.
    facts = _NameFacts(_tree(f.code.co_filename), name)
    need(not facts.unsure and (facts.binds or facts.dels))
    scopes = {id(s): s for s, _ in facts.binds}
    module = sorted(line for s, line in facts.binds if s is None)
    in_class = any(isinstance(s, ast.ClassDef) for s in scopes.values())
    need(not in_class)
    is_module_code = f.code.co_name == "<module>"

    # 1. created later at the top level, and that line has not run yet
    if module and not facts.dels:
        if is_module_code and module[0] > f.line:
            return {"what": "Line %d creates %s, but line %d uses it before that, so %s does not exist yet." % (
                        module[0], code(name), f.line, code(name)),
                    "why": "Python runs a program from top to bottom, and a name exists only after the line that "
                           "creates it has run.",
                    "fix": ["Create %s before line %d uses it." % (code(name), f.line)]}
        if not is_module_code:
            mods = [(fr, ln) for fr, ln, _ in f.frames[:f.ui] if fr.f_code.co_name == "<module>"
                    and fr.f_globals is f.frame.f_globals]
            fn = f.code.co_name
            if len(mods) == 1 and module[0] > mods[0][1] and fn.isidentifier():
                ln = mods[0][1]
                return {"what": "%s uses %s, which line %d creates — but line %d started this call before line %d "
                                "had run, so %s does not exist yet." % (
                                    code(fn), code(name), module[0], ln, module[0], code(name)),
                        "why": "Python runs a program from top to bottom; a function can only use a name that has "
                               "been created by the time the function runs.",
                        "fix": ["Create %s before line %d, where the program calls into %s." % (code(name), ln, code(fn))]}
        raise _Unsure()

    # 2. removed with `del` at the top level
    if facts.dels:
        need(is_module_code and facts.top_dels and len(facts.top_dels) == len(facts.dels))
        last_del = max(facts.top_dels)
        need(module and max(module) < last_del < f.line and all(s is None for s, _ in facts.binds))
        return {"what": "%s was removed with %s on line %d, and nothing has created it again since." % (
                    code(name), code("del"), last_del),
                "why": "%s removes the name; after that, %s doesn't exist until something assigns it again." % (
                    code("del %s" % name), code(name)),
                "fix": ["Use %s before line %d, or remove the %s." % (code(name), last_del, code("del"))]}

    # 3. it exists only inside other functions
    funcs = [s for s in scopes.values() if isinstance(s, (ast.FunctionDef, ast.AsyncFunctionDef))]
    comps = [s for s in scopes.values() if isinstance(s, (ast.ListComp, ast.SetComp, ast.DictComp, ast.GeneratorExp))]
    need(not module and (funcs or comps))
    if funcs and not comps and len(funcs) == len(scopes):
        need(not any(_inside(node, fn) for fn in funcs))
        lines = sorted(line for s, line in facts.binds)
        if len(funcs) == 1:
            fn = funcs[0].name
            what = "%s exists only inside the function %s (line %d), and line %d is outside %s." % (
                code(name), code(fn), lines[0], f.line, code(fn))
            stores = any(isinstance(n, ast.Name) and n.id == name and isinstance(n.ctx, ast.Store)
                         for n in ast.walk(funcs[0]))
            fix = ["To use the value outside %s, %s it from %s and store what the call gives back, for example "
                   "%s." % (code(fn), code("return"), code(fn), code("%s = %s(%s)" % (
                       name, fn, "..." if funcs[0].args.args or funcs[0].args.posonlyargs or funcs[0].args.vararg
                       or funcs[0].args.kwonlyargs else "")))] if stores else []
        else:
            names = sorted({fn.name for fn in funcs})
            need(len(names) <= 4)
            what = "%s exists only inside the functions %s, and line %d is outside them." % (
                code(name), ", ".join(code(n) for n in names[:-1]) + " and " + code(names[-1]), f.line)
            fix = []
        return {"what": what,
                "why": "A variable created inside a function is local to it: it exists only while that function "
                       "runs, and only the code inside the function can use it.", "fix": fix}
    # 4. it is only the variable of a comprehension
    need(comps and len(comps) == len(scopes) and not any(_inside(node, c) for c in comps))
    c = comps[0]
    where = "the comprehension on line %d" % c.lineno
    try:
        where += " (%s)" % code(f.src(c))
    except _Unsure:
        pass
    return {"what": "%s exists only inside %s, and line %d is outside it." % (code(name), where, f.line) if
            len(comps) == 1 else "%s exists only inside comprehensions, and line %d is outside them." % (
                code(name), f.line),
            "why": "The loop variable of a comprehension such as %s belongs to that comprehension alone; it does "
                   "not exist after it." % code("[... for %s in ...]" % name),
            "fix": ["If you need %s afterwards, use a normal %s loop: its variable still exists after the loop." % (
                code(name), code("for"))]}


def r_unbound(f):
    need(not f.in_library and not f.by_raise and f.op in ("LOAD_FAST_CHECK", "LOAD_FAST", "LOAD_DEREF"))
    m = re.fullmatch(r"cannot access local variable '(\w+)' where it is not associated with a value", f.msg)
    need(m)
    name = m.group(1)
    need(getattr(f.exc, "name", name) in (name, None))
    node = f.node(ast.Name)
    need(node.id == name)
    co = f.code
    need(co.co_name != "<module>" and name in co.co_varnames + co.co_cellvars)
    ins = list(dis.get_instructions(co))
    deletes = [i for i in ins if i.opname in ("DELETE_FAST", "DELETE_DEREF") and i.argval == name]
    stores = sorted({i.positions.lineno for i in ins if i.opname in ("STORE_FAST", "STORE_DEREF", "STORE_FAST_LOAD_FAST",
                     "STORE_FAST_STORE_FAST") and name in (i.argval if isinstance(i.argval, tuple) else (i.argval,))
                     and i.positions and i.positions.lineno})
    fn = co.co_name
    if deletes:
        return {"what": "Inside %s, %s is read after it was removed with %s, and it has not been given a new value "
                        "since." % (code(fn), code(name), code("del %s" % name)),
                "why": "`del` removes the variable; reading it again needs a new assignment first.",
                "fix": ["Assign %s again before reading it, or remove the `del`." % code(name)]}
    need(stores and name not in co.co_varnames[:co.co_argcount + co.co_kwonlyargcount])
    where = ("line %d" % stores[0]) if len(stores) == 1 else ("lines " + ", ".join(map(str, stores[:4])))
    what = ("Inside %s, %s is a local variable — the function assigns to it (%s) — but on line %d it is read "
            "before it has a value." % (code(fn), code(name), where, f.line))
    aug = [n for n in _nodes_on_line(f) if isinstance(n, ast.AugAssign) and isinstance(n.target, ast.Name)
           and n.target.id == name]
    if aug:
        what += " %s first reads %s, then stores the new value." % (code(f.src(aug[0])), code(name))
    outer = _enclosing_binder(f, name)
    if outer is not None:
        why = ("When a function assigns to a name anywhere in its body, that name is local in the whole function, "
               "so the variable %s of %s is not used inside %s." % (code(name), code(outer), code(fn)))
        fix = ["To change %s's variable %s inside %s, write %s as the first line of %s." % (
                   code(outer), code(name), code(fn), code("nonlocal %s" % name), code(fn)),
               "Or give %s its own value inside %s before line %d." % (code(name), code(fn), f.line)]
    elif name in f.frame.f_globals and "." not in co.co_qualname:
        why = ("When a function assigns to a name anywhere in its body, that name is local in the whole function, "
               "so the global variable %s is not used inside %s." % (code(name), code(fn)))
        fix = ["To change the global %s inside %s, write %s as the first line of %s." % (
                   code(name), code(fn), code("global %s" % name), code(fn)),
               "Or give %s its own value inside %s before line %d." % (code(name), code(fn), f.line)]
    else:
        need(name not in f.frame.f_globals)
        why = ("A local variable has a value only after an assignment to it has actually run; %s assigns %s on %s, "
               "but that did not happen before line %d." % (code(fn), code(name), where, f.line))
        fix = ["Make sure %s gets a value on every path through %s before line %d, for example at the start of "
               "the function." % (code(name), code(fn), f.line)]
    return {"what": what, "why": why, "fix": fix}


def _enclosing_binder(f, name):
    """Name of the function around this one that has its own variable `name` (from the AST), or None."""
    co = f.code
    try:
        tree = _tree(co.co_filename)
    except _Unsure:
        return None
    chain = []

    def find(node, stack):
        for child in ast.iter_child_nodes(node):
            if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef)):
                first = child.decorator_list[0].lineno if child.decorator_list else child.lineno
                if child.name == co.co_name and first == co.co_firstlineno:
                    chain.append(stack + [child])
                find(child, stack + [child])
            else:
                find(child, stack)
    find(tree, [])
    if len(chain) != 1 or len(chain[0]) < 2:
        return None
    parent = chain[0][-2]
    if not isinstance(parent, (ast.FunctionDef, ast.AsyncFunctionDef)):
        return None
    facts = _NameFacts(parent, name)
    if facts.unsure or not any(s is parent for s, _ in facts.binds):
        return None
    return parent.name


def _nodes_on_line(f):
    try:
        tree = _tree(f.code.co_filename)
    except _Unsure:
        return []
    return [n for n in ast.walk(tree) if getattr(n, "lineno", None) == f.line]


_OPS = {ast.Add: "+", ast.Sub: "-", ast.Mult: "*", ast.Div: "/", ast.FloorDiv: "//", ast.Mod: "%",
        ast.Pow: "**", ast.MatMult: "@", ast.BitAnd: "&", ast.BitOr: "|", ast.BitXor: "^",
        ast.LShift: "<<", ast.RShift: ">>"}


def _binop_parts(f):
    """(node, left node, symbol, right node) for the failing BINARY_OP."""
    need(f.op == "BINARY_OP")
    node = f.node(ast.BinOp, ast.AugAssign)
    if isinstance(node, ast.AugAssign):
        need(isinstance(node.target, ast.Name))       # x.attr += / x[i] += : the target value is not re-readable
        return node, node.target, _OPS[type(node.op)] + "=", node.value
    return node, node.left, _OPS[type(node.op)], node.right


def _number_text(s):
    """The text is a plain decimal number such as '42', '-3.5' or '1e3' (not 'nan', 'inf', '0x1A')."""
    return type(s) is str and re.fullmatch(r"\s*[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?\s*", s) is not None


def r_type(f):
    need(not f.in_library and not f.by_raise)
    msg = f.msg
    # a. an operator between two types that don't go together
    m = re.fullmatch(r"unsupported operand type\(s\) for (\S+): '(\w+)' and '(\w+)'", msg)
    c = re.fullmatch(r'can only concatenate (\w+) \(not "(\w+)"\) to (\w+)', msg)
    if m or c:
        node, left, sym, right = _binop_parts(f)
        lv, rv = f.value(left), f.value(right)
        if m:
            need(sym == m.group(1) and type(lv).__name__ == m.group(2) and type(rv).__name__ == m.group(3))
        else:
            need(sym in ("+", "+=") and type(lv).__name__ == c.group(1) == c.group(3) and
                 type(rv).__name__ == c.group(2))
        lk, rk = kind_of(lv), kind_of(rv)
        need(lk and rk)
        op = sym.rstrip("=")
        what = "In %s, %s is %s and %s is %s; %s doesn't work between these two types." % (
            code(f.src(node)), f.named(left), lk, f.named(right), rk, code(op))
        types_ = {type(lv), type(rv)}
        if str in types_ and types_ & {int, float} and op == "+":
            text_side, num_side = (left, right) if type(lv) is str else (right, left)
            why = "`+` joins two strings, or adds two numbers; it never turns a number into text (or text into a " \
                  "number) by itself."
            if isinstance(node, ast.AugAssign):
                fix = ["To add the number to the text, write %s." % code("%s += str(%s)" % (
                    f.src(left), f.src(right)))] if text_side is left else []
            else:
                fix = ["To build text, turn the number into a string: %s, or use an f-string." % code(
                    "str(%s)" % f.src(num_side))]
            text_value = lv if type(lv) is str else rv
            numeric = _number_text(text_value)
            if numeric and not isinstance(text_side, ast.Constant):
                fix.append("To calculate, turn the text into a number: %s (it is %s)." % (
                    code(("int(%s)" if text_value.strip().lstrip("+-").isdigit() else "float(%s)") % f.src(text_side)),
                    show(text_value)))
        elif str in types_ and types_ & {int, float}:
            text_side = left if type(lv) is str else right
            text_value = lv if type(lv) is str else rv
            numeric = _number_text(text_value)
            why = "%s calculates with numbers, and %s is text (a string)%s." % (
                code(op), code(f.src(text_side)), ", even if it looks like a number" if numeric else "")
            fix = []
            if numeric and not isinstance(text_side, ast.Constant):
                fix.append("Turn the text into a number first: %s (it is %s)." % (
                    code(("int(%s)" if text_value.strip().lstrip("+-").isdigit() else "float(%s)") % f.src(text_side)),
                    show(text_value)))
        elif type(None) in types_:
            why = ("None is Python's value for \"nothing\"; it is neither a number nor text, so %s can't use it. "
                   "A function that ends without `return value` gives back None." % code(op))
            fix = ["Find the line where the None value came from."]
        else:
            raise _Unsure()            # the message already names both types; nothing certain to add
        return {"what": what, "why": why, "fix": fix}
    # b. list * 2.5
    m = re.fullmatch(r"can't multiply sequence by non-int of type '(\w+)'", msg)
    if m:
        node, left, sym, right = _binop_parts(f)
        need(sym in ("*", "*="))
        lv, rv = f.value(left), f.value(right)
        seq, num, sv, nv = (left, right, lv, rv) if type(lv) in (str, list, tuple) else (right, left, rv, lv)
        need(type(sv) in (str, list, tuple) and type(nv).__name__ == m.group(1) and kind_of(nv) and kind_of(sv))
        fix = ["Repeat it a whole number of times: use an int."]
        if type(nv) is float and nv == int(nv):
            fix = ["%s is a whole number stored as a float; %s turns it into an int." % (
                show(nv), code("int(%s)" % f.src(num)))]
        elif type(nv) is str and nv.strip().lstrip("+-").isdigit():
            fix = ["%s is text; %s turns it into an int." % (show(nv), code("int(%s)" % f.src(num)))]
        if type(sv) is str and _number_text(sv) and not isinstance(seq, ast.Constant):
            fix = ["%s is text that holds a number (%s); to calculate with it, turn it into a number first: %s." % (
                code(f.src(seq)), show(sv), code("float(%s)" % f.src(seq)))]
        return {"what": "%s repeats %s, but %s is %s, not a whole number." % (
                    code(f.src(node)), f.named(seq), f.named(num), kind_of(nv)),
                "why": "A string, list or tuple can only be repeated a whole number of times (an int).", "fix": fix}
    # c. value[...] on something that has no items
    m = re.fullmatch(r"'(\w+)' object is not subscriptable", msg)
    if m:
        need(f.op == "BINARY_SUBSCR")
        sub = f.node(ast.Subscript)
        v = f.value(sub.value)
        need(type(v).__name__ == m.group(1) and kind_of(v))
        if v is None:
            return {"what": "%s is None, so %s can't look anything up in it." % (
                        code(f.src(sub.value)), code(f.src(sub))),
                    "why": "None has no items. A function that ends without `return value` gives back None.",
                    "fix": ["Find where %s got the value None." % code(f.src(sub.value))]}
        return {"what": "%s is %s, which has no items, so %s doesn't work." % (
                    f.named(sub.value), kind_of(v), code(f.src(sub))),
                "why": "`[...]` takes an item out of a container such as a list, string, tuple or dictionary.",
                "fix": ["Check what %s contains at this point." % code(f.src(sub.value))]}
    # d. calling something that is not a function
    m = re.fullmatch(r"'(\w+)' object is not callable", msg)
    if m:
        need(f.op in ("CALL", "CALL_KW"))
        call = f.node(ast.Call)
        v = f.value(call.func)
        need(type(v).__name__ == m.group(1) and kind_of(v))
        what = "%s is %s, not a function, so %s can't call it." % (f.named(call.func), kind_of(v), code(f.src(call)))
        fix = []
        if isinstance(call.func, ast.Name) and hasattr(builtins, call.func.id):
            fix.append("The name %s here is your own variable, and it hides Python's built-in %s. Give the variable "
                       "a different name." % (code(call.func.id), code(call.func.id + "()")))
        elif isinstance(call.func, ast.Constant):
            raise _Unsure()            # Python's own warning ("perhaps you missed a comma?") covers it
        else:
            fix.append("Check what %s contains at this point." % code(f.src(call.func)))
        return {"what": what, "why": "Only functions (and classes) can be called with `( )`.", "fix": fix}
    # e. wrong arguments to one of the user's own (plain) functions
    m = re.fullmatch(r"(\w+)\(\) (missing \d+ required (?:positional|keyword-only) arguments?: .+|"
                     r"takes \d+ positional arguments? but \d+ (?:was|were) given|"
                     r"takes from \d+ to \d+ positional arguments but \d+ (?:was|were) given|"
                     r"got an unexpected keyword argument '\w+')", msg)
    if m:
        need(f.op in ("CALL", "CALL_KW"))
        call = f.node(ast.Call)
        need(isinstance(call.func, ast.Name))
        fn = f.value(call.func)
        need(isinstance(fn, types.FunctionType) and fn.__qualname__ == m.group(1) == call.func.id
             and f.is_user(fn.__code__.co_filename))
        need(not any(isinstance(a, ast.Starred) for a in call.args) and not any(k.arg is None for k in call.keywords))
        try:
            sig = inspect.signature(fn)
        except (TypeError, ValueError):
            raise _Unsure()
        if m.group(2).startswith("got an unexpected keyword"):
            params = [p.name for p in sig.parameters.values()
                      if p.kind in (p.POSITIONAL_OR_KEYWORD, p.KEYWORD_ONLY)]
            need(not any(p.kind == p.VAR_KEYWORD for p in sig.parameters.values()))
            why = ("A keyword argument (%s) must use the name of one of the function's parameters. " % code("name=value")
                   + ("%s has these: %s." % (code(fn.__name__), ", ".join(code(p) for p in params)) if params
                      else "%s has no parameters that can be given by name." % code(fn.__name__)))
        else:
            why = ("A call has to give every parameter of the `def` line a value (except those with a default "
                   "value), and no more positional values than there are parameters.")
        return {"what": "%s is defined as %s, but the call %s doesn't fit it: %s." % (
                    code(fn.__name__), code("def %s%s" % (fn.__name__, sig)), code(f.src(call)), m.group(2)),
                "why": why, "fix": ["Change the call (or the definition) so that they match."]}
    # f. ordering comparison between values that can't be ordered
    m = re.fullmatch(r"'([<>]=?)' not supported between instances of '(\w+)' and '(\w+)'", msg)
    if m:
        need(f.op == "COMPARE_OP")
        comp = f.node(ast.Compare)
        sym = m.group(1)
        sides = [comp.left] + comp.comparators
        sym_of = {ast.Lt: "<", ast.Gt: ">", ast.LtE: "<=", ast.GtE: ">="}
        good = []
        for i, op in enumerate(comp.ops):
            if sym_of.get(type(op)) != sym:
                continue
            ok1, av = f.known(sides[i])
            ok2, bv = f.known(sides[i + 1])
            if ok1 and ok2 and type(av).__name__ == m.group(2) and type(bv).__name__ == m.group(3):
                good.append((sides[i], av, sides[i + 1], bv))
        need(len(good) == 1)
        a, av, b, bv = good[0]
        need(kind_of(av) and kind_of(bv))
        types_ = {type(av), type(bv)}
        if str in types_ and types_ & {int, float}:
            text_node = a if type(av) is str else b
            text_value = av if type(av) is str else bv
            numeric = _number_text(text_value)
            why = "Python doesn't put a string and a number in order: %s is text%s." % (
                f.named(text_node), ", even if it looks like a number" if numeric else "")
            fix = []
            if numeric and not isinstance(text_node, ast.Constant):
                fix = ["Turn the text into a number first: %s." % code(
                    ("int(%s)" if text_value.strip().lstrip("+-").isdigit() else "float(%s)") % f.src(text_node))]
        elif type(None) in types_:
            none_node = a if av is None else b
            why = ("None is Python's value for \"nothing\"; it can't be put in order with %s — not with numbers, "
                   "strings or another None." % code(sym))
            fix = ["Find the line where %s got the value None." % code(f.src(none_node))]
        else:
            raise _Unsure()
        return {"what": "%s compares %s, which is %s, with %s, which is %s." % (
                    code("%s %s %s" % (f.src(a), sym, f.src(b))), code(f.src(a)), kind_of(av),
                    code(f.src(b)), kind_of(bv)), "why": why, "fix": fix}
    # g. for x in <not iterable>
    m = re.fullmatch(r"'(\w+)' object is not iterable", msg)
    if m:
        need(f.op == "GET_ITER")
        node = f.node(ast.expr)
        loops = [n for n in _nodes_on_line(f) if isinstance(n, ast.For) and n.iter is node]
        need(len(loops) == 1)
        v = f.value(node)
        need(type(v).__name__ == m.group(1) and kind_of(v))
        fix = ["To repeat something %s times, loop over %s." % (code(f.src(node)), code("range(%s)" % f.src(node)))] \
            if type(v) is int else ["Loop over a list, string, range or dictionary."]
        return {"what": "The loop goes over %s, which is %s and has no items to go through." % (
                    f.named(node), kind_of(v)),
                "why": "`for ... in x:` takes the items of `x` one by one, so `x` must be a collection such as a "
                       "list, string or range.", "fix": fix}
    # h. len() of something without a length
    m = re.fullmatch(r"object of type '(\w+)' has no len\(\)", msg)
    if m:
        need(f.op == "CALL")
        call = f.node(ast.Call)
        need(_is_builtin(f, call.func, len) and len(call.args) == 1 and not call.keywords)
        v = f.value(call.args[0])
        need(type(v).__name__ == m.group(1) and kind_of(v) and v is not None)
        fix = ["For the number of digits, use %s." % code("len(str(%s))" % f.src(call.args[0]))] if type(v) is int \
            else ["Check what %s contains at this point." % code(f.src(call.args[0]))]
        return {"what": "%s is %s, which has no length." % (f.named(call.args[0]), kind_of(v)),
                "why": "`len()` counts the items of a collection (a string, list, tuple, dictionary, set …).",
                "fix": fix}
    # i. changing an item of a string / tuple
    m = re.fullmatch(r"'(str|tuple)' object does not support item assignment", msg)
    if m:
        need(f.op == "STORE_SUBSCR")
        sub = f.node(ast.Subscript)
        v = f.value(sub.value)
        need(type(v).__name__ == m.group(1))
        if type(v) is str:
            return {"what": "%s is a string, and the characters of a string can't be changed." % f.named(sub.value),
                    "why": "Strings are immutable: a change always means making a new string.",
                    "fix": ["Build a new string instead, for example with slicing and `+`."]}
        return {"what": "%s is a tuple, and the items of a tuple can't be changed." % f.named(sub.value),
                "why": "Tuples are immutable: once created, they keep their items.",
                "fix": ["Use a list if the items have to change: %s." % code("list(%s)" % f.src(sub.value))]}
    # j. wrong index type
    m = re.fullmatch(r"(list|tuple|string) indices must be integers(?: or slices)?, not '?(\w+)'?", msg)
    if m:
        need(f.op in ("BINARY_SUBSCR", "STORE_SUBSCR"))
        sub = f.node(ast.Subscript)
        cv = f.value(sub.value)
        iv = f.value(sub.slice)
        need({"list": list, "tuple": tuple, "string": str}[m.group(1)] is type(cv) and
             type(iv).__name__ == m.group(2) and kind_of(iv))
        fix = ["Use a whole number (int) as the index."]
        if type(iv) is str:
            # "string indices must be integers, not 'str'" says it all, unless the text holds a number
            need(iv.strip().lstrip("+-").isdigit() and not isinstance(sub.slice, ast.Constant))
            fix = ["The text holds a whole number; turn it into one: %s." % code("int(%s)" % f.src(sub.slice))]
        elif type(iv) is float:
            fix = ["Use a whole number, for example %s." % code("int(%s)" % f.src(sub.slice))]
        return {"what": "The index %s is %s, but positions in %s are counted with whole numbers." % (
                    f.named(sub.slice), kind_of(iv), code(f.src(sub.value))),
                "why": "Lists, tuples and strings are indexed by position: 0, 1, 2, …", "fix": fix}
    return None


def r_value(f):
    need(not f.in_library and not f.by_raise)
    msg = f.msg
    m = re.fullmatch(r"invalid literal for int\(\) with base 10: (.*)", msg, re.S)
    if m:
        need(f.op == "CALL")
        call = f.node(ast.Call)
        need(_is_builtin(f, call.func, int) and len(call.args) == 1 and not call.keywords)
        try:
            text = ast.literal_eval(m.group(1))
        except Exception:
            raise _Unsure()
        need(type(text) is str)
        ok, v = f.known(call.args[0])
        if ok:
            need(v == text)
        what = "%s could not read the text %s as a whole number." % (code("int()"), show(text))
        fix = []
        if text.strip() == "":
            what += " It is empty." if text == "" else " It contains only spaces."
        elif _number_text(text):
            fix.append("The text is a decimal number: %s reads it as %s, while %s reads only whole numbers." % (
                code("float(%s)" % show(text)), show(float(text)), code("int()")))
        elif re.fullmatch(r"\s*[+-]?0[xXoObB]\w+\s*", text):
            try:
                as_python = int(text, 0)
            except ValueError:
                as_python = None
            if as_python is not None:
                fix.append("The text is written like a Python number with a base prefix: %s reads it (and gives "
                           "%d)." % (code("int(%s, 0)" % show(text)), as_python))
        if isinstance(call.args[0], ast.Constant):
            fix.append("The text is written directly in the code, so this line fails every time it runs: change the "
                       "text.")
        else:
            fix.append("To handle text that is not a whole number, put the conversion in %s ... %s." % (
                code("try:"), code("except ValueError:")))
        return {"what": what, "why": "%s needs text that spells a whole number in base 10, such as '42' or '-7'; "
                                     "text that doesn't gives a ValueError." % code("int(text)"),
                "fix": fix}
    m = re.fullmatch(r"could not convert string to float: (.*)", msg, re.S)
    if m:
        need(f.op == "CALL")
        call = f.node(ast.Call)
        need(_is_builtin(f, call.func, float) and len(call.args) == 1 and not call.keywords)
        try:
            text = ast.literal_eval(m.group(1))
        except Exception:
            raise _Unsure()
        need(type(text) is str)
        ok, v = f.known(call.args[0])
        if ok:
            need(v == text)
        fix = []
        if "," in text:
            try:
                float(text.replace(",", "."))
                fix.append("Python writes decimals with a dot: %s." % show(text.replace(",", ".")))
            except ValueError:
                pass
        if isinstance(call.args[0], ast.Constant):
            fix.append("The text is written directly in the code, so this line fails every time it runs: change the "
                       "text.")
        else:
            fix.append("To handle text that is not a number, put the conversion in %s ... %s." % (
                code("try:"), code("except ValueError:")))
        return {"what": "%s turns text into a decimal number only when the text is a number, like '3.14'. Here "
                        "the text is %s." % (code("float()"), show(text)),
                "why": "Anything that is not a number written the way Python writes numbers gives a ValueError.",
                "fix": fix}
    m = re.fullmatch(r"(too many|not enough) values to unpack \(expected (\d+)(?:, got (\d+))?\)", msg)
    if m:
        need(f.op == "UNPACK_SEQUENCE")
        target = f.node(ast.Tuple, ast.List)
        expected_n = int(m.group(2))
        need(len(target.elts) == expected_n and not any(isinstance(e, ast.Starred) for e in target.elts))
        owners = [n for n in _nodes_on_line(f) if isinstance(n, ast.Assign) and target in n.targets]
        loops = [n for n in _nodes_on_line(f) if isinstance(n, ast.For) and n.target is target]
        need(len(owners) + len(loops) == 1)
        if m.group(3) is not None:
            got = int(m.group(3))
        else:                                       # Python didn't count: count the real value
            need(owners)
            rhs = f.value(owners[0].value)
            need(type(rhs) in (list, tuple, str))
            got = len(rhs)
        need((got > expected_n) == (m.group(1) == "too many") and got != expected_n)
        if loops:
            return {"what": "The loop variables %s are %s, but the current item of the loop has %s." % (
                        code(f.src(target)), plural(expected_n, "name"), plural(got, "value")),
                    "why": "In %s, each item is split into the loop variables, so every item must have exactly as "
                           "many values as there are variables." % code("for %s in ...:" % f.src(target)),
                    "fix": ["Make every item have %s, or loop with one variable and look at each item." % plural(
                        expected_n, "value")]}
        return {"what": "The left side %s has %s, but the value on the right has %s." % (
                    code(f.src(target)), plural(expected_n, "name"), plural(got, "item")),
                "why": "When several names receive the items of one value with `=`, the number of names and the "
                       "number of items must be the same.",
                "fix": ["Use as many names as there are items."]}
    if msg == "list.remove(x): x not in list" or re.fullmatch(r".+ is not in list", msg, re.S):
        need(f.op == "CALL")
        call = f.node(ast.Call)
        need(isinstance(call.func, ast.Attribute) and call.func.attr in ("remove", "index") and len(call.args) == 1
             and not call.keywords)
        lst = f.value(call.func.value)
        x = f.value(call.args[0])
        need(type(lst) is list and type(x) in _PLAIN and _plain_items(lst) and x not in lst)
        listed = show(lst)
        need(listed is not None)
        return {"what": "%s is not in the list %s, which is %s." % (show(x), code(f.src(call.func.value)), listed),
                "why": "%s only works for a value that is in the list." % code(".%s()" % call.func.attr),
                "fix": ["Check first: %s" % code("if %s in %s:" % (f.src(call.args[0]), f.src(call.func.value)))]}
    if msg == "math domain error":
        need(f.op == "CALL")
        call = f.node(ast.Call)
        fn = f.value(call.func)
        domains = {math.sqrt: "numbers ≥ 0", math.log: "numbers > 0", math.log10: "numbers > 0", math.log2: "numbers > 0",
                   math.acos: "numbers from -1 to 1", math.asin: "numbers from -1 to 1"}
        need(fn in domains and len(call.args) == 1 and not call.keywords)
        x = f.value(call.args[0])
        need(type(x) in (int, float))
        called = f.src(call.func) + "()"
        return {"what": "%s only accepts %s, but it got %s." % (code(called), domains[fn], show(x)),
                "why": "The mathematical function is not defined for this value.",
                "fix": ["Check the value before calling %s." % code(called)]}
    return None


def r_attribute(f):
    need(not f.by_raise)
    m = re.search(r"partially initialized module '(\w+)'", f.msg)
    if m:
        mod = m.group(1)
        folder = os.path.dirname(f.user_path) if f.user_path else None
        need(mod in getattr(sys, "stdlib_module_names", ()) and folder
             and os.path.exists(os.path.join(folder, mod + ".py")))
        return {"what": "Your folder has a file %s, so %s imports that file instead of Python's %s module." % (
                    code(mod + ".py"), code("import " + mod), code(mod)),
                "why": "Python looks in the program's own folder first when it imports a module.",
                "fix": ["Rename your file %s (and delete the %s folder next to it, if there is one)." % (
                    code(mod + ".py"), code("__pycache__"))]}
    need(not f.in_library and f.op in ("LOAD_ATTR", "STORE_ATTR"))
    name = getattr(f.exc, "name", None)
    obj = getattr(f.exc, "obj", None)
    need(isinstance(name, str))
    node = f.node(ast.Attribute)
    need(node.attr == name)
    ok, v = f.known(node.value)
    need(ok and v is obj)
    need(not isinstance(obj, types.ModuleType))     # "module 'x' has no attribute 'y'" says it all
    k = kind_of(obj)
    need(k)
    need(_python_suggestion(f, name) is None)       # Python's own "Did you mean" says it already
    if f.op == "STORE_ATTR":
        need(obj is not None and f.msg == "%r object has no attribute %r and no __dict__ for setting new "
                                          "attributes" % (type(obj).__name__, name))
        return {"what": "%s is %s, and a new attribute such as %s can't be added to it." % (
                    f.named(node.value), k, code(name)),
                "why": "Values of built-in types such as str, int and list have a fixed set of attributes; new ones "
                       "can't be added.", "fix": []}
    need(f.msg == "%r object has no attribute %r" % (type(obj).__name__, name))
    if obj is None:
        return {"what": "%s is None, and None has no attribute %s." % (code(f.src(node.value)), code(name)),
                "why": "None is Python's value for \"nothing\". Some functions and methods give back None — for "
                       "example a function without `return value`, or a method that changes a list in "
                       "place instead of making a new one.",
                "fix": ["Find the line where %s got the value None." % code(f.src(node.value))]}
    # "'list' object has no attribute 'push'" says it all - except a dictionary
    # key written with a dot, which is certain from the dictionary's keys.
    need(type(obj) is dict and _plain_items(obj) and name in obj)
    d = f.src(node.value)
    return {"what": "%s is a dictionary, and %s is one of its keys — but a key is not an attribute." % (
                code(d), show(name)),
            "why": "The items of a dictionary are reached with square brackets and the key, not with a dot.",
            "fix": ["Write %s." % code("%s[%s]" % (d, show(name)))]}


_LITERAL_ZERO = "The 0 is written directly in the code, so this line fails every time it runs: change the divisor."


def r_zero(f):
    need(not f.in_library and not f.by_raise)
    if f.msg in ("0.0 cannot be raised to a negative power", "zero to a negative power"):
        node, left, sym, right = _binop_parts(f)
        need(sym in ("**", "**="))
        b, e = f.value(left), f.value(right)
        need(type(b) in (int, float) and b == 0 and type(e) in (int, float) and e < 0)
        return {"what": "%s raises 0 to a negative power (%s)." % (code(f.src(node)), show(e)),
                "why": "A negative power is a division: 0 ** -1 is 1 / 0, and nothing can be divided by 0.",
                "fix": ["Check that the base is not 0 before using a negative power."]}
    if f.op == "CALL":
        call = f.node(ast.Call)
        need(_is_builtin(f, call.func, divmod) and len(call.args) == 2 and not call.keywords)
        d = f.value(call.args[1])
        need(type(d) in (int, float) and d == 0 and f.msg in ("integer division or modulo by zero", "float divmod()"))
        if isinstance(call.args[1], ast.Constant):
            what = "%s divides by its second value, which is 0." % code(f.src(call))
            fix = [_LITERAL_ZERO]
        else:
            what = "%s divides by its second value, and %s is %s." % (
                code(f.src(call)), code(f.src(call.args[1])), show(d))
            fix = ["Check that %s is not 0 first." % code(f.src(call.args[1]))]
        return {"what": what, "why": "Dividing by zero has no result, so Python stops.", "fix": fix}
    need(f.msg in ("division by zero", "float division by zero", "integer division or modulo by zero",
                   "integer modulo by zero", "float modulo by zero", "float floor division by zero",
                   "integer division by zero"))
    node, left, sym, right = _binop_parts(f)
    op = sym.rstrip("=")
    need(op in ("/", "//", "%"))
    d = f.value(right)
    need(type(d) in (int, float) and d == 0)
    if isinstance(right, ast.Constant):
        what = "%s divides by 0." % code(f.src(node))
        fix = [_LITERAL_ZERO]
    else:
        what = "In %s, %s is %s." % (code(f.src(node)), code(f.src(right)), show(d))
        fix = ["Check before dividing: %s" % code("if %s != 0:" % f.src(right))]
    if isinstance(right, ast.Call) and isinstance(right.func, ast.Name) and right.func.id == "len" and right.args:
        what += " %s is empty." % code(f.src(right.args[0]))
        fix.insert(0, "%s has no items, so decide what the result should be when it is empty." % code(
            f.src(right.args[0])))
    word = "Dividing" if op in ("/", "//") else "The remainder (%) means dividing, and dividing"
    return {"what": what, "why": "%s by zero has no result, so Python stops." % word, "fix": fix}


def r_recursion(f):
    need(not f.by_raise and f.msg in ("maximum recursion depth exceeded",
                                      "maximum recursion depth exceeded while calling a Python object",
                                      "maximum recursion depth exceeded in comparison"))
    user = [f.frames[i][0].f_code for i in f.user]
    need(len(user) >= 50 and f.user[-1] == len(f.frames) - 1)
    tail = user[-40:]
    cycle = None
    for size in range(1, 6):
        if all(tail[i] is tail[i - size] for i in range(size, len(tail))):
            cycle = tail[-size:]
            break
    need(cycle is not None)
    funcs = []
    for c in cycle:
        if c.co_name not in funcs:
            funcs.append(c.co_name)
    need(len(funcs) == len(cycle) and all(n.isidentifier() for n in funcs))
    # Each of the innermost calls must be a direct call `name(...)` of the next function.
    chain = f.user[-12:]
    need(all(chain[i + 1] == chain[i] + 1 for i in range(len(chain) - 1)))   # no library frames in between
    for a, b in zip(chain, chain[1:]):
        caller, _, lasti = f.frames[a]
        callee = f.frames[b][0].f_code
        pos = _position(caller.f_code, lasti)
        need(pos is not None and _opname(caller.f_code, lasti) in ("CALL", "CALL_KW"))
        calls = [n for n in _nodes_at(caller.f_code.co_filename, pos) if isinstance(n, ast.Call)]
        need(len(calls) == 1 and isinstance(calls[0].func, ast.Name) and calls[0].func.id == callee.co_name)
    count = sum(1 for c in user if c in cycle)
    limit = sys.getrecursionlimit()
    if len(funcs) == 1:
        what = ("The function %s called itself again and again — %d calls are on the stack — until Python's limit "
                "of %d nested calls was reached." % (code(funcs[0]), count, limit))
        inner = f.frames[-1][0]
        params = inner.f_code.co_varnames[:inner.f_code.co_argcount]
        vals = []
        for p in params[:3]:
            if p in inner.f_locals and type(inner.f_locals[p]) in _PLAIN:
                vals.append("%s = %s" % (p, show(inner.f_locals[p])))
        if vals and len(vals) == min(3, len(params)):
            what += " In the last call, %s." % ", ".join(vals)
        why = "A function that calls itself must reach a case where it stops doing so; this one never did."
    else:
        names = ", ".join(code(n) for n in funcs[:-1]) + " and " + code(funcs[-1])
        what = ("The functions %s kept calling each other — %d calls are on the stack — until Python's limit of %d "
                "nested calls was reached." % (names, count, limit))
        why = "Functions that call each other must reach a case where the chain of calls stops; these never did."
    return {"what": what, "why": why,
            "fix": ["Check the condition that should stop the calls, and that every call gets closer to it."]}


def r_file_not_found(f):
    fn = getattr(f.exc, "filename", None)
    need(isinstance(fn, str) and fn and f.exc.errno == 2 and getattr(f.exc, "filename2", None) is None)
    need(f.ui is not None and f.op in ("CALL", "CALL_KW"))
    if f.by_raise:
        need(f.in_library)              # raised by a library function the user called, not by the user
    call = f.node(ast.Call)
    cwd = os.getcwd()
    full = fn if os.path.isabs(fn) else os.path.join(cwd, fn)
    need(not os.path.exists(full))
    parent = os.path.dirname(full)
    ok, func = f.known(call.func)
    folder_fn = ok and not f.in_library and any(func is getattr(os, n, None) for n in ("listdir", "chdir", "scandir"))
    reading = False
    if ok and func is builtins.open and not f.in_library and not call.keywords and 1 <= len(call.args) <= 2:
        ok2, mode = f.known(call.args[1]) if len(call.args) == 2 else (True, "r")
        reading = ok2 and type(mode) is str and set(mode) <= set("rbt")
    if not os.path.isdir(parent):
        missing = os.path.dirname(fn) or parent
        what = "The folder %s does not exist, so nothing can be opened or created inside it." % show(missing)
        if not os.path.isabs(fn):
            what = "The folder %s does not exist in %s, the folder the program is running in, so nothing can be " \
                   "opened or created inside it." % (show(missing), code(cwd))
        why = "Every folder in a path must already exist; Python does not create missing folders on its own."
        writing = False
        if ok and func is builtins.open and not f.in_library and len(call.args) == 2 and not call.keywords:
            ok2, mode = f.known(call.args[1])
            writing = ok2 and type(mode) is str and bool(set(mode) & set("wax"))
        if reading:
            fix = ["Check the path: the folder and the file inside it must both exist."]
        elif writing:
            fix = ["Check the folder name, or create the folder first: %s creates a new file, but only inside a "
                   "folder that exists." % code("open()")]
        else:
            fix = ["Check the path."]
    elif os.path.isabs(fn):
        what = "There is no %s %s." % ("folder" if folder_fn else "file or folder", show(fn))
        why = "A full path names exactly one place on the disk; the name there has to match exactly%s." % (
            "" if folder_fn else ", including the extension")
        fix = ["Check the path and the spelling%s." % ("" if folder_fn else ", including the extension (.txt, .csv …)")]
    else:
        what = "There is no %s %s in %s, the folder the program is running in." % (
            "folder" if folder_fn else "file or folder", show(fn), code(cwd))
        why = "A name without a full path is looked up in the folder the program runs in, and it has to match " \
              "exactly%s." % ("" if folder_fn else ", including the extension")
        try:
            files = sorted(x for x in os.listdir(cwd) if not x.startswith("."))
        except OSError:
            files = []
        here = f.user_path and os.path.realpath(cwd) == os.path.dirname(f.user_path)
        if reading:
            fix = ["That is the folder of your .py file: put the file there, or use its full path."] if here \
                else ["Put the file in that folder, or use its full path."]
        else:
            fix = ["Check the name, or use the full path."]
        if files:
            fix.append("That folder contains: %s" % ", ".join(show(x) for x in files[:10]) +
                       (" … and %d more." % (len(files) - 10) if len(files) > 10 else "."))
        else:
            fix.append("That folder is empty.")
    if f.in_library:
        lib = os.path.basename(f.frames[-1][0].f_code.co_filename)
        what += " (The error was raised inside %s, called from line %d of your code.)" % (code(lib), f.line)
    return {"what": what, "why": why, "fix": fix}


def r_module(f):
    need(not f.in_library and not f.by_raise and f.op == "IMPORT_NAME")
    name = getattr(f.exc, "name", None)
    need(isinstance(name, str) and name and f.msg == "No module named %r" % name)
    f.node(ast.Import, ast.ImportFrom)
    top = name.split(".")[0]
    stdlib = getattr(sys, "stdlib_module_names", set())
    if "." in name:
        spec = importlib.util.find_spec(top) if top in stdlib else None
        need(spec is not None and spec.submodule_search_locations)
        return {"what": "Python's %s package exists, but there is no module %s in it." % (code(top), code(name)),
                "why": "After the dot, only the names of modules inside %s can follow." % code(top),
                "fix": ["Check the name after the dot."]}
    need(top not in stdlib)
    folder = os.path.dirname(f.user_path) if f.user_path else None
    if folder:
        try:
            same = [x for x in os.listdir(folder) if x.lower() == (top + ".py").lower() and x != top + ".py"]
        except OSError:
            same = []
        if same:
            return {"what": "There is no module %s, but your program's folder has %s." % (code(top), code(same[0])),
                    "why": "Module names are case-sensitive: %s and %s are different names." % (
                        code(top), code(same[0][:-3])),
                    "fix": ["Write the name exactly as the file is called: %s." % code("import " + same[0][:-3])]}
    if top in _KNOWN_PACKAGES:
        pip = _KNOWN_PACKAGES[top]
        return {"what": "%s is not installed. It is not part of Python itself; it is a separate package." % code(top),
                "why": "Packages from outside Python have to be installed before they can be imported.",
                "fix": ["Open Tools → Manage Packages… and install %s, then run the program again." % code(pip)],
                "actions": [{"label": "Install %s…" % pip, "action": "packages", "arg": pip}]}
    return {"what": "There is no module %s: it is not part of Python's standard library, it is not installed, and "
                    "there is no %s in your program's folder." % (code(top), code(top + ".py")),
            "why": "`import` finds Python's own modules, installed packages, and .py files next to your program.",
            "fix": ["Check the spelling of %s in the import line." % code(top)]}


_BLOCK_START = re.compile(r"(if|elif|else|for|while|def|class|try|except|finally|with)\b")


def r_syntax(f):
    e = f.exc
    msg, line = getattr(e, "msg", None), getattr(e, "lineno", None)
    need(isinstance(msg, str) and isinstance(line, int))
    filename = getattr(e, "filename", None)
    need(filename and f.is_user(filename))
    text = (getattr(e, "text", "") or "").strip()
    rules = [
        (r"expected ':'", lambda: _BLOCK_START.match(text) and not text.rstrip().endswith(":"),
         "A line that starts a block (`if`, `for`, `while`, `def`, `class`, `else`, …) must end with a colon `:`.",
         "Put `:` at the end of the line, before the block starts."),
        (r"'([(\[{])' was never closed", None, "An opening bracket has no matching closing bracket.",
         "Add the missing closing bracket where the expression ends."),
        (r"unmatched '([)\]}])'", None, "This closing bracket has no matching opening bracket before it.",
         "Remove it, or add the opening bracket that belongs to it."),
        (r"closing parenthesis '([)\]}])' does not match opening parenthesis '([(\[{])'", None,
         "The brackets are mixed up: this closing bracket is not the kind that the open one needs.",
         "Close each bracket with its own kind: `(` with `)`, `[` with `]`, `{` with `}`."),
        (r"unterminated string literal \(detected at line \d+\)", None,
         "A string was started with a quote but not closed with the same kind of quote on the same line.",
         "Add the closing quote."),
        (r"unterminated triple-quoted string literal \(detected at line \d+\)", None,
         "A string started with three quotes was never closed with three quotes of the same kind.",
         "Add the closing triple quote."),
        (r"invalid syntax\. Perhaps you forgot a comma\?", None,
         "Python found two values next to each other with nothing between them; it suggests that a comma may be "
         "missing there.", "Check what belongs between the two values: a comma, an operator, or — inside a "
         "dictionary — a colon."),
        (r"invalid syntax\. Maybe you meant '==' or ':=' instead of '='\?", None,
         "A single `=` stores a value and can't be used inside a condition; `==` compares two values.",
         "Use `==` to compare two values."),
        (r"Missing parentheses in call to 'print'\. Did you mean print\(\.\.\.\)\?", None,
         "In Python 3, `print` is a function, so it needs parentheses.", "Write `print(...)` with parentheses."),
        (r"'return' outside function", None, "`return` can only be used inside a function (a `def`).",
         "Move the line into a function, or remove `return`."),
        (r"'break' outside loop", None, "`break` can only be used inside a `for` or `while` loop.",
         "Move the line into a loop, or remove `break`."),
        (r"expected an indented block after .+ on line \d+", None,
         "After a line that ends with `:`, the next line must be indented (moved to the right).",
         "Indent the block, usually by 4 spaces."),
        (r"unindent does not match any outer indentation level", None,
         "This line's indentation doesn't line up with any of the lines above it.",
         "Indent it exactly as far as the block it belongs to."),
        (r"unexpected indent", None,
         "This line is indented further than the line before it, but that line doesn't start a block.",
         "Remove the extra spaces at the start of the line."),
        (r"inconsistent use of tabs and spaces in indentation", None,
         "Tabs and spaces are mixed in the indentation.", "Indent with spaces only."),
        (r"invalid character '[“”‘’]' \(U\+201[89CD]\)", None,
         "The line contains a typographic (curly) quote, which Python doesn't accept as a quote.",
         "Type the quotes again as straight quotes: \" or '."),
    ]
    for pattern, extra, why, fix in rules:
        if re.fullmatch(pattern, msg) and (extra is None or extra()):
            shown = (" (%s)" % code(text)) if text and len(text) <= 80 and "`" not in text else ""
            in_main = os.path.realpath(filename) == f.user_path
            if in_main:
                note = " A syntax error is found before the program starts, so none of it ran." \
                    if type(e) is SyntaxError else ""
                where = "line %d" % line
            else:
                note = " The error was found when %s was imported, so none of that file ran." % code(
                    os.path.basename(filename))
                where = "line %d of %s" % (line, code(os.path.basename(filename)))
            fix = [fix]
            m_eq = re.fullmatch(r"(if|elif|while) +(\w+) *= *([^=\s][^=]*?) *:", text)
            if pattern.startswith("invalid syntax\\. Maybe you meant '=='") and m_eq and "`" not in text:
                fix = ["Use `==` to compare: %s." % code("%s %s == %s:" % m_eq.groups())]
            said = msg if msg.endswith(("?", ".")) else msg + "."
            return {"what": "Python couldn't read %s%s: %s" % (where, shown, said),
                    "why": why + note, "fix": fix, "line": line}
    return None


RULES = [
    (UnboundLocalError, r_unbound), (NameError, r_name), (IndexError, r_index), (KeyError, r_key),
    (ZeroDivisionError, r_zero), (RecursionError, r_recursion), (FileNotFoundError, r_file_not_found),
    (ModuleNotFoundError, r_module), (SyntaxError, r_syntax), (IndentationError, r_syntax), (TabError, r_syntax),
    (AttributeError, r_attribute), (TypeError, r_type), (ValueError, r_value),
]


def _unwound_directly(f, frame, lasti):
    """The exception left this frame straight from the failing instruction -
    not caught by an `except` that then re-raised it (`raise` / `raise e`).
    The only code allowed to run in between is an inlined comprehension's
    own cleanup (PEP 709), which re-raises at the comprehension's position."""
    if frame.f_lasti == lasti:
        return True
    co = frame.f_code
    if not f.is_user(co.co_filename) or _opname(co, frame.f_lasti) != "RERAISE":
        return False
    pos = _position(co, frame.f_lasti)
    if pos is None:
        return False
    try:
        nodes = _nodes_at(co.co_filename, pos)
    except _Unsure:
        return False
    return bool(nodes) and all(isinstance(n, (ast.ListComp, ast.SetComp, ast.DictComp, ast.GeneratorExp))
                               for n in nodes)


def explain(exc, user_path=None, roots=()):
    """The card, or None when not every statement in it can be verified."""
    try:
        f = Failure(exc, user_path, roots)
        if not isinstance(exc, SyntaxError):
            if f.ui is None:
                return None                # not from the user's code at all
            if f.by_raise and not f.in_library:
                return None                # the user's own `raise`: nothing to add to its message
            if not all(_unwound_directly(f, fr, lasti) for fr, _, lasti in f.frames[f.user[0]:]):
                return None                # caught, the code went on and re-raised it: the story is longer
        rule = next((r for cls, r in RULES if type(exc) is cls), None)
        if rule is None:
            return None                    # other types and subclasses (e.g. JSONDecodeError): no rule
        result = rule(f)
        if result is None:
            return None
        kind = type(exc).__name__
        out = {"kind": kind, "title": ("%s: %s" % (kind, f.msg) if f.msg else kind)[:200],
               "what": result["what"], "why": result["why"], "fix": result.get("fix", []),
               "actions": result.get("actions", [])}
        if isinstance(exc, SyntaxError):
            out["file"] = getattr(exc, "filename", None) or user_path
            out["line"] = result.get("line")
        else:
            out["file"] = f.code.co_filename
            out["line"] = f.line
        return out
    except _Unsure:
        return None
    except Exception:                      # an explanation must never break error reporting
        return None


# Removed because they could not be made reliable (reported to Mert bey):
# * the catch-all card for errors without a rule ("not explained in detail yet")
# * our own "did you mean …?" guesses for names, keys, attributes and modules;
#   only Python's own suggestion is quoted now
# * "Did you forget `import math`?" for an undefined name that is a module name
# * attribute hints such as ".push -> use .append" (they could contradict
#   Python's own suggestion)
# * wrong arguments to methods (the `self` rule) and to built-in functions
#   (Python's message already says everything)
# * "module 'x' has no attribute 'y'" (the message says it all)
# * any card for errors raised inside library code, except a missing file
# * math.log(x, base) with two arguments (more ways to fail than x <= 0)
# Removed after the independent audits (Phase D) - true but nothing to add to
# Python's own message, or advice that could be wrong:
# * NameError without a verified cause (a typo, a missing import: Python's own
#   "Did you mean" / "Did you forget to import" says it). A card is shown only
#   for: a later top-level line creates it, it lives only inside another
#   function or a comprehension, it was removed with `del`, a free variable
# * AttributeError when Python suggests a name, and the generic "type X has no
#   attribute Y" (only a dictionary key written with a dot gets a card)
# * TypeError operators between types other than str/number/None (list + int,
#   str - str, int * dict ...); `len(None)`; ordering list/dict with others;
#   a string index that is not a number; calling a literal (`2(x + 1)`:
#   Python's own warning suggests a missing comma)
# * any error that was caught and re-raised (`raise` / `raise e` in an
#   except block): "Python stops at this line" would not be the whole story
# * "Find where the None comes from" style advice was kept only where it is
#   the one certain next step; "check that 0 is not 0" for a literal 0 became
#   "the 0 is written in the code"
