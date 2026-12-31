<p align="center">
  <img src="Resources/logo.svg" width="96" height="96" alt="Manija's logo: a round brass door knob">
</p>

<h1 align="center">Manija</h1>

<p align="center">
  <b>A terminal and agent manager for the software gunslinger.</b>
</p>

<p align="center">
  <a href="https://github.com/Aguantadero-Labs/manija/releases/latest"><b>Download</b></a>
  ·
  <a href="https://manija.sh/">Website</a>
  ·
  <a href="docs/README.md">Documentation</a>
</p>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="https://manija.sh/img/hero-light.png">
  <img src="https://manija.sh/img/hero-dark.png" alt="A Manija window: three spaces in the sidebar, split terminals in the middle, and the Agents panel on the right listing Claude Code agents that are working, waiting and done, with sub-agents, a command one left running in the background, and a usage card at the bottom">
</picture>

<p align="center"><a href="https://manija.sh/img/demo.mp4">Watch four agents at work in one window</a> (half a minute, at twice the speed)</p>

*Manija* is Spanish for "handle". In Argentinian slang it means two more things:

> ***Tener la manija***: to have the handle. To be the one in control.

> ***Estar manija***: to be "manija". To not get enough of something.

A native macOS terminal for people who run lots of coding agents at once and
want to know at a glance which one needs them.

## What sets it apart

- **Many projects at once.** Give each project its own window, with its own
  title and theme, or its own space in one window, with its own tabs and
  splits. Jump between them and each one stays where you left it.
- **Several accounts of the same agent.** Claude Code on your
  work login in one terminal, your personal one in the next. Each stays on
  its own account across restarts, and the usage card shows the limits of
  all of them.
- **Gunslinger friendly.** Built for juggling many projects, accounts, agent
  subscriptions and API keys at once, without mixing them up.
- **Just a terminal.** Your shell runs as it is: no wrapper, no harness, no
  agent manager, nothing in between, nothing rewritten. Agents get no hooks or
  shims either; Manija reads their state from the outside. The only addition
  is Ghostty's standard shell integration for zsh and bash, so it knows when
  the prompt is back.
- **Terminals you can tell apart.** Give each window its own theme and title,
  and group terminals into spaces with an emoji each. Swap themes on the fly,
  terminals included.
- **Nothing phones home.** No account, no sign-in, no telemetry. The app
  asks the internet two things: your Claude plan's usage, for the usage
  card, and whether there is a new version. Each has a switch in Settings,
  and with both off it asks nothing at all.

## Agents

<img src="https://manija.sh/img/agents.png" width="478" alt="The Agents tab: four Claude Code agents, one waiting for you, one done and two working, each in a row of two lines: what it is doing and its state, then its space, its model and effort (&quot;Haiku 5.5 · medium&quot;) and its mode (manual, auto, plan). The selected one also shows its folder, the one done has a test runner it left running in the background, and one of the two working lists its sub-agents">

The Agents tab lists every coding agent in the window, sorted by who needs
you most: failed, asking, done, working, in background, idle. Each row shows what the agent
is up to and its status, then its space and, after the agent's mark, the
model it answers with, its effort ("Opus 5.5 · high") and its mode (plan,
manual, auto). The row in front adds its folder: click the folder's icon to
open it in Finder, or hold Option, which turns it into a terminal icon, and
click for a new terminal there, beside the one you're in. Sub-agents show up
under their parent; click
one and Claude Code, Codex or OpenCode opens it in its terminal. What Claude
Code or Codex left running in the background, a monitor or a command, is
listed there too: while one runs, the agent is "in background" rather than
idle, and quitting asks first.

Quit with agents running and open the app again: each one picks up its
conversation, on the same account, however you started it.
[How resume works](docs/agent-resume.md), and
[eight agents coming back after a restart](https://manija.sh/img/restart.mp4) (ten
seconds, in real time but for a second of the app starting).

## Usage

<img src="https://manija.sh/img/usage.png" width="472" alt="The usage card with three accounts: Claude Code on a personal and on a work login, and Codex, each with bars for its Session and Weekly limits, the percent used and when each resets">

A card at the bottom of the Agents tab shows how much of each account's
session and weekly limits you've used, and when they reset, and any paid
credits it is spending beyond its plan. Ten agents on two logins count as two
accounts. Claude Code and Codex for now; you can turn it
off in Settings.

## Windows and themes

