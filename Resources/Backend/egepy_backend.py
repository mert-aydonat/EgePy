"""EgePy backend process.

Runs user code in a process separate from the app and talks to the front end
over a JSON-lines protocol.

Channels (set up in ``_setup_channels``):

* original fd 0 -> command channel (front end -> backend), read by a thread
                   and delivered through ``Backend.commands`` (a queue).
* original fd 1 -> event channel (backend -> front end).
* original fd 2 -> diagnostics (faulthandler / fatal interpreter errors).

After that, fd 0 points to /dev/null and fds 1/2 point to internal pipes, so
output written at the C level (extensions, ``os.system``, child processes) is
still captured and forwarded as ``stdout`` / ``stderr`` output events.

Python-level ``sys.stdout`` / ``sys.stderr`` are replaced by writers that feed
one ordered output buffer, so stdout and stderr always keep their relative
order. The buffer is flushed immediately when output is sparse, and coalesced
(at most every few milliseconds, or every 32 KB) during a print flood so the
UI is never swamped with millions of tiny messages.

Events (backend -> front end), one JSON object per line, key ``t``:
    hello          {version, executable}
    out            {s: "stdout"|"stderr"|"info", d: text}
    input_request  {prompt}         (prompt: the text given to input(), for lab tests)
    prompt         {p: ">>> " | "... "}
    run_end        {exit, by}       exit: the status `python3 FILE` would have had;
                                    by: end | exit (SystemExit) | exception
    explain        {kind, title, what, why, fix: [..], file, line, actions}
                   (after an uncaught exception; see egepy_explain.py)

    stopped        {reason: entry|breakpoint|step|pause|exception|cursor|expression,
                    frames: [{id, name, line, file, path}], scopes, watches,
                    exception?, message? (breakpoint condition error),
                    expr? {phase: before|after, range, path}   (--expressions)
                    values? [{range, value}]  finished parts of the statement
                    error_range? {path, range}  the sub-expression that raised}
    resumed        {}
    prompt         {p, paused: true}  while stopped: Shell code runs in the frame
    scopes         {frame, scopes: [{name, ref, total, items}], watches?}
    watches        {items}           (answer to `watch`)
    children       {ref, start, total, items}
      item = {name, type, value, ref?, count?, changed}

Commands (front end -> backend), key ``cmd``:
    input  {d}      answer to input_request
    eof    {}       EOF for input_request (Ctrl+D)
    exec   {d}      source line(s) typed at the shell prompt
    globals {}      variables of __main__ (idle shell)        -> scopes
    children {ref, start, count}                            -> children
    frame  {frame}  scopes of a call stack frame (paused)     -> scopes
                    (also selects the frame the Shell and watches use)
    watch  {frame}  re-evaluate the watch expressions          -> watches
    continue | step_over | step_into | step_out            (paused)
    run_to {path, line}       continue to that line (paused)
    exec   {d}      while paused: runs in the selected frame
    set_breakpoints {files: {path: [line | {line, cond}]}} (or {lines})
    set_watches {exprs: [..]}
    pause {}                  (these three are handled immediately, any time)

Command line: ``--run FILE`` or ``--debug FILE [--bp 3,7] [--bp-json '{"path": [lines]}']
[--root FOLDER] [--expressions] [--run-to-json '{"path": p, "line": n}'] [--watches-json '["expr", ..]']``. Files under the run file's folder (and --root) are the
user's code: imported modules there are debugged too.
See egepy_debugger.py for how the sys.monitoring debugger works.
"""

PROTOCOL_VERSION = 3

import sys as _sys
# Modules a plain `python3 file.py` has loaded before the program starts.
# EgePy loads many more for itself (json, threading, random via tempfile...);
# see unshadow_user_modules().
_STARTUP_MODULES = frozenset(_sys.modules)

import builtins
import code
import codecs
import faulthandler
import io
import json
import os
import queue
import select
import signal
import sys
import threading
import time
import traceback
import types
import importlib.util

