"""Expression-level instrumentation for "Debug by Expressions" (Thonny-style).

The user's source is parsed, and every interesting sub-expression ``E`` is
rewritten as::

    __egepy_after__(__egepy_before__(ID), E)

Call arguments are evaluated left to right, so ``before`` runs right before
``E`` and ``after`` receives E's value right after it - and ``E`` itself is
still evaluated exactly once, at exactly the place where Python evaluated it
before. That is the whole trick: nothing is reordered, duplicated or skipped,
so short-circuiting (``and``/``or``, ``a if c else b``), chained comparisons,
augmented assignment targets, walrus, comprehensions, generators and
``try``/``except`` keep their meaning. Both helpers return their argument
unchanged; they live in ``builtins`` so every scope (class bodies,
comprehensions, lambdas) finds them.

Every generated node copies the location of the node it wraps, so tracebacks
(PEP 657 carets), the error explanations and the debugger all see the
original positions; no helper frame is on the stack when user code raises.

Not wrapped (would change meaning, fail to compile, or only add noise):
constants, assignment/``del`` targets themselves (their sub-expressions are),
annotations, ``match`` patterns, slices, starred items, f-string format
specs, the callee of a call when it is a plain name (``print`` ...), lambdas
and comprehensions' loop variables. Their *contents* are still instrumented.
"""

import ast
import importlib.abc
import importlib.machinery
import importlib.util
import itertools
import sys

BEFORE = "__egepy_before__"
AFTER = "__egepy_after__"

_ids = itertools.count(1)


def _utf16_col(line, byte_offset):
    """AST columns are UTF-8 byte offsets; Monaco wants UTF-16 columns."""
    prefix = line.encode("utf-8")[:byte_offset].decode("utf-8", "ignore")
    return len(prefix.encode("utf-16-le")) // 2


