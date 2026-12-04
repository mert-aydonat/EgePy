# EgePy User Guide

*Türkçe: [KULLANIM.md](KULLANIM.md)*

See also: [roadmap and known issues](ROADMAP.md) · [changelog](../CHANGELOG.md) ·
[development log](DEVELOPMENT_LOG.md)

EgePy is a macOS editor made for learning Python: you write code, run it, follow it step by
step and see your errors explained in plain language. It has its own Python (3.13) inside;
there is nothing else to install.

> **F keys on a Mac:** for shortcuts such as F5, F6, F7 and F8 most Macs also need the **fn**
> key (fn+F5). To turn this off: **System Settings → Keyboard → Keyboard Shortcuts… →
> Function Keys → "Use F1, F2, etc. keys as standard function keys"**. Every F-key shortcut
> also has a version without fn (for example ⌘R instead of F5).

## Before you start: opening EgePy the first time

EgePy is not signed with an Apple Developer ID, so the first time you open a downloaded copy
macOS stops it ("Apple could not verify…"). You do this only once:

- **macOS 15 (Sequoia) and later:**
  1. Double-click EgePy. In the warning dialog, click **Done**, *not* **Move to Trash**.
     (Clicking Done closes the dialog without opening the app; that is expected.)
  2. Right after that, open **System Settings → Privacy & Security**, scroll to the bottom
     (the "Security" section) and click **Open Anyway** next to the message about EgePy.
  3. Enter your Mac password and click **Open Anyway** again. EgePy opens; later launches are
     normal.

  Note: the **Open Anyway** button stays visible for about an hour after the attempt; if you
  don't see it, repeat step 1.
- **macOS 14 (Sonoma):** Control-click (or right-click) `EgePy.app` in Finder, choose **Open**,
  then **Open** again in the dialog.
- **Or in Terminal:**

  ```bash
  xattr -dr com.apple.quarantine /Applications/EgePy.app
  ```

  Tip: type `xattr -dr com.apple.quarantine ` (with a space at the end), then drag `EgePy.app`
  from Finder into the Terminal window — its path is typed for you. Press Return.

## 1. Running: Run / Stop

- **Run** (▶, **⌘R** or F5): saves the file and runs it. The output appears in the **Shell** below.
- **Stop** (■, **⌘.** or ⌃F2): stops the running program. When nothing is running it restarts
  Python ("Backend restarted.").
- **⌃C** (in the Shell): sends the program a `KeyboardInterrupt` — just like in Terminal.
- An unsaved (untitled) tab can be run too.
- When a program ends with a non-zero code (for example `sys.exit(3)`), a dim "Exit code 3" note
  appears in the Shell; the note is not part of copied output or of tests.

## 2. Shell

The Shell is both where the program's output appears and Python's interactive prompt (`>>>`).

- After a program ends, its variables can be used in the Shell (`>>> name.upper()`).
- When `input()` asks for something, type it in the Shell and press Return.
- **↑ / ↓**: earlier commands · **⌃D**: end of input (EOF) · **⌘K**: clear the Shell ·
  **⌥⌘C**: copy all output.
- Clicking a `File "...", line N` line in a traceback takes the editor to that line.
- For very long output the Shell keeps at most 10,000 lines (changeable in Settings).

## 3. Debugger

**Debug** (🐞, **⇧⌘R**) runs the program while you watch it. Without breakpoints it stops at the
first line. When paused, the yellow line is the line about to run; on the right you see the
**Call Stack** (which function you are in), **Variables** (shown as `repr()` shows them) and
**Watches**. While paused the editor is read-only; press Stop to edit.

| Task | Shortcut |
|---|---|
| Set / remove a breakpoint | click left of the line number, or **⌘\\** |
| Conditional breakpoint (e.g. `i == 500`) | right-click (or ⌃-click) left of the line number, or **⌥⌘\\** |
| Remove all breakpoints | **⇧⌘\\** |
| Continue / Pause | **⌃⌘Y** |
| Step Over — run the line, don't enter functions | **F6** |
| Step Into — go into the function | **F7** |
| Step Out — leave the function | **F8** |
| Run to Cursor — run up to the line with the cursor | **⌥⌘R** (or right-click in the editor) |
| Add the selected expression to Watches | **⇧⌘E** (or right-click in the editor) |

- **Watches**: type an expression into the "Add expression…" row (e.g. `len(items)`, `x * 2`);
  it is evaluated again at every stop. Changed values are shown in orange.
- While paused, code typed in the Shell runs inside the current function (`(paused) >>>`).
- Clicking a row in the Call Stack shows that function's variables.

## 4. Debug by Expressions

**Debug → Debug by Expressions** (**⌥⇧⌘R**) follows the program **expression by expression**:
the value of every part of a line (e.g. `a + b`, `len(x)`, `f(3)`) appears next to it, in order.

- **Every press of Step Into (F7) moves to the next expression** — not to the next line.
  First the value of `b`, then `a + b`, then the result of the call… so you see one by one how a
  line is computed.
- Step Over (F6) finishes the rest of the line at once; Continue goes to the next breakpoint.
- The sub-expression that fails is marked with a red box.
- It is in the menu in Learning mode and hidden in Pro mode.

## 5. Test runner (lab tests)

Save "this input must print that" checks for an assignment and run them with one key.

