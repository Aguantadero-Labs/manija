# What is new in each version

The newest first. `scripts/release.sh` takes the list under a version's
heading for the release notes and for the update window, so each item is one
line of plain text. [docs/releasing.md](docs/releasing.md) says when it is
written.

## 0.1.7-alpha

- Command-click a link in a terminal to open it: web and mail addresses open in the browser or the mail app, and files and folders open too. Only kinds that are read open in their app; a script opens as text, and anything that would run is only shown in Finder.
- Open in Outputs and the viewer's Open in its own app follow the same rule, so a file an agent named never starts a program.
- Outputs lists a file by when it last changed on disk, when that is later than when the agent last named it, so a file a script or you changed since moves to the top.
- Windows open again on the desktop they were on at the last quit. In 0.1.6-alpha they all stayed on the desktop in front.

## 0.1.6-alpha

- Markdown and plain text files open in a viewer beside the terminal, drawn as a page in the window's theme and kept up to date as an agent writes them. Click one in Outputs, or Command-click its path in a terminal.
- In the viewer, a page shows pictures that are files on this computer, links to its headings scroll to them, code blocks have a copy button, and ⌘+, ⌘- and ⌘0 size the letters.
- Dark and Light are now black and white with subtle greys, and there are new Grey and Ash themes. Light color themes take stronger color.
- The Theme menu shows the themes as two rows of swatches, dark and light, with the name of the one under the pointer.
- Search (⌘P) runs actions: new window, space, terminal or split, and switching the theme.
- Open in its own app picks the app by the file's extension, so a script opens in an editor instead of running.

## 0.1.5-alpha

- Each agent in the Agents tab shows the model it answers with and its effort as a badge, such as "Opus 5.5 · high", with fast or ultracode after them when on. For Claude Code, Codex, Pi and OpenCode.
- An agent started by a launcher, a script or a pipeline, such as ollama launch pi or npx codex, is recognized as an agent.
- With shells that do not mark their prompt, such as macOS's bash, sh, dash, ksh and tcsh, closing a terminal at its prompt no longer asks about a running program, and a new tab opens in the terminal's folder.
- Elvish, PowerShell and xonsh as the login shell are read correctly, and a shell busy with a builtin such as read counts as busy.
- The line that resumes an agent after a restart works in tcsh and fish, and fish no longer keeps it in its history.
- Agents at work and windows out of sight take less of the computer: less CPU with many agents, and changing titles no longer make the terminal skip frames.

## 0.1.4-alpha

- The right panel opens wide enough for its four tabs; made narrower, the tabs shrink to icons and counts instead of scrolling out of sight.
- The Git and Outputs tabs leave out pull requests that are already merged.
- In Outputs, a link with an address made of ids is shown by its title.
- Outputs no longer lists links and pull requests the agent only read in other conversations.
- A new window gets a random theme, dark or light like the window it was opened from. Settings has a switch.
- Settings is grouped into Windows, Terminals, Usage and Updates, and the usage card can be shown under every tab of the right panel.

## 0.1.3-alpha

- A new Outputs tab lists what the agent in the terminal in front made and pointed at: pull requests, published artifacts, files it changed or read, and links, each one click away.
- The Git tab shows every repository the agent changed a file in, and the pull requests its conversation opened or named.
- The sidebar and the right panel can be dragged as wide as 40% of the window.

## 0.1.2-alpha

- Search with Command-P: type a few letters to jump to any window, space, terminal or agent, in any window, those of the window in front first.

## 0.1.1-alpha

- The tabs in the title bar and in the side panel no longer scroll up and out of sight with a trackpad.
- Rows in the Processes tab are spaced like agent rows, and a process's folder can be selected and copied.
- An agent's space, agent and mode are shown as an icon and a word each, without a box around them.

## 0.1.0-alpha

- The first public version of Manija.