FLUSH_INTERVAL = 0.008   # seconds; latency bound while output is streaming
FLUSH_SIZE = 32 * 1024   # characters; flush immediately above this

_THIS_FILE = os.path.abspath(__file__)
_EGEPY_DIR = os.path.dirname(_THIS_FILE)


def strip_egepy_frames(te):
    """A traceback shows only the program's (and the libraries') frames -
    never EgePy's own, wherever they are (start, middle, end, chained
    exceptions) - so it reads exactly like plain Python's."""
    te.stack = traceback.StackSummary.from_list(
        [f for f in te.stack if os.path.dirname(os.path.abspath(f.filename)) != _EGEPY_DIR])
    for sub in (te.__cause__, te.__context__):
        if sub is not None:
            strip_egepy_frames(sub)
    for sub in getattr(te, "exceptions", None) or ():
        strip_egepy_frames(sub)
    return te


# The user's program gets exactly plain Python's recursion budget: EgePy's
# own frames below it (main, run_file, ...) are added to the real limit, and
# sys.getrecursionlimit()/setrecursionlimit() report and take the program's
# view of it.
_real_getrecursionlimit = sys.getrecursionlimit
_real_setrecursionlimit = sys.setrecursionlimit
_limit_offset = 0      # _frame_offset + _headroom
_frame_offset = 0      # EgePy frames under the program's <module> frame
_headroom = 0          # room for the debugger's own frames while stepping


def _user_getrecursionlimit():
    return _real_getrecursionlimit() - _limit_offset


def _user_setrecursionlimit(limit):
    _real_setrecursionlimit(limit + _limit_offset)


_user_getrecursionlimit.__name__ = "getrecursionlimit"
_user_getrecursionlimit.__doc__ = _real_getrecursionlimit.__doc__
_user_setrecursionlimit.__name__ = "setrecursionlimit"
_user_setrecursionlimit.__doc__ = _real_setrecursionlimit.__doc__


def _apply_limit(user):
    global _limit_offset
    new = _frame_offset + _headroom
    _real_setrecursionlimit(user + new)
    _limit_offset = new


def set_recursion_offset(frames):
    global _frame_offset
    user = _user_getrecursionlimit()
    _frame_offset = frames
    _apply_limit(user)


def set_headroom(frames):
    """Extra frames above the program's limit for the debugger's callbacks
    (it then enforces the program's own limit itself). Lowering it deep in
    a recursion may be impossible for now: it is kept until it can be."""
    global _headroom
    user = _user_getrecursionlimit()
    old = _headroom
    _headroom = frames
    try:
        _apply_limit(user)
    except RecursionError:
        _headroom = old


def user_depth(frame):
    """The frame's depth as plain Python would count it (<module> is 1)."""
    n = 0
    while frame is not None:
        n += 1
        frame = frame.f_back
    return n - _frame_offset


def add_egepy_site(path):
    """EgePy's packages on sys.path where Python puts a user site: processed
    like one (site.addsitedir, .pth files) and placed just before the global
    site-packages - as `PYTHONUSERBASE=... python3 file.py` (Run in Terminal)
    and EgePy's pip see it."""
    import site
    before = list(sys.path)
    site.addsitedir(path)
    added = [p for p in sys.path if p not in before]
    if not added:
        return
    rest = [p for p in sys.path if p not in added]
    global_sites = set(site.getsitepackages())
    at = next((i for i, p in enumerate(rest) if p in global_sites), len(rest))
    sys.path[:] = rest[:at] + added + rest[at:]


def unshadow_user_modules(folders):
    """A file in the program's folder named like a module (random.py,
    queue.py, ...) is what plain Python imports - unless that module was
    already loaded at startup. EgePy loaded more modules for itself, so those
    the folder provides are forgotten: `import random` then finds the user's
    random.py, exactly as plain Python would."""
    names = set()
    for d in folders:
        try:
            entries = os.listdir(d)
        except OSError:
            continue
        for e in entries:
            if e.endswith(".py"):
                names.add(e[:-3])
            elif os.path.isfile(os.path.join(d, e, "__init__.py")):
                names.add(e)
    for n in names:
        if n in sys.modules and n not in _STARTUP_MODULES:
            for m in [m for m in sys.modules if m == n or m.startswith(n + ".")]:
                del sys.modules[m]


