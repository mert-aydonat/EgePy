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
   - **macOS 15 and later:**
     1. Double-click EgePy. In the warning dialog, click **Done**, *not* **Move to Trash**.
        (Clicking Done closes the dialog without opening the app; that is expected.)
     2. Right after that, open **System Settings → Privacy & Security**, scroll to the bottom
        (the "Security" section) and click **Open Anyway** next to the message about EgePy.
     3. Enter your Mac password and click **Open Anyway** again. EgePy opens; later launches
        are normal.

     The **Open Anyway** button stays visible for about an hour after the attempt; if you don't
     see it, repeat step 1.
   - **macOS 14:** Control-click the app → **Open** → **Open**.
   - **Or in Terminal:** `xattr -dr com.apple.quarantine /Applications/EgePy.app`. Tip: type
     `xattr -dr com.apple.quarantine ` (with a space at the end) and drag `EgePy.app` from
     Finder into the Terminal window — its path is typed for you.

## Checksum

The SHA-256 of `EgePy-1.0-macOS-arm64.zip` is given on the release page; check it with
`shasum -a 256 EgePy-1.0-macOS-arm64.zip`.

## Known issues

- The editor's web process grows by about 130 KB per debug session (about 140 MB after 1,000
  sessions); quitting and reopening EgePy resets it. To be fixed in 1.1.
- A temporary slowdown of program output was seen once while the screen was locked; it could
  not be reproduced.

Details and plans: [roadmap](https://github.com/mert-aydonat/EgePy/blob/main/docs/ROADMAP.md). All changes: [changelog](https://github.com/mert-aydonat/EgePy/blob/main/CHANGELOG.md).
How v1.0 was built and tested: [development log](https://github.com/mert-aydonat/EgePy/blob/main/docs/DEVELOPMENT_LOG.md).

## License

MIT. Third-party components (CPython, Monaco, jedi, parso, pyflakes, pip) keep their own
licenses; see `THIRD_PARTY_LICENSES`, also inside the app in `EgePy.app/Contents/Resources/`.
