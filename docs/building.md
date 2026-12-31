# Building Manija

Requirements:

- macOS 14 or later to run, on Apple silicon or Intel. It has only been built
  and run on macOS 27 on Apple silicon.
- A full Xcode with Swift 6.2 or later (Xcode 26 or later). The Command Line
  Tools alone are not enough: the SwiftUI macros the app uses (`@State`,
  `@Entry`) ship only with Xcode, so a plain `swift build` against the Command
  Line Tools fails with `external macro implementation type
  'SwiftUIMacros.StateMacro' could not be found`.
- Network access on the first build, to fetch the libghostty-spm package and
  its prebuilt `GhosttyKit.xcframework`, and Sparkle, the updater, which is
  prebuilt too.

There are two apps. The development app is the one to change and try; the
production app is the one to use.

To build the development app:

```sh
scripts/build-app.sh          # debug, into build/Manija.app
scripts/build-app.sh release
open build/Manija.app
```

The Makefile does the same:

```sh
make build            # debug; make build CONFIG=release for the optimized one
make build.dev        # debug
make build.release    # optimized; it publishes nothing
make run              # build, then open it; also run.dev and run.release
make help             # list the targets
```

`make run` opens the app with `open`, so a Manija Dev that is already running
is only brought to the front: quit it first to try the new build.

It is called Manija Dev, in its window, menus and sidebar too, and has its own bundle identifier
(`dev.manija.app.dev`), so its settings are its own and its state is in
`~/Library/Application Support/Manija Dev/`, which rebuilding leaves
alone. It can run beside the production app without touching that one's
windows. Only the app with the production bundle identifier reads or writes
`~/Library/Application Support/Manija/`; the bare binary from `swift run`
uses the development folder too.

The scripts use the Xcode that `DEVELOPER_DIR` names if it is set, else the one
`xcode-select -p` points at if that is a full Xcode, else the first Xcode that
Spotlight or `/Applications` knows of, and stops with a message if there is
none. The development app is built for the host architecture only. Both are
signed ad hoc.

The development app does not look for updates: the script takes the feed out
of its `Info.plist`, and without one the app starts no updater and shows
neither the menu item nor the switch in Settings. Sparkle's framework is in
its bundle all the same, because the binary does not start without it.

### The production app

```sh
scripts/build-prod.sh                       # into build/prod/Manija.app
scripts/build-prod.sh --install             # and copy it to /Applications
scripts/build-prod.sh --check-reproducible  # and build it twice, to compare
```

The production build is optimized, holds an Apple silicon and an Intel slice,
and carries no debug information, no local symbols and no path of the machine
that built it. It is built from scratch each time, with the dependencies
exactly as `Package.resolved` pins them, from the files git tracks plus new
ones that are not ignored.

