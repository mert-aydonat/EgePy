"""EgePy language process: code intelligence for the editor.

Runs as its own long-lived process, completely separate from the process
that executes user code, so completion keeps working while a program runs or
sits paused in the debugger.

* jedi   - completion (+ lazy docs), hover, signature help, go to definition
* pyflakes - live diagnostics (syntax errors, undefined names, unused
             imports / variables)

Protocol: JSON lines on stdin/stdout.
  request : {"id": 7, "method": "complete", "params": {...}}
  response: {"id": 7, "result": ..., "ms": 12.3}
            {"id": 7, "cancelled": true}     (a newer request superseded it)
            {"id": 7, "error": "..."}
Positions: line is 1-based, column is 0-based (jedi convention).

Methods: complete {source, path, line, column} -> {gen, items: [{label, kind, insert?}]}
         resolve  {gen, index}                  -> {detail, doc}  (null if gen is stale)
         hover    {source, path, line, column}  -> {markdown} | null
         signature{source, path, line, column}  -> [{label, params:[[s,e]], active, doc}]
         definition {source, path, line, column} -> [{path, line, column, name, module, source?}]
         lint     {source, path}                -> [{line, column, endColumn, severity, message, code, unnecessary}]
         stats    {}                            -> timing statistics
Only the newest pending request of each latency-sensitive method is served.
"""

import json
import os
import re
import sys
import threading
import time
import traceback

_THIS_DIR = os.path.dirname(os.path.abspath(__file__))
_TOOLS = os.environ.get("EGEPY_TOOLS")
_SITE = os.environ.get("EGEPY_SITE_PACKAGES")

# Our own tools come first so a user-installed jedi can never shadow them.
if _TOOLS:
    sys.path.insert(0, _TOOLS)
if _SITE and os.path.isdir(_SITE):
    import site
    site.addsitedir(_SITE)

import jedi                      # noqa: E402
from pyflakes import api as pyflakes_api   # noqa: E402

SUPERSEDABLE = {"complete", "hover", "signature", "lint", "definition"}
MAX_COMPLETIONS = 400
MAX_SOURCE_BYTES = 1_500_000


def _user_sys_path():
    """sys.path as the user's program sees it: without our tools/backend."""
    hidden = {os.path.abspath(p) for p in (_TOOLS, _THIS_DIR) if p}
    out = []
    for p in sys.path:
        if not p:
            continue
        ap = os.path.abspath(p)
        if ap in hidden or any(ap.startswith(h + os.sep) for h in hidden):
            continue
        if ap not in out:
            out.append(ap)
    return out


