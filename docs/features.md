# What Manija does

Everything that is in the code today. Where it stops is in
[gaps.md](gaps.md).


Manija is a native macOS terminal app. A window holds spaces, a space
holds tabs, and a tab holds one terminal or up to four, split once across and
once down; a file open in the viewer takes a terminal's place among them. The terminals are libghostty surfaces, through the
[libghostty-spm](https://github.com/Lakr233/libghostty-spm) package.

What is in the code today:

- A resizable sidebar that lists each space and its terminals, shown unless
  hidden (the button at the start of the tab bar, or View > Hide Sidebar, ⌃⌘S).
  It, and the right panel, can be dragged to as much as 40% of the window's
  width; a window made narrower narrows them to that, and gives back the
  width they were dragged to when it grows again. Spaces
  can be reordered by dragging (into the room under the list to go last),
  renamed, and given an emoji. A terminal
  dragged from the sidebar onto another space of the window moves there as a
  new tab, its shell and screen as they were.
- A space moves to another window with everything in it, its terminals'
  shells and screens as they were and its files still open. Right-click it in
  the sidebar and pick Move to, then New Window or one of the other windows
  open; pick the same from Window > Move Space to, for the space showing; or
  drag it onto another window's sidebar, where a line shows where it
  will land: above the space it is over, or last under the list. Its
  terminals take that window's theme, and the ones it opens from then on are
  that window's. The window comes to the front showing it. A window left with
  no space closes, and the only space of a window cannot go to a new one.
- Tabs are reordered by dragging them along the tab bar, or by dragging a
  terminal over another row of its space in the sidebar.
- More tabs than the bar has room for scroll along it, and an arrow says
  where the rest are: while tabs are out of view to the left, to the right
  or both ways, an arrow shows over that end of the bar, and the tabs fade
  out under it. A click on an arrow brings the next ones in: the first tab
  cut off that way goes to the other end of the bar. The tab in front is
  scrolled into view when it changes, so a new tab, the next or previous
  one (⌘} and ⌘{), or one picked in the sidebar or the search is never left
  out of sight, and it stays in view when its title makes it wider.
- Find in a terminal (⌘F, or Edit > Find…): a bar over the top right corner
  of the terminal with the keyboard, with one line to type in. It searches
  that terminal's screen and scrollback as you type, whatever the case of
  the letters, marks every match on the terminal, and says how many there
  are: "17 matches", "3 of 17" once one is picked, or "No matches". Return,
  ⌘G or the bar's up arrow goes to the next match, from the newest up;
  ⇧Return, ⇧⌘G or the down arrow goes back down; past the last, both go
  round to the first. ⌘E (Use Selection for Find) searches for what is
  selected in the terminal. Escape or the bar's ✕ closes it: the marks go,
  the terminal takes the keyboard back and stays where the search left it.
  ⌘F while it is open selects its text, to type over. Each terminal has its
  own bar and keeps what was last typed in it. Of a text pasted in, only its
  first line is kept, with a tab as a blank; blanks at the ends are searched
  for as typed. The searching is libghostty's own, on a thread of its own,
  and new output is searched as it comes (`TerminalFind` in
  `Sources/Manija/Find.swift`). One or two letters wait a third of a second
  for more typing before they are searched for; Return searches at once.
- A link in a terminal, an agent's conversation included, opens with a
  click while Command is held (Command and Shift while the program there
  takes the mouse for itself, as Claude Code does on its full screen):
  Command underlines it under the pointer. A path its program broke over
  rows, as Claude Code does with a long one, is underlined on every row it
  is on, and a click on any of them opens it. A web or mail address opens in
  the browser or the mail app; a Markdown or plain text file in the viewer
  (below); a folder in Finder; any other file in its own app only when it
  is a kind that is read (text, pictures, films and sound, documents), a
  script as text in the app for plain text, and anything that would run
  (an app, an installer, a program) is only selected in Finder. A path that
  does not start at the root is looked for where the agent works, then
  where the shell is. A link whose address the program gave apart from its
  words (as `ls --hyperlink` does) opens a web address or a file the viewer
  shows, and anything else is selected in Finder; with Command held over
  it, the address shows in the terminal's bottom left corner.
- A Markdown or plain text file opens in a viewer, beside the terminals
  where a terminal would be: Markdown drawn as a page (headings, lists and task lists,
  quotes, code, tables, links, and pictures that are files on this
  computer, never ones at a web address) in the window's theme, plain text
  as written.
  A click on such a file in the Outputs tab opens it there, and so does a
  click with Command held on its path in a terminal (above). The file opens on the
  right of the tab in front, the whole height of it, and takes the
  keyboard: beside a terminal alone, or beside two that are one over the
  other. A tab already split across has no room there, and the file opens
  in a new tab after it. A file open already is shown where it is, in
  whichever space or window, by where it really is (`/tmp` is
  `/private/tmp`). Its
  place is one of the tab's as a terminal's is: it splits right and down
  for a new terminal while the tab has room, the keys that go from one
  terminal to the next go to it too, its divider is dragged, ⌘W closes it
  (Close File in the menu), and it has a row under its space in the sidebar. A
  tab is named after the file while the file has the keyboard. It is saved
  with the window. Its header has the file's folder and buttons to show Markdown
  as written, open the file in its own app and show it in Finder. The page
  follows the file as an agent keeps writing it, its text can be selected and
  copied, and a link in it to another such file opens that one as well, by the same rule. A link to a heading of the
  page itself, as a table of contents has (`#install`), scrolls to it.
  A code block has a copy button at its top right while the pointer is on
  it. ⌘+ and ⌘- make the letters larger and smaller, as in a terminal, and
  ⌘0 puts them back.
  ⌘F finds in the file with the keyboard, with the same bar as a
  terminal's, in the text as it is shown (drawn, or as written). It goes to
  the first match from what is in view as you type; Return, ⌘G or the down
  arrow goes on down, ⇧Return, ⇧⌘G or the up arrow back up, and ⌘E searches
  for what is selected. Escape or the ✕ closes it and leaves the match
  picked selected. A file that changes is searched again without scrolling
  (`PageFind` in `Sources/Manija/PageFind.swift`). A file deleted says "No
  longer there", and shows again, at the same place, once it is back.
  While a viewer has the keyboard, the right panel stays with the terminal
  it was opened from. Beside a terminal, its header has a button to close
  it; alone in its tab, the tab closes it. Which files: `.md` and its kin, `.txt`, `.log`, patches, other
  plain text that is not code or data, and `README`, `LICENSE` and the like.
- Splits are resized by dragging the gap between terminals. A tab has one
  divider each way: with both columns split down, the line across them moves
  as one, so the rows stay level. Where the dividers are is saved with the
  tab.
- A window comes back on the desktop (the Space of Mission Control) it was on
  at the last quit, if that desktop is still there, and on the one in front
  otherwise.
- A right panel per window, hidden until asked for (the button at the end of
  the tab bar, or View > Show Right Panel, ⌥⌘B). It opens 400 points wide,
  so its four tabs fit with their names and counts; dragged narrower, the
  tabs drop their names from the right, Git first, down to an icon and a
  count each. Its Agents tab lists every
  agent in the window, the ones that need
  you first: failed, asking, done, working, idle, the latest to change on top
  of each. The order holds still while
  the pointer is over the list. A row is two lines: the terminal's title,
  the same one its tab and the sidebar show (what the agent says it is doing,
  when it titles its terminal; "Terminal" until a title is set), with the
  status beside it; then the space, its emoji and its name, and at the other
  end, a tone down, the agent and its mode. The agent is the mark of the
  company or project behind it with its model and effort after it
  ("Fable 5.2 · xhigh"); its name stands in until the model is known, and
  goes before the model for Crush, the one without a mark, which keeps the
  sparkles symbol. When the line does not fit the panel, the space gives up
  its name and keeps its emoji; narrower still, the mode keeps only its icon,
  and the model drops fast mode or ultracode, then its effort, then its name.
  The row of the terminal in front has a third line, its folder, after a
  folder icon or, in a git worktree, a branch icon (its tooltip names the
  repository). A click on that icon opens the folder in Finder, and the path
  can be selected to be copied while a plain click still picks the row. With
  Option held, the click opens a new terminal in that folder instead, where
  a file opens (above): on the right of the tab in front, the whole height
  of it, when that tab is not split across, else in a new tab after it, and
  with the keyboard. While Option is down and the pointer is on the row, the
  icon is a terminal's, to say so, and with the pointer on the icon itself
  it has a circle behind it. The folder buttons of the Outputs and Git
  tabs (below) do the same. The
  other rows give their folder in their tooltip. Under a Claude Code, Codex, OpenCode or Pi
  agent are the sub-agents it has running; a click on one has the agent show
  it in its terminal (Pi has no view of them, so its terminal is shown), and
  a click on the agent brings its main conversation back. Under a Claude
  Code or Codex agent are also the monitors and commands it left running in
  the background (Codex's background terminals), each with what it called
  it, its kind and how long it has run; a click goes to its terminal. Its
  Processes tab
  lists every other program running in the foreground of one of the window's
  terminals (not a shell at its prompt), with its command line, how long it
  has run, and its folder, selectable to be copied as an agent's is. A click
  on either goes to the terminal. Its Outputs tab lists what the agent in
  the terminal in front made and pointed at in its current conversation,
  newest first, a file by when it last changed on disk when that is later
  than when the conversation last named it, and five of each kind until
  "Show all": pull requests,
  published artifacts, the files and folders it named in what it said (a
  PDF a script of its built, the folder it is in; files before folders,
  and documents and pictures before text), files changed and links,
  each a name over its folder,
  repository or site, with how long ago. A link whose address reads as ids
  is shown by its title, from the words the agent gave it or a web search's
  page title. A pull request already merged is left out. A link opens in the browser; a file
  opens (a Markdown or plain text one in the viewer, any other as a click
  with Command held in a terminal opens it, as Open in the row's menu does
  for both), and the folder button on hover (or the row's menu) shows it in
  Finder; a file no longer there is struck through and opens its folder.
  With Option held, a click on the folder button opens a terminal instead
  (New Terminal Here in the row's menu), as the agent row's icon does: in
  the file's folder, in the folder itself for a row that is one, and for a
  file no longer there in the nearest folder that still is. So does a click
  with Option held on a row whose plain click ends in Finder, a folder or a
  file no longer there.
  Code it changed in a repository is left out, being the Git tab's, and
  counted under a "Code" heading, a line per repository: a click, or the
  branch button on hover, has the Git tab show that repository. A Markdown file, a picture or a PDF in a repository is not
  code and stays. The files it read of anyone else's come next, and last the
  agent's own, its plans, memory and scratchpad, under "Agent". A click on
  any heading closes or opens its section: Read and Agent start closed, the
  others open, and each terminal starts over that way. Claude Code only so far
  ([agent-support.md](agent-support.md#outputs)).
  Its Git tab shows
  the repository of the terminal in front: branch, ahead and behind, and the
  staged and changed files with their line counts, the first 200 of each
  and a row that lists more; a file opens to its diff
  in place. When the agent there changed files in other repositories too
  (as the Outputs tab reads them), its header picks among them all, each
  with its branch, folder and how many files changed; the terminal's own
  comes first and is shown until another is picked, and a terminal in no
  repository says so and shows the agent's. The folder button on hover over
  the header, or over a repository in the list, opens its folder in Finder,
  or with Option held a terminal in it, as the agent row's icon does; their
  menu has both (Open in Finder, New Terminal Here) and also copies its
  path. Under the header are the pull
  requests the agent's conversation opened or named for that repository,
  by its remotes on GitHub, a click opening each in the browser; one already
  merged into the remote's default branch, as last fetched, is left out. It reads these from the `git`
  command every few seconds while showing, and changes nothing. Whether it is shown, and its width, are saved with the window.
- A search (⌘P or ⌘⇧P, View > Search…, or the magnifying glass left of the
  palette at the top of the sidebar, which shows ⌘P while Command is held)
  over the window, in its theme. It finds the other windows by name (the
  one it is open in is never listed), and in every window spaces by name,
  terminals by title, and agents by their terminal's title or the agent's
  name (an agent shows in its terminal's place, once). It never reads an
  agent's sessions (its conversations and history on disk), nor a
  terminal's screen. It matches fuzzily:
  the letters typed, in order, anywhere, the ones that start words or run
  together counting for more. The window's own come first, under "This
  Window"; those of other windows come under "Other Windows", each with a
  window on its right in that window's accent (its name in a tooltip). On the left, a
  window shows a window in its accent, a space its emoji, a terminal the
  sidebar's symbol for it (alone in its tab or one of a split), and an
  agent its mark in the color of its status. After all of them, under
  "Actions", come things to do to this window: New Window, New Space, New
  Terminal ("new tab" too) and the splits its place can still take, each
  with its shortcut on the right, then its themes, as "Switch Theme: Blue
  Dark" with the theme's swatch, found by name, color ("gray" too) or
  "switch theme". Actions show only once each word typed starts a
  word of theirs, never for an empty query, and those with the words in
  them as typed ("purpl") come before those the letters are spread over. ↑ and ↓ (or ⌃P and ⌃N) pick,
  Return or a click goes there, bringing its window to the front, or does
  the action, and Escape or a click outside closes it. Each kind of thing found is a source
  (`SearchSource` in `Sources/Manija/Search.swift`), listed once when the
  search opens; each query is matched off the main thread, one at a time,
  and typing again cancels the one under way.
- The bars along the top of a window are its title bar: the row with its
  name over the sidebar, the tab bar, and the row of the right panel's tabs.
  Drag the window by any of them, and double-click a part of them that does
  nothing else (beside the name, after the last tab, around the panel's
  tabs, beside the window buttons when the sidebar is hidden) to zoom the
  window, and again to bring it back to the size it had. The bare room
  under the sidebar's list of spaces does the same. It follows "Double-click a
  window's title bar to" in System Settings > Desktop & Dock: set to
  minimize, it minimizes; set to do nothing, it does nothing. Buttons and
  tabs take their own clicks, and a double click on the name renames.
- A title per window: double-click the name at the top of the sidebar, or
  choose Window > Rename Window, to call a window something other than the
  app's name. It is saved with the window; emptying it brings the app's name
  back.
- A theme per window: dark, light, and a dark and a light variant of grey,
  ash and nine colors. Picking another, from the palette at the top of the
  sidebar or from View > Theme, a row of swatches for the dark themes and one
  for the light, with the name of the one under the pointer below them,
  changes the window at once, terminals included, with nothing to restart. A new window takes
  another theme at random, dark or light like the window it was opened from
  (Settings, "Randomize new window theme", on by default); off, it takes
  that window's theme.
- Scroll bars lie over the lists and pages and show while they scroll, with
  no track of their own, with a mouse connected too. With "Show scroll bars"
  set to Always in System Settings > Appearance they stay in their track, as
  in any other app.
- Windows, spaces, tab layouts, themes and each terminal's folder are saved
  to `~/Library/Application Support/Manija/state.json` when the app goes to the
  background and when it quits, and reopened at launch. A restored terminal is
  a new shell in the old folder; its screen and running program do not come
  back, except a coding agent (next). A state file that cannot be read is copied to `state.unreadable.json`
  beside it before it is replaced.
- A warning before closing a window, and before closing a terminal, tab or
  space that has a program running.
- A warning before quitting: that programs will be killed, or, when an agent
  is working, waiting on an answer or has sub-agents, monitors or background
  commands running, a stronger one that lists the agents whose work will be
  interrupted. Agents with nothing under way do not count: they are resumed
  at the next launch, but what they left running is not. Closing the terminal
  of an agent with something in the background says so too.
- A status icon on a terminal that is running a coding agent (Claude Code,
  Codex, Gemini CLI and others listed in `Sources/Manija/Agents.swift`), read
  from the process and from what its screen shows. An agent at its prompt
  is working while a sub-agent of its own is, and "in background" while
  Claude Code has a monitor or a background command running, or Codex a
  background terminal.
- The agent's mode as a badge in its row of the Agents tab, in the agent's own
  words: Claude Code's permission mode (manual, accept edits, plan, auto,
  bypass permissions), OpenCode's agent (build, plan, with "auto" when it
  accepts permissions by itself), Codex's plan mode and the approval options
  it was started with, and Pi's plan mode when its extension is loaded. Each
  agent's rules are an entry in `ModeSpec.all` (`Sources/Manija/Modes.swift`);
  an agent without one shows no mode. The badge's icon follows what the mode
  comes to (plans, asks, edits, acts on its own, unrestricted).
- The agent's model and effort after its mark in its row of the Agents tab
  ("Opus 5.5 · high"), with "fast" or "ultracode" after them when Claude
  Code's fast mode or ultracode is on. Its tooltip gives the agent's name
  and the model as the agent names it. Claude Code's comes from the last answer in
  its conversation, Codex's from the settings in its rollout, Pi's and
  OpenCode's from their screens, and before the first answer from the
  options it was started with. Each agent's is an entry in `ModelSpec.all`
  (`Sources/Manija/AgentModel.swift`).
- A usage card at the bottom of the Agents tab: for each account the window's
  agents run under (ten agents on two logins are two accounts), how much of
  the plan's session and weekly limits is used and when each resets, and,
  only while an account is using paid credits beyond its plan, a Credits line
  with how much. It folds
  to one line with each account's session figure, each agent shown by its
  mark and each figure's tooltip naming its agent and account. Claude Code
  and Codex for now. It is read once for the whole app, every two minutes while a card is on
  screen in a window that can be seen. Settings (⌘,) has a switch, "Show plan usage", on by default; off,
  the card is gone and nothing is read. "Show in every tab", off by default,
  shows it under the panel's other tabs as well.
- Agent resume: a terminal that was running Claude Code, Codex, Pi, OpenCode
  or Cursor Agent when state
  was saved gets its conversation back at launch, under the account it was
  using. See [Agent resume](agent-resume.md).
- Updates: the app looks for a new version once a day and offers to install
  it, and Manija > Check for Updates… looks at once. It asks first, at its
  second launch, whether to look by itself; Settings (⌘,) has the switch. An
  update is taken only if it is signed with the project's key. Installing one
  quits the app, with the same warning as any quit. This is
  [Sparkle](https://sparkle-project.org); the development app has none of it.
- A confirmation before a paste that could run commands. Programs cannot read
  the clipboard; they can replace it, and Settings (⌘,) has a switch, off by
  default, to be asked first each time one does.
