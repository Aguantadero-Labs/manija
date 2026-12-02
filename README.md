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
  <source media="(prefers-color-scheme: light)" srcset="site/img/hero-light.png">
  <img src="site/img/hero-dark.png" alt="A Manija window: three spaces in the sidebar, split terminals in the middle, and the Agents panel on the right listing Claude Code agents that are working, waiting and done, with their sub-agents and a usage card at the bottom">
</picture>

<p align="center"><a href="site/img/demo.mp4">Watch four agents at work in one window</a> (half a minute, at twice the speed)</p>

*Manija* is Spanish for "handle". In Argentinian slang it is two more things:

> ***Tener la manija***: to have the handle. To be the one in control.

> ***Estar manija***: to be "manija". To not be able to get enough of something.

A native macOS terminal for people who run many coding agents at once and
want to see, in one glance, which of them needs them.

## Why

- **Many projects at once.** A window per project, each with its own title
  and theme, or a space per project in one window, each with its own tabs
  and splits. Switch between them without losing where any of them was.
- **Several accounts of the same agent, side by side.** Run Claude Code
  under your work login in one terminal and your personal one in the next.
  Each keeps its own account through restarts, and the usage card shows
  every account's limits.
- **Many windows, one saved state.** Every window keeps its own spaces, tabs,
  splits, theme and panels. All of them come back as they were at the next
  launch.
- **Agents at a glance.** Every agent in the window with its status, its mode
  and its sub-agents, the ones that need you on top.
- **Agents come back too.** After a restart a conversation resumes in its
  terminal, under the account it was using.
- **Plan usage per account.** How much of the session and weekly limits is
  used, and when each resets.
- **Processes and Git beside the terminal.** What is running in the window,
  and the state of the repository in front.
- **Themes switch on the fly.** Per window, terminals included, with nothing
  to restart.
- **Nothing pasted behind your back.** A confirmation before a paste that
  could run commands. Programs cannot read the clipboard.

## Agents

<img src="site/img/agents.png" width="478" alt="The Agents tab: four Claude Code agents, one waiting for you, two done and one working, each row led by what the agent is doing, with its folder and badges for its space, the agent and its mode (manual, plan, auto), and two running sub-agents listed under the one that is working">

The Agents tab lists every coding agent in the window, sorted by who needs
you: failed, asking, done, working, idle. Each row leads with what the agent
is doing, the title it gives its terminal, and its status; under that its
folder, and badges for its space, which agent it is and its mode, in its own
words: plan, manual, auto. Under a
Claude Code agent are the sub-agents it has running; click one and Claude Code
shows it in its terminal.

Close the app with agents running and open it again: each one gets its
conversation back, under the account it was using, however it was started.
[How resume works](docs/agent-resume.md).

## Usage

<img src="site/img/usage.png" width="476" alt="The usage card: for each account, bars for the Session and Weekly limits with the percent used and the time each resets">

A card at the bottom of the Agents tab shows, for each account the window's
agents run under, how much of the plan's session and weekly limits is used and
when each resets. Ten agents on two logins are two accounts. Claude Code and
Codex for now; a switch in Settings turns it off.

## Processes and Git

![A Manija window with the Processes tab open in the right panel, listing the programs running in the window's terminals with their command lines and how long each has run](site/img/processes.png)

The Processes tab lists every other program running in one of the window's
terminals, with its command line and how long it has run. A click goes to the
terminal.

![A Manija window with the Git tab open in the right panel: the branch, and the staged and changed files with the lines added and removed in each](site/img/git.png)

The Git tab shows the repository of the terminal in front: branch, ahead and
behind, staged and changed files with their line counts. A file opens to its
diff in place. It only reads.

## Windows and themes

![Several Manija windows overlapping, each one in a different theme](site/img/windows.png)

Open as many windows as you like. A window holds spaces, a space holds tabs,
and a tab holds one terminal or up to four. Each window has its own title and
its own theme, so two projects look different side by side.

![A grid of Manija's themes: dark, light, and a dark and a light variant of Blue, Purple, Orange, Red, Green, Brown and Yellow](site/img/themes.png)

Dark, light, and a dark and a light variant of seven colors. Pick another from
the View menu and the window changes at once.

## Supported agents

Thirteen agents are recognized, each with a status icon on its terminal:
Claude Code, Codex, Gemini CLI, OpenCode, Amp, Cursor Agent, Copilot CLI,
Aider, Droid, Qwen Code, Goose, Crush and Pi.

| | |
| --- | --- |
| Mode | Claude Code, Codex, OpenCode, Pi |
| Sub-agents | Claude Code |
| Resume | Claude Code, Codex, Pi, OpenCode, Cursor Agent |
| Usage | Claude Code, Codex |

The table agent by agent, and what has not been verified, is in
[docs/agent-support.md](docs/agent-support.md).

## Install

Manija needs macOS 14 or later, on Apple silicon or Intel.

**Download it** from the
[latest release](https://github.com/Aguantadero-Labs/manija/releases/latest),
unzip it and move Manija to Applications. The app is not notarized by Apple,
so macOS will not open a downloaded copy until you allow it:
[the first-open steps](docs/installing.md).

**Or install it from a terminal**, which skips those steps:

```sh
curl -fsSL https://raw.githubusercontent.com/Aguantadero-Labs/manija/main/scripts/install.sh | sh
```

**Or build it yourself**, which needs Xcode: `scripts/build-prod.sh --install`.
The build is reproducible, so a download can be checked against the source.
[Building](docs/building.md).

## Documentation

- [What Manija does](docs/features.md): everything that is in the code today.
- [Installing](docs/installing.md): the three ways, and opening it the first time.
- [Building](docs/building.md): the development app, the production app and releases.
- [Agent support](docs/agent-support.md): what each agent gets, and where it is read from.
- [Agent resume](docs/agent-resume.md): how conversations come back after a restart.
- [Licensing](docs/licensing.md): what the license asks of the repository, and its upkeep.
- [Gaps and decisions](docs/gaps.md): what is missing or unverified, and why things are the way they are.

## Acknowledgements

- [Herdr](https://github.com/herdrdev/herdr) is the inspiration: the idea of
  one place to run and watch many coding agents is theirs. Manija shares none
  of its code.
- [Ghostty](https://github.com/ghostty-org/ghostty) is the terminal: every
  pane is a libghostty surface, through
  [libghostty-spm](https://github.com/Lakr233/libghostty-spm).

## License

[Apache License 2.0](LICENSE): do anything you like with it, as long as the
license and the [NOTICE](NOTICE) stay with every copy and fork, and a fork
says which files it changed. No warranty of any kind. The libraries it is
built on keep their own licenses.

The license covers the code, not the name. "Manija" and the door knob logo are
not licensed with it: a fork or a product built on Manija needs its own name
and logo, and may say it is based on Manija.
