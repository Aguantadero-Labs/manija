# Manija

A terminal and agent manager for the gunslinger engineer.
Herdr-inspired, [libghostty](https://github.com/ghostty-org/ghostty)-powered.

*Manija* is Spanish for "handle": you are the one in control. And to *be
manija* is to not be able to get enough of something.

## What sets it apart

- **Many windows, one saved state.** Open as many windows as you like. Each
  keeps its own spaces, tabs, splits, theme and panels, and all of them are
  saved together and come back as they were at the next launch, coding agents
  included.
- **Themes switch on the fly.** Pick another theme from the View menu and the
  window changes at once, terminals included, with nothing to restart. Each
  window has its own, so two projects can look different side by side.

## What it is

Manija is a native macOS terminal app. A window holds spaces, a space
holds tabs, and a tab holds one terminal or up to four, split once across and
once down. The terminals are libghostty surfaces, through the
[libghostty-spm](https://github.com/Lakr233/libghostty-spm) package.

What is in the code today:

- A resizable sidebar that lists each space and its terminals, shown unless
  hidden (the button at the start of the tab bar, or View > Hide Sidebar, ⌃⌘S). Spaces
  can be reordered by dragging, renamed, and given an emoji.
- A right panel per window, hidden until asked for (the button at the end of
  the tab bar, or View > Show Right Panel, ⌥⌘B). Its Agents tab lists every
  agent in the window with its status, folder and space, the ones that need
  you first: failed, asking, done, working, idle, the latest to change on top
  of each. The order holds still while
  the pointer is over the list. Under a Claude Code agent are the sub-agents it
  has running; a click on one has Claude Code show it in its terminal, and a
  click on the agent brings its main conversation back. Its Processes tab
  lists every other program running in the foreground of one of the window's
  terminals (not a shell at its prompt), with its command line and how long it
  has run. A click on either goes to the terminal. Its Git tab shows
  the repository of the terminal in front: branch, ahead and behind, and the
  staged and changed files with their line counts; a file opens to its diff
  in place. It reads these from the `git` command every few seconds while
  showing, and changes nothing. Whether it is shown, and its width, are saved with the window.
- A title per window: double-click the name at the top of the sidebar, or
  choose Window > Rename Window, to call a window something other than the
  app's name. It is saved with the window; emptying it brings the app's name
  back.
- A theme per window: dark, light, and a dark and a light variant of seven
  colors.
- Windows, spaces, tab layouts, themes and each terminal's folder are saved
  to `~/Library/Application Support/Manija/state.json` when the app goes to the
  background and when it quits, and reopened at launch. A restored terminal is
  a new shell in the old folder; its screen and running program do not come
  back, except a coding agent (next). A state file that cannot be read is copied to `state.unreadable.json`
  beside it before it is replaced.
- A warning before closing a window, and before closing a terminal, tab or
  space that has a program running.
- A status icon on a terminal that is running a coding agent (Claude Code,
  Codex, Gemini CLI and others listed in `Sources/Manija/Agents.swift`), read
  from the process and from what its screen shows.
- The agent's mode beside its name in the Agents tab, in the agent's own
  words: Claude Code's permission mode (manual, accept edits, plan, auto,
  bypass permissions), OpenCode's agent (build, plan, with "auto" when it
  accepts permissions by itself), Codex's plan mode and the approval options
  it was started with, and Pi's plan mode when its extension is loaded. Each
  agent's rules are an entry in `ModeSpec.all` (`Sources/Manija/Modes.swift`);
  an agent without one shows no mode.
- A usage card at the bottom of the Agents tab: for each account the window's
  agents run under (ten agents on two logins are two accounts), how much of
  the plan's session and weekly limits is used and when each resets. It folds
  to one line with each account's session figure. Claude Code and Codex for
  now. It is read once for the whole app, every two minutes while a card is on
  screen. Settings (⌘,) has a switch, on by default; off, the card is gone and
  nothing is read.
