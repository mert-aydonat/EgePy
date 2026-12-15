# EgePy Roadmap

*Türkçe: [ROADMAP.tr.md](ROADMAP.tr.md)*

What changed in each release: [CHANGELOG.md](../CHANGELOG.md) · How v1.0 was built and tested,
with all measurements: [DEVELOPMENT_LOG.md](DEVELOPMENT_LOG.md)

## Known issues (v1.1.0)

1. **The editor uses more memory after many Debug sessions.** Its web process grows by about
   130 KB per Debug session (about 140 MB after 1,000 sessions). Quitting and reopening EgePy
   resets it.
2. **Temporary slowdown on a locked screen.** Program output slowed down once for a while
   during tests on a locked screen; it could not be reproduced. Suspected cause: macOS App Nap /
   timer throttling.
3. **A file opened through a symbolic link becomes a regular file when saved** (since v1.0).
   The link is replaced by a file with the saved text; the file it pointed to stays unchanged.
4. **Breakpoints keep their line numbers when a file is reloaded after an external change.**
   If lines were added or removed above a breakpoint, it now marks a different line.
5. **Unexplained open file limit measurement.** EgePy raises its open file limit to 4096 at
   launch; later in the same test run the limit was measured at 6400. The cause was not found.
   It has no effect: programs EgePy runs get the limit EgePy was started with (for example 256).

Details on 1–2: [development log, "Known issues (v1.0)"](DEVELOPMENT_LOG.md#known-issues-v10).

## v1.1.0

- **Done:** files changed by other programs while open in a tab are reloaded, or EgePy asks
  first when the tab has unsaved edits; Save no longer writes an old tab over a newer file
  (high priority, found 2026-12-15). Details: [CHANGELOG](../CHANGELOG.md#110---2026-12-15).

## v1.2.0

- Fix the editor's memory growth per Debug session (known issue 1).
- Fix the "Add expression" placeholder in the Watches panel, which appears cut off
  ("Add expressio…").

## Later

- **C/C++ support:** Apple clang and LLDB from the Command Line Tools, with the same debugger,
  clangd for code intelligence, AddressSanitizer for memory errors, and the same lab tests.
- **Windows version:** the macOS-specific parts (signals, process groups, pipes, paths, line
  endings, WebView) are listed in the
  [development log](DEVELOPMENT_LOG.md#b-windows-version--todays-macos-assumptions-not-changed-only-a-list).

## Version tags

From now on releases are tagged with three-part [SemVer](https://semver.org) tags (`v1.1.0`).
The tag `v1.0` is release 1.0.0.

## Feature freeze after v1.0

Since v1.0 only bug fixes go into EgePy: no new features. Every fix must pass the full test suite
(`scripts/test_all.sh`, also with `--tsan`). The items under "Later" need a separate release
decision.