class Server:
    def __init__(self):
        self.out_lock = threading.Lock()
        self.cond = threading.Condition()
        self.pending = []
        self.env = jedi.InterpreterEnvironment()
        self.base_sys_path = _user_sys_path()
        self.projects = {}
        self.last_completions = []
        self.completion_gen = 0
        self.timings = {}
        self.warmups = self._warmup_sources()

    # -- I/O ---------------------------------------------------------------
    def send(self, msg):
        data = json.dumps(msg, ensure_ascii=False) + "\n"
        with self.out_lock:
            sys.stdout.write(data)
            sys.stdout.flush()

    def reader(self):
        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            if msg.get("method") == "shutdown":
                os._exit(0)
            with self.cond:
                self.pending.append(msg)
                self.cond.notify()
        os._exit(0)          # the app went away

    def serve(self):
        threading.Thread(target=self.reader, daemon=True).start()
        while True:
            with self.cond:
                while not self.pending:
                    if self.warmups:
                        break
                    self.cond.wait()
                msg = self.pending.pop(0) if self.pending else None
                superseded = msg is not None and msg.get("method") in SUPERSEDABLE and any(
                    m.get("method") == msg.get("method") for m in self.pending)
            if msg is None:
                self._warm_one()
                continue
            if superseded:
                self.send({"id": msg.get("id"), "cancelled": True})
                continue
            self.handle(msg)

    def handle(self, msg):
        method = msg.get("method")
        handler = getattr(self, "m_" + str(method), None)
        t0 = time.perf_counter()
        try:
            if handler is None:
                raise ValueError("unknown method %r" % method)
            result = handler(msg.get("params") or {})
            ms = (time.perf_counter() - t0) * 1000
            self.timings.setdefault(method, []).append(ms)
            self.send({"id": msg.get("id"), "result": result, "ms": round(ms, 2)})
        except Exception as e:     # never die on a bad request
            self.send({"id": msg.get("id"), "error": "%s: %s" % (type(e).__name__, e),
                       "trace": traceback.format_exc(limit=4)})

    # -- jedi helpers ----------------------------------------------------------
    def _project(self, path):
        folder = os.path.dirname(path) if path else os.path.expanduser("~")
        proj = self.projects.get(folder)
        if proj is None:
            sys_path = [folder] + [p for p in self.base_sys_path if p != folder]
            proj = jedi.Project(folder, sys_path=sys_path, smart_sys_path=False)
            self.projects[folder] = proj
        return proj

    def _script(self, p):
        path = p.get("path") or None
        return jedi.Script(code=p.get("source", ""), path=path,
                           project=self._project(path), environment=self.env)

    @staticmethod
    def _pos(p):
        return int(p.get("line", 1)), max(0, int(p.get("column", 0)))

    # -- methods ----------------------------------------------------------------
    def m_complete(self, p):
        line, col = self._pos(p)
        comps = self._script(p).complete(line, col)
        self.last_completions = comps[:MAX_COMPLETIONS]
        self.completion_gen += 1
        out = []
        for c in self.last_completions:
            item = {"label": c.name, "kind": c.type}
            if c.type == "param":            # keyword argument: insert "name="
                item["insert"] = c.name_with_symbols
            out.append(item)
        return {"gen": self.completion_gen, "items": out}

    def m_resolve(self, p):
        i = int(p.get("index", -1))
        if p.get("gen") != self.completion_gen or not 0 <= i < len(self.last_completions):
            return None
        c = self.last_completions[i]
        detail = c.description
        sigs = []
        try:
            sigs = c.get_signatures()
        except Exception:
            pass
        if sigs:
            detail = sigs[0].to_string()
        try:
            doc = c.docstring(raw=True, fast=True)
        except Exception:
            doc = ""
        return {"detail": detail, "doc": doc[:4000]}

    def m_hover(self, p):
        line, col = self._pos(p)
        names = self._script(p).help(line, col)
        if not names:
            return None
        n = names[0]
        head = n.description
        try:
            sigs = n.get_signatures()
            if sigs:
                head = sigs[0].to_string()
        except Exception:
            pass
        try:
            doc = n.docstring(raw=True)
        except Exception:
            doc = ""
        if not head and not doc:
            return None
        md = "```python\n%s\n```" % head if head else ""
        here = os.path.abspath(p["path"]) if p.get("path") else None
        own_file = n.module_path is not None and here is not None and os.path.abspath(str(n.module_path)) == here
        if n.module_name and n.type != "keyword" and n.module_name != "__main__" and not own_file:
            md += "\n\n*%s* `%s`" % (n.type, n.module_name)
        if doc:
            md += "\n\n" + doc[:6000]
        return {"markdown": md}

    def m_signature(self, p):
        line, col = self._pos(p)
        out = []
        for s in self._script(p).get_signatures(line, col):
            label = s.to_string()
            spans, start = [], label.find("(") + 1
            for param in s.params:
                text = param.to_string()
                i = label.find(text, start)
                if i < 0:
                    spans.append([0, 0])
                    continue
                spans.append([i, i + len(text)])
                start = i + len(text)
            try:
                doc = s.docstring(raw=True)
            except Exception:
                doc = ""
            out.append({"label": label, "params": spans, "active": s.index, "doc": doc[:3000]})
        return out

    def m_definition(self, p):
        line, col = self._pos(p)
        here = os.path.abspath(p["path"]) if p.get("path") else None
        out = []
        for d in self._script(p).goto(line, col, follow_imports=True):
            if d.line is None:
                continue
            path = str(d.module_path) if d.module_path else None
            item = {"path": path, "line": d.line, "column": d.column,
                    "name": d.name, "module": d.module_name}
            if path and os.path.abspath(path) != here and os.path.isfile(path):
                try:
                    if os.path.getsize(path) <= MAX_SOURCE_BYTES:
                        with open(path, encoding="utf-8", errors="replace") as f:
                            item["source"] = f.read()
                except OSError:
                    pass
            out.append(item)
        return out

    def m_lint(self, p):
        source = p.get("source", "")
        lines = source.splitlines()
        reporter = _Reporter(lines)
        pyflakes_api.check(source, p.get("path") or "<editor>", reporter)
        return reporter.items

    def m_stats(self, p):
        out = {}
        for k, v in self.timings.items():
            s = sorted(v)
            out[k] = {"count": len(s), "p50": s[len(s) // 2], "p95": s[min(len(s) - 1, int(len(s) * 0.95))],
                      "max": s[-1]}
        return out

    # -- warm-up ----------------------------------------------------------------
    def _warmup_sources(self):
        import importlib.util
        out = ["import os, sys, math, random, json\nos.path.", "print(", "'text'."]
        for mod, src in (("numpy", "import numpy as np\nnp."),
                         ("matplotlib", "import matplotlib.pyplot as plt\nplt."),
                         ("pandas", "import pandas as pd\npd.")):
            try:
                if importlib.util.find_spec(mod) is not None:
                    out.append(src)
            except Exception:
                pass
        return out

    def _warm_one(self):
        """Runs one warm-up completion exactly like a real request (including
        the per-item type lookups, which are the expensive part for numpy)."""
        src = self.warmups.pop(0)
        lines = src.splitlines()
        saved = (self.last_completions, self.completion_gen)
        try:
            self.m_complete({"source": src, "path": os.path.expanduser("~/.egepy-warmup.py"),
                             "line": len(lines), "column": len(lines[-1])})
        except Exception:
            pass
        finally:
            self.last_completions, self.completion_gen = saved


_SEVERITY = {
    "UndefinedName": "error", "UndefinedLocal": "error", "UndefinedExport": "error",
    "DuplicateArgument": "error", "ReturnOutsideFunction": "error", "YieldOutsideFunction": "error",
    "ContinueOutsideLoop": "error", "BreakOutsideLoop": "error",
}
_UNNECESSARY = {"UnusedImport", "UnusedVariable", "UnusedAnnotation", "RedefinedWhileUnused"}
_WORD = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


class _Reporter:
    """pyflakes reporter that collects editor diagnostics."""

    def __init__(self, lines):
        self.lines = lines
        self.items = []

    def _span(self, line, col, name=None):
        text = self.lines[line - 1] if 0 < line <= len(self.lines) else ""
        if name:
            i = text.find(name, col)
            if i < 0:
                i = text.find(name)
            if i >= 0:
                return i, i + len(name)
        m = _WORD.match(text, col)
        return col, (m.end() if m else min(len(text), col + 1) or col + 1)

    def unexpectedError(self, filename, msg):
        self.items.append({"line": 1, "column": 0, "endColumn": 1, "severity": "error",
                           "message": str(msg), "code": "Error"})

    def syntaxError(self, filename, msg, lineno, offset, text):
        lineno = lineno or 1
        col = max(0, (offset or 1) - 1)
        line_text = self.lines[lineno - 1] if 0 < lineno <= len(self.lines) else ""
        col = min(col, len(line_text))
        self.items.append({"line": lineno, "column": col, "endColumn": max(col + 1, len(line_text)),
                           "severity": "error", "message": "SyntaxError: " + str(msg), "code": "SyntaxError"})

    def flake(self, m):
        code = type(m).__name__
        name = None
        if m.message_args and isinstance(m.message_args[0], str):
            name = m.message_args[0].split(" as ")[-1].split(".")[-1].strip("'")
        start, end = self._span(m.lineno, getattr(m, "col", 0) or 0, name)
        self.items.append({
            "line": m.lineno, "column": start, "endColumn": max(end, start + 1),
            "severity": _SEVERITY.get(code, "warning"),
            "message": m.message % m.message_args,
            "code": code,
            "unnecessary": code in _UNNECESSARY,
        })


if __name__ == "__main__":
    Server().serve()