def frames_below():
    """Frames on the stack under the caller's caller (EgePy's own)."""
    n, f = 0, sys._getframe(2)
    while f is not None:
        n += 1
        f = f.f_back
    return n


def _encode(msg):
    try:
        return (json.dumps(msg, ensure_ascii=False) + "\n").encode("utf-8")
    except UnicodeEncodeError:
        # Lone surrogates (e.g. from surrogateescape) are not valid UTF-8.
        if "d" in msg and isinstance(msg["d"], str):
            msg = dict(msg)
            msg["d"] = msg["d"].encode("utf-8", "backslashreplace").decode("utf-8")
        return (json.dumps(msg, ensure_ascii=True) + "\n").encode("ascii")


class Channel:
    """Ordered, coalescing event channel to the front end."""

    def __init__(self, fd):
        self._fd = fd
        self._lock = threading.RLock()
        self._pending = []          # [[stream, [parts]], ...] in order
        self._size = 0
        self._last_flush = 0.0
        self._writing = False
        self._main_in_write = False
        self.deferred_interrupt = False
        # SimpleQueue: put() is C code (no Python frames on the program's stack)
        self._wakeup = queue.SimpleQueue()
        self._fd_pipes = []         # [(read_fd, stream, decoder)]
        self._by_fd = {}
        self._read_fds = []         # select(0) on these: one syscall, no exceptions (poll() is slow on macOS)
        self._wake_pending = False
        self.stdout_buffer = None   # the BufferedWriter behind sys.stdout (fd 1)
        threading.Thread(target=self._flusher, name="egepy-flusher", daemon=True).start()

    # -- output -----------------------------------------------------------
    def output(self, stream, text):
        if not text:
            return
        # stdout goes through fd 1 (C code): what it wrote comes first.
        self._flush_stdout_buffer()
        with self._lock:
            self._drain_fd_pipes()
            if self._pending and self._pending[-1][0] == stream:
                self._pending[-1][1].append(text)
            else:
                self._pending.append([stream, [text]])
            self._size += len(text)
            if self._writing:       # re-entrant call (signal handler printing)
                return
            if self._size >= FLUSH_SIZE or time.monotonic() - self._last_flush >= FLUSH_INTERVAL:
                self._flush_locked()
            elif not self._wake_pending:     # once until the flusher has woken
                self._wake_pending = True
                self._wakeup.put(None)

    def _flush_stdout_buffer(self):
        """Pushes what sys.stdout has buffered into its pipe (fd 1).

        Never with self._lock held: the write blocks while the pipe is full,
        and only the pump thread - which needs self._lock - empties it. (Doing
        it under the lock deadlocked a print flood about once in 50 runs.)
        Afterwards everything written so far is in the pipe or already in
        the ordered buffer, so draining the pipe under the lock keeps order."""
        if self.stdout_buffer is None or self._lock._is_owned():
            return
        try:
            self.stdout_buffer.flush()
        except Exception:
            pass

    def flush(self):
        self._flush_stdout_buffer()
        with self._lock:
            if not self._writing:
                self._drain_fd_pipes()
                self._flush_locked()

    def send(self, msg):
        """Send a non-output event; everything printed before it goes first."""
        self._flush_stdout_buffer()
        with self._lock:
            self._drain_fd_pipes()
            self._flush_locked()
            self._write(_encode(msg))

    def _flush_locked(self):
        if not self._pending:
            return
        chunks = [_encode({"t": "out", "s": s, "d": "".join(parts)}) for s, parts in self._pending]
        self._pending = []
        self._size = 0
        self._last_flush = time.monotonic()
        self._write(b"".join(chunks))

    def _write(self, data):
        # A KeyboardInterrupt must never cut a protocol line in half: while the
        # main thread is inside this loop, SIGINT is deferred (see _on_sigint).
        is_main = threading.current_thread() is threading.main_thread()
        self._writing = True
        if is_main:
            self._main_in_write = True
        try:
            view = memoryview(data)
            while view:
                try:
                    n = os.write(self._fd, view)
                except InterruptedError:
                    continue
                except OSError:
                    _frontend_gone()
                view = view[n:]
        finally:
            self._writing = False
            if is_main:
                self._main_in_write = False
        if is_main and self.deferred_interrupt:
            self.deferred_interrupt = False
            raise KeyboardInterrupt

    @property
    def main_in_write(self):
        return self._main_in_write

    def _flusher(self):
        # Wakes for stderr/info output, and every few ms pushes what
        # sys.stdout (a C-level writer) has buffered, so output appears live.
        while True:
            try:
                self._wakeup.get(timeout=FLUSH_INTERVAL)
                self._wake_pending = False
                time.sleep(FLUSH_INTERVAL)
            except queue.Empty:
                pass
            try:
                if self.stdout_buffer is not None:
                    self.stdout_buffer.flush()
                with self._lock:
                    if not self._writing and self._pending:
                        self._flush_locked()
            except Exception:
                pass

    # -- C-level output (fds 1/2) --------------------------------------------
    def add_fd_pipe(self, read_fd, stream):
        os.set_blocking(read_fd, False)
        decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
        self._fd_pipes.append((read_fd, stream, decoder))
        self._by_fd[read_fd] = (read_fd, stream, decoder)
        self._read_fds.append(read_fd)

    def _read_fd(self, read_fd, stream, decoder):
        while True:
            try:
                data = os.read(read_fd, 65536)
            except (BlockingIOError, InterruptedError):
                return True
            except OSError:
                return False
            if not data:
                return False
            text = decoder.decode(data)
            if text:
                if self._pending and self._pending[-1][0] == stream:
                    self._pending[-1][1].append(text)
                else:
                    self._pending.append([stream, [text]])
                self._size += len(text)

    def _drain_fd_pipes(self):
        """Everything already written to fds 1/2 into the ordered buffer."""
        if not self._read_fds:
            return
        try:
            ready = select.select(self._read_fds, (), (), 0)[0]
        except (InterruptedError, ValueError, OSError):
            ready = self._read_fds
        for fd in ready:
            self._read_fd(*self._by_fd[fd])

    def pump_fd_pipes_forever(self):
        fds = [p[0] for p in self._fd_pipes]
        by_fd = {p[0]: p for p in self._fd_pipes}
        while fds:
            try:
                ready, _, _ = select.select(fds, [], [])
            except InterruptedError:
                continue
            for fd in ready:
                with self._lock:
                    alive = self._read_fd(*by_fd[fd])
                    if not self._writing:
                        self._flush_locked()
                if not alive:
                    fds.remove(fd)