- **⌘U** runs the tests; with no tests yet it opens the **Tests** panel (also **⌥⌘4**).
- **Add First Test / +** adds a test. Each test has an **input** (one line per `input()`
  answer), the **expected output**, an optional **seed** (so random numbers are the same every
  time) and a **time limit**.
- **Save Last Run as Test** (**Run → Save Last Run as Test…** or the ↓ icon in the panel): after
  you confirm, turns the inputs and output of the program you just ran with Run into a new test.
  The easiest way: run the program correctly once, then save it.
- For a failing test, the expected (−) and actual (+) output are compared line by line.
- `input()` prompts ("Name: ") are left out of the comparison by default (the gear icon changes
  this). Tests are stored next to the program in `<name>.egepy-tests.json`.
- If the program asks for more input than the test gives ("The test gave 2 inputs, but the
  program asked for a 3rd…"), leaves some input unused, or loops forever, this is said plainly.

## 6. Learning / Pro mode

**⌃⌘M** or the 🎓/⚡ button in the toolbar:

- **Learning:** error explanations (a plain-English card under the traceback), documentation on
  hover, parameter hints, completion (⌃Space), live error checking (errors underlined while you
  type), go to definition (⌘-click, F12), Debug by Expressions.
- **Pro:** all of them off — plain, like an exam; only syntax colouring and the raw traceback.
- In **Settings → Assistance** every feature can be switched separately ("Custom").

An error card is shown only when every sentence in it can be verified against the program's
real values at that moment; when it cannot be sure, there is no card and only Python's own
message is shown.

## 7. Package manager

**Tools → Manage Packages…** (**⇧⌘P**) installs, upgrades and removes packages such as `numpy`,
`matplotlib` or `requests`. Packages go to your user folder, outside the app (updating EgePy
does not remove them). When a well-known package is missing, the error card has an
**Install …** button. After a package changes, press **Stop** if the Shell had already imported it.

## 8. Run in Terminal

**Run → Run in Terminal** (**⌃⌘R**; a "Terminal" button can also be added to the toolbar:
right-click the toolbar → Customize Toolbar…) saves the file and runs it in a new macOS
**Terminal** window, with EgePy's own Python and packages. The command it runs is shown in the
window, and **↑** runs it again.

The first time, macOS asks "EgePy wants access to control Terminal" — click **OK / Allow**. If
you don't, EgePy opens Terminal another way (the program still runs, but ↑ cannot run it
again). You can change this later in **System Settings → Privacy & Security → Automation →
EgePy → Terminal**.

## 9. All shortcuts

| Menu | Shortcut | Action |
|---|---|---|
| File | ⌘T / ⌘N | new tab / new file |
| | ⌘O / ⇧⌘O | open / open folder |
| | ⌘S / ⇧⌘S / ⌥⌘S | save / save as / save all |
| | ⌘W / ⇧⌘W | close tab / close window |
| | ⌃Tab / ⌃⇧Tab | next / previous tab |
| Edit | ⌘Z / ⇧⌘Z, ⌘X ⌘C ⌘V ⌘A | undo / redo, cut copy paste select all |
| Editor | ⌃Space | completion |
| | ⌘-click / F12 | go to definition |
| View | ⌘+ / ⌘- / ⌘0 | bigger / smaller / actual size |
| | ⌘1 / ⌘2 | go to the editor / the Shell |
| | ⌘K / ⌥⌘C | clear the Shell / copy all output |
| | ⌃⌘S | show/hide the file list |
| | ⌥⌘E / ⇧⌘Y | show/hide the editor / the Shell |
| | ⌥⌘0 / ⌥⌘1 / ⌥⌘2 / ⌥⌘3 / ⌥⌘4 | right panel / Call Stack / Variables / Watches / Tests |
| | ⌃⌘M | Learning ↔ Pro |
| Run | ⌘R (F5) | run |
| | ⌘. (⌃F2) | stop / restart Python |
| | ⌃C | KeyboardInterrupt |
| | ⌃⌘R | Run in Terminal |
| | ⌘U | run tests |
| Debug | ⇧⌘R / ⌥⇧⌘R | Debug / Debug by Expressions |
| | ⌃⌘Y | continue / pause |
| | F6 / F7 / F8 | Step Over / Step Into / Step Out |
| | ⌥⌘R | Run to Cursor |
| | ⌘\\ / ⌥⌘\\ / ⇧⌘\\ | breakpoint / condition / remove all |
| | ⇧⌘E | add to Watches |
| Tools | ⇧⌘P | package manager |
| EgePy | ⌘, | settings |
| Shell | ↑ ↓ · ⌃D · ⌃C | history · EOF · KeyboardInterrupt |

## 10. If something looks strange

1. **Compare with Run in Terminal (⌃⌘R).** Same Python, same packages, but a real Terminal with
   nothing of EgePy in between. If the output, the error or the behaviour is **different, the
   bug is in EgePy** — every way EgePy runs a program (Run, Debug, Debug by Expressions, tests) is
   tested to behave exactly like plain Python. Note the program, what you expected and what you
   saw, and report it.
2. If Terminal shows the same, the behaviour is Python's own (for example `"Iğdır".lower()`
   gives `"iğdır"` in Python, not `"ığdır"` as Turkish rules would).
3. If the Shell is in a strange state, press **Stop** — Python restarts cleanly.
4. If an error card looks wrong or confusing, switch to Pro mode (⌃⌘M) and read the raw
   traceback; report the card. A wrong card is worse than no card.
5. To reset the app: "Where EgePy keeps its files" in the [README](../README.md).
