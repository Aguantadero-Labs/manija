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
  its prebuilt `GhosttyKit.xcframework`.

There are two apps. The development app is the one to change and try; the
production app is the one to use.

To build the development app:

```sh
scripts/build-app.sh          # debug, into build/Manija.app
scripts/build-app.sh release
open build/Manija.app
```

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

It is reproducible: the same sources built with the same Xcode give the same
bundle, byte for byte, wherever the checkout is. The script ends by printing a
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
but what comes with macOS; that no path of the build machine is anywhere in
the bundle; and that the signature verifies. `--install` will not replace the
app in /Applications while it is running.

With changes not yet committed, the build is of the working tree and the
commit is recorded as `<commit>+changes`.

The bundle carries the licenses of what is compiled into it, in
`Contents/Resources/Licenses`: Manija's own with its `NOTICE`, and those of
Ghostty, libghostty-spm and DisplayLink, copied from the pinned dependencies.
[licensing.md](licensing.md) says when that list has to grow.

### Releases

```sh
scripts/release.sh             # build, pack and check, into build/release
scripts/release.sh --publish   # then tag the commit and publish on GitHub
```

A release is the production app of one commit, zipped. The version is
`CFBundleShortVersionString` in `Resources/Info.plist` and the tag is
`v<version>`; the script stops if there are uncommitted changes or that tag
exists. It runs the production build with the reproducibility check, zips the
app, unpacks the zip again to check the app in it is the one that was built,
and writes `SHA256SUMS` (the zip's digest, which `scripts/install.sh` checks),
`manifest.txt` and the release notes. `--publish` needs the commit to be on
`origin` and the GitHub CLI, `gh`, logged in.

To compile without making the bundle:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build
```

The tests cover what needs no window: recognizing agents and reading their
screens, modes, resume (the command line it types, which is run through zsh,
bash, sh and fish, whichever are installed, and what a saved record may run),
sub-agents, usage, the Git tab's parsing and that a repository's config runs
nothing, the paste preview, the saved state, and that the agent tables in the
code agree with [agent-support.md](agent-support.md) and the README:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

`Tests/ManijaTests/Benchmarks.swift` times what the app does twice a second for
every terminal, against the agent the tests are run from, if there is one. It
reads that agent's real folders and prints times only, and runs only when
asked:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer MANIJA_BENCH=1 swift test -c release --filter Benchmarks
```

`swift scripts/make-icon.swift`, run from the repository root, regenerates
`Resources/AppIcon.icns` from `Resources/logo.svg`.
