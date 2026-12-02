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

Sparkle is the one thing in the bundle that is not compiled here. Its
framework goes into `Contents/Frameworks` exactly as the pinned release ships
it, and the binary is given one search path, `@executable_path/../Frameworks`,
to find it. The framework and the four programs inside it (`Autoupdate`,
`Updater.app` and two XPC services) come signed ad hoc by Sparkle, each one,
so the script verifies them and signs only the app around them. If a later
Sparkle ships them signed some other way, the build stops.

### Releases

```sh
scripts/release.sh             # build, pack and check, into build/release
scripts/release.sh --publish   # then tag the commit and publish on GitHub
```

A release is the production app of one commit, zipped. The steps:

1. Set the version, `CFBundleShortVersionString` in `Resources/Info.plist`,
   and commit. It is a semantic version: `0.1.0-alpha`, `0.1.0-beta`,
   `0.1.0`, `0.1.1`. The tag will be `v<version>`.
2. Run `scripts/release.sh` and read what it made in `build/release`.
3. Push the commit, then run `scripts/release.sh --publish`.

The script stops if the version is not a semantic version (build metadata,
`+...`, is not taken), if there are uncommitted changes, if the tag exists, if
an earlier release's tag is not behind the commit, or if the clone is shallow.
It runs the production build with the reproducibility check, zips the app,
unpacks the zip again to check the app in it is the one that was built, and
writes `SHA256SUMS` (the zip's digest, which `scripts/install.sh` checks),
`manifest.txt`, `appcast.xml` and the release notes. `--publish` needs the
commit to be on `origin` and the GitHub CLI, `gh`, logged in. It publishes
every release as GitHub's latest and never as a pre-release, an `-alpha` too.

#### Versions and their order

There are two numbers. The version is for people: it is in the tag, the file
names, the About panel and the update window. The build number,
`CFBundleVersion`, is the count of commits up to the one released
(`git rev-list --count HEAD`), which `scripts/build-prod.sh` writes; it is in
the appcast as `sparkle:version`, and the updater goes by it alone. A copy is
offered a release when the release's build number is higher than its own.

So releases are ordered by their commits, not by their names. `0.1.0-alpha`,
`0.1.0-beta`, `0.1.0` and `0.1.1` update in that order because each is
released from a commit that has the one before behind it, and so has a higher
count; the script checks that for every `v*` tag. Nothing compares the names:
a release called `0.0.9` made after `0.1.0` would be offered as an update.

#### Updates and the signing key

Installed copies read
`https://github.com/Aguantadero-Labs/manija/releases/latest/download/appcast.xml`
(`SUFeedURL` in `Info.plist`), which GitHub serves from whichever release is
the latest. `appcast.xml` names that one release: its version, its build
number, and the zip's address, length and signature. The script writes it by
hand, so it is the same whenever it is made.

The app is signed ad hoc, which proves nothing about who made it, so what an
installed copy trusts is an EdDSA signature. The public key is `SUPublicEDKey`
in `Resources/Info.plist`. The private key is in the maintainer's login
keychain, as an item named "Private key for signing Sparkle updates" under
the account `ed25519`, where Sparkle's `generate_keys` put it. It is in no
file and not in this repository. The script signs the zip and then the appcast
with Sparkle's `sign_update`, which reads the key from the keychain; the app
refuses an update, and a feed, that the key did not sign. Before building, the
script checks that the keychain's key is the one `Info.plist` names.

Sparkle's tools are not installed anywhere. They come with the package, in
`.build/artifacts/sparkle/Sparkle/bin` once `swift package resolve` or a
build has run, at the version `Package.resolved` pins.

To back the key up, or to release from another Mac:

```sh
.build/artifacts/sparkle/Sparkle/bin/generate_keys -x manija-key   # writes the private key to a file
.build/artifacts/sparkle/Sparkle/bin/generate_keys -f manija-key   # on the other Mac: reads it into the keychain
.build/artifacts/sparkle/Sparkle/bin/generate_keys -p              # prints the public key; compare with Info.plist
```

The exported file is the private key itself. Keep it in a password manager or
on an encrypted disk, never in the repository, and delete the copy made for
moving it. It has not been backed up yet (see [gaps.md](gaps.md)).

If the key is lost, no installed copy can be updated again. Sparkle lets an
app change keys only when a Developer ID signature vouches for the new one,
and there is none. Every copy in use would refuse every later release, and
people would have to be told to download the app again; the new download
would carry a new key. If the key leaks, whoever has it and can also change
the release's files on GitHub can make installed copies take their app.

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
