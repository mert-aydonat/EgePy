# EgePy Development Log

*Türkçe: [DEVELOPMENT_LOG.tr.md](DEVELOPMENT_LOG.tr.md)*

Current roadmap and known issues: [ROADMAP.md](ROADMAP.md) · Changes per release: [CHANGELOG.md](../CHANGELOG.md)

Markers: `[ ]` not done · `[x]` done and tested · `[~]` partly / see note

## Definition of done for every stage
At the end of every stage, work stops at the stage boundary (no stage is left half done):

- [ ] Build (`scripts/build.sh`) clean
- [ ] All tests green: **`scripts/test_all.sh`** (every test suite + the self-test in Learning and in Pro/dark mode). It also contains the fidelity corpus (`Tests/corpus`, plain python3 against every EgePy path, a single character of difference = failure), the Variables ↔ `repr()` test and the "no wrong explanation" test
- [ ] New tests specific to the stage added
- [ ] Performance measured again: `Tests/bench_debugger.py` (Run/Debug), print flood (selftest)
- [ ] This file updated
- [ ] Git commit
- [ ] **Backup (permanent rule):** `scripts/backup.sh stage-N` — tags HEAD `stage-N`, saves the whole history
      with `git bundle create --all` as `~/Documents/EgePy-Yedek/EgePy-<date>-stage-N.bundle`,
      verifies the bundle by restoring it with `git clone` into a temporary folder, keeps the 5 most recent backups
- [ ] STOP: the developer tries it and approves

