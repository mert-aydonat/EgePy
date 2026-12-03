# EgePy 1.0

The first release of EgePy, a native macOS Python editor for learning, with a built-in
Python 3.13.

## Highlights

- **Behaves exactly like Python.** Run, Debug, Debug by Expressions and the test runner are
  tested against plain `python3` on 155 programs: identical stdout, stderr and exit codes.
- **Debugger** with conditional breakpoints, Step Over / Into / Out, Run to Cursor, Call Stack,
  Variables (as `repr()`) and Watches.
- **Debug by Expressions**: Step Into goes from expression to expression and shows each value.
- **Error explanations** in plain English, using the program's real values — shown only when
  every sentence can be verified.
- **Lab test runner** with seeds, time limits, diffs and *Save Last Run as Test*.
- **Learning / Pro mode**, code intelligence (jedi, pyflakes), a package manager, Run in Terminal,
  light and dark mode.

## Requirements

macOS 14 (Sonoma) or later on Apple Silicon (arm64).

## Install

1. Download `EgePy-1.0-macOS-arm64.zip`, unzip it, move `EgePy.app` to Applications.
2. EgePy is not signed with an Apple Developer ID and not notarized, so the first launch needs
   your OK:
   - macOS 15 and later: open it once, then **System Settings → Privacy & Security → Open Anyway**.
   - macOS 14: Control-click the app → **Open** → **Open**.
   - Or in Terminal: `xattr -dr com.apple.quarantine /Applications/EgePy.app`

## Checksum

The SHA-256 of `EgePy-1.0-macOS-arm64.zip` is given on the release page; check it with
`shasum -a 256 EgePy-1.0-macOS-arm64.zip`.

## Known issues

- The editor's web process grows by about 130 KB per debug session (about 140 MB after 1,000
  sessions); quitting and reopening EgePy resets it. To be fixed in 1.1.
- A temporary slowdown of program output was seen once while the screen was locked; it could
  not be reproduced. Details in [docs/ROADMAP.md](https://github.com/mert-aydonat/EgePy/blob/main/docs/ROADMAP.md).

## License

MIT. Third-party components (CPython, Monaco, jedi, parso, pyflakes, pip) keep their own
licenses; see `THIRD_PARTY_LICENSES`, also inside the app in `EgePy.app/Contents/Resources/`.
