# What is new in each version

The newest first. `scripts/release.sh` takes the list under a version's
heading for the release notes and for the update window, so each item is one
line of plain text. [docs/releasing.md](docs/releasing.md) says when it is
written.

## 0.1.12-alpha

- The usage card has a Credits line for an account that is spending paid credits beyond its plan: how much, and how much of its spend limit when one is set. For Claude Code and Codex, and only while credits are in use.

## 0.1.11-alpha

- Command-click a long path that Claude Code broke over two or more rows: with Command held it is underlined on every row it is on, and a click on any of them opens it.
- Many agents open at once take less of the computer: Manija now hardly works at all to keep an eye on an agent whose screen has not changed.

## 0.1.10-alpha

- Find in a file open in the viewer with ⌘F, with the same bar as a terminal's. It goes to the first match as you type; Return and ⇧Return go down and up through the rest, and ⌘E searches for what is selected.
- A file in the viewer that is written again shorter, or a long log that keeps growing, no longer looks empty: the page keeps its place or goes to the end.
- A file that was deleted shows again in the viewer, at the same place, once it is back.
- With the usage card folded, hold the pointer over a figure to see which agent and account it is for.
- With terminals side by side, a click in the find bar of one makes it the one in front, so ⌘G and the keyboard stay with it.

## 0.1.9-alpha

- An agent's row in the Agents tab is two lines: what it is doing and its status, then its space and, after the agent's mark, its model, effort and mode. When the panel is narrow, the space keeps only its emoji and the model gives up its details first.
- The row of the terminal in front shows its folder. Click the folder's icon to open it in Finder, or hold Option and click for a new terminal in that folder.
- Option-click the folder button in the Outputs and Git tabs to open a terminal there too, or pick New Terminal Here from the row's menu.
- Scroll bars lie over lists and pages and show only while they scroll, also with a mouse connected, unless System Settings says to always show them.
- The folder buttons in the Outputs and Git tabs, and the agent row's folder icon, open Finder only for a folder. Anything else, such as an app an agent made, is only shown in Finder and never run.

## 0.1.8-alpha

- Find in a terminal with ⌘F: it searches the screen and the scrollback as you type, marks every match and counts them. Return and ⇧Return go through them, and ⌘E searches for what is selected.
- A space moves to another window, or to a new one: right-click it and pick Move to, drag it onto another window's sidebar, or use Window > Move Space to. What runs in it keeps running.
- What Claude Code or Codex left running in the background, a monitor or a command, is listed under the agent in the Agents tab. The agent shows "in background" while one runs, and closing or quitting warns that it will stop.
- The Outputs tab lists the files and folders the agent names in its answers under Named, such as a PDF a script of its made.
- When there are more tabs than fit, arrows at the ends of the tab bar show it and bring the rest into view, and the tab in front is kept in view.
- Double-click the tab bar, the top of the sidebar or the right panel's tabs, or the room under the spaces, to zoom the window, as System Settings says for a title bar.
- A Codex agent that started a new conversation with /new is read from that one, not from its first.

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
