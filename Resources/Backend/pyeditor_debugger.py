"""PyEditor debug agent and variable inspector (loaded by pyeditor_backend.py).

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

Inspector
---------
Values are sent as ``{name, type, value, ref, count, changed}``. ``ref`` is a
handle for lazy expansion (``children`` command, paged), valid until the next
stop. ``value`` is a ``reprlib`` repr (bounded work even for huge containers)
cut to ``MAX_REPR`` characters. ``changed`` marks values that differ from the
previous stop (or are new inside a container that was visible then).
"""

import collections
import itertools
import os
import reprlib
import sys
import types

MAX_REPR = 300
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
        self.repr = reprlib.Repr()
        for attr, value in dict(maxlevel=2, maxtuple=8, maxlist=8, maxarray=8, maxdict=6,
                                maxset=8, maxfrozenset=8, maxdeque=8, maxstring=200,
                                maxlong=80, maxother=200).items():
            setattr(self.repr, attr, value)

    # -- epochs ---------------------------------------------------------------
    def new_epoch(self):
        """Called at every stop / prompt: refs from before become invalid."""
        if self.cur:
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
        try:
            r = self.repr.repr(obj)
        except Exception as e:      # user __repr__ may fail
            r = "<repr failed: %s>" % type(e).__name__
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
                               "scopes": [self.scope("Globals", ns, "G")]})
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
                                   "scopes": self.frame_scopes(frames[i][0])})
            return True
        return False


class Debugger:
    MON = sys.monitoring
    TOOL = sys.monitoring.DEBUGGER_ID

    def __init__(self, backend, path, breakpoints):
        self.backend = backend
        self.path = os.path.abspath(path)
        self.breakpoints = set(int(b) for b in breakpoints)
        self.mode = "continue"     # continue | step_into | step_over | step_out | pause
        self.stop_reason = "step"
        self.target_frame = None
        self.target_depth = 0
        self.protected = frozenset()
        self.codes = []
        self.code_lines = {}
        self.busy = False          # inside the debugger (paused loop / repr)
        self.installed = False

    # -- instrumentation -----------------------------------------------------------
    def install(self, module_code):
        self._collect(module_code)
        self.MON.use_tool_id(self.TOOL, "pyeditor")
        self.MON.register_callback(self.TOOL, self.MON.events.LINE, self._on_line)
        self.installed = True
        # No breakpoints: pause on the first line so the user can step.
        if not self.breakpoints:
            self.mode = "step_into"
            self.stop_reason = "entry"
        self.configure()

    def uninstall(self):
        if not self.installed:
            return
        self.installed = False
        for code in self.codes:
            try:
                self.MON.set_local_events(self.TOOL, code, 0)
            except Exception:
                pass
        self.MON.register_callback(self.TOOL, self.MON.events.LINE, None)
        self.MON.free_tool_id(self.TOOL)

    def _collect(self, code):
        self.codes.append(code)
        self.code_lines[code] = {line for _, _, line in code.co_lines() if line is not None}
        for const in code.co_consts:
            if isinstance(const, types.CodeType):
                self._collect(const)

    def configure(self):
        if not self.installed:
            return
        stepping = self.mode != "continue"
        line_event = self.MON.events.LINE
        for code in self.codes:
            want = stepping or bool(self.code_lines[code] & self.breakpoints)
            self.MON.set_local_events(self.TOOL, code, line_event if want else 0)
        self.MON.restart_events()

    # -- called from the command reader thread ---------------------------------------
    def set_breakpoints(self, lines):
        self.breakpoints = set(int(b) for b in lines)
        self.configure()

    def request_pause(self):
        if self.mode == "continue":
            self.mode = "pause"
            self.stop_reason = "pause"
            self.configure()

    # -- LINE callback -----------------------------------------------------------------
    def _on_line(self, code, line):
        if self.busy:
            return None
        if line in self.breakpoints:
            self.stop_reason = "breakpoint"
            return self._stop(sys._getframe(1))
        mode = self.mode
        if mode == "continue":
            return self.MON.DISABLE
        frame = sys._getframe(1)
        if mode == "step_into" or mode == "pause":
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

    # -- paused state -----------------------------------------------------------------------
    def _user_frames(self, frame):
        frames = []
        while frame is not None:
            if os.path.abspath(frame.f_code.co_filename) == self.path:
                frames.append((frame, frame.f_lineno))
            frame = frame.f_back
        return frames

    def _stop(self, frame, frames=None, exception=None):
        reason = self.stop_reason
        self.busy = True
        try:
            frames = frames or self._user_frames(frame)
            inspector = self.backend.inspector
            inspector.new_epoch()
            sys.stdout.flush()
            sys.stderr.flush()
            event = {
                "t": "stopped",
                "reason": reason,
                "frames": [{"id": i, "name": f.f_code.co_qualname, "line": line,
                            "file": os.path.basename(f.f_code.co_filename)}
                           for i, (f, line) in enumerate(frames)],
                "scopes": inspector.frame_scopes(frames[0][0]) if frames else [],
            }
            if exception is not None:
                event["exception"] = "".join(
                    __import__("traceback").format_exception_only(type(exception), exception)).strip()
            self.backend.send(event)
            while True:
                msg = self.backend.commands.get()
                cmd = msg.get("cmd")
                if cmd in ("continue", "step_over", "step_into", "step_out"):
                    self._resume(cmd, frames[0][0] if frames else None)
                    return None
                if not inspector.service(msg, frames):
                    pass   # input/eof/exec are meaningless while paused
        finally:
            self.busy = False

    def _resume(self, cmd, top):
        self.mode = cmd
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
            if os.path.abspath(tb.tb_frame.f_code.co_filename) == self.path:
                frames.append((tb.tb_frame, tb.tb_lineno))
            tb = tb.tb_next
        if not frames:
            return
        frames.reverse()                      # innermost first
        self.mode = "continue"
        self.configure()
        self.stop_reason = "exception"
        self._stop(None, frames=frames, exception=exc)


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
