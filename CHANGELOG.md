# Changelog

*Türkçe: [CHANGELOG.tr.md](CHANGELOG.tr.md)*

All notable changes to EgePy are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- Documentation: step-by-step instructions for opening EgePy the first time on macOS 15 and
  later (click **Done**, then **Open Anyway** in Privacy & Security).
- Documentation: the roadmap is split into a short [roadmap](docs/ROADMAP.md), this changelog
  and the detailed [development log](docs/DEVELOPMENT_LOG.md).

## [1.0.0] - 2026-11-19

The first release.

Release package published 2026-12-04; same application code as 2026-11-19, adds the license
files (LICENSE, THIRD_PARTY_LICENSES) to the app bundle. The unused console scripts of the
code-intelligence tools (jedi, parso, pyflakes) are left out of the bundle.

### Added

- **Run and Shell:** live output, `input()` answered in the Shell, the program's variables
  available at the `>>>` prompt after a run; Stop and Ctrl+C at any time; a dim "Exit code"
  note for non-zero exit codes.
- **Fidelity to Python:** Run, Debug, Debug by Expressions and the test runner give the same
  stdout, stderr and exit code as plain `python3` (tested on 155 programs).
- **Debugger:** breakpoints and conditional breakpoints, Step Over / Into / Out, Continue,
  Run to Cursor, Call Stack, Variables (shown as `repr()`), Watches, and a Shell that runs code
  inside the paused function; works across modules and threads.
- **Debug by Expressions:** Step Into moves from expression to expression and shows each value
  next to it; the part that fails gets a red box.
- **Error explanations:** a "What happened / Why / How to fix" card under the traceback, using
  the program's real values; shown only when every sentence can be verified.
- **Lab test runner:** input and expected-output tests per file, with time limits, random
  seeds, a line-by-line diff, parallel runs and *Save Last Run as Test*.
- **Learning / Pro mode:** Learning turns on every aid; Pro turns them all off, like an exam.
  Each aid can also be switched on or off on its own.
- **Code intelligence:** completion, hover documentation, parameter hints, go to definition
  and live error checking (jedi, pyflakes).
- **Package manager** for packages such as numpy and matplotlib.
- **Run in Terminal** (⌃⌘R): runs the file in macOS Terminal with the same Python and packages.
- **Files and windows:** tabs, a folder navigator, recent files, recovery of unsaved changes
  after a crash, light and dark mode.
- Documentation in English and Turkish: README, user guide, release notes.

Known issues of this release: see the [roadmap](docs/ROADMAP.md#known-issues-v10).

[Unreleased]: https://github.com/mert-aydonat/EgePy/compare/v1.0...HEAD
[1.0.0]: https://github.com/mert-aydonat/EgePy/releases/tag/v1.0