![Several Manija windows overlapping, each one in a different theme](https://manija.sh/img/windows.png)

Open as many windows as you like. Windows hold spaces, spaces hold tabs, and
a tab splits into up to four terminals. Every window keeps its own layout,
title, theme and panels, and comes back as you left it. A space moves to
another window, or to a new one of its own, from its menu or by dragging it
there: whatever runs in it keeps running.

![A grid of Manija's themes: Dark, Light, and a dark and a light variant of Grey, Ash, Blue, Purple, Orange, Red, Green, Brown, Yellow, Pink and Cyan](https://manija.sh/img/themes.png)

Dark, light, and a dark and light version of grey, ash and nine colors. Pick one from the
palette at the top of the sidebar, or the View menu, and the window switches
instantly.

## Search

![A Manija window with the search open over it: the query "in" matches spaces, an agent and a terminal in this window, then windows, spaces and a terminal of two other windows, each marked in its window's color](https://manija.sh/img/search.png)

Press ⌘P and type a few letters to jump to any window, space, terminal or
agent, in any window. The ones in front of you come first; the rest carry
their window's color. Return takes you there. It looks only at the names and
titles Manija already shows, never at your agents' sessions or what's on a
terminal's screen. It runs a few actions too: type "new" or "split" for a
new window, space, terminal or split, or a color or "switch theme" to change
the window's theme.

## Processes, Outputs and Git

![A Manija window with the Processes tab open in the right panel, listing the programs running in the window's terminals with their command lines and how long each has run](https://manija.sh/img/processes.png)

The Processes tab lists everything else running in the window's terminals,
with its command line and how long it's been going. Click one to jump to its
terminal.

![A Manija window with the Outputs tab open in the right panel: two pull requests, an artifact, the two files the agent named in its answer, three links it fetched or named, and a Code line saying it changed three files in the storefront repository](https://manija.sh/img/outputs.png)

The Outputs tab shows what the agent in the terminal you're in has made and
pointed at: pull requests, published artifacts, files and folders it named
in its answers (a PDF its script made, say), changed files, links, and files
it read. Code it changed in your repo is left to the Git tab, but docs,
images and reports stay. Click a link to open it, a file to open it, or the
folder button to show it in Finder (Option-click it for a terminal in that
folder). Click a heading to fold its section.
Claude Code for now.

A Markdown or text file the agent wrote opens beside its terminal, drawn as
a page in the window's theme, and follows the file as the agent keeps
writing it. Click it in Outputs, or Command-click its path in a terminal.

![A Manija window with the Git tab open in the right panel: the branch discount-codes, two pull requests on GitHub, a staged file and six changed files, one of them opened to its diff](https://manija.sh/img/git.png)

The Git tab shows the repo of the terminal you're in: branch, ahead and
behind, staged and changed files with line counts. Click a file to see its
diff. If the agent there changed other repos too, pick them from the
header. The folder button on hover opens the repo in Finder, or with Option
held a terminal in it. Pull requests
the agent opened or mentioned for that repo show under the header. It's
read-only.

## And the terminal itself

- **libghostty inside.** Every terminal runs on libghostty, inside a native
  macOS app.
- **Find what scrolled by.** ⌘F searches a terminal's screen and scrollback
  as you type, marks every match and counts them. Return goes up through
  them, ⇧Return back down. In a file open in the viewer it searches the file,
  from the top down.
- **Nothing pasted behind your back.** Manija asks before a paste that could
  run commands. Programs can't read your clipboard, and a setting makes them
  ask before changing it.
- **Links that open, never run.** Command-click a link or a path, also one
  an agent broke over rows: web addresses open in the browser, files in the
  viewer or the app that shows them. A script opens as text, and anything that would run is only shown in
  Finder.
- **No lost work by accident.** Manija warns you before closing a window, and
  before closing a terminal, tab or space with something still running.

## Supported agents

Manija recognizes thirteen agents and shows each one's status on its
terminal: Claude Code, Codex, Gemini CLI, OpenCode, Amp, Cursor Agent,
Copilot CLI, Aider, Droid, Qwen Code, Goose, Crush and Pi.

| Feature | Agents |
| --- | --- |
| Mode | Claude Code, Codex, OpenCode, Pi |
| Model | Claude Code, Codex, Pi, OpenCode |
| Sub-agents | Claude Code, Codex, OpenCode, Pi |
| Background tasks | Claude Code, Codex |
| Resume | Claude Code, Codex, Pi, OpenCode, Cursor Agent |
| Usage | Claude Code, Codex |
| Outputs | Claude Code |

[docs/agent-support.md](docs/agent-support.md) has the full table, agent by
agent, and what hasn't been seen in the app yet.

## Install

Manija runs on macOS 14 or later, on Apple silicon or Intel.

**Download it** from the
[latest release](https://github.com/Aguantadero-Labs/manija/releases/latest),
unzip it and drag Manija to Applications. It isn't notarized by Apple, so
macOS blocks it the first time until you allow it:
[the first-open steps](docs/installing.md).

**Or install it from a terminal**, which skips those steps:

```sh
curl --proto '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/Aguantadero-Labs/manija/main/scripts/install.sh | sh
```

**Or with [Homebrew](https://brew.sh)**, which skips them too:

```sh
brew install aguantadero-labs/tap/manija
```

**Or build it yourself** with Xcode: `scripts/build-prod.sh --install`.
Every release is built by GitHub Actions from its tag and lists every file of
the app with its digest.
[Building](docs/building.md).

## Documentation

- [What Manija does](docs/features.md): everything it does today.
- [Installing](docs/installing.md): the ways to get it, and opening it the first time.
- [Building](docs/building.md): the development app and the production app.
- [Releasing](docs/releasing.md): how a version is released, numbered and taken back.
- [Agent support](docs/agent-support.md): what each agent gets, and where it is read from.
- [Agent resume](docs/agent-resume.md): how conversations come back after a restart.
- [Licensing](docs/licensing.md): what the license asks of this repo, and keeping it that way.
- [Gaps and decisions](docs/gaps.md): what's missing or unverified, and why things are how they are.

## Acknowledgements

- [Herdr](https://github.com/herdrdev/herdr) inspired it: one place to run
  and watch many coding agents was their idea. Manija shares none of its code.
- [Ghostty](https://github.com/ghostty-org/ghostty) is the terminal
  underneath: every pane is a libghostty surface, via
  [libghostty-spm](https://github.com/Lakr233/libghostty-spm).

## License

[Apache License 2.0](LICENSE): do anything you like with it, as long as the
license and the [NOTICE](NOTICE) stay with every copy and fork, and a fork
says which files it changed. No warranty of any kind. The libraries it is
built on keep their own licenses.

The license covers the code, not the name. "Manija" and the door knob logo are
not licensed with it: a fork or a product built on Manija needs its own name
and logo, and may say it is based on Manija.
