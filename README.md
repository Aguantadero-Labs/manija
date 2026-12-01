# Manijarness

Manijarness is a native macOS terminal app. A window holds spaces, a space
holds tabs, and a tab holds one terminal or up to four, split once across and
once down. The terminals are [libghostty](https://github.com/ghostty-org/ghostty)
surfaces, through the [libghostty-spm](https://github.com/Lakr233/libghostty-spm)
package.

What is in the code today:

- A resizable sidebar that lists each space and its terminals. Spaces
  can be reordered by dragging, renamed, and given an emoji.
- A theme per window: dark, light, and a dark and a light variant of seven
  colors.
- Windows, spaces, tab layouts, themes and each terminal's folder are saved
  to `~/Library/Application Support/Manijarness/state.json` when the app goes to the
  background and when it quits, and reopened at launch. A restored terminal is
  a new shell in the old folder; its screen and running program do not come
  back. A state file that cannot be read is copied to `state.unreadable.json`
  beside it before it is replaced.
- A warning before closing a window, and before closing a terminal, tab or
  space that has a program running.
- A status icon on a terminal that is running a coding agent (Claude Code,
  Codex, Gemini CLI and others listed in `Sources/Manijarness/Agents.swift`), read
  from the process and from what its screen shows.
- A confirmation before a paste that could run commands, and before a program
  replaces the clipboard. Programs cannot read the clipboard.

## Building

Requirements:

- macOS 14 or later to run. It has only been built and run on macOS 27 on
  Apple silicon.
- A full Xcode with Swift 6.2 or later (Xcode 26 or later). The Command Line
  Tools alone are not enough: the SwiftUI macros the app uses (`@State`,
  `@Entry`) ship only with Xcode, so a plain `swift build` against the Command
  Line Tools fails with `external macro implementation type
  'SwiftUIMacros.StateMacro' could not be found`.
- Network access on the first build, to fetch the libghostty-spm package and
  its prebuilt `GhosttyKit.xcframework`.

To build the app bundle:

```sh
scripts/build-app.sh          # debug, into build/Manijarness.app
scripts/build-app.sh release
open build/Manijarness.app
```

The script uses the Xcode that `DEVELOPER_DIR` names if it is set, else the one
`xcode-select -p` points at if that is a full Xcode, else the first Xcode that
Spotlight or `/Applications` knows of, and stops with a message if there is
none. It builds for the host architecture only and signs the bundle ad hoc.

To compile without making the bundle:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build
```

There is no test target yet; `swift test` reports `no tests found`.

`swift scripts/make-icon.swift`, run from the repository root, regenerates
`Resources/AppIcon.icns` from `Resources/logo.svg`, which is also the logo the
sidebar shows.

## Known issues and limitations

### Quitting does not warn about running programs

Closing a window always asks, and closing a terminal, tab or space asks
when a program is running in it. Quit (Cmd+Q) asks nothing: every shell and
every program in every window ends at once. This affects anyone who presses
Cmd+Q, which sits next to Cmd+W, with work running. Suggested fix: implement
`applicationShouldTerminate` in `Sources/Manijarness/main.swift` and ask when any
terminal's `runningProgram` is not nil, as `confirmClosing` does.

### The close warnings depend on a private field of the terminal package

`TerminalSession.rawSurface` in `Sources/Manijarness/Model.swift` reads the
`surface` property of the package's `TerminalSurface` class by reflection
(`Mirror`), because the package does not expose it. `Package.swift` accepts any
libghostty-spm release from 2.2.0 up, and that package releases often. If a
release renames or restructures the field, the lookup returns nil without any
error; then no terminal is ever reported as having a program running, so the
close warnings stop appearing and the agent status icons disappear.
`Package.resolved` pins the revision for now, so this happens only after a
`swift package update`. Suggested fix: pin the package with `exact:`, and move
to its public API where there is one (`TerminalView.foregroundPid` gives the
foreground process); ask upstream for a public accessor for the rest, or at
least assert when the lookup fails while `state.surface` is set.

### Tab and split shortcuts cannot be typed on many keyboard layouts

Next Tab and Previous Tab are bound to Cmd+} and Cmd+{, and Next Split and
Previous Split to Cmd+] and Cmd+[ (`makeMenu` in `Sources/Manijarness/main.swift`).
On layouts where the brackets and braces need Option, such as Spanish and
German ISO keyboards, those combinations cannot be pressed, and the four
commands are reachable only from the View menu. This has not been tried on such
a keyboard; it follows from how AppKit matches key equivalents. Suggested fix:
add shortcuts that do not depend on the layout, such as Ctrl+Tab and
Ctrl+Shift+Tab for tabs and Cmd+Option+arrows for splits.

### fish, and the bash that ships with macOS, get a warning on every close and lose their folder

Whether a terminal "has a program running", and which folder its shell is in,
both come from the shell integration that libghostty-spm bundles. That covers
zsh and bash 4 or later only. In fish, in `/bin/bash` 3.2, and in any other
shell, the terminal always counts as busy, so every close asks ("“fish” is
still running in it"), and the folder is not reported, so new tabs, splits and
restored terminals open in the folder the terminal started in rather than where
the shell has moved to. A shell that reports its folder itself (OSC 7) keeps
the folder part. Suggested fix: when the foreground process is the shell that
the terminal started, treat it as idle; for bash 3.2, source the bundled
`ghostty.bash` from `.bashrc`.

### Not verified

- **macOS 14, 15 and 26.** The deployment target is macOS 14 and the compiler
  finds no API newer than that, but the app has only been run on macOS 27.
  `MainWindow.placeTrafficLights` in `Sources/Manijarness/main.swift` moves the
  window buttons by resizing AppKit's private title bar container view, which
  is laid out differently from one macOS version to the next; that is the first
  place to look if the buttons are misplaced or clipped on another version.
- **Intel Macs.** The prebuilt terminal library has an x86_64 slice, but the
  app has never been built or run on one.
- **Release builds.** `scripts/build-app.sh release` compiles, but only debug
  builds have been run.
- **Changes made without running the app.** The following compile but were not
  exercised in a running app: the paste and clipboard confirmation sheet;
  hiding the terminals of tabs that are not showing (so they take no drops or
  pointer events) and the focus hand-over that goes with it; the custom drag
  type for reordering spaces and the reset of a drag dropped outside the
  sidebar; and the privacy descriptions in `Info.plist`. If dragging a
  space no longer reorders the list, the drag type
  (`SpaceDragItem` in `Sources/Manijarness/Views.swift`) is the place to look.