- Agent resume: a terminal that was running Claude Code, Codex, Pi, OpenCode
  or Cursor Agent when state
  was saved gets its conversation back at launch, under the account it was
  using. See [Agent resume](#agent-resume).
- A confirmation before a paste that could run commands. Programs cannot read
  the clipboard; they can replace it, and Settings (⌘,) has a switch, off by
  default, to be asked first each time one does.

## Installing

Manija needs macOS 14 or later, on Apple silicon or Intel. There are three
ways to get it. The app is not notarized by Apple (there is no paid developer
account behind it), which is why the first one takes extra steps.

**Download it.** Get `Manija-<version>.zip` from the
[latest release](https://github.com/Aguantadero-Labs/manija/releases/latest), unzip it
and move Manija to Applications. The first time, macOS will not open it:

1. Open Manija. macOS says it could not verify the app; choose **Done**.
2. Open **System Settings > Privacy & Security**, scroll to **Security** and
   choose **Open Anyway** next to the line about Manija.
3. Confirm with your password or Touch ID. It opens normally from then on.

**Or install it from a terminal:**

```sh
curl -fsSL https://raw.githubusercontent.com/Aguantadero-Labs/manija/main/scripts/install.sh | sh
```

This downloads the same zip, checks it and puts the app in /Applications,
replacing the one there. What `curl` downloads is not marked as downloaded, so
macOS does not hold it back; that also means macOS checks nothing, and you are
trusting this repository. The script is
[short](scripts/install.sh). Run it again to update.

**Or build it**, which needs Xcode: `scripts/build-prod.sh --install`, as
described [below](#the-production-app). An app built on the Mac it runs on is
never held back.

To check a download against the source, build its tag with the Xcode the
release notes name: `scripts/build-prod.sh` ends with a `sha256` line, and the
release notes carry the same one when the two apps are the same, byte for
byte.

## Building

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
`Contents/Resources/Licenses`: Manija's own and those of Ghostty,
libghostty-spm and DisplayLink, copied from the pinned dependencies.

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

There is no test target yet; `swift test` reports `no tests found`.

`swift scripts/make-icon.swift`, run from the repository root, regenerates
`Resources/AppIcon.icns` from `Resources/logo.svg`, which is also the logo the
sidebar shows.

## What each agent gets

Recognition and status cover every agent in the list; mode, sub-agents, resume
and usage each cover some. [docs/agent-support.md](docs/agent-support.md) has
the table, agent by agent, and where each is read from.

## Agent resume

When state is saved, each terminal's foreground process is checked. If it is
an agent with an entry in `ResumeSpec.all` (`Sources/Manija/Resume.swift`),
`AgentResume.captureAll` reads from the live process:

- its session (below);
- its command and the options worth passing again (model, permission mode,
  settings, added folders and the like). A prompt given on the command line is
  dropped, so it is not sent twice;
- its folder;
- the environment that selects its account: the agent's own config variable,
  `HOME` when it is not the user's own, and the agent's other variables that
  the app does not itself have.

At launch the restored terminal starts its shell as usual and, once the prompt
is up, the command is typed into it, for example:

```sh
env CLAUDE_CONFIG_DIR=/Users/me/.claude-work claude --model opus --resume <id>
```

So several accounts of the same agent each come back under their own, however
they were started: an alias, a wrapper script, an exported variable.

Which agents are resumed, each one's account variable, how its session is
found and the command that resumes it are in the table in
[docs/agent-support.md](docs/agent-support.md#resume).

A session named on the command line (`--resume <id>`, `codex resume <id>`) is
used when the agent does not say otherwise.

Pi, OpenCode and Cursor Agent do not record which process is in which
session, so theirs is matched: among the sessions for the process's folder and
account, the first one made since the process started, else the one touched
last. The process started last chooses first and no session is given to two
terminals, so two of the same agent in one folder each get their own.

Adding an agent is one more `ResumeSpec`: where its sessions are, how to find
the running one, which options to keep, and the words that resume it.

Its limits are listed in [GAPS.md](GAPS.md#agent-resume).

File > Resume Agents on Launch turns it off.

## Known gaps and decisions

What is known to be missing, wrong or unverified, and the choices behind how
things work, are kept in one place: [GAPS.md](GAPS.md).

## License

[MIT](LICENSE): do anything you like with it, as long as the copyright notice
and the license stay with every copy and fork. No warranty of any kind. The
libraries it is built on keep their own licenses.
