# EgePy

*Türkçe: [README.tr.md](README.tr.md)*

**A native macOS Python editor for learning.** Write code, run it, step through it line by
line or even expression by expression, and read plain-English explanations of your errors —
with a built-in Python 3.13, nothing else to install.

EgePy is built around one rule: **it never behaves differently from real Python.** Every way
of running a program (Run, Debug, Debug by Expressions, the test runner) is tested against
plain `python3` for identical output, errors and exit codes.

![EgePy in light mode: grades.py with its unused import marked in the editor, and the IndexError from the same run explained in the Shell with the program's values](docs/images/editor-light.png)

| Debugger (dark mode) | Debug by Expressions |
|---|---|
| ![factorial.py paused at a breakpoint on line 4: the call stack, the local n = 4 and the current line](docs/images/debugger-dark.png) | ![shopping.py stepped expression by expression: price * qty has just been evaluated to 30](docs/images/debug-by-expressions.png) |

| Error explanation | Test runner |
|---|---|
| ![An IndexError explained with the program's real values](docs/images/error-card.png) | ![Lab tests: inputs, expected output and a diff](docs/images/test-runner.png) |

## Features

- **Run and Shell** — output appears live; `input()` is answered in the Shell; after a run the
  program's variables are available at the `>>>` prompt. Stop and Ctrl+C work at any time.
- **Debugger** — breakpoints (also conditional ones), Step Over / Into / Out, Continue,
  Run to Cursor, Call Stack, Variables (shown exactly as `repr()` shows them) and Watches.
  The Shell runs code inside the paused function.
- **Debug by Expressions** — Step Into moves from expression to expression, not line to line:
  each sub-expression's value appears right next to it, and the part that fails gets a red box.
- **Error explanations** — under a traceback, a card says what happened, why, and how to fix
  it, using the program's real values. A card is shown only when every sentence in it can be
  verified; otherwise you see Python's own message alone.
- **Lab test runner** — "this input must print that" tests per file, with seeds for random
  programs, time limits, a line-by-line diff, and *Save Last Run as Test*.
- **Learning / Pro mode** — Learning turns on every aid (explanations, hover help, parameter
  hints, completion, live error checking, go to definition); Pro turns them all off, like an exam.
- **Code intelligence** — completion, hover documentation, signatures, go to definition and
  live error checking (jedi, parso, pyflakes).
- **Package manager** — install, upgrade and remove packages such as numpy or matplotlib;
  they live outside the app bundle.
- **Run in Terminal** — runs the file in a macOS Terminal window with EgePy's own Python and
  packages: a reference to compare against.
- Tabs, a folder navigator, multi-file debugging, crash recovery of unsaved changes, light and
  dark mode.

The user interface is in English; the documentation is in English and Turkish.

## Requirements

- macOS 14 (Sonoma) or later
- A Mac with Apple Silicon (arm64)

## Download

Download `EgePy-1.0-macOS-arm64.zip` from the [Releases](../../releases) page, unzip it and
move `EgePy.app` to your Applications folder.

**Opening an unsigned app (Gatekeeper).** EgePy is not signed with an Apple Developer ID and
not notarized, so macOS refuses to open it the first time ("Apple could not verify…"). If you
trust the download:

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
- Or, in Terminal, remove the download's quarantine flag (only for apps you trust):

  ```bash
  xattr -dr com.apple.quarantine /Applications/EgePy.app
  ```

  Tip: type `xattr -dr com.apple.quarantine ` (with a space at the end), then drag `EgePy.app`
  from Finder into the Terminal window — its path is typed for you. Press Return.

You only need to do this once. The release notes list the zip's SHA-256 checksum, so you can
check the download with `shasum -a 256 EgePy-1.0-macOS-arm64.zip`.

## Building from source

Only Apple's **Command Line Tools** are needed (no Xcode):

```bash
xcode-select --install
```
```bash
git clone https://github.com/mert-aydonat/EgePy.git && cd EgePy
```
```bash
scripts/build.sh
```

The first build runs `scripts/fetch_deps.sh`, which downloads into `Vendor/` (not in the
repository): the Monaco editor (npm), CPython 3.13 from
[python-build-standalone](https://github.com/astral-sh/python-build-standalone) (SHA-256
checked), and jedi, parso and pyflakes (pinned, hash-checked). The app is written to
`~/Library/Developer/EgePy/build/EgePy.app` (`build` in the project is a link to it).

```bash
scripts/build.sh --open     # build and open
```
```bash
scripts/build.sh --install  # also copy to ~/Applications
```

Keep the project out of iCloud-synced folders (such as Documents or Desktop with iCloud Drive):
iCloud adds extended attributes to the app bundle and breaks its code signature.

## Tests

```bash
scripts/test_all.sh            # every suite + the in-app self-test (about 40 minutes)
```
```bash
scripts/test_all.sh --quick    # without the in-app self-test
```
```bash
scripts/test_all.sh --tsan     # Thread Sanitizer build: self-tests and flood scenarios
```

Among them:

- **Fidelity** (`Tests/fidelity_test.py`) — 155 programs run with plain `python3` and through
  EgePy's 7 ways of running a program; stdout, stderr and exit code must be identical.
- **Variables** (`Tests/values_test.py`) — every value shown in the Variables panel equals `repr()`.
- **Error explanations** (`Tests/explain_suite.py`) — 356 tricky and 114 ordinary programs: no
  wrong or misleading card.
- **Output stress** (`Tests/flood_test.py`, `scripts/bench_flood.sh`) — print floods to stdout,
  stderr and both, `os.write`, `input()`, Ctrl+C, Stop, the debugger, backpressure; none may get
  stuck, each within 1 second.
- **In-app self-test** (`scripts/selftest.sh`) — drives the real app end to end in its own
  settings domain, so it never touches your settings.

The in-app tests need an unlocked screen and a visible window.

## Documentation

- [User guide](docs/USER_GUIDE.md) — Run, Shell, debugger, Debug by Expressions, tests, modes,
  packages, Run in Terminal, all shortcuts (Turkish: [docs/KULLANIM.md](docs/KULLANIM.md))
- [Roadmap](docs/ROADMAP.md) — known issues of v1.0, plans for v1.1 and later, the feature freeze
  (Turkish: [docs/ROADMAP.tr.md](docs/ROADMAP.tr.md))
- [Changelog](CHANGELOG.md) — what changed in each release (Turkish: [CHANGELOG.tr.md](CHANGELOG.tr.md))
- [Development log](docs/DEVELOPMENT_LOG.md) — how v1.0 was built and tested, stage by stage, with
  all measurements (Turkish: [docs/DEVELOPMENT_LOG.tr.md](docs/DEVELOPMENT_LOG.tr.md))

## Where EgePy keeps its files

| What | Where |
|---|---|
| Settings | `~/Library/Preferences/app.egepy.EgePy.plist` |
| Installed packages | `~/Library/Application Support/EgePy/python/` |
| Crash-recovery copies of unsaved changes | `~/Library/Application Support/EgePy/Backups` |
| Cache (untitled runs, Run in Terminal scripts) | `~/Library/Caches/EgePy` |
| Lab tests | next to the program, `<name>.egepy-tests.json` |

To reset EgePy, quit it and run:

```bash
defaults delete app.egepy.EgePy
```
```bash
rm -rf ~/Library/Caches/EgePy
```

`~/Library/Application Support/EgePy` holds your installed packages and crash-recovery copies;
delete it only if you want those gone too.

## License

EgePy is released under the [MIT License](LICENSE). It bundles CPython, the Monaco editor,
jedi, parso, pyflakes and pip, each under its own license — see
[THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES) (also inside the app, in
`EgePy.app/Contents/Resources/`).