class _Instrumenter(ast.NodeTransformer):
    def __init__(self, path, lines, table):
        self.path = path
        self.lines = lines
        self.table = table

    # -- helpers ---------------------------------------------------------------
    def _range(self, node):
        l1, l2 = node.lineno, node.end_lineno or node.lineno
        t1 = self.lines[l1 - 1] if 0 < l1 <= len(self.lines) else ""
        t2 = self.lines[l2 - 1] if 0 < l2 <= len(self.lines) else ""
        return (l1, _utf16_col(t1, node.col_offset) + 1, l2, _utf16_col(t2, node.end_col_offset or 0) + 1)

    def _wrap(self, node):
        nid = next(_ids)
        self.table[nid] = (self.path,) + self._range(node)
        before = ast.Call(func=ast.Name(id=BEFORE, ctx=ast.Load()), args=[ast.Constant(nid)], keywords=[])
        call = ast.Call(func=ast.Name(id=AFTER, ctx=ast.Load()), args=[before, node], keywords=[])
        for n in (before, before.func, before.args[0], call, call.func):
            ast.copy_location(n, node)
        return call

    def _visit_list(self, nodes):
        return [self.visit(n) if isinstance(n, ast.AST) else n for n in nodes]

    def _visit_fields(self, node, skip=()):
        for field, value in ast.iter_fields(node):
            if field in skip:
                continue
            if isinstance(value, list):
                setattr(node, field, self._visit_list(value))
            elif isinstance(value, ast.AST):
                setattr(node, field, self.visit(value))
        return node

    @staticmethod
    def _loads(node):
        return isinstance(getattr(node, "ctx", ast.Load()), ast.Load)

    # -- expressions -----------------------------------------------------------
    def visit_Constant(self, node):
        return node

    def visit_Name(self, node):
        return self._wrap(node) if self._loads(node) else node

    def visit_Attribute(self, node):
        node.value = self.visit(node.value)
        return self._wrap(node) if self._loads(node) else node

    def visit_Subscript(self, node):
        node.value = self.visit(node.value)
        node.slice = self._visit_slice(node.slice)
        return self._wrap(node) if self._loads(node) else node

    def _visit_slice(self, s):
        if isinstance(s, ast.Slice):
            for f in ("lower", "upper", "step"):
                v = getattr(s, f)
                if v is not None:
                    setattr(s, f, self.visit(v))
            return s
        if isinstance(s, ast.Tuple) and any(isinstance(e, ast.Slice) for e in s.elts):
            s.elts = [self._visit_slice(e) for e in s.elts]       # a[1:2, 3]: never wrap the tuple
            return s
        return self.visit(s)

    def visit_Starred(self, node):
        node.value = self.visit(node.value)
        return node

    def visit_Call(self, node):
        if not isinstance(node.func, ast.Name):      # plain names (print, len...) are noise
            node.func = self.visit(node.func)
        node.args = self._visit_list(node.args)
        for kw in node.keywords:
            kw.value = self.visit(kw.value)
        return self._wrap(node)

    def visit_Lambda(self, node):
        node.args = self._visit_arguments(node.args)
        node.body = self.visit(node.body)
        return node

    def visit_JoinedStr(self, node):
        node.values = [self._visit_formatted(v) for v in node.values]
        return self._wrap(node)

    def _visit_formatted(self, v):
        if isinstance(v, ast.FormattedValue):
            v.value = self.visit(v.value)
            if v.format_spec is not None:            # must stay a JoinedStr
                v.format_spec.values = [self._visit_formatted(x) for x in v.format_spec.values]
        return v

    def _wrap_after_fields(self, node):
        self._visit_fields(node)
        if isinstance(node, (ast.List, ast.Tuple, ast.Set)) and not self._loads(node):
            return node
        if isinstance(node, (ast.List, ast.Tuple, ast.Set)) and all(isinstance(e, ast.Constant) for e in node.elts):
            return node
        return self._wrap(node)

    visit_BinOp = visit_UnaryOp = visit_BoolOp = visit_Compare = visit_IfExp = _wrap_after_fields
    visit_List = visit_Tuple = visit_Set = visit_Dict = _wrap_after_fields
    visit_ListComp = visit_SetComp = visit_DictComp = visit_GeneratorExp = _wrap_after_fields
    visit_NamedExpr = visit_Await = visit_Yield = visit_YieldFrom = _wrap_after_fields

    def visit_comprehension(self, node):
        node.iter = self.visit(node.iter)            # target: Store, left alone
        node.ifs = self._visit_list(node.ifs)
        return node

    # -- things whose parts must not be wrapped ---------------------------------
    def _visit_arguments(self, args):
        args.defaults = self._visit_list(args.defaults)
        args.kw_defaults = [self.visit(d) if d is not None else None for d in args.kw_defaults]
        return args

    def visit_FunctionDef(self, node):
        node.decorator_list = self._visit_list(node.decorator_list)
        node.args = self._visit_arguments(node.args)
        node.body = self._visit_list(node.body)
        return node

    visit_AsyncFunctionDef = visit_FunctionDef

    def visit_ClassDef(self, node):
        return self._visit_fields(node, skip=("type_params",))

    def visit_AnnAssign(self, node):
        if node.value is not None:
            node.value = self.visit(node.value)
        node.target = self.visit(node.target)
        return node

    def visit_match_case(self, node):
        if node.guard is not None:
            node.guard = self.visit(node.guard)
        node.body = self._visit_list(node.body)
        return node

    def visit_TypeAlias(self, node):
        return node

    def generic_visit(self, node):
        return self._visit_fields(node)


def instrument(source_bytes, path, table):
    """Parses and instruments a user file; returns a code object. Raises the
    same SyntaxError a plain compile would (the original is compiled first)."""
    compile(source_bytes, path, "exec", dont_inherit=True)
    text = importlib.util.decode_source(source_bytes)
    tree = ast.parse(text, path)
    tree = _Instrumenter(path, text.splitlines(), table).visit(tree)
    ast.fix_missing_locations(tree)
    return compile(tree, path, "exec", dont_inherit=True)


class _Loader(importlib.machinery.SourceFileLoader):
    table = None

    def get_code(self, fullname):
        # Always from source: a cached .pyc would be the uninstrumented code.
        return instrument(self.get_data(self.path), self.path, self.table)


class UserModuleFinder(importlib.abc.MetaPathFinder):
    """Imports the user's own modules (``is_user`` decides) instrumented."""

    def __init__(self, is_user, table):
        self.is_user = is_user
        self.table = table

    def find_spec(self, fullname, path=None, target=None):
        spec = importlib.machinery.PathFinder.find_spec(fullname, path, target)
        if spec is None or not spec.origin or not isinstance(spec.loader, importlib.machinery.SourceFileLoader):
            return None
        if not self.is_user(spec.origin):
            return None
        loader = _Loader(fullname, spec.origin)
        loader.table = self.table
        spec.loader = loader
        return spec


def install_finder(finder):
    sys.meta_path.insert(0, finder)


def remove_finder(finder):
    try:
        sys.meta_path.remove(finder)
    except ValueError:
        pass
