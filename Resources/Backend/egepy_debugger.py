"""EgePy debug agent and variable inspector (loaded by egepy_backend.py).

Debugger
--------
Built on ``sys.monitoring`` (PEP 669), never ``sys.settrace``.

* Only the user's file is instrumented: every code object compiled from it is
  collected up front (walking ``co_consts``) and LINE events are enabled
  *locally* on those code objects only. Stdlib / site-packages code never
  produces a single event.
* Running with no breakpoints: no events are enabled at all, so the program
  runs at full speed.
* With breakpoints: LINE events are enabled only on code objects that contain
  a breakpoint line; the first time any other line fires, the callback returns
  ``DISABLE`` so that location costs nothing afterwards.
* Stepping enables LINE on all user code objects. Step Over / Step Out disable
  lines of code objects that cannot matter for the current step (anything not
  on the stack at or above the target frame), so stepping over a heavy call
  stays fast. ``restart_events()`` re-arms everything when the mode changes.
* Uncaught exceptions: the traceback still holds the frames, so the program
  "stops" at the failing line of the innermost user frame (post mortem).
* Conditional breakpoints: the condition is compiled once and evaluated in the
  frame each time its line runs; only that location keeps its LINE event, so a
  conditional breakpoint costs one callback + one ``eval`` per hit and nothing
  anywhere else. A condition that fails to compile or raises stops the program
  and says why (better than silently never stopping).
* Run to Cursor: a one-shot breakpoint (cleared at the next stop, whatever the
  reason), snapped to the next line that has code.
* Debug by Expressions (``expr_mode``): the user's files are compiled through
  egepy_exprs.py (every sub-expression reports "before" / "after" through two
  builtins). Step Into then stops at each expression as well as each line
  ("step_expr"); values of finished sub-expressions of the current statement
  are sent with every stop. Normal Debug never pays for this.
* While paused, the Shell runs code in the selected frame (``exec`` with the
  frame's globals and its write-through ``f_locals`` proxy, PEP 667), so
  ``x = 5`` really changes the program's variable.

Inspector
---------
Values are sent as ``{name, type, value, ref, count, changed}``. ``ref`` is a
handle for lazy expansion (``children`` command, paged), valid until the next
stop. ``value`` is a ``reprlib`` repr (bounded work even for huge containers)
cut to ``MAX_REPR`` characters. ``changed`` marks values that differ from the
previous stop (or are new inside a container that was visible then).
"""

import builtins
import collections
import itertools
import linecache
import os
import reprlib
import signal
import sys
import threading
import time
import types

MAX_REPR = 300
REPR_TIMEOUT = 0.5          # seconds; a user __repr__ that hangs is cut off
_exprs = None               # egepy_exprs module, set by egepy_backend.py
_EXACT_SIMPLE = {int, float, complex, bool, type(None), str, bytes}


class _ReprTimeout(BaseException):     # not an Exception: reprlib must not swallow it
    pass