class OutputStream(io.TextIOBase):
    """sys.stdout / sys.stderr replacement."""

    def __init__(self, channel, name, fd):
        super().__init__()
        self._channel = channel
        self._name = name
        self._fd = fd
        self._buffer = _BinaryOutput(self)

    @property
    def name(self):
        return "<%s>" % self._name

    @property
    def encoding(self):
        return "utf-8"

    @property
    def errors(self):
        return "strict"

    @property
    def line_buffering(self):
        return False

    @property
    def buffer(self):
        return self._buffer

    def writable(self):
        return True

    def isatty(self):
        return False

    def fileno(self):
        return self._fd

    def write(self, s):
        if not isinstance(s, str):
            raise TypeError("write() argument must be str, not %s" % type(s).__name__)
        self._channel.output(self._name, s)
        return len(s)

    def flush(self):
        self._channel.flush()


class _BinaryOutput(io.RawIOBase):
    """``sys.stdout.buffer`` replacement (bytes in, decoded UTF-8 out)."""

    def __init__(self, text_stream):
        super().__init__()
        self._text = text_stream
        self._decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")

    def writable(self):
        return True

    def write(self, b):
        b = bytes(b)
        self._text.write(self._decoder.decode(b))
        return len(b)

    def flush(self):
        self._text.flush()