The source code is on GitHub: [github.com/mert-aydonat/EgePy](https://github.com/mert-aydonat/EgePy). Local bundle backups made with `scripts/backup.sh` (`~/Documents/EgePy-Yedek`, in iCloud) continue as an extra safeguard (the working folder is not in iCloud).

## Completed (earlier sessions)
- [x] Run/Stop, a Shell with `input()` support, ordered stdout/stderr, batched output, open/save, dark mode
- [x] Shell settings, line limit, copying
- [x] `sys.monitoring` debugger: breakpoints, steps, Call Stack, lazy Variables, post-mortem
- [x] Native NSSplitView interface, toolbar, status bar
- [x] Package manager (pip), numpy/matplotlib
- [x] Name: EgePy, new icon

---

## STAGE 0 – Move the project out of iCloud
- [x] COPY the project to the non-synced `~/Developer/EgePy` folder (2,023 files, verified identical with SHA1)
- [x] Build, tests and git history sound in the new location (`git fsck --full --strict` clean, same HEAD)
- [x] Ask the developer before deleting the old copy — approved, `~/Documents/PyEditor` deleted (its last commit verified in the new history)
- [x] `.DS_Store` in `.gitignore` and not in the repo (it was never tracked; `Tests/repo_health.sh` keeps checking this)
- [x] Backups instead of GitHub: `scripts/backup.sh` (tag + `git bundle --all` → `~/Documents/EgePy-Yedek`, last 5 backups)
- [x] Restoring from a bundle tested (on every backup the script does a `git clone` + `git fsck` into a temporary folder; `Tests/backup_test.sh`)
- [x] Restore instructions in the README

## STAGE 1 – Code intelligence
- [x] Autocompletion with jedi (jedi 0.20.1, embedded; documentation loaded lazily when an item is selected)
- [x] Docstring / signature on hover
- [x] Parameter hints (signature help; the active parameter highlighted)
- [~] Go to definition (⌘-click / F12): jumps within the same file; other files (stdlib, numpy) open in a read-only preview (peek) — tabs in Stage 3
- [x] jedi runs in a process SEPARATE from user code (`egepy_lsp.py`); it also works while a program runs and while paused in debug (the selftest verifies)
- [x] Packages in EgePy's site-packages (numpy etc.) are completed; the language process is refreshed when a package is installed/removed
- [x] Live error checking (embedded pyflakes 4.1.0): syntax errors, undefined names (red), unused imports/variables (dimmed + warning)
- [x] Never blocks typing: lint 350 ms debounce, stale requests skipped on the server, stale lint results never applied
- [x] Completion typically < 100 ms — measured: server p50 8.7 ms / p95 23.7 ms (numpy included); app bridge end to end p50 13.6 ms / p95 19.6 ms; the first numpy completion ~4 s after launch 27 ms (warm-up)

## STAGE 2 – Error explanation panel
- [x] On an uncaught error, a card in the Shell right below the traceback: plain ENGLISH "What happened / Why / How to fix"
- [x] Rule-based, offline (`Resources/Backend/egepy_explain.py`)
- [x] Uses the actual current values (e.g. "The list `scores` has 5 items (valid indexes 0–4), but you used index 5 (`i` is 5)"); the failing sub-expression is located with PEP 657 positions; user code (properties, `__getitem__`, `__repr__`) is never called — verified by a test
- [x] Scope: NameError, TypeError, ValueError, IndexError, KeyError, AttributeError, ZeroDivisionError, SyntaxError, IndentationError, UnboundLocalError, RecursionError, FileNotFoundError, ModuleNotFoundError (the card's "Install …" button opens Manage Packages with the package name) + a general explanation for the others
- [x] Clicking a traceback line / "Go to line" moves the editor to that line and highlights it; in debug post-mortem the matching Call Stack frame is selected too (lines of the running file for now; other files with the Stage 3 tabs)

## STAGE 3 – Multiple files
- [x] Tabs: each tab its own Monaco model (separate undo, cursor, breakpoints); unsaved dot, a question on close; ⌘T new tab, ⌘W close tab, ⌃Tab / ⌃⇧Tab to switch (works with any focus); the session (open tabs) is remembered
- [x] A hideable file navigator on the left (File → Open Folder… ⇧⌘O, ⌃⌘S show/hide); watches changes on disk (FSEvents); New Python File…, Reveal in Finder
- [x] Recently opened files and folders (File → Open Recent)
- [x] The running file's folder is the cwd and on `sys.path`; modules in the same folder can be imported; Run first saves unsaved .py files in the same folder tree
- [x] The debugger also stops in these modules (subpackages included) and steps into them; when it stops, that file's tab opens; traceback links and go to definition also open files in tabs (library files read-only); a 3M loop in a module: Run 0.048 s / Debug 0.047 s
- [x] Unsaved changes are backed up every 3 s (`~/Library/Application Support/EgePy/Backups`); after a crash, restoring is offered at launch — `Tests/crash_restore_test.sh` kills the app with SIGKILL and verifies

- [x] (Extra request) New / Open / Save visible in the toolbar by default

## STAGE 4 – Advanced debugger
- [x] Watch expressions: Watches panel (in-place editing, Delete, context menu, "Add to Watches" from the editor); evaluated in the selected frame while paused, in the globals after the program ends; errors shown as values; values can be expanded; the list is remembered
- [x] Conditional breakpoints (e.g. `i == 500`): right-click in the gutter / ⌥⌘\\; marked with "="; can be changed while paused; an error in the condition stops the program and says why; remembered per file
- [x] Run to Cursor (⌥⌘R / right-click): one-shot; an empty line moves to the next code line; without a debug session it starts without an entry stop
- [x] While paused the Shell (`(paused) >>>`) runs in the selected frame; assignments change the real variable (PEP 667), changed ones are highlighted; ⌃C and `exit()` don't break the session
- [x] The speed advantage of `sys.monitoring` kept; benchmark with a conditional breakpoint: 10⁶ loops EgePy 0.37 s vs bdb/pdb (`settrace`) 1.02 s (Run 0.015 s)
- [x] Stepping expression by expression (design presented, the developer approved it with conditions) — Debug by Expressions (⌥⇧⌘R):
  - [x] The semantics are kept exactly: and/or short-circuiting, `a if c else b`, chained comparisons, `+=`, assignment targets, walrus, comprehensions, lambda, f-strings, generator/yield/async, try/except/with/match/classes/super/decorators — `Tests/expr_test.py` for each: Run output = output when continuing = output when stepping with F7 at EVERY expression (traceback and error explanation included)
  - [x] The recursion limit is unchanged: fact(900) runs, the greatest reachable depth is the same as with a normal Run (994); you can stop and step 900 levels deep
  - [x] The sub-expression that raises gets a red box (in normal Debug too); no helper function appears in the traceback, the explanation panel is the same
  - [x] F7 goes into your own functions (and your own modules), not into libraries
  - [x] Value labels use a safe repr: limited in size and time (0.5 s); a failing/hanging `__repr__` causes no crash
  - [x] Input in the middle of `int(input())`, Stop and ⌃C work without problems (and the ⌃C traceback is the same as in normal mode)

## STAGE 5 – Lab test runner
- [x] Test scenarios for a file: input (each line one answer to `input()`) + expected output; a name, an optional time limit and a random seed
- [x] Run them all with one key ("Run Tests" next to Run in the toolbar, ⌘U — also while the editor has focus); a ✓/✗/⚠/⏱ list, a button next to each test to run it alone
- [x] For failing ones, a line-by-line expected/actual diff (trailing spaces shown as "·"); a traceback for a test that raises
- [x] A time limit for each test (default 5 s); the program and the subprocesses it started are killed via the process group
- [x] Option to ignore trailing whitespace (on by default)
- [x] Scenarios next to the file: `lab.py` → `lab.egepy-tests.json` (readable JSON)
- [x] (Extra) A Tests panel that can be hidden and shown (next to the Shell, ⌥⌘4); in a file without tests, ⌘U opens the panel and leads you to add the first test
- [x] (Extra) "Save Last Run as Test…": the inputs typed into the Shell and the output of a normal Run become a test, shown first and saved only after confirmation
- [x] (Extra) Option to leave the `input()` prompt texts out of the output (on by default); the backend also sends the prompt text with `input_request`
- [x] (Extra) Tests run one after another by default; parallel (at most 4) is an option
- [x] (Extra) A clear message when inputs run out ("The test gave 2 inputs, but the program asked for a 3rd one"); programs that read until the input ends still work; a warning for unused input lines
- [x] (Extra) A random seed per test (`random.seed(value)` before the program starts)
- [x] Learning/Pro mode: connected in Stage 6 — the test runner works in both modes (in Pro the explanatory messages are hidden, only status + traceback)

## STAGE 6 – Learning / Pro mode
- [x] Switching: a mode button in the toolbar (🎓 Learning / ⚡ Pro) + ⌃⌘M (clashes with no shortcut and not with Monaco; also works while the editor has focus), "Switch to … Mode" in the View menu; the choice is remembered after quitting and reopening
- [x] Indicator in the status bar: Learning / Pro / Custom (clicking it changes the mode)
- [x] Learning: error explanation card, hover documentation, parameter hints, autocompletion, live error checking, go to definition on; Debug by Expressions in the menu
- [x] Pro (plain, like an exam): all of them off; ⌃Space (and ⌘I, ⌥Esc) open nothing; no requests go to the language process; only syntax coloring and the raw traceback; the red sub-expression box in normal Debug is off too; in the test panel only status + traceback; Debug by Expressions hidden in the menu (its shortcut doesn't work either)
- [x] In both modes: Run, the normal debugger (breakpoints, steps, Call Stack, Variables, Watches), Shell, test runner, package manager — the whole self-test also passed when started in Pro mode (`-assistMode pro`)
- [x] Settings → Assistance: a separate switch for every feature; a mode is a preset of these; when a single switch changes, the indicator shows "Custom"
- [x] New setting: "Auto-close brackets and quotes" (Monaco autoClosingBrackets/Quotes), off by default, independent of the modes (also verified with real keystrokes in the browser)
- [x] If the mode changes while Debug by Expressions is running, the session isn't broken; the menu change is applied when the session ends
- [x] When switching: the app, the backend and the language process are not restarted (the self-test checks the backend PID)

---

## After Stage 6 – Fidelity to Python (test camp)
- [x] Bug (developer): in Debug by Expressions `print(..., end="")` printed onto the next line. Cause (b): at every pause the Shell closed the half line for the `(paused) >>>` prompt (in the normal debugger too). The AST rewriting (a) was innocent: the backend's output was byte for byte the same in every mode. Fix: the line break added for the prompt is "temporary" and is removed together with the prompt; output arriving while paused is appended to the half line
- [x] `Tests/output_test.py` + an in-app Shell matrix: end/sep/flush/`sys.stdout.write`/stderr/`input()` prompts/threads — in 6 ways of running, the text shown in the Shell is the same as with Run; every saved Run passes as a lab test
- [x] Threads: stepping stays in the followed thread; a breakpoint in another thread stops (the Call Stack shows the thread name); only one thread stops at a time. The "Packages changed" note no longer freezes the `input()` line
- [x] **Fidelity test** (`Tests/fidelity_test.py`, `Tests/corpus` — 146 course programs): Run, Debug, Step Over, Step Into, Debug by Expressions (continue / every step) and the test runner are compared with plain python3 (stdout, stderr, exit code). Differences found and fixed: the debugger frame on SyntaxError; the recursion budget (EgePy's frames ate into the program's depth; `getrecursionlimit` is now 1000, `setrecursionlimit` with the same fix; while stepping, the debugger's share is separate and it enforces the program's limit as Python does); `sys.exit(3)` wrote to stderr (it no longer does; a dim "Exit code 3" note in the Shell that is not copied); the `input()` wrapper showing up in tracebacks; the test runner's own EOF message. Result: 146 × 7 paths, 131,183 stops, **0 differences**
- [x] **Variables / value labels** (`Tests/values_test.py`): the shown value = `repr()` (if longer than 300 characters, its exact beginning + "…"). Found: `reprlib` **sorted** dict/set keys (wrong order) and cut short values with "...". 38,993 values, 0 differences
- [x] **Error explanations** (`Tests/explain_cases.py`, 66 tricky cases): every rule first verifies its claim; if it isn't sure, no card (the general "not explained yet" card was removed). Wrong ones fixed: taking set.remove/dict.pop/os.environ for "key not in the dictionary", UnboundLocal after `del`, an inner function's free variable, a "method/self" hint for a plain function, a "text" explanation for a list–number comparison, a "count digits" hint for None, `0.0 ** -1`, a manual `raise`, mutual recursion, the folder after `os.chdir`, an "Install" button for a misspelled package name (now only known packages, "Did you mean numpy?")
- [x] The developer's three approval checks, added to the corpus (147–155): only EgePy frames are removed (stdlib/site-packages stay); `getrecursionlimit()` 1000, the RecursionError traceback ("[Previous line repeated N more times]" included) the same as plain Python in Run/Debug/Debug by Expressions; `sys.exit("message")` stderr + code 1, the "Exit code" note only for a non-zero code and not part of copying/test comparison. Also found: 81 modules preloaded by EgePy shadowed the user's `random.py` (names in the folder are now forgotten); because `print` was in the Python layer, `threading.py` frames got into the RecursionError traceback (stdout is now at C level, order preserved); `sys.path[0]` the real path; Python 3.13's "consider renaming 'random.py'" message (startup is now the same as `python3 main.py`)
- [x] Automatic at every stage: `scripts/test_all.sh`

## Explanation card quality drive (developer: "A card is shown only if it is 100% correct")
- [x] **Phase A – diagnosis:** 32 wrong cards in 65 old tricky cases, 7 root causes (the user's own `raise`, loose matching, an error inside a library, unverified inference, fixed text, a general "card for everything", crashes)
- [x] **Phase B – rules rewritten** (`egepy_explain.py`): every rule relies on structured data — the instruction that raised (`tb_lasti` → `dis`), the position (`co_positions` → a single AST node), the real values (read without running user code). If a precondition cannot be verified, no card. No "did you mean" guesses of our own, never contradicting Python's suggestion; no card for the user's own `raise` or for an error caught and re-raised; library errors only with the file name
- [x] **Phase C – test sets** (`Tests/explain_tricky.py` 356 tricky cases — the first 65 included, `Tests/explain_normal.py` 114 ordinary student errors; each with the expected result + real values; runner `Tests/explain_suite.py`, in `test_all.sh`)
- [x] **Phase D – independent review:** in every round new reviewers saw only the program, the traceback and the card

| Round | Cards | Correct | Misleading | Unnecessary | Done |
|---|---|---|---|---|---|
| 1 | 351 | 291 | 48 | 12 | NameError only with a verified cause; "change the code" for a constant `0`/`[]`; `int()` text and base hints; the UnboundLocal "why" depending on the case (global / outer function `nonlocal` / an assignment that didn't run); unpacking in for loops; file cards (folder missing / full path / folder functions); KeyError type mismatch and counting with `+=`; `dir()` and "None has no methods" removed from AttributeError; meaningless conversion suggestions removed; a SyntaxError in a module names the file |
| 2 | 319 | 303 | 4 | 12 | the general "type X has no attribute Y" card removed (only a dictionary key written with a dot); `2(x+1)`; `None < 1`; `int()` with fixed text in the code; the `if x = 3:` example with the student's own line |
| 3 | 304 | 302 | 2 | 0 | error caught and re-raised → no card; the invalid `str(total) +=` suggestion for `total += 'five'` removed |
| 4 | 305 | 304 | 1 | 0 | the "create the folder" suggestion when reading a file in a folder that doesn't exist removed |
| final check | 18 (changed + all file cards) | 18 | 0 | 0 | — |

- [x] **Result:** every card in the final version is correct according to an independent reviewer; according to the tests 0 errors in 470 cases (305 with a card, 165 without). Coverage in the ordinary set: **a card in 94 of 114 programs (82%)** — the 20 without a card: NameErrors with no verified extra cause (9; 8 of them have Python's own "Did you mean" / "Did you forget to import" suggestion), AttributeErrors where the message says everything (5; 2 with a Python suggestion) and TypeErrors (5), an unpacking error whose value can't be counted without running code (`a, b = input().split()`)
- [x] Removed / restricted rules listed at the end of `egepy_explain.py`
- [x] Fidelity test again: 155 programs × 7 paths, 170,458 stops, 0 differences; 41,008 values = `repr()`

## Shell print flood benchmark (the developer's request)
- [x] `scripts/bench_flood.sh [runs=20] [limit_seconds=1.0]`: in the real app the REPL prints 300 thousand lines, N times in a row; each round is measured from Return until the prompt is back and the Shell has been drawn (the Shell is not cleared: from the 2nd round the line limit trims at every batch). In-app checks: all output + prompt visible, the Shell keeps ~maxLines lines. For a slow round a summary of the events is written to the report; with `EGEPY_FLOOD_SAMPLE_DIR`, for a stuck round `sample` stacks of the backend and the app + Python stacks of the backend threads (faulthandler) are taken
- [x] **Bug found (deadlock):** the first measurement of 20 was clean, but within `test_all` the flood got stuck in round 14, and in a 400-round try in round 95 (output cut off, no prompt, the backend completely silent) — this was also the one-off "20.02 s" of the night of 18 November. Stacks: the main thread, holding the channel lock in `Channel.send()`, was writing the stdout buffer into the internal pipe, and the pipe was full; the only thread draining the pipe (fd-pump) was waiting for the same lock; the flusher was waiting for the buffer lock. It came with the C-level stdout change. **Fix:** the stdout buffer is flushed before the lock is taken; under the lock the pipe is only read without blocking (order exactly preserved — fidelity test and output-mode tests green)
- [x] Permanent tests: `Tests/flood_test.py` (without the app, 100 floods reading the events at the app's pace — 160 KB per frame; the old code gets stuck in rounds 35–37, the new code didn't in 300 rounds) and `shell_flood` in `test_all.sh`: 20 rounds in the real app, **each round ≤ 1 s** (tried with a 0.1 s limit: the test fails). A 1 s check was also added to the flood measurement of the normal self-test
- [x] Measurement after the fix (20 rounds, default 10k lines): fastest 0.218 / median 0.231 / slowest 0.235 s; 400 rounds in a row: 0.217 / 0.229 / 0.248 s. Before the fix, the rounds that didn't get stuck were the same (Pro settings 0.219 / 0.221 / 0.236; with the app hidden 0.219 / 0.222 / 0.235 — no App Nap effect)
- [x] What sets the time: events are passed to the Shell by a 60 Hz timer with a budget of 160 KB per frame; 300k lines ≈ 2 MB ≈ 13 frames ≈ 0.22 s (the backend alone 0.06 s)

## Deadlock audit, flood stress tests, Thread Sanitizer (the developer's request)
- [x] Backup: `stage-6-deadlock` tag + bundle
- [x] **Audit** — every place that does a blocking read/write while holding a lock (or on the main thread):

| # | Where | Finding | Decision |
|---|---|---|---|
| P1 | backend `Channel.send/output/flush` | wrote the stdout buffer into the pipe under the channel lock | **real deadlock** — fixed (`0c6291f`) |
| P2 | debugger `_stop` | `sys.stdout.flush()` under `stop_lock` | no cycle (the pump doesn't take `stop_lock`) — verified with a stress test (`threads`) |
| P3 | backend `Channel._write` | writes to the event pipe under the channel lock (for whole lines/order) | no cycle — verified under backpressure + Ctrl+C + a 300 KB command + Stop |
| P4 | language process `send` | writes to stdout under `out_lock` | no cycle — verified with a 2 MB request while the replies are not read (`lsp`) |
| S1 | Swift `BackendProcess.send` | sent commands with a blocking write on the main thread | **fixed**: a serial background queue; the pipe is also closed on that queue; Ctrl+C doesn't overtake earlier commands |
| S2 | Swift `LanguageService.request` | the same pattern | **fixed**: the same way |
| S3 | Swift package manager (`pip list`) | nobody read the stderr pipe (pip freezes at 64 KB) | **fixed**: each pipe is read to EOF by its own handler |
| S4 | Swift package manager | `readToEnd()` on the main thread after pip finished (freezes on a pipe left open) | **fixed**: waiting doesn't hold the main thread, gives up 3 s after exit |
| S5 | Swift `LabTestProcess` | `truncated` was written from two threads without a lock (data race) | **fixed**: each reader has its own flag |

  Found to be fine: the Swift event queue/readers, the test runner's readers, the test harness, the pip launcher, the Debug by Expressions hooks; SIGPIPE is ignored.
- [x] **stderr speed-up** (only the risk-free part; correctness and fidelity tests green): `select(0)` to drain the fd pipes (on macOS `poll()` costs 6 µs per call, an empty `read` that raises an exception 0.5 µs), a wake flag for the flusher set once. The "short read = pipe empty" shortcut was **not taken** because of a theoretical risk. 300k lines of stderr: 1.26 → 0.45 s; alternating stdout/stderr: 1.77 → 1.53 s
- [x] **Backend stress suite** `Tests/flood_test.py` — 15 scenarios × 100 rounds, with the app's reading model (a 4 MB queue + 160 KB per frame): stdout, slowread (pipes always full; the old code gets stuck in round 19), stderr, mixed (line-by-line order), cwrite (`os.write`), input, interrupt (Ctrl+C), debug, debug_bp, expr, expr_bp, testrun, threads (P2), backpressure (P3: a 300 KB reply + Ctrl+C while the queue is full and the backend waits under the channel lock), lsp (P4). Limit 1 s (3 s for those with stderr)
- [x] **In-app scenarios** (`scripts/bench_flood.sh`, `EGEPY_FLOOD_MODE`), 100 rounds each: flood (300k lines), Stop during a flood, a 300 KB command + Stop under backpressure (the queue is verified to be >4 MB full), `input()` under backpressure, a half protocol line (a fake backend writes half a line, then Stop / exit: only whole lines arrive, no error); every round checks that the Shell has no protocol fragment or broken character
- [x] **Half protocol line**: the Swift reader drops an unfinished line at EOF and ignores a line that can't be parsed (on Stop the queue is closed anyway) — the `halfline` scenario verifies it
- [x] The package manager's process runner is a separate function (`PackageManager.execute`); self-test: 500 KB to stderr while stdout is captured, a subprocess that keeps the pipe open (the main thread keeps working meanwhile), `pip list` offline
- [x] **Thread Sanitizer**: `scripts/build.sh --tsan` (a separate `EgePy-TSan.app`, never installed), `scripts/test_all.sh --tsan`: two self-tests + 5 in-app flood scenarios × 100 rounds; a TSan report = failure. Result: **0 reports**. TSan's only finding was a timing assumption (the autocompletion list was checked after a fixed 1.2 s wait; it is now polled for up to 6 s)

## v1.0 finishing touches
- [x] **Sleep evidence:** the 4 flood scenarios that got stuck in the previous full test run (interrupt, debug, debug_bp, expr — one after another) match exactly the 4 sleep periods in `pmset -g log` (12:18:35 lid 246 s, 12:22:53 337 s, 12:28:35 48 s, 12:29:34 167 s): each scenario's duration = the normal duration of the rounds before the failure (10/12/6/10 s) + the matching sleep period (256/349/53/178 s). The absolute times match too (the run started at 12:11:40, interrupt ≈ 12:18:25). During sleep processes stop; because the test's 1 s limit is measured by the wall clock, the round counts as "late" after waking; no round without sleep got stuck, and the 4 scenarios passed 100 rounds each when repeated
- [x] **Sleep/wake scenario** (`EGEPY_FLOOD_MODE=sleepsim`, in `test_all.sh`): the app + backend are frozen together with SIGSTOP for 5 s (as in sleep), then resumed — (a) in the middle of a flood: the flood runs to the end, the Shell is clean; (b) while waiting in `input()`: the answer ("Ayşe") is received; (c) while paused at a breakpoint in Debug: the paused Shell works, Continue finishes the program. 5 rounds, slowest 0.47 s after waking. Instructions for a manual test of real sleep (lid) in the report
- [x] Finding investigated: in the first version of the scenario the debug round got stuck for 30 s — the test took the pause's old "paused_prompt" event for a new one and pressed Continue while a Shell command was still running (at that moment the button correctly meant "Pause"); the test was fixed, no bug in EgePy

- [x] **Run in Terminal** (Run menu, ⌃⌘R, a "Terminal" button in the customizable toolbar): saves if unsaved (Save As for an untitled tab), a visible command in a new macOS Terminal window: `cd '<folder>' && env -u PYTHONPATH -u PYTHONHOME PYTHONUSERBASE='<EgePy packages>' '<embedded python3>' -B -X utf8 '<file>'`. EgePy's packages come through Python's own user-site mechanism. The first time, an explanation ahead of macOS's Automation permission; if permission is not given, it opens via a `.command` file and says how to give permission
- [x] Two differences found by the test, fixed: (1) `sys.argv[0]` (Run full path, Terminal short name) — Terminal also uses the full path (argv, `__file__`, traceback the same); (2) the order of `sys.path` — Run put EgePy's packages **after** the bundled site-packages; Python (and EgePy's pip) puts the user site **first**: Run and the test runner now do as Python does. Self-test: ⌃⌘R, menu, command; the command is run with zsh and bash, for "Ödev Klasörü çğıİöşü/şekil ödevi.py" argv, folder, the whole `sys.path`, UTF-8, Turkish input/output the same as Run. The `.command` path was also tried in a real Terminal (same result)
- [x] **Self-test and an invisible window** (investigated): after a restart 3 editor checks failed; the old commit failed the same way → environment, not code. Evidence: the failing runs fall in the display-off interval in `pmset` (17:40:50–18:02:03, display sleep 10 min) and the self-test window recorded `visible=false`; while the display is off/the window is covered, WebKit doesn't draw the editor. Fix: the self-test keeps the display on (activity), brings its window to the front, and says so explicitly if it is not visible; `test_all.sh` runs with `caffeinate`. Extra check: a change made in a covered window is drawn when the window becomes visible (nothing is lost in real use)

- [x] **Clean install (from backup):** the latest bundle (`stage-6-deadlock`) cloned into a temporary folder — `git bundle verify` "complete history", `fsck` clean, HEAD at the tag; `Vendor` downloaded from scratch (Monaco 0.57.0, CPython 3.13.18, tools), build 46 s, the whole `test_all.sh` of that version **ALL PASSED** in 505 s
- [x] **First launch** (`Tests/first_launch_test.sh`): a copy with its own bundle id (empty settings domain) + `EGEPY_STATE_ROOT` (empty Application Support/Caches): the window fits on the screen, a single untitled tab, Learning, Shell defaults, banner + prompt, typed code runs, the package list empty and without errors; the editor ready 0.20 s after the first prompt. During the test, migrating old settings from PyEditor was turned off (a new user has no such domain)
- [x] **Turkish:** "Türkçe Ödevler ğüşiöç/öğrenci notları.py", Turkish variable names, `input()`, `upper()/lower()` — Run output identical to plain python3, Variables reprs, lab test (one passing + one failing that shows a Turkish diff). Note: Python gives `"Iğdır".lower()` → `"iğdır"` (no Turkish locale rules) — EgePy shows the same
- [x] **Large file** (5,000 lines, `scripts/app_check.sh bigfile`): opening 0.14 s; per keystroke (until the next drawn frame) median 17 ms, worst 22 ms; completion 46–48 ms; live error mark 0.48 s (including the 0.35 s typing delay). 4 test bugs found in the measurement test (an edit that broke indentation, a non-existent `message` field, a half line) fixed; no bug in EgePy
- [x] **Long session** (`scripts/app_check.sh longsession`): 200 Runs + 100 Debugs. **Leak found and fixed:** in every Debug session the disclosure triangle button of Variables (NSButton + NSOutlineButtonCell, ~15 KB) stayed in memory. Found with a `heap` diff; the source was narrowed down by closing Variables/Watches/the file navigator/with a program without expandable items; reproduced as AppKit behavior with a bare NSOutlineView (`reloadData` + new item objects; `reloadItem` and remove/insert don't leak). Variables, Watches and the file navigator now remove and insert rows: over 600 Debug sessions the app stays flat at 169–174 MB (before 180→191). `leaks`: 19 KB, only a system framework (App Intents XPC) cycle
- [ ] **Open finding (investigated, not fixed):** the editor's WebKit process grows by ~120–140 KB per Debug session (141→357 MB over 1,500 sessions, unbounded). The state JavaScript sees is constant (1 model, 14 decorations, 145 DOM nodes); bridge calls are each bounded; the growth happens only with the combination "read-only + drawing the execution line + undoing both" and depends on timing — WebKit/Monaco internal drawing memory. Effect: 100 sessions ≈ 14 MB, 1,000 ≈ 140 MB; quitting and reopening EgePy resets it. Avoiding it would need read-only to be done differently during debug — found risky before v1.0, left to the developer's decision
- [x] **Visual check:** light/dark × Learning/Pro self-test screenshots (15 each) — no clipped/broken items. Found: "Call Stack doesn't open" in screenshot mode — the cause was that my diagnostic attempts (hiding Call Stack/Variables) were written to the real settings. Settings restored; **the self-test now runs with a copy that has its own bundle id** (`scripts/test_app.sh`, `app.egepy.EgePy.selftest`, reset on every run): it never touches the developer's settings (the settings fingerprint before/after 4 self-tests is the same)
- [x] **Crash recovery:** `kill -9` (SIGKILL) with an unsaved change, reopening, the offer to restore and restoring — `crash_restore` (test_all)

- [x] **v1.0 closing tests:** in the first run the screen locked (`IOConsoleLocked`); on a locked screen the window counts as invisible and WebKit doesn't draw the editor — the self-test reported this clearly ("window is not visible"), the interface checks failed. After unlocking it was re-run automatically: `test_all.sh` 25/25 and `test_all.sh --tsan` 8/8 **ALL PASSED**, 0 TSan reports, display on throughout the run. In the first run, the slowdown of two timing tests (bp_input after round 35, the flood steps of sleep_sim) was not seen when retried on a locked screen, nor in the run with the screen unlocked; its cause at that moment could not be determined from the system log (privacy filter)
- [x] Version 1.0.0 (Info.plist), installed to `~/Applications`, `v1.0` tag + bundle backup

## After v1.0: feature freeze
- **After v1.0 only bug fixes.** No new features; every fix comes with the same test setup (`scripts/test_all.sh`, `--tsan`). The "Later" items below are a separate release decision.

## Known issues (v1.0)
1. **WebKit memory grows by ~130 KB per Debug session — to be fixed in v1.1.** The editor's WebKit process grows with every Debug session, without bound (141→357 MB over 1,500 sessions; ≈140 MB over 1,000 sessions). The app and the backend stay flat; quitting and reopening EgePy resets it. The state JavaScript sees is constant (1 model, 14 decorations, 145 DOM nodes); bridge calls are each bounded; the growth happens only with the combination "editor read-only + drawing the execution line + undoing both". Direction of the fix: make the editor read-only during debug in a way other than `updateOptions({readOnly})`; verify with `scripts/app_check.sh webcalls` (`EGEPY_WEB_VARIANT=debugseq EGEPY_WEB_N=4000`) and a 1,500-session `longsession`
2. **Temporary slowdown on a locked screen.** In the first run of the v1.0 closing tests, while the screen was locked, two timing tests slowed down for a while (bp_input 3+ s after round 35, the flood steps of sleep_sim 2.3 s); it was not seen when retried on a locked screen nor in the run with the screen unlocked; the system log (privacy filter) didn't show the cause. **Hypothesis:** App Nap / timer throttling (when the 60 Hz timer that passes output to the Shell slows down, backpressure slows the program too). **If it happens again:** take `NSProcessInfo.beginActivity(options: .userInitiated…)` while a program runs and measure under the same conditions — if the slowdown goes away, the hypothesis is confirmed and that is the fix

## Later (not part of v1.0)
### (a) C/C++ support
- Compiler: Apple clang (included in the Command Line Tools) — single files and small multi-file projects, `-g -O0`, warnings on
- Debugger: LLDB (in the CLT), the same interface as the Python debugger (breakpoints, conditional breakpoints, steps, Call Stack, Variables, Watches) — through LLDB's Python API or `lldb-dap`
- Code intelligence: clangd (completion, go to definition, live errors) — a language process replacing jedi/pyflakes
- Catching errors: a build option with AddressSanitizer (+ UBSan); a plain explanation card for memory errors (on the same "a card only if verified" principle)
- Test runner: input/output tests work as they are (with the compiled program)
### (b) Windows version — today's macOS assumptions (not changed, only a list)
**Backend (`Resources/Backend/*.py`)**
- Signals: the `SIGINT` handler and the deferred KeyboardInterrupt (`Channel._write`), the app sends Ctrl+C with `kill(-pgid, SIGINT)` (Windows needs `CTRL_C_EVENT`/`GenerateConsoleCtrlEvent`); the `repr` time limit of Debug by Expressions is `signal.setitimer(ITIMER_REAL)` + `SIGALRM` (not on Windows); `faulthandler.register(SIGUSR1)` for diagnostics
- Process groups: `os.setpgrp()` (backend), `os.setpgid(0, 0)` (test shell), `os.killpg(0, SIGKILL)`; Stop and the time limit kill the whole group (a Job Object on Windows)
- fd redirection: fd 1/2 to internal pipes with `os.pipe()` + `os.dup2`, fd 0 to `/dev/null` (`os.devnull`); `os.set_blocking` and `select.select` on pipes (on Windows `select` works only on sockets) — the pump/flusher setup must be rewritten
- Paths: `os.path.realpath`, the "is it stdlib" check with `sys.base_prefix + os.sep`, searching for the text `"site-packages"`, the user-site layout (`posix_user` scheme: `lib/python3.13/site-packages`), case-sensitive path comparisons (Windows needs `normcase`)
- Encoding: `-X utf8` and the UTF-8 `TextIOWrapper` of stdout (the console encoding differs on Windows); `PYTHONIOENCODING=utf-8`
- Line endings: the Shell and test comparisons assume `\n`; the `newline` setting of `TextIOWrapper` produces `\r\n` on Windows
- macOS-specific: `_disable_app_nap` (NSProcessInfo, ctypes — guarded by `sys.platform != "darwin"`)
**Editor (`Resources/Web/editor.js`, `index.html`)**
- Shortcuts: `KeyMod.WinCtrl` (Control on a Mac; the Windows key on Windows) — ⌃Space completion; `KeyMod.CtrlCmd` is ⌘ on a Mac, Ctrl on Windows (clashes must be rethought); ⌘-click
- Paths: `monaco.Uri.file(path)` POSIX paths, untitled tabs `inmemory://egepy/<id>.py`
- Line endings: the model text goes to Swift/Python with `\n`; the EOL behavior for CRLF files must be decided
- Font: `ui-monospace, "SF Mono", Menlo` (Cascadia/Consolas on Windows)
- Bridge: WKWebView `messageHandlers` and `callAsyncJavaScript` (WebView2 on Windows)

## General rules
- No working feature is broken; the selftest stays green at every stage.
- Performance (the Run/Debug benchmark, the print flood) is measured again after every stage.
- When unsure about a design decision, the developer is asked.

## Fixes / notes
- Found in Stage 3: the test "`plt.show()` returns when the matplotlib window closes" from Stage 4 (package manager) passed by mistake because of an old event. In reality: after the program's own `plt.close()`, the macOS backend doesn't return until the next user event (matplotlib/AppKit behavior); it returns when the user closes the window (a click is an event) — this could not be verified automatically. The test now verifies with `plt.show(block=False)` + `plt.pause()` that the program continues.
- Stage 4: in Debug by Expressions the helpers are C functions when not stepping; before expression stepping with F7 starts, the result labels of outer expressions *already being evaluated* (e.g. the calling line when stopped at a breakpoint inside a function) are not shown; stepping continues from the next line.
- Stage 4: in the self-test, F7 key events in a background window were sometimes delayed by WebKit; the key path is tested in the debugger scenario, the expression scenario sends the command directly.
- Stage 5: because ⌘U is Monaco's own shortcut ("cursor undo"), it never reached the menu while the editor had focus; it is caught at window level (the self-test caught this).
- Stage 5: if the program crashes, the test is an "error" (only stdout is compared, stderr/traceback shown separately) — the approved default.
- Stage 6: the self-test doesn't read/write the user's saved mode (a separate, temporary settings store; Learning by default, Pro with `-assistMode pro`). Because Monaco's auto-closing works only with real keystrokes, the in-app test verifies that the setting reaches Monaco; real keystrokes were tried separately in the browser.
- App Nap is turned off for user programs and the program's window is allowed to come to the front (a precaution; its effect could not be measured automatically).

## Measurement history
| Stage | Run (10⁷ loops) | Debug, no breakpoint | Print flood (300k lines) | Note |
|---|---|---|---|---|
| Start (before Stage 0) | 0.153 s | 0.154 s | 0.35–0.39 s | earlier session |
| Stage 0 | 0.158 s | 0.150 s | 0.38–0.39 s | `~/Developer/EgePy`; difference within noise |
| Stage 1 | 0.154 s | 0.153 s | 0.39 s | + completion p50 8.7 ms (server) / 13.6 ms (app) |
| Stage 2 | 0.164 s | 0.152 s | 0.38 s | completion 13.5 ms (app); the Run round was noisy, min 0.156 s |
| Stage 3 | 0.164 s | 0.157 s | 0.39 s | multi-file debugger (lazy with PY_START); completion 13.5 ms |
| Stage 4 | 0.160 s | 0.151 s | 0.37–0.38 s | conditional bp (10⁶): 0.37 s vs bdb 1.02 s; Debug by Expressions without stepping 0.025 s (Run 0.015 s); completion 13.4 ms |
| Stage 5 | 0.154 s | 0.149 s | 0.37 s | lab tests: 20 tests one after another 0.33 s; 4×0.4 s one after another 1.80 s / parallel 0.46 s; completion 12.5 ms |
| Stage 6 | 0.166 s | 0.158 s | 0.39 s | conditional bp (10⁶) 0.41 s; Debug by Expressions without stepping 0.027 s (Run 0.017 s); completion 15.1 ms; the measurement round generally ~5% slower (machine load) |
| After Stage 6 | 0.165 s | 0.151 s | 0.38 s | conditional bp (10⁶) 0.44 s (thread safety; bdb 1.06 s); fidelity test 146×7 paths 90 s |
| Explanation drive | 0.160 s | 0.150 s | 0.27 s | conditional bp (10⁶) 0.435 s (bdb 1.04 s); Debug by Expressions without stepping 0.026 s; fidelity test 155×7 paths 98 s; print flood measured in the app self-test |
| v1.0 | 0.168 s | 0.152 s | 0.22 s | conditional bp (10⁶) 0.443 s (bdb 1.05 s); Debug by Expressions without stepping 0.025 s; flood stress 15 scenarios × 100 rounds; 5,000 lines: keystroke 17 ms, completion 47 ms |