It is reproducible on one machine: the same sources built with the same Xcode
give the same bundle, byte for byte, wherever the checkout is. Between two
machines it is not: paths that differ from one computer to the next shape
the binary, so GitHub's runner and the maintainer's Mac, with the same
Xcode, give binaries that differ. The runner's is the reference
([releasing.md](releasing.md#where-it-is-built)). The script ends by
printing a
SHA-256 for the bundle (the digest of `build/prod/manifest.txt`, which lists
every file with its own digest and permissions); two builds are the same when
that line is the same. To get there the script copies the sources to
`/private/tmp/manija-prod-build` and compiles them there, takes the build
number (the count of commits), the commit recorded in `Info.plist` under
`ManijaCommit`, and the dates of the files from the commit being built,
and signs without a timestamp. A different Xcode gives a different binary, so
the script prints the versions it used.

Before it finishes the script checks, and stops if any fails: that each slice
is there and needs the macOS version `Info.plist` and `Package.swift` both
name; that it has no debug information or debug symbols; that it loads nothing
but what comes with macOS and Sparkle's framework, and looks for that only in
its own bundle; that Sparkle's framework is the pinned one, untouched, with
each program in it signed; that `Info.plist` names an https feed and a public
key; that no path of the build machine is anywhere in the bundle; and that
the signature verifies. `--install` will not replace the
app in /Applications while it is running.

With changes not yet committed, the build is of the working tree and the
commit is recorded as `<commit>+changes`.

The bundle carries the licenses of what is compiled into it, in
`Contents/Resources/Licenses`: Manija's own with its `NOTICE`, and those of
Ghostty, libghostty-spm, DisplayLink and Sparkle, copied from the pinned
dependencies, and those of the two sources of the agents' marks, kept in
`Resources/Licenses`. [licensing.md](licensing.md) says when that list has to
grow.

Two things in the bundle are not compiled here. libghostty comes as
`GhosttyKit.xcframework`, a library the libghostty-spm package's maintainer
builds and the build links into the binary
([below](#taking-a-new-version-of-the-terminal-package)). Sparkle's
framework goes into `Contents/Frameworks` exactly as the pinned release ships
it, and the binary is given one search path, `@executable_path/../Frameworks`,
to find it. The framework and the four programs inside it (`Autoupdate`,
`Updater.app` and two XPC services) come signed ad hoc by Sparkle, each one,
so the script verifies them and signs only the app around them. If a later
Sparkle ships them signed some other way, the build stops.

### Taking a new version of the terminal package

`Package.swift` names one version of libghostty-spm exactly. The package
comes with libghostty already built, a new build most weeks, and nothing
here builds it again to compare: a new one is taken on purpose, not by
whatever `swift package update` finds.

1. Read what changed in the package since the version named, on
   [GitHub](https://github.com/Lakr233/libghostty-spm).
2. Write the new version in `Package.swift` and run
   `swift package update libghostty-spm`, which moves `Package.resolved`
   with it. Commit the two together.
3. Run the tests, then the app: `TerminalSession.rawSurface` reads a field
   the package does not make public ([gaps.md](gaps.md)). See that an
   agent's status shows, and that closing a terminal with a program in it
   still asks.

Sparkle is named from a version up, and `Package.resolved` holds the one in
use.

### Releases

A release is the production app of one commit, zipped, with the signed feed
the app's updater reads. Pushing a `v*` tag makes GitHub Actions build and
publish it:

```sh
scripts/release.sh             # build, pack and check, into build/release; signs nothing
scripts/release.sh --tag       # then tag the commit and push the tag
scripts/yank.sh <version>      # take a published release back
```

[releasing.md](releasing.md) has the steps, the version numbers, the signing
key and what taking a release back can and cannot do.

To compile without making the bundle:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build
```

The tests cover what needs no window: recognizing agents and reading their
screens, modes, resume (the command line it types, which is run through zsh,
bash, sh, dash, ksh, tcsh and fish, whichever are installed, and what a saved
record may run), telling a shell at its prompt from one running a command,
sub-agents, usage, the Git tab's parsing and that a repository's config runs
nothing, the paste preview, the saved state, the search's matching, order
and cancelling, and that the agent tables in the
code agree with [agent-support.md](agent-support.md) and the README:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

`Tests/ManijaTests/Benchmarks.swift` times what the app does twice a second for
every terminal, against the agent the tests are run from, if there is one. It
reads that agent's real folders and prints times only, and runs only when
asked. The same command runs `PointerBenchmarks`
(`Tests/ManijaTests/WrappedLinksTests.swift`): what a move of the pointer
over a terminal costs with Command held, on a terminal of libghostty's own
with no shell, in a window never shown:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer MANIJA_BENCH=1 swift test -c release --filter Benchmarks
```

`Tests/ManijaTests/AgentRowTests.swift` draws the Agents tab to pictures, to
look at a change to its rows without running the app: made-up agents, in a
panel 400, 340, 270 and 200 points wide, one PNG a theme
(`agents-<theme>.png`) in the folder named, which is made if it is not
there. `MANIJA_AGENTS_THEMES=cyan-dark,light` draws only those. Nothing is
shown on screen.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer MANIJA_AGENTS_PICTURE=/tmp/agents swift test --filter AgentRows
```

`swift scripts/make-icon.swift`, run from the repository root, regenerates
`Resources/AppIcon.icns` from `Resources/logo.svg`.