class InputStream(io.TextIOBase):
    """sys.stdin replacement: every read asks the front end for a line."""

    def __init__(self, backend):
        super().__init__()
        self._backend = backend
        self._buf = ""

    @property
    def name(self):
        return "<stdin>"

    @property
    def encoding(self):
        return "utf-8"

    def readable(self):
        return True

    def isatty(self):
        return False

    def fileno(self):
        return 0

    def readline(self, size=-1):
        if size is None:
            size = -1
        if not self._buf:
            text = self._backend.request_input()
            if text is None:        # EOF (Ctrl+D)
                return ""
            self._buf = text + "\n"
        idx = self._buf.find("\n")
        line = self._buf if idx < 0 else self._buf[: idx + 1]
        if 0 <= size < len(line):
            line = line[:size]
        self._buf = self._buf[len(line):]
        return line

    def read(self, size=-1):
        if size is None or size < 0:
            parts = []
            while True:
                line = self.readline()
                if not line:
                    return "".join(parts)
                parts.append(line)
        return self.readline(size)

    def readlines(self, hint=-1):
        return list(iter(self.readline, ""))


_APP_NAP_TOKEN = None


def _disable_app_nap():
    """Keeps user programs (matplotlib, tkinter, turtle...) running at full
    speed while their window is behind EgePy: macOS App Nap would otherwise
    throttle their timers. Uses NSProcessInfo via ctypes; system idle sleep
    stays allowed."""
    global _APP_NAP_TOKEN
    if sys.platform != "darwin":
        return
    try:
        import ctypes
        import ctypes.util
        objc = ctypes.cdll.LoadLibrary(ctypes.util.find_library("objc"))
        ctypes.cdll.LoadLibrary("/System/Library/Frameworks/Foundation.framework/Foundation")
        objc.objc_getClass.restype = ctypes.c_void_p
        objc.objc_getClass.argtypes = [ctypes.c_char_p]
        objc.sel_registerName.restype = ctypes.c_void_p
        objc.sel_registerName.argtypes = [ctypes.c_char_p]
        send = objc.objc_msgSend
        send.restype = ctypes.c_void_p
        send.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
        info = send(objc.objc_getClass(b"NSProcessInfo"), objc.sel_registerName(b"processInfo"))
        send.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_char_p]
        reason = send(objc.objc_getClass(b"NSString"), objc.sel_registerName(b"stringWithUTF8String:"),
                      b"Running a program in EgePy")
        send.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint64, ctypes.c_void_p]
        # NSActivityUserInitiatedAllowingIdleSystemSleep
        token = send(info, objc.sel_registerName(b"beginActivityWithOptions:reason:"), 0x00EFFFFF, reason)
        objc.objc_retain.restype = ctypes.c_void_p
        objc.objc_retain.argtypes = [ctypes.c_void_p]
        _APP_NAP_TOKEN = objc.objc_retain(token)
    except Exception:
        pass


def _frontend_gone():
    try:
        os.killpg(0, signal.SIGKILL)
    finally:
        os._exit(0)