class _SafeRepr(reprlib.Repr):
    def repr_instance(self, obj, level):
        """A failing user __repr__ shows why (reprlib's default hides it);
        inside containers only that item is replaced."""
        try:
            s = repr(obj)
        except Exception as e:
            return "<repr failed: %s>" % type(e).__name__
        if len(s) > self.maxother:
            i = max(0, (self.maxother - 3) // 2)
            s = s[:i] + self.fillvalue + s[len(s) - (self.maxother - 3 - i):]
        return s


def _on_repr_alarm(signum, frame):
    raise _ReprTimeout()
PAGE = 100

_SIMPLE = (str, bytes, bytearray, int, float, complex, bool, type(None))
_SEQUENCES = (list, tuple, collections.deque, range)
_SETS = (set, frozenset)


def _is_hidden(name):
    return name.startswith("__") and name.endswith("__")


class Inspector:
    def __init__(self, backend):
        self.backend = backend
        self.refs = {}          # ref -> (obj, path, keys or None, kind)
        self.next_ref = 1
        self.prev = {}          # path -> repr at previous epoch
        self.cur = {}
        self.repr = _SafeRepr()
        self.slow_reprs = set()     # (type, id) of objects whose repr timed out
        for attr, value in dict(maxlevel=2, maxtuple=8, maxlist=8, maxarray=8, maxdict=6,
                                maxset=8, maxfrozenset=8, maxdeque=8, maxstring=200,
                                maxlong=80, maxother=200).items():
            setattr(self.repr, attr, value)

    # -- epochs ---------------------------------------------------------------
    def new_epoch(self, keep_baseline=False):
        """Called at every stop / prompt: refs from before become invalid.
        `keep_baseline`: values stay compared with the same earlier state
        (Shell commands while paused highlight what changed since the stop)."""
        if self.cur and not keep_baseline:
            self.prev = self.cur
        self.cur = {}
        self.refs = {}
        self.next_ref = 1

    def _new_ref(self, obj, path, keys=None, kind="value"):
        ref = self.next_ref
        self.next_ref += 1
        self.refs[ref] = (obj, path, keys, kind)
        return ref

    # -- encoding ---------------------------------------------------------------
    def safe_repr(self, obj):
        """Bounded in size (reprlib) and in time: user __repr__ methods that
        raise or hang never break the debugger."""
        key = (type(obj), id(obj))
        if key in self.slow_reprs:      # timed out before: don't wait again at every step
            return "<repr took too long>"
        if type(obj) in _EXACT_SIMPLE or threading.current_thread() is not threading.main_thread():
            timed = False
        else:
            timed = True
            old_handler = signal.signal(signal.SIGALRM, _on_repr_alarm)
            old_timer = signal.setitimer(signal.ITIMER_REAL, REPR_TIMEOUT)
            started = time.monotonic()
        try:
            try:
                r = self.repr.repr(obj)
            finally:
                if timed:
                    signal.setitimer(signal.ITIMER_REAL, 0)
        except _ReprTimeout:        # (also if the alarm lands right at the end)
            r = "<repr took too long>"
            self.slow_reprs.add(key)
        except Exception as e:      # user __repr__ may fail
            r = "<repr failed: %s>" % type(e).__name__
        finally:
            if timed:
                signal.signal(signal.SIGALRM, old_handler)
                if old_timer[0] > 0:        # the program's own alarm keeps running
                    left = max(0.001, old_timer[0] - (time.monotonic() - started))
                    signal.setitimer(signal.ITIMER_REAL, left, old_timer[1])
        if len(r) > MAX_REPR:
            r = r[:MAX_REPR] + "…"
        return r

    @staticmethod
    def _length(obj):
        try:
            return len(obj)
        except Exception:
            return None

    def _expandable(self, obj):
        if isinstance(obj, _SIMPLE):
            return False
        if isinstance(obj, _SEQUENCES + _SETS + (dict,)) or isinstance(obj, collections.abc.Mapping):
            return (self._length(obj) or 0) > 0
        if isinstance(obj, (types.FunctionType, types.BuiltinFunctionType, types.MethodType)):
            return False
        try:
            d = object.__getattribute__(obj, "__dict__")
            if isinstance(d, dict) and any(not _is_hidden(k) for k in d):
                return True
        except Exception:
            pass
        return bool(getattr(type(obj), "__slots__", None))

    def encode(self, name, obj, parent_path):
        path = parent_path + "\x1f" + name
        r = self.safe_repr(obj)
        item = {"name": name, "type": type(obj).__name__, "value": r}
        if self._expandable(obj):
            item["ref"] = self._new_ref(obj, path)
            n = self._length(obj)
            if n is not None:
                item["count"] = n
        if path in self.prev:
            item["changed"] = self.prev[path] != r
        else:
            item["changed"] = parent_path in self.prev
        self.cur[path] = r
        return item

    # -- containers -------------------------------------------------------------
    def _keys_for(self, ref):
        obj, path, keys, kind = self.refs[ref]
        if keys is not None:
            return keys
        if kind == "scope":
            keys = [k for k in obj if not _is_hidden(k)]
        elif isinstance(obj, _SEQUENCES + _SETS):
            keys = None
        elif isinstance(obj, (dict, collections.abc.Mapping)):
            keys = list(obj.keys())
        else:
            names = []
            try:
                d = object.__getattribute__(obj, "__dict__")
                names = [k for k in d if not _is_hidden(k)]
            except Exception:
                pass
            for cls in type(obj).__mro__:
                for s in getattr(cls, "__slots__", ()) or ():
                    if isinstance(s, str) and s not in names and not _is_hidden(s):
                        names.append(s)
            keys = names
        self.refs[ref] = (obj, path, keys, kind)
        return keys

    def children(self, ref, start=0, count=PAGE):
        """Returns (total, items) for one page of a ref's children."""
        if ref not in self.refs:
            return 0, []
        obj, path, _, kind = self.refs[ref]
        start = max(0, int(start))
        count = max(1, min(int(count), 2000))
        keys = self._keys_for(ref)
        items = []
        if kind == "scope" or keys is not None and not isinstance(obj, _SEQUENCES + _SETS):
            total = len(keys)
            for k in keys[start:start + count]:
                if kind == "scope" or isinstance(obj, (dict, collections.abc.Mapping)):
                    try:
                        v = obj[k]
                    except Exception as e:
                        v = e
                    label = k if kind == "scope" else "[%s]" % self.safe_repr(k)
                else:
                    try:
                        v = getattr(obj, k)
                    except Exception as e:
                        v = e
                    label = k
                items.append(self.encode(str(label), v, path))
        elif isinstance(obj, _SETS):
            total = len(obj)
            for i, v in enumerate(itertools.islice(obj, start, start + count), start):
                items.append(self.encode("{%d}" % i, v, path))
        else:   # sequences
            total = len(obj)
            if isinstance(obj, collections.deque):
                seq = itertools.islice(obj, start, start + count)
            else:
                seq = obj[start:start + count]
            for i, v in enumerate(seq, start):
                items.append(self.encode("[%d]" % i, v, path))
        return total, items

    def scope(self, name, namespace, path):
        """A scope (Locals/Globals) with its first page inline."""
        self.cur[path] = ""
        ref = self._new_ref(namespace, path, kind="scope")
        total, items = self.children(ref, 0, PAGE)
        return {"name": name, "ref": ref, "count": total, "total": total, "items": items}

    def watch_items(self, g, l=None):
        """Values of the watch expressions, evaluated in (g, l). Watches may
        call user code - that is what the user asked for - but errors become
        values, never exceptions."""
        items = []
        for expr in list(self.backend.watches):
            path = "W\x1f" + expr
            try:
                value = eval(compile(expr, "<watch>", "eval", dont_inherit=True), g, l if l is not None else g)
            except Exception as e:
                msg = "%s: %s" % (type(e).__name__, e) if str(e) else type(e).__name__
                items.append({"name": expr, "type": "", "value": msg[:MAX_REPR], "error": True,
                              "changed": False})
                self.cur.pop(path, None)
                continue
            item = self.encode(expr, value, "W")
            item["changed"] = path in self.prev and self.prev[path] != item["value"]
            items.append(item)
        return items

    def frame_watches(self, frame):
        if frame is None:
            return self.watch_items(sys.modules["__main__"].__dict__)
        loc = frame.f_locals
        return self.watch_items(frame.f_globals, None if loc is frame.f_globals else loc)

    def frame_scopes(self, frame):
        key = "%s@%s" % (frame.f_code.co_qualname, frame.f_code.co_firstlineno)
        if frame.f_code.co_name == "<module>":
            return [self.scope("Globals", frame.f_globals, "G")]
        return [self.scope("Locals", dict(frame.f_locals), "L:" + key),
                self.scope("Globals", frame.f_globals, "G")]

    # -- protocol ----------------------------------------------------------------
    def service(self, msg, frames=None):
        """Handles inspector commands; returns True if the command was one."""
        cmd = msg.get("cmd")
        if cmd == "globals":
            self.new_epoch()
            ns = sys.modules["__main__"].__dict__
            self.backend.send({"t": "scopes", "frame": -1,
                               "scopes": [self.scope("Globals", ns, "G")],
                               "watches": self.watch_items(ns)})
            return True
        if cmd == "watch":          # re-evaluate after the list changed
            i = msg.get("frame", 0)
            frame = frames[i][0] if frames and 0 <= i < len(frames) else None
            self.backend.send({"t": "watches", "items": self.frame_watches(frame)})
            return True
        if cmd == "children":
            ref = msg.get("ref", 0)
            start = msg.get("start", 0)
            total, items = self.children(ref, start, msg.get("count", PAGE))
            self.backend.send({"t": "children", "ref": ref, "start": start,
                               "total": total, "items": items})
            return True
        if cmd == "frame":
            i = msg.get("frame", 0)
            if frames and 0 <= i < len(frames):
                self.backend.send({"t": "scopes", "frame": i,
                                   "scopes": self.frame_scopes(frames[i][0]),
                                   "watches": self.frame_watches(frames[i][0])})
            return True
        return False


class Debugger:
    MON = sys.monitoring
    TOOL = sys.monitoring.DEBUGGER_ID

    def __init__(self, backend, path, breakpoints, roots=(), run_to=None, expr_mode=False):
        """`breakpoints`: {path: [lines]} (or a list of lines for `path`).
        `roots`: folders whose .py files count as the user's code (the run
        file's folder is always one) — modules imported from there are
        debugged too; stdlib and installed packages never are."""
        self.backend = backend
        self.path = os.path.abspath(path)
        self.roots = [os.path.dirname(self.path)] + [os.path.abspath(r) for r in roots if r]
        self.bp = {}
        self.conds = {}            # (path, line) -> (source, code or None, error or None)
        self.run_to = None         # (path, line) one-shot target
        self.selected = 0          # call stack frame the Shell / watches use
        self.shell_buffer = []
        self.condition_message = None
        self.shell_refreshes = 0
        self.expr_mode = expr_mode
        self.expr_table = {}       # node id -> (path, line, col, end_line, end_col), Monaco columns
        self.expr_values = {}      # frame -> [{range, value}] finished sub-expressions of its statement
        self.expr_current = None   # the expression event being stopped at
        self.error_range = None
        self.finder = None
        self.hooks_active = False
        self.set_breakpoint_map(breakpoints if isinstance(breakpoints, dict) else {self.path: breakpoints},
                                configure=False)
        self.mode = "continue"     # continue | step_into | step_over | step_out | pause
        self.stop_reason = "step"
        self.target_frame = None
        self.target_depth = 0
        self.protected = frozenset()
        self.codes = []
        self.code_lines = {}
        self.code_path = {}
        self.user_cache = {}
        self.busy = False          # inside the debugger (paused loop / repr)
        self.installed = False
        if run_to:
            self.set_run_to(run_to[0], run_to[1], configure=False)

    # -- which files are "the user's" ------------------------------------------------
    def is_user_file(self, filename):
        hit = self.user_cache.get(filename)
        if hit is None:
            ap = os.path.abspath(filename)
            hit = ap.endswith(".py") and os.path.isfile(ap) and "site-packages" not in ap \
                and not ap.startswith(sys.base_prefix + os.sep) \
                and any(ap == self.path or ap.startswith(r + os.sep) for r in self.roots)
            self.user_cache[filename] = hit
        return hit

    # -- instrumentation -----------------------------------------------------------
    def compile_user(self, source, path):
        """The run file's code object (instrumented in expression mode)."""
        if self.expr_mode:
            return _exprs.instrument(source, path, self.expr_table)
        return compile(source, path, "exec", dont_inherit=True)

    # While not stepping by expressions the helpers are C builtins - `int(id)`
    # returns the id, `{}.get(id, value)` returns the value - so they add no
    # Python frame (recursion depth is exactly as in a normal run) and cost
    # little. Only while F7 steps by expressions are Python hooks installed.
    _C_BEFORE = int
    _C_AFTER = {}.get
    HOOK_MARGIN = 50

    def _set_expr_hooks(self, active):
        if not self.expr_mode or active == self.hooks_active:
            return
        self.hooks_active = active
        if active:
            dbg = self

            # Python resolves the helper before evaluating the expression, so a
            # call that started while stepping may finish after Continue: the
            # mode is checked again here.
            def before(nid):
                if dbg.mode == "step_expr" and not dbg.busy:
                    dbg._expr_event(nid, "before", None, sys._getframe(1))
                return nid

            def after(nid, value):
                if dbg.mode == "step_expr" and not dbg.busy:
                    dbg._expr_event(nid, "after", value, sys._getframe(1))
                return value

            setattr(builtins, _exprs.BEFORE, before)
            setattr(builtins, _exprs.AFTER, after)
            sys.setrecursionlimit(sys.getrecursionlimit() + self.HOOK_MARGIN)   # room for the hook frame
        else:
            setattr(builtins, _exprs.BEFORE, self._C_BEFORE)
            setattr(builtins, _exprs.AFTER, self._C_AFTER)
            try:
                sys.setrecursionlimit(max(100, sys.getrecursionlimit() - self.HOOK_MARGIN))
            except RecursionError:
                pass

    def install(self, module_code):
        if self.expr_mode:
            setattr(builtins, _exprs.BEFORE, self._C_BEFORE)
            setattr(builtins, _exprs.AFTER, self._C_AFTER)
            self.finder = _exprs.UserModuleFinder(self.is_user_file, self.expr_table)
            _exprs.install_finder(self.finder)
        ev = self.MON.events
        self._collect(module_code)
        self.MON.use_tool_id(self.TOOL, "egepy")
        self.MON.register_callback(self.TOOL, ev.LINE, self._on_line)
        self.MON.register_callback(self.TOOL, ev.PY_START, self._on_start)
        # PY_START fires once per code object (then DISABLEd): user modules
        # imported later get instrumented lazily; everything else costs one
        # callback, ever.
        self.MON.set_events(self.TOOL, ev.PY_START)
        self.installed = True
        # No breakpoints: pause on the first line so the user can step.
        if not any(self.bp.values()) and self.run_to is None:
            self.mode = "step_into"
            self.stop_reason = "entry"
        self.configure()

    def uninstall(self):
        if not self.installed:
            return
        self.installed = False
        self.mode = "continue"          # instrumented code that still runs stays silent
        self._set_expr_hooks(False)
        if self.finder is not None:
            _exprs.remove_finder(self.finder)
            self.finder = None
        self.MON.set_events(self.TOOL, 0)
        for code in self.codes:
            try:
                self.MON.set_local_events(self.TOOL, code, 0)
            except Exception:
                pass
        self.MON.register_callback(self.TOOL, self.MON.events.LINE, None)
        self.MON.register_callback(self.TOOL, self.MON.events.PY_START, None)
        self.MON.free_tool_id(self.TOOL)

    def _collect(self, code):
        if code in self.code_lines:
            return
        self.codes.append(code)
        self.code_lines[code] = {line for _, _, line in code.co_lines() if line is not None}
        self.code_path[code] = os.path.abspath(code.co_filename)
        for const in code.co_consts:
            if isinstance(const, types.CodeType):
                self._collect(const)

    def _wants_lines(self, code):
        if self.mode != "continue":
            return True
        path = self.code_path[code]
        lines = self.code_lines[code]
        if self.run_to is not None and self.run_to[0] == path and self.run_to[1] in lines:
            return True
        return bool(lines & self.bp.get(path, frozenset()))

    def configure(self):
        if not self.installed:
            return
        line_event = self.MON.events.LINE
        for code in self.codes:
            self.MON.set_local_events(self.TOOL, code, line_event if self._wants_lines(code) else 0)
        self.MON.restart_events()

    def _on_start(self, code, offset):
        if code not in self.code_lines and not self.busy and self.is_user_file(code.co_filename):
            first_new = len(self.codes)
            self._collect(code)                     # this code object and everything nested in it
            line_event = self.MON.events.LINE
            for c in self.codes[first_new:]:
                self.MON.set_local_events(self.TOOL, c, line_event if self._wants_lines(c) else 0)
        return self.MON.DISABLE

    # -- called from the command reader thread ---------------------------------------
    def set_breakpoint_map(self, mapping, configure=True):
        """{path: [line | {"line": n, "cond": "i == 500"}]}"""
        bp, conds = {}, {}
        for p, entries in (mapping or {}).items():
            p = os.path.abspath(p)
            lines = set()
            for e in entries:
                if isinstance(e, dict):
                    line = int(e.get("line", 0))
                    cond = (e.get("cond") or "").strip()
                    if cond:
                        conds[(p, line)] = self._compile_condition(cond)
                else:
                    line = int(e)
                lines.add(line)
            bp[p] = lines
        self.conds = conds        # replaced, never mutated: the LINE callback reads them unlocked
        self.bp = bp
        if configure:
            self.configure()

    @staticmethod
    def _compile_condition(source):
        try:
            return (source, compile(source, "<breakpoint condition>", "eval", dont_inherit=True), None)
        except SyntaxError as e:
            return (source, None, "SyntaxError: %s" % (e.msg,))

    def set_run_to(self, path, line, configure=True):
        path = os.path.abspath(path)
        self.run_to = (path, _snap_line(path, int(line)))
        if configure:
            self.configure()

    def set_breakpoints(self, lines):
        """Legacy form: lines of the run file."""
        self.bp[self.path] = set(int(b) for b in lines)
        self.configure()

    def request_pause(self):
        if self.mode == "continue":
            # (reader thread: the hooks stay as they are; LINE events pause)
            self.mode = "pause"
            self.stop_reason = "pause"
            self.configure()

    # -- LINE callback -----------------------------------------------------------------
    def _on_line(self, code, line):
        if self.busy:
            return None
        path = self.code_path.get(code)
        if line in self.bp.get(path, ()):
            cond = self.conds.get((path, line))
            if cond is None:
                self.stop_reason = "breakpoint"
                return self._stop(sys._getframe(1))
            frame = sys._getframe(1)
            error = self._condition_error(cond, frame)
            if error is not False:
                self.stop_reason = "breakpoint"
                self.condition_message = None if error is None else \
                    "Breakpoint condition `%s` on line %d could not be evaluated: %s" % (cond[0], line, error)
                return self._stop(frame)
            if self.mode == "continue" and self.run_to is None:
                return None           # keep the event: the condition is checked every time
        run_to = self.run_to
        if run_to is not None and line == run_to[1] and path == run_to[0]:
            self.stop_reason = "cursor"
            return self._stop(sys._getframe(1))
        mode = self.mode
        if mode == "continue":
            if line in self.bp.get(path, ()):
                return None           # conditional breakpoint: keep checking
            return self.MON.DISABLE
        frame = sys._getframe(1)
        if mode == "step_into" or mode == "pause" or mode == "step_expr":
            return self._stop(frame)
        depth = _depth(frame)
        if mode == "step_over":
            if frame is self.target_frame or depth < self.target_depth:
                return self._stop(frame)
        elif depth < self.target_depth:      # step_out
            return self._stop(frame)
        if code not in self.protected:
            return self.MON.DISABLE
        return None

    def _expr_event(self, nid, phase, value, frame):
        info = self.expr_table.get(nid)
        if info is None:
            return
        rng = list(info[1:])
        if phase == "after":
            self.busy = True                  # the repr may run user code (instrumented too)
            try:
                text = self.backend.inspector.safe_repr(value)
            finally:
                self.busy = False
            vals = [v for v in self.expr_values.get(frame, []) if not _inside(v["range"], rng)]
            vals.append({"range": rng, "value": text})
            self.expr_values[frame] = vals
        self.expr_current = {"phase": phase, "range": rng, "path": info[0]}
        self.stop_reason = "expression"
        self._stop(frame)

    def _condition_error(self, cond, frame):
        """False: condition is false (don't stop). None: true. str: error."""
        source, code, error = cond
        if code is None:
            return error
        self.busy = True              # user code called by the condition never stops
        try:
            loc = frame.f_locals
            return None if eval(code, frame.f_globals, loc) else False
        except Exception as e:
            return "%s: %s" % (type(e).__name__, e)
        finally:
            self.busy = False

    # -- paused state -----------------------------------------------------------------------
    def _user_frames(self, frame):
        frames = []
        while frame is not None:
            if self.is_user_file(frame.f_code.co_filename):
                frames.append((frame, frame.f_lineno))
            frame = frame.f_back
        return frames

    def _stop(self, frame, frames=None, exception=None):
        reason = self.stop_reason
        condition_message, self.condition_message = self.condition_message, None
        expr, self.expr_current = self.expr_current, None
        error_range, self.error_range = self.error_range, None
        if self.expr_mode and expr is None and frame is not None:
            self.expr_values.pop(frame, None)      # a new line: its statement starts over
        self.run_to = None            # one-shot, cleared by any stop
        self.selected = 0
        self.shell_buffer = []
        self.shell_refreshes = 0
        self.busy = True
        # Room for the debugger itself when stopping deep in a recursion.
        limit = sys.getrecursionlimit()
        sys.setrecursionlimit(limit + 200)
        try:
            frames = frames or self._user_frames(frame)
            if self.expr_values:
                alive = {f for f, _ in frames}
                self.expr_values = {f: v for f, v in self.expr_values.items() if f in alive}
            inspector = self.backend.inspector
            inspector.new_epoch()
            sys.stdout.flush()
            sys.stderr.flush()
            event = {
                "t": "stopped",
                "reason": reason,
                "frames": [{"id": i, "name": f.f_code.co_qualname, "line": line,
                            "file": os.path.basename(f.f_code.co_filename),
                            "path": os.path.abspath(f.f_code.co_filename)}
                           for i, (f, line) in enumerate(frames)],
                "scopes": inspector.frame_scopes(frames[0][0]) if frames else [],
                "watches": inspector.frame_watches(frames[0][0]) if frames else [],
            }
            if condition_message:
                event["message"] = condition_message
            if expr is not None:
                event["expr"] = expr
            if self.expr_mode and frames:
                event["values"] = self.expr_values.get(frames[0][0], [])
            if error_range is not None:
                event["error_range"] = error_range
            if exception is not None:
                event["exception"] = "".join(
                    __import__("traceback").format_exception_only(type(exception), exception)).strip()
            self.backend.send(event)
            self._prompt()
            while True:
                try:
                    msg = self.backend.commands.get()
                except KeyboardInterrupt:     # Ctrl+C at the paused prompt
                    self.shell_buffer = []
                    sys.stderr.write("KeyboardInterrupt\n")
                    self._prompt()
                    continue
                cmd = msg.get("cmd")
                if cmd in ("continue", "step_over", "step_into", "step_out"):
                    self._resume(cmd, frames[0][0] if frames else None)
                    return None
                if cmd == "run_to":
                    self.set_run_to(msg.get("path") or self.path, msg.get("line", 0), configure=False)
                    self._resume("continue", frames[0][0] if frames else None)
                    return None
                if cmd == "frame":
                    i = msg.get("frame", 0)
                    if frames and 0 <= i < len(frames):
                        self.selected = i
                elif cmd == "exec":
                    self._shell_exec(msg.get("d") or "", frames)
                    continue
                inspector.service(msg, frames)
        finally:
            sys.setrecursionlimit(limit)
            self.busy = False

    def _prompt(self):
        self.backend.send({"t": "prompt", "p": "... " if self.shell_buffer else ">>> ", "paused": True})

    def _shell_exec(self, text, frames):
        """Shell input while paused: runs in the selected frame, then the
        Variables / Watches panels are refreshed (changes are highlighted)."""
        if not frames:
            self._prompt()
            return
        frame = frames[min(self.selected, len(frames) - 1)][0]
        loc = frame.f_locals
        interp = self.backend.shell_interpreter(frame.f_globals, None if loc is frame.f_globals else loc,
                                                paused=True)
        self.shell_buffer = self.backend.shell_feed(text, self.shell_buffer, interp)
        sys.stdout.flush()
        sys.stderr.flush()
        inspector = self.backend.inspector
        inspector.new_epoch(keep_baseline=self.shell_refreshes > 0)
        self.shell_refreshes += 1
        self.backend.send({"t": "scopes", "frame": self.selected,
                           "scopes": inspector.frame_scopes(frame),
                           "watches": inspector.frame_watches(frame)})
        self._prompt()

    def _resume(self, cmd, top):
        self.mode = "step_expr" if cmd == "step_into" and self.expr_mode else cmd
        self._set_expr_hooks(self.mode == "step_expr")
        self.stop_reason = "step"
        self.target_frame = top
        self.target_depth = _depth(top) if top is not None else 0
        protected = set()
        f = top
        while f is not None:
            protected.add(f.f_code)
            f = f.f_back
        if cmd == "step_out" and top is not None and not _code_above(top):
            # The frame being left never needs to stop again.
            protected.discard(top.f_code)
        self.protected = frozenset(protected)
        self.configure()
        self.backend.send({"t": "resumed"})

    def post_mortem(self, exc):
        """Stops at the innermost user frame of an uncaught exception."""
        frames = []
        tb = exc.__traceback__
        while tb is not None:
            if self.is_user_file(tb.tb_frame.f_code.co_filename):
                frames.append((tb.tb_frame, tb.tb_lineno))
            tb = tb.tb_next
        if not frames:
            return
        frames.reverse()                      # innermost first
        inner = tb = exc.__traceback__
        while tb is not None:
            if self.is_user_file(tb.tb_frame.f_code.co_filename):
                inner = tb
            tb = tb.tb_next
        self.error_range = _error_range(inner.tb_frame.f_code, inner.tb_lasti)
        self.mode = "continue"
        self._set_expr_hooks(False)
        self.configure()
        self.stop_reason = "exception"
        self._stop(None, frames=frames, exception=exc)


def _inside(inner, outer):
    """Ranges [line, col, end_line, end_col]: inner lies within outer."""
    return (inner[0], inner[1]) >= (outer[0], outer[1]) and (inner[2], inner[3]) <= (outer[2], outer[3]) \
        and inner != outer


def _error_range(code, lasti):
    """Source range of the instruction that raised (PEP 657 positions), as
    {path, range} with Monaco columns - the sub-expression that failed."""
    try:
        positions = list(code.co_positions())
        line, end_line, col, end_col = positions[lasti // 2]
    except Exception:
        return None
    if line is None or col is None or end_col is None:
        return None
    end_line = end_line or line
    path = code.co_filename
    first, last = linecache.getline(path, line), linecache.getline(path, end_line)
    utf16 = _exprs._utf16_col if _exprs else (lambda text, off: off)
    return {"path": os.path.abspath(path),
            "range": [line, utf16(first, col) + 1, end_line, utf16(last, end_col) + 1]}


def _snap_line(path, line):
    """Run to Cursor on a blank/comment line: the next line that has code."""
    try:
        with open(path, "rb") as f:
            code = compile(f.read(), path, "exec", dont_inherit=True)
    except Exception:
        return line
    lines, stack = set(), [code]
    while stack:
        c = stack.pop()
        lines.update(n for _, _, n in c.co_lines() if n is not None)
        stack.extend(k for k in c.co_consts if isinstance(k, types.CodeType))
    later = [n for n in lines if n >= line]
    return min(later) if later else line


def _depth(frame):
    n = 0
    while frame is not None:
        n += 1
        frame = frame.f_back
    return n


def _code_above(frame):
    """True if frame's code object also runs in a caller (recursion)."""
    code = frame.f_code
    f = frame.f_back
    while f is not None:
        if f.f_code is code:
            return True
        f = f.f_back
    return False