def _load_sibling(name):
    """Imports a helper module that lives next to this file (not on sys.path)."""
    path = os.path.join(os.path.dirname(_THIS_FILE), name + ".py")
    spec = importlib.util.spec_from_file_location("_" + name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


_dbg = _load_sibling("egepy_debugger")
_dbg._exprs = _load_sibling("egepy_exprs")
_explain = _load_sibling("egepy_explain")


class Backend:
    IMMEDIATE = {"set_breakpoints", "pause", "set_watches"}
    # Recursion budget helpers for the debugger (module functions above).
    set_headroom = staticmethod(set_headroom)
    user_depth = staticmethod(user_depth)

    def __init__(self):
        self.commands = queue.Queue()
        self.channel = None
        self.debugger = None
        self.watches = []           # expressions; replaced (never mutated) by set_watches
        self.inspector = _dbg.Inspector(self)

    # -- setup -----------------------------------------------------------------
    def setup(self):
        try:
            os.setpgrp()      # Stop / Ctrl+C reach user child processes too
        except OSError:
            pass
        cmd_fd = os.dup(0)
        ev_fd = os.dup(1)
        diag_fd = os.dup(2)
        self._diag = os.fdopen(diag_fd, "w", buffering=1)
        faulthandler.enable(file=self._diag)
        dump = os.environ.pop("EGEPY_STACK_DUMP", None)    # test diagnostics only
        if dump:
            self._stack_dump = open(dump, "w")
            faulthandler.register(signal.SIGUSR1, file=self._stack_dump, all_threads=True)

        self.channel = Channel(ev_fd)

        devnull = os.open(os.devnull, os.O_RDONLY)
        os.dup2(devnull, 0)
        os.close(devnull)
        for target, stream in ((1, "stdout"), (2, "stderr")):
            r, w = os.pipe()
            os.dup2(w, target)
            os.close(w)
            self.channel.add_fd_pipe(r, stream)
        threading.Thread(target=self.channel.pump_fd_pipes_forever,
                         name="egepy-fd-pump", daemon=True).start()

        for stream in (sys.__stdout__, sys.__stderr__):
            try:
                stream.reconfigure(write_through=True)
            except Exception:
                pass
        sys.getrecursionlimit = _user_getrecursionlimit
        sys.setrecursionlimit = _user_setrecursionlimit
        # sys.stdout is Python's own C writer on fd 1 (an internal pipe read by
        # the pump thread), like a plain `python3` writing to a pipe - so print()
        # puts no Python frame on the program's stack (recursion limit, tracebacks
        # stay exactly as in plain Python). stderr keeps the ordered Python writer;
        # it pulls in pending stdout first, so the two streams stay in order.
        self.channel.stdout_buffer = io.BufferedWriter(io.FileIO(1, "w", closefd=False))
        sys.stdout = io.TextIOWrapper(self.channel.stdout_buffer, encoding="utf-8", errors="strict",
                                      write_through=True)
        sys.stderr = OutputStream(self.channel, "stderr", 2)
        sys.stdin = InputStream(self)
        # Remember the prompt given to input(), so a Run can be turned into a
        # lab test with or without prompts (input_request carries it).
        self.pending_prompt = ""
        original_input = builtins.input
        backend = self

        def input(prompt=""):
            backend.pending_prompt = str(prompt)
            try:
                return original_input(prompt)
            finally:
                backend.pending_prompt = ""

        input.__doc__ = original_input.__doc__
        builtins.input = input

        threading.Thread(target=self._read_commands, args=(cmd_fd,),
                         name="egepy-commands", daemon=True).start()
        signal.signal(signal.SIGINT, self._on_sigint)
        import atexit
        atexit.register(self.channel.flush)

    def _on_sigint(self, signum, frame):
        if self.channel.main_in_write:
            self.channel.deferred_interrupt = True
            return
        raise KeyboardInterrupt

    def _read_commands(self, fd):
        with os.fdopen(fd, "rb") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    msg = json.loads(line)
                except ValueError:
                    continue
                if msg.get("cmd") in self.IMMEDIATE:
                    self._immediate(msg)
                else:
                    self.commands.put(msg)
        _frontend_gone()

    def _immediate(self, msg):
        """Commands that must work while user code is running (reader thread)."""
        if msg["cmd"] == "set_watches":
            self.watches = [str(x) for x in msg.get("exprs") or [] if str(x).strip()]
            return
        dbg = self.debugger
        if dbg is None:
            return
        try:
            if msg["cmd"] == "set_breakpoints":
                if "files" in msg:
                    dbg.set_breakpoint_map(msg["files"])
                else:
                    dbg.set_breakpoints(msg.get("lines", []))
            elif msg["cmd"] == "pause":
                dbg.request_pause()
        except Exception:
            pass

    # -- protocol helpers -----------------------------------------------------
    def send(self, msg):
        self.channel.send(msg)

    def info(self, text):
        self.channel.output("info", text)

    def wait_command(self, kinds):
        while True:
            msg = self.commands.get()
            if msg.get("cmd") in kinds:
                return msg
            self.inspector.service(msg)

    def request_input(self):
        sys.stdout.flush()
        self.send({"t": "input_request", "prompt": getattr(self, "pending_prompt", "")})
        msg = self.wait_command({"input", "eof"})
        if msg["cmd"] == "eof":
            return None
        return msg.get("d", "")

    # -- running code --------------------------------------------------------
    @staticmethod
    def fresh_main_namespace(path=None):
        mod = types.ModuleType("__main__")
        mod.__dict__.update({
            "__builtins__": builtins,
            "__file__": path,
            "__cached__": None,
            "__loader__": None,
            "__spec__": None,
            "__package__": None,
        })
        if path is None:
            del mod.__dict__["__file__"]
        sys.modules["__main__"] = mod
        return mod.__dict__

    def execute_code(self, code_obj, namespace):
        """Single place user code is executed (debugger hook point)."""
        # exec's <module> frame sits on this one and those below it.
        set_recursion_offset(frames_below() + 1)
        exec(code_obj, namespace)

    def run_file(self, path, debug=False, breakpoints=(), roots=(), run_to=None, expressions=False):
        path = os.path.abspath(path)
        exit_code = 0
        ended_by = "end"
        ns = self.fresh_main_namespace(path)
        sys.argv = [path]
        # Like `python3 file.py`: the script's folder, symlinks resolved, comes first.
        sys.path.insert(0, os.path.realpath(os.path.dirname(path)))
        unshadow_user_modules([os.path.dirname(path)])
        try:
            with open(path, "rb") as f:
                source = f.read()
            if debug:
                self.debugger = _dbg.Debugger(self, path, breakpoints, roots, run_to, expr_mode=expressions)
                code_obj = self.debugger.compile_user(source, path)
                self.debugger.install(code_obj)
            else:
                code_obj = compile(source, path, "exec", dont_inherit=True)
                sys.breakpointhook = lambda *a, **k: self.debugger.request_pause()
            self.execute_code(code_obj, ns)
        except SystemExit as e:
            self._report_system_exit(e)
            ended_by = "exit"
            c = e.code
            exit_code = 0 if c is None else (c if isinstance(c, int) else 1)
        except BaseException as e:      # noqa: B902 - KeyboardInterrupt too
            exit_code = 1
            ended_by = "exception"
            self.print_user_exception(e)
            if isinstance(e, Exception):
                sys.stderr.flush()
                info = _explain.explain(e, path, roots)
                if info is not None:            # no card unless a rule is sure
                    info["t"] = "explain"
                    self.send(info)
            if self.debugger is not None and isinstance(e, Exception):
                sys.stderr.flush()
                self.debugger.post_mortem(e)
        finally:
            if self.debugger is not None:
                self.debugger.uninstall()
                self.debugger = None
                sys.breakpointhook = sys.__breakpointhook__
        sys.stdout.flush()
        # What `python3 file.py` would have exited with (lab tests, fidelity tests).
        self.send({"t": "run_end", "exit": exit_code, "by": ended_by})
        return ns

    @staticmethod
    def _report_system_exit(e):
        c = e.code
        if c is None or c == 0:
            return
        if not isinstance(c, int):          # like Python: sys.exit("msg") prints msg,
            sys.stderr.write("%s\n" % (c,))  # sys.exit(3) prints nothing (the app shows the code)

    @staticmethod
    def print_user_exception(e):
        te = strip_egepy_frames(traceback.TracebackException(type(e), e, e.__traceback__))
        extra = getattr(e, "_egepy_extra_frames", 0)      # debugger-enforced RecursionError
        if extra and len(te.stack) > extra:
            te.stack = traceback.StackSummary.from_list(list(te.stack)[:-extra])
        sys.stderr.write("".join(te.format()))

    # -- interactive shell ------------------------------------------------------
    @staticmethod
    def shell_interpreter(globals_, locals_=None, paused=False):
        """`locals_`: a paused frame's f_locals proxy (writes reach the frame)."""
        return _Interpreter(globals_, locals_, paused)

    @staticmethod
    def shell_feed(text, buffer, interp):
        """Feeds Shell input line by line; returns the pending (incomplete
        statement) buffer."""
        buffer = list(buffer)
        for line in text.split("\n"):
            buffer.append(line)
            if not interp.runsource("\n".join(buffer), "<shell>", "single"):
                buffer = []
        return buffer

    def repl(self, namespace):
        interp = self.shell_interpreter(namespace)
        buffer = []
        while True:
            try:
                self.send({"t": "prompt", "p": "... " if buffer else ">>> "})
                msg = self.wait_command({"exec"})
                buffer = self.shell_feed(msg.get("d") or "", buffer, interp)
            except KeyboardInterrupt:
                buffer = []
                sys.stderr.write("KeyboardInterrupt\n")
            except SystemExit as e:
                sys.stdout.flush()
                code_ = e.code
                os._exit(code_ if isinstance(code_, int) else (0 if code_ is None else 1))


class _Interpreter(code.InteractiveInterpreter):
    def __init__(self, globals_, frame_locals=None, paused=False):
        super().__init__(globals_)
        self.frame_locals = frame_locals
        self.paused = paused

    def runcode(self, code_obj):
        try:
            if self.frame_locals is None:
                exec(code_obj, self.locals)
            else:
                exec(code_obj, self.locals, self.frame_locals)
        except SystemExit:
            if not self.paused:
                raise
            sys.stderr.write("exit() is ignored while the debugger is paused; press Stop to end the program.\n")
        except BaseException:
            self.showtraceback()

    def write(self, data):
        sys.stderr.write(data)


def main(argv):
    run_path = None
    debug = False
    breakpoints = []
    roots = []
    run_to = None
    watches = []
    expressions = False
    args = list(argv)
    while args:
        a = args.pop(0)
        if a in ("--run", "--debug") and args:
            run_path = args.pop(0)
            debug = a == "--debug"
        elif a == "--bp" and args:
            breakpoints = [int(x) for x in args.pop(0).split(",") if x.strip()]
        elif a == "--bp-json" and args:
            breakpoints = json.loads(args.pop(0))
        elif a == "--root" and args:
            roots.append(args.pop(0))
        elif a == "--run-to-json" and args:
            t = json.loads(args.pop(0))
            run_to = (t["path"], int(t["line"]))
        elif a == "--expressions":
            expressions = True
        elif a == "--watches-json" and args:
            watches = json.loads(args.pop(0))

    # Packages installed with EgePy's package manager (outside the bundle).
    user_site = os.environ.get("EGEPY_SITE_PACKAGES")
    if user_site and os.path.isdir(user_site):
        add_egepy_site(user_site)

    backend = Backend()
    backend.watches = [str(w) for w in watches]
    backend.setup()
    if run_path:
        _disable_app_nap()
    backend.send({
        "t": "hello",
        "version": sys.version.split()[0],
        "protocol": PROTOCOL_VERSION,
        "executable": sys.executable,
    })

    if run_path:
        ns = backend.run_file(run_path, debug=debug, breakpoints=breakpoints, roots=roots, run_to=run_to,
                              expressions=expressions)
    else:
        if os.getcwd() not in sys.path:
            sys.path.insert(0, os.getcwd())
        ns = backend.fresh_main_namespace()
    backend.repl(ns)


if __name__ == "__main__":
    main(sys.argv[1:])
