# Gaps and decisions

The one place for what Manija is known not to do, what was left for
later, what has not been verified, and why things were built the way they
were. [features.md](features.md) says what the app does; this says where it
stops.

How to use it:

- When something is knowingly left out, deferred or unverified, add it here
  in the same change, under its area. Say what happens today, who it affects
  and where a fix would start.
- When a gap is closed, delete its entry.
- When a choice is made between real alternatives, add it under
  [Decisions](#decisions) with the reason, so it is not reopened by accident.

## Gaps

### Windows, tabs and terminals

#### The close warnings depend on a private field of the terminal package

`TerminalSession.rawSurface` in `Sources/Manija/Model.swift` reads the
`surface` property of the package's `TerminalSurface` class by reflection
(`Mirror`), because the package does not expose it. `Package.swift` names one
libghostty-spm release exactly, and that package releases often. If a
release renames or restructures the field, the lookup returns nil without any
error; then no terminal is ever reported as having a program running, so the
close and quit warnings stop appearing and the agent status icons disappear.
A terminal moved to another window would also keep the colors of the window
it came from (`TerminalSession.wear` gives its surface the new window's).
It can happen only when the version in `Package.swift` is changed, which is
when to look
([building.md](building.md#taking-a-new-version-of-the-terminal-package)).
Suggested fix: move
to its public API where there is one (`TerminalView.foregroundPid` gives the
foreground process); ask upstream for a public accessor for the rest, or at
least assert when the lookup fails while `state.surface` is set.

#### The search finds windows, spaces, terminals and agents only

Sub-agents, folders, commands and settings are not searched yet. A
terminal is found by its title alone, not its folder or its space's name;
an agent by that title and its name, not its mode or its folder. Each is
one more `SearchSource` in `SearchSources.all`
(`Sources/Manija/Search.swift`). What the sources have is listed once, when
the search opens: a terminal retitled, a space renamed or an agent's status
changed while it is open shows as it was until it is opened again. A source whose results depend on
the query itself (the contents of files, say) would need the query passed
to it, which no source needs yet. Agent sessions are left out on purpose:
see the decision below.

#### Tab and split shortcuts cannot be typed on many keyboard layouts

Next Tab and Previous Tab are bound to Cmd+} and Cmd+{, and Next Split and
Previous Split to Cmd+] and Cmd+[ (`makeMenu` in `Sources/Manija/main.swift`).
On layouts where the brackets and braces need Option, such as Spanish and
German ISO keyboards, those combinations cannot be pressed, and the four
commands are reachable only from the View menu. This has not been tried on such
a keyboard; it follows from how AppKit matches key equivalents. Suggested fix:
add shortcuts that do not depend on the layout, such as Ctrl+Tab and
Ctrl+Shift+Tab for tabs and Cmd+Option+arrows for splits.

#### Shells that mark no prompt are read from the kernel, with less to go on

Whether a terminal has a program running, and which folder its shell is in,
come first from the shell: its prompt marks (OSC 133) and its folder (OSC 7).
zsh and bash 4 or later send them through the shell integration
libghostty-spm bundles; fish 4 or later and nushell send them by themselves
(fish 4.9.3 and nushell 0.117 were tried). macOS's own `/bin/bash` 3.2, sh,
dash, ksh, tcsh, fish 3, elvish, PowerShell and xonsh send neither, and
libghostty leaves `/bin/bash` without its integration. For those,
`TerminalShell` (`Sources/Manija/Shell.swift`) asks the kernel instead: the
shell is at its prompt when it, or `login` above it, leads the foreground
group and none of its children is in that group, and its folder is its
process's. elvish, PowerShell and xonsh never leave `login`'s group. What that
misses:

- A shell busy with its own builtins (a `while` loop with no command in it,
  `read`) counts as at its prompt, so closing it does not ask. A shell that
  marks its prompt is busy then, except fish, which marks the prompt `read`
  shows.
- A program the startup files `exec` (`exec tmux`) is taken for the shell.
  One `exec`d later is told by its process's name, in any shell.
- A shell that keeps its commands in its own group, or `login`'s (elvish,
  PowerShell, xonsh), has its children listed every half second while it is
  in front, about 14 µs a terminal: the kernel looks through every process for
  them. A shell seen giving a command its own group is not looked at again in
  its own group, so one that turns job control off afterwards (`set +m`), or
  `exec`s one without it, has its commands taken for its prompt.
- PowerShell's `cd` (`Set-Location`) leaves its process's folder where it
  was, so the terminal's folder stays where PowerShell started.
- The resume command waits eight seconds before it is typed, because a shell
  still reading its startup files looks the same and may be asking something.
- The tab is called "Terminal": none of these shells sets a title.

bash 3.2 gets the whole integration by sourcing it from `~/.bash_profile`
(`builtin source "$GHOSTTY_RESOURCES_DIR/shell-integration/bash/ghostty.bash"`),
which was tried and sends both. All of this was checked by starting each shell
in a pseudo-terminal the way libghostty starts it (with oh-my-zsh,
powerlevel10k, zsh-autosuggestions, zsh-syntax-highlighting, vi modes and
bash-preexec too), the kernel side under `swift test` (`Shells`), and in the
app in a macOS VM, with each shell as the login shell: zsh (plain, oh-my-zsh
with autosuggestions and syntax highlighting, powerlevel10k), bash 5.3 (plain,
starship), fish 4.9 (plain, starship), bash 3.2, sh, dash, ksh, tcsh, nushell,
elvish, PowerShell and xonsh. With a stand-in agent, a command, `cd` and an
agent starting, stopping and `exec`d were each seen within one tick, a
builtin waiting for input as above, and a saved agent resumed with its
folder, arguments and `CLAUDE_CONFIG_DIR` in all but the four shells the
resume command's syntax does not fit.

#### A hidden sidebar leaves a gap in the tab bar in full screen

With the sidebar hidden, the tab bar starts 76pt in to clear the window
buttons (`WorkArea` in `Sources/Manija/Views.swift`). In full screen there are
no buttons and the gap stays. Hiding and showing the sidebar compiles but was
not tried in a running app. Suggested fix: have the window tell its state when
it enters and leaves full screen, and drop the inset then.

#### A terminal's screen and scrollback do not come back

A restored terminal is a new shell in the old folder. Only an agent's
conversation is brought back (see [Agent resume](#agent-resume)); output that
was on screen, and any other program that was running, are gone.

#### Closing the last space leaves an empty window

The window stays open with nothing in it. Cmd+W then closes it.

#### Dragging tabs and terminals: what was tried, and its limits

Reordering tabs along the bar (`MainWindow.dragsTab` in
`Sources/Manija/main.swift`, `WindowState.dragTab` in
`Sources/Manija/Model.swift`) was used by hand once, on macOS 27. Reordering
them from the sidebar and dragging a terminal onto another space (`SpaceDrop`
in `Sources/Manija/Views.swift`, `WindowState.moveTerminal`) compile and were
not confirmed. What to look at first if one misbehaves:

- A tab's drag is followed by the window, from the frames each tab reports
  (`WindowState.tabFrames`). The top of a tab is inside AppKit's title bar,
  which drags the window before the app hears of the press, so the window is
  made unmovable while the pointer is over a tab (`WindowState.onTabHover`).
  If that hover were missed, a press on a tab would move the window instead.
- A moved terminal keeps its view because the work area lists every terminal
  by its own id (`WorkArea`); were it rebuilt, its screen would come back blank.

Known limits:

- A tab only moves within its bar: it cannot be dragged to another space or
  out into a window of its own, and the bar does not scroll while dragging.
- A terminal dragged in the sidebar always lands as a new last tab of the
  space, whatever row it is let go on. It cannot be dropped into a split or
  onto a space of another window (a whole space can: see below). Within its
  own space, dragging it over another row reorders the tabs.
- A terminal dragged out of a split leaves the split; its neighbors take the
  room.

#### The tab bar's arrows: what was tried, and their limits

The arrows over the ends of the tab bar (`TabBar` and `TabArrow` in
`Sources/Manija/Views.swift`; which tabs one brings in is
`WindowState.tabScroll` in `Sources/Manija/Model.swift`) were tried in the
VM with 16 tabs in a window 1100 points wide, on a dark and a light theme.
An arrow shows over each end that has tabs out of view, a click brings the
next ones in clear of both arrows, and a new tab (⌘T), the previous one
(⌘{) and one picked in the sidebar come into view. `swift test`
(`TabBarArrows`) covers which tab an arrow brings in and where it stops,
and that a press under an arrow is not a tab's. Not tried: a tab dragged
beside an arrow, and tabs closed while the bar is scrolled.

What it stands on:

- Which ends have more is read with `onGeometryChange` from the tabs' frame
  in the scroll view, and the scrolling is `ScrollViewProxy.scrollTo` with
  an anchor worked out for each tab (`WindowState.tabAnchor`), since macOS
  14 has no way to scroll to an offset. With macOS 15 as the oldest system,
  `ScrollPosition` would do it and the anchors could go.
- SwiftUI drops a scroll to a tab it was only just given, about one time in
  two in the VM. `TabBar.show` asks again 0.3 seconds later, twice at most,
  so a new tab can take that long to come into view, and comes without
  gliding.

Known limits:

- A press on an arrow brings in the next stretch of tabs once. Holding it
  does not repeat.
- A window made narrower does not scroll the bar, so the tab in front can
  end up cut off until it is picked again. It is brought into view only as
  it changes, or as its title changes its width.
- The part of a tab under an arrow cannot be clicked: the press is the
  arrow's.
- The bar has no list of all its tabs. The sidebar has them.

#### Find in a terminal: what was tried, and what it leaves out

The find bar (`TerminalFind`, `FindBar` and `FindField` in
`Sources/Manija/Find.swift`; its commands are in `Sources/Manija/main.swift`)
was tried in the VM on a terminal with 120 lines of output, on a dark and a
light theme. ⌘F opens it with the keyboard, typing marks and counts the
matches, Return (as a key, and as the "confirm" accessibility sends),
⇧Return, ⌘G and ⇧⌘G go through them, ⌘E searches for a word selected in
the terminal, a text with no match says so and dims the arrows, and Escape
or the ✕ closes it and gives the terminal the keyboard. With the keyboard
back in the terminal and the bar still open, ⌘G moves and Escape closes it.
Each side of a split has its own bar, and a tab left and come back to keeps
its bar. `swift test` covers what is searched for (`FindNeedles`), the count
(`Finding`) and the bar on a surface of libghostty's own, with no shell and
in a window never shown (`FindingInATerminal`).

Not tried in a running app: text typed with an input method that composes
it, several lines pasted into the field, a terminal narrower than about 400
points (the bar is 340 points wide at most and narrows with the terminal,
its field first), and a search while output pours in.

What it leaves out, and what it stands on:

- **Plain text, whatever the case of the letters.** No regular expressions,
  whole words or matching of case: libghostty's search has none.
- **The marks have libghostty's colors in every theme**, black on yellow,
  and on orange for the match picked. They read on the two themes tried. A
  palette could give its own with `search-background`, `search-foreground`,
  `search-selected-background` and `search-selected-foreground`, where the
  terminal's look is made (`terminalTheme` in `Sources/Manija/Themes.swift`).
- **⌘G and ⇧⌘G do nothing while the bar is closed.** The text last typed
  is kept, so they could open the bar and search for it.
- **The text is not shared.** Each terminal keeps its own, and the system's
  find pasteboard is neither read nor written, so ⌘E in another app does
  not carry over.
- **Escape with the bar open does not reach the program in the terminal.**
  It closes the bar (libghostty's own key for it), and vim or an agent gets
  the next press.
- **The count stands on the order of libghostty's reports**, measured on
  libghostty-spm 2.2.2026113001: a changed text is answered with a count of
  0, then "no match picked", then its own count. `TerminalFind.report`
  waits for that "no match picked" before it takes a count again, so one
  still on its way for the text before is not shown for the new one. A
  release that stopped sending it would leave the count at the first
  text's; `FindingInATerminal` searches a surface of libghostty's own for
  one text and then another, and fails first.
- **libghostty can take a pick back.** On a search begun as the terminal's
  screen was written to, a match picked at once is reported picked and, 25
  to 50 ms after the search began, not picked: the bar goes back to the
  count, and the next Return picks again. Seen on a surface with no shell
  in a test, 80 times of 80, and never in 125 with the pick 80 ms or more
  after the count, the screen quiet for 300 ms before the search, or a
  second text searched for 300 ms later. A pick that had stood was kept
  when a line was written after it (20 of 20). Not looked for in the app,
  where it would take Return within a moment of the last letter typed,
  while output comes. `FindingInATerminal` writes its screen and searches
  at once, so it goes by what the bar said when the pick came.
- **One or two letters wait 0.3 seconds** before they are searched for, as
  in Ghostty's own app, since so short a text matches all over a long
  scrollback. Return searches at once.
- **The count is shown ten times a second at most**, and not while its
  terminal is out of view (`TerminalFind.show`): a report at once when none
  was shown in the last 0.1 seconds, else the latest once they have gone
  by. libghostty-spm passes on every report of its search, and each one
  that changed the count drew the bar again, also in a tab out of view.
  libghostty holds its own reports back: with 9,000 lines a second written
  to a surface, each one a match, it reported a count 38 times a second, 24
  to 32 ms apart, and with a match picked a pick with each count. So the
  pace takes the bar from 38 changes a second to 10, not from thousands.
  That was measured on a surface with no shell in a test, on this Mac,
  with libghostty-spm 2.2.2026113001; what drawing the bar costs in the
  app, with the pace or without, was not measured, and a search while
  output pours in is still not tried there. The 0.1 seconds is a choice,
  not a measurement. `swift test` covers the pace (`Finding`).
- **The text searched for is the start of one line**: 1000 characters at
  most, read from the first 16,000 scalars of the first line with anything
  on it (`TerminalFind.needle`). A selection can be the whole scrollback
  (⌘A, then ⌘E), and reading all of it for its first line took 0.1 to
  0.6 seconds for 10 MB, timed in a program of its own on this Mac, not in
  the app. A line with more than 16 scalars to a character, which no real
  text has, gives fewer than 1000 characters.

#### Find in a file: not tried in a running app, and what it leaves out

The viewer's find (`PageFind` in `Sources/Manija/PageFind.swift`; the marks
and the scrolling are `ReaderText.PageView`'s) shares its bar with a
terminal's (`FindModel`). `swift test` runs it on a viewer in a window never
shown (`FindingInAPage`), and it was drawn off screen in both plain themes
and looked at (`FindingInAPage.picture`, with `MANIJA_FIND_PICTURE` naming a
folder). Not tried: the menu's keys choosing between a terminal and a file
beside it (`AppDelegate.findTarget`), Escape with the keyboard in the page,
and a click in the find bar of the pane beside the one with the keyboard,
which turns the tab to it (`FindKeyboard.onFocus`; `swift test` gives the
field the keyboard without a click, `AFindBarBesideAnotherPane`).
One of that suite's tests, `aFilesFieldTurnsTheTabToItAndKeepsTheKeyboard`,
fails some runs of the whole of `swift test`: 6 of 30 on 2026-12-30, at
its check that the terminal has the tab a tenth of a second after it was
given it, before the field is. Why was not looked for; run it again
before taking a failure there for a fault in a change.

- **Down is next, and typing goes to a match**, unlike in a terminal, where
  the newest is at the bottom and Return makes the first pick: a file is
  read from its top.
- **Plain text, whatever the case of the letters**, as in a terminal. Text
  that runs over the end of a paragraph, a line of code or a table's cell is
  not found, and in a file over 2 MB only the part shown is searched.
- **The marks have the terminal's colors in every theme**, black on yellow
  and on orange, written out again in `PageView`. Only those near the view
  are marked: 330,000 marks took 0.9 s.
- **A match far down a long page holds the main thread once**, as the page is
  laid out down to it: 0.2 s for 1.5 MB in a debug build, in no window. With
  only the text around a match laid out, the page often stopped elsewhere.

#### The viewer: not tried in a running app, and what it leaves out

The Markdown and plain text viewer (`Sources/Manija/Viewer.swift`; the tab
is `PaneNode.viewer` in `Sources/Manija/Model.swift`) was built without the
app being run. What stands behind it: `swift test` (`ViewerFiles`,
`MarkdownPages`, `ViewerTabs`) for which files it takes, how a path on the
screen is found, the page's text, where a file opens (beside a terminal, or in a new tab),
its place splitting and closing, and its saving;
and a page drawn off screen to a picture in both plain themes and looked at
(`MarkdownPages.picture`, with `MANIJA_VIEWER_PICTURE` naming a Markdown
file). Not tried, and where to look first:

- **The click with Command held on a link in a terminal** (with Shift
  too while the program there takes the mouse, as Claude Code does). It
  comes through the package's `onOpenURL` (`TerminalSession.init`), and
  every link is taken there: libghostty's own opener, which the package
  falls back to, refuses on macOS an address or path it found in the text
  and an OSC 8 link alike (the package's `CLAUDE.md`, "Opening Links"). A
  web or mail address opens in the browser or the mail app, a file the
  viewer shows in a tab, any other file or folder as `Opening` says (see
  Decisions). Tested for which address and which file, and how each opens
  (`ViewerFiles`); the click itself was not tried in a window. Which text
  Ghostty underlines is its own rule, in libghostty, as in Ghostty.app:
  addresses, and paths that start with `/`, `./`, `../`, `~/`, `$VAR/` or
  a dot-folder, or have a folder in them. A bare file name
  (`some_file.jpg`) is never underlined, so it cannot be clicked; left so
  on purpose. The word under the pointer is found and underlined here only
  for a path broken over rows (next). A path that is not whole is looked for in the folder the agent works
  in, then the shell's.
- **A link a program named (OSC 8) opens less than a path on the screen
  does.** Its words and where it leads are both the program's, and the
  screen shows only the words. A web or mail address still opens, and a
  file the viewer shows opens in a tab; anything else, a PDF or a picture
  included, is only selected in Finder (`TerminalSession.openFile` with
  `named`), where a path read off the screen opens in its app. So what
  `ls --hyperlink` lists opens in the viewer or is shown, never in another
  app. While the pointer is on such a link with Command held, its address
  shows in the pane's bottom left corner (`LinkTarget`): the first 300
  characters, control and invisible ones by their picture.
  Seen in the VM on 2026-12-31 with links a script printed: one to a
  Markdown file opened it in a tab, and one whose words said "release
  notes" and led to Calculator.app selected the app in Finder and started
  nothing. The address in the corner was not seen, since the tools that
  drive the VM cannot hold a key down; its text is tested
  (`WhatIsShownBeforeItIsOpened`).
- **A path a program breaks over rows itself**, as Claude Code does, is a
  line per row to Ghostty, which looks for a link a row at a time. It gives
  only the piece on the row clicked, and a piece that reads as no path is
  no link at all: a path with no `/`, `./` or `~/` at its start is one to
  Ghostty only with a folder and a dot after it on the same row, so
  `docs/long-na` above `me.md` is a link on neither row. That is how Claude
  Code prints most paths in what it says.
  `WrappedPath` joins a piece with up to four rows above and below, and the
  way that is on disk is the path. `WrappedLinks` looks for one under the
  pointer while Command is held (with Shift too while the program takes the
  mouse, Ghostty's own rule), underlines every piece of it
  (`WrappedLinkLines`, drawn over the terminal; not the piece on the
  pointer's row when Ghostty underlines that one itself), and takes a click
  on any of them before Ghostty hears of it. A click on a piece that is a
  link to Ghostty, where `WrappedLinks` found nothing, still comes through
  `onOpenURL` and is joined there.
  Tested as text, with the rows Claude Code 2.1.358 prints at 56 and 70
  columns (`WrappedPaths`), and on a surface of libghostty's own in a
  window never shown, the pointer and the clicks given to its view as
  events (`LinksBrokenOverRows`): which cells are underlined, what a click
  opens, and that the lines go when their rows are written over. Not seen
  in the running app: where the line sits under the text and how it looks
  beside Ghostty's own were not looked at on a screen.
  Left out: a path with a space at or near the break; web addresses, which
  nothing on disk can confirm, so one broken this way opens cut short; a
  pointer that rests while the screen changes under it, since a path is
  looked for when the pointer reaches another cell, as Ghostty's own links
  are; and the pointer's shape, which stays as it is over one (as over
  Ghostty's links here).
  Decisions: the line is the theme's text color, whatever color the program
  gave the path, since a cell's color cannot be read. The disk is asked off
  the main thread for the underline, and on it for a click that comes
  before that answer. Pieces are not joined into a name longer than a disk
  holds (`WrappedPath.mayBeOnDisk`: 255, a whole path 1024, each with room
  for a line number), so text with no spaces in it is looked for nowhere.
  A cell with nothing in it is no piece of a path, nor the space after a
  word that word. Only a path broken over rows is found this way: a
  bare file name whole on its row (above) still is not, though the same
  code could, since every word that names a file where the agent works
  would then be a link.
- **The keyboard.** The page takes it when its tab gives it to it
  (`ReaderText.updateNSView`, `active`), to scroll and to copy, and a click
  on the page tells the tab it has it (`PageView.becomeFirstResponder`,
  `Space.focus`), as a click on a terminal does. Neither was tried in a
  window: if the outline of the one with the keyboard, the tab's name or
  the right panel do not follow a click from a terminal to the page beside
  it and back, that is the place. A click on a viewer's header does not
  give it the keyboard. After the search or a rename closes over a viewer
  nothing gives it back, until a click on the page.
- **A file beside a terminal.** Where it opens is tested as a layout
  (`ViewerTabs`); how it looks and resizes beside a terminal, the divider
  dragged between them, and a terminal opened under or beside a file were
  not seen.
- **Pages out of view are hidden from AppKit** by `isHidden`, as terminals
  are; if a page under another took its clicks, that is the place.
- **The tab bar, the sidebar row, ⌘W (Close File) and the header's buttons**
  for a viewer, the one that closes it beside a terminal among them.
- **The keys for larger and smaller letters, and the copy button on a code
  block.** The keys are Ghostty's own, written out again
  (`PageView.performKeyEquivalent`: ⌘+ or ⌘=, ⌘-, ⌘0), not read from the
  terminal's bindings, which the package does not give: were those changed,
  the viewer would not follow. They work only while the page has the
  keyboard. The size is the tab's own and is not saved. The button follows
  the pointer (`PageView.hover`); where it lands was checked on a page laid
  out off screen, the pointer and the click were not.
- **The jump to a heading of the page.** A link to one (`#install`, or the
  page's own file with `#install` after it) scrolls it to the top
  (`PageView.jump`; the coordinator asks `ViewerLink.place` before it
  follows a link). The headings' names, which heading a link finds and how
  far the page scrolls were checked on a page laid out in a scroll view in
  no window; the click, and the scrolling of a long page that is not all
  laid out yet, were not.

- **What a second review changed**, tested on the model and off screen
  only: a file that is no text or no longer there takes the keyboard on an
  empty page under its notice; Open in its own app picks the app; a file
  open in another window brings that window to the front; another window's
  mark in the search on a window of the other lightness; the underlined
  links. If typing goes to the terminal after such a file is opened, the
  page under the notice is the place.

Seen once in the running app and not explained: a file opened in a new tab
though its tab had room on the right, when it was clicked in Outputs within
a second or two of another file there being closed with ⌘W; the tab was
left with its terminal alone. It did not happen again. The same steps on
the model give the split at once (`ViewerTabs.aFileOpensWhereOneWasClosed`),
and nothing in `Space.openFile` or `Space.close` waits, so what to look at
is the state of the window at that click: which tab is the one in front
and what it holds.

What a review of the viewer found and was left as it is. Its figures are
from the viewer's code built by itself with no window, not from the app:

- **A long code block is slow the first time the pointer is over it.** One
  box holding 259 KB of code took 1.45 s to be found under the pointer
  (`PageView.code`, `glyphIndex(for:in:)`), and 2 MB took 89 s: the layout
  lays the whole box out, the longer the slower. Laying the page out whole
  once first (`ensureLayout(for:)`) was measured at 39 ms and 466 ms for
  the same two, and would be the fix, for pages with a block over some
  30 KB.
- **A long page still costs on every change.** A file that changes is read
  and drawn again whole, every 2 seconds at most: 1.3 s of a background
  thread for 2 MB of Markdown, most of it Foundation's parser, which cannot
  be stopped part way. A log is not read from where it ended last
  (`TailLog`), as [performance.md](performance.md) asks of files that grow.
  Larger letters and another theme parse the file again; keeping what the
  parser gave would spare that.
- **A page that changes other than at its end is laid out whole again** when
  it is scrolled down, on the main thread: 0.23 s for 1.5 MB. Plain text with
  more at its end only has that added (`PageView.extend`, 2 ms); Markdown is
  always laid out again.
- **Another app in front, a file is looked at every 20 seconds**
  (`Refresh.pause`), so one deleted and written again meanwhile can say "No
  longer there" that long, or until Manija is in front.
- **A file's tab left for ten minutes lets its page go** (`ViewerPane.kept`):
  the text drawn and laid out, about 72 MB for 2 MB of Markdown and 12 MB
  for 100 KB, which until then is held whether the tab shows or not. Shown
  again, the file is read and laid out again and the page goes back to
  where it was scrolled; a selection and find's marks are not kept. Not
  seen in a running app: nobody waited the ten minutes, and the memory was
  not weighed before or after.
- **A picture of more than 64 million pixels is its description**
  (`Pictures.pixels`): a panorama, a scan at full size, a 200-megapixel
  photo. Making a picture
  small reads it whole first, four bytes a pixel, and a file of a few
  kilobytes can claim a thousand million. A file that could not be read as
  a picture is not tried again until it changes. The pictures kept for the
  next page to show are 48 MB at most, down from 200, so a page opened
  again after others reads more of its pictures again.
- **Dragging the window's edge lays the page out again at each step**, as
  the room beside the column is rounded to a whole point and the column is
  a point wider every other step (`PageView.fit`).
- **A name that is a link shows the file it leads to.** `notes.md` linking
  to a private file is read as `notes.md`. Only a file on disk is read,
  never a pipe or a device, and nothing leaves the machine.
- **A click on a path looks for the file on the main thread**
  (`ViewerLink.existing`), which waits if the path is on a network volume
  that no longer answers.

Left out on purpose, each a place to start:

- Of pictures, only a file on this computer is drawn
  (`Pictures` in `Sources/Manija/Viewer.swift`); one at a web address is
  its description, linked to it (see Decisions). So is a picture inside a
  link, as a badge is (`[![build](badge.png)](https://…)`): Foundation's
  parser gives its description and the link, and not that it is a picture.
  Only PNG, JPEG, GIF, HEIC and WebP are drawn, told from the file's first
  bytes; a TIFF, a BMP or any other kind is its description (see
  Decisions). A GIF shows its first frame, and an SVG is not drawn. A
  picture is read again when the Markdown file changes and the picture
  did too; one unchanged is taken from the page drawn before. Up to 100
  pictures a page, of 30 MB each at most, each kept no larger than 1600
  pixels on its longer side (the widest column, 760 points, on a Retina
  display; larger letters draw it scaled up), and 256 MB of them a page:
  past that, the rest are their descriptions. Drawn off screen to a picture and looked
  at (in a line, a table and a quote, and one wider than the column); not
  seen in a window.
  Code is not colored by its language. HTML in Markdown is not drawn: a
  block of it is shown as written, a tag inside a line is dropped and its
  text kept, a comment is left out.
- Quotes inside quotes are boxed eight deep at most, and lists inside
  lists set in eight steps at most (`Page.quoteDepth`, `Page.listDepth`):
  deeper ones read as the eighth. A page of lists a thousand deep had its
  text far outside the column.
- A link to a heading of another file (`other.md#usage`) opens the file at
  its top: the place after the `#` is dropped (`ViewerPane.follow`). The tab
  would have to keep it until its page is first drawn.
- Only headings have names to jump to, made by GitHub's rules
  (`MarkdownReader.slug`). An anchor written in HTML (`<a name="top">`,
  `<h2 id="top">`) has none: a tag inside a line is dropped with no text
  left to mark. A link to a name the page does not have does nothing, and
  nothing says so.
- A file over 2 MB shows its first 2 MB (`FileText.limit`); the header says
  so. The file is looked at again every 2 seconds while its tab is in
  front, by its size and date, and read whole when either changed.
- A file's row in the sidebar cannot be dragged, to another space or
  along its own (its tab can, along the bar). A file does not move from
  one place of its tab to another, nor out to a tab of its own. The search
  (⌘P) does not list viewers. Which of a tab's places has the keyboard is
  saved by its number among the tab's terminals and files; a state file
  from before files could share a tab reads the same.
- Nothing opens a file by name: there is no Open command and no drop onto
  the window. A file is opened from the Outputs tab, a terminal, or a link
  in another page.

#### Only a whole space moves from one window to another

A space goes to another window from its menu (Move to), from Window > Move
Space to for the one showing (`MoveSpaceBarMenu` in
`Sources/Manija/main.swift`), or by dragging it onto
that window's sidebar (`AppStore.moveSpace` in `Sources/Manija/Model.swift`,
`SpaceDrop` and `SpaceListDrop` in `Sources/Manija/Views.swift`). A single
terminal or a tab dragged out of its window still lands nowhere: a terminal
moves only between the spaces of its own window, a tab only along its own
bar. To move one terminal to another window today, give it a space of its own
first (drag it onto one) and move that. Where a fix would start: what moving
a space does for each of its terminals (`TerminalSession.carryView` and
`wear`) works for one terminal as well; `WindowState.moveTerminal` would have
to take a terminal from another window's space, and `SpaceDrop` looks a
dragged terminal up in its own window only.

What a moved space leaves out:

- It is dropped on a sidebar. A window whose sidebar is hidden takes a space
  from the menus only, and nothing dropped on its terminals or its tab bar.
- The menus name the other windows as the Window menu does. Two windows with
  no name of their own, both showing a space of the same name, read the same
  there.
- Window > Move Space to moves the space showing in the window in front,
  which is how a window with its sidebar hidden sends one. It has no
  shortcut, and the search (⌘P) does not list it. Not tried in a running
  app: `swift test` covers what it lists (`MovingSpaces`), and its moves
  are the ones the space's own menu makes.
- The Git tab's choice of another repository, made for a terminal of the
  space, stays with the window it was made in and is not taken along.
- A page open in the viewer goes with its space, and is drawn again from its
  file in the new window: where it was scrolled to is not kept.

After a space is dragged out of a window that is behind, into the one in
front, that window behind comes forward at the next drag begun anywhere in
the app, over the window being worked in, and that drag is lost if it ends
under it. A click anywhere in between prevents it. This affects someone who
moves or reorders several spaces one after another by dragging; the menu
does not do it. It was seen in the VM, where a program does the dragging,
and not tried with a mouse. Three things were tried and changed nothing:
`NSApp.preventWindowOrdering()` when the space is let go, when its drag
starts (`.onDrag` in `Sidebar`), and at each drag event of a window that is
not the key one (`MainWindow.sendEvent`). What is known: a drag that only
reorders spaces inside a window that is behind leaves that window in front
once it is over, so macOS, or SwiftUI's drag, does bring the window a drag
began in forward; in a move to another window the app brings the other one
forward first (`AppStore.moveSpace` calls `reveal`), and what is left over
is acted on at the start of the next drag. Where a fix would start: what a
click clears, which is probably the mouse-up the window behind never gets,
the drag having taken it.

What was tried, in the VM on macOS 27 with three windows in three themes
(the `windows` scene), a release build: Move to another window from the
menu, of a window in front and of one behind; a script printing a line every
two seconds kept its process and went on printing across each move, and
what was on screen came along; the moved terminals took the new window's
colors, kept them when the window they came from was given another theme,
and followed the new window's when that one was; a drag onto a space of
another window landed above it, and one let go under the list landed last,
with the line showing where; a drag given up left everything as it was;
the last space moved out closed its window, and its terminals went on in
the other after that; Move to New Window, which was greyed out for a
window's only space; a split in the moved space, whose new terminal looked
the same as the old; closing a moved space, which asked about its two
programs and ended them; a space with a Markdown file open beside its
terminals, which came along still open and drawn in the new window's
theme; a new theme for a window holding terminals whose own window had
closed, which they took; the state saved afterwards, which listed each
space under the window it had ended in; and reordering spaces within one
window, over a space and into the room under the list. Not tried: a move
to a window that is minimized, in full screen or on another desktop; a
space with an agent in it (the VM's scene has none logged in), though
nothing about an agent is tied to its window; and letting go of a dragged
space on another app or the desktop.

#### A window's desktop is remembered through calls macOS does not document

AppKit cannot say which desktop a window is on or put it on one, so
`Desktops` in `Sources/Manija/Desktops.swift` uses the window server's own
calls (`CGSCopyManagedDisplaySpaces`, `CGSCopySpacesForWindows`,
`CGSMoveWindowsToManagedSpace`), looked up by name. On macOS 27 an invisible
test window was read, moved to another desktop and back with them, and the
app put its windows back on their desktops across a quit. A window just
ordered front is on no desktop as far as `CGSCopySpacesForWindows` says, so
`move` moves it without asking where it is first. If a release drops or
changes these calls, windows open on the desktop in front as before. Not
tried: across a restart of the Mac (desktops are saved by the name macOS
keeps for them, which is taken to last); with several displays. Known
limits:

- The window opens on the desktop in front and then goes to its own, so it
  can be seen for a moment.
- The window that had the keyboard at the last quit is brought forward last,
  and macOS may switch to its desktop when it is.
- A window in full screen, or set to show on all desktops, is saved without a
  desktop and comes back on the one in front.

#### What a terminal keeps, how it follows a resize, and which rows are drawn again

- **A terminal keeps 4 MB of what scrolled by** (`scrollback-limit`,
  `Palette.scrollbackBytes`), where libghostty's own default is 10 MB: less
  to scroll back to, find in and select, the same for every terminal and
  with no setting. A terminal that has filled it holds up to 6 MB less.
  How much that comes to with a real set of agents was not measured.
- **A terminal keeps 32 MB of the pictures a program drew in it**
  (`image-storage-limit`, `Palette.pictureBytes`), where libghostty allows
  320 MB a screen, so the oldest go sooner in one that shows many. Not
  tried with a program that draws pictures.
- **A tab out of view takes a window's new size a fifth of a second after
  the last change** (`WorkArea.settled`), so that dragging the window's
  edge sizes the terminals showing, not every terminal of the window at
  each step. A tab shown inside that fifth of a second is sized as it
  shows. Seen in the VM on 2026-12-31 with shells: the window made smaller
  and then larger, and the tab that was out of view shown at once each
  time, came up flowed to the new size. A tab left inside that fifth of a
  second goes back to the size before the change and then to the new one:
  two sizes for its program where one would do. Whether a hidden terminal
  got every step before, and what this saves, was not measured.
- **Claude Code, OpenCode, Gemini CLI, Qwen Code and Crush get a new size
  at most every 96 ms while their pane is resized** (`ResizePace`), the
  first at once and the last always: each draws its whole screen again for
  every size. Between two of them the screen stays at the old size for a
  moment, which can read as a jump. A shell and the other agents are sized
  at every step. The list and the figure are the terminal package's own
  note on such programs. No agent was watched through a drag.
- **The sidebar's rows, the tabs and the panes are compared before they are
  drawn again** (`TreeRow`, `TabItem` and `TerminalPane` are `Equatable`),
  so a change of tab or of focus, or Command held, draws the few that
  changed and not one or two for every terminal. Anything a row shows that
  its comparison leaves out would stay on screen as it was. Seen in the VM
  on 2026-12-31: the marks of the tab and the space in front followed each
  change. Not timed. A file's pane (`ViewerPane`) is not compared: it is
  given closures, which never compare equal, and is drawn again as before.

### Agent status

#### An agent is found only among the processes of the foreground job

`ForegroundJob` in `Sources/Manija/Agents.swift` takes the process group
the terminal has in front, every process of it and, below them, any process
in front of a terminal of its own (`script`, `expect`), breadth first and at
most 64 of them. The agent nearest the top is the one shown. What it misses:

- An agent that is not a process on this Mac, or not one under the job: in
  tmux (the server runs it, not the client in front), over ssh, in a
  container. Only its screen is there, and status is not read from the screen
  alone, since a process says which agent it is and an unknown screen would
  be guessed at.
  Closing such a terminal asks about "tmux" rather than the agent, and
  startup files that attach to tmux (oh-my-zsh's `ZSH_TMUX_AUTOSTART`) put
  every terminal in this state. Reading tmux's panes
  (`tmux list-panes -F '#{pane_pid}'`) would be where to start; screen and
  zellij are the same.
- An agent past the first 64 processes of a large job, as in a build that
  runs one at its end.
- A launcher is not resumed as itself: an agent under `ollama launch pi` is
  saved and typed again as `pi --session <file>`, with the variables of its
  own that it was given. That the model `ollama launch` set up comes back
  with it was not checked.
- Two agents side by side at the top of a job (`claude -p … | codex exec -`)
  show as the first.
- An agent started inside a program that was already running with none in
  it, from an editor's terminal or a multiplexer's client say, is known up
  to five seconds late. A job listed for ten seconds with no agent in it
  is listed every five after that (`JobPace`): listing one has the kernel
  go through every process there is, and a program that is no agent had
  that done at every look for as long as it ran. When a job is due is
  tested (`Pacing`); what it saves was not measured.

#### A quiet agent's files are read every ten seconds

An agent's sub-agents, the commands it left running, the folder it works
in and the mode and model its session's file says are read from its files
every second while anything goes on: it is at work, has a sub-agent or a
command of its own running, or its screen or title changed in the last ten
seconds (`FilesPace` in `Sources/Manija/Model.swift`). Past that they are
read every ten seconds. So something written to them with nothing showing
on a screen that has been still for ten seconds, a sub-agent or a command
started from outside the terminal say, shows in the Agents tab up to ten
seconds late. None of the agents read today is known to do that. Hearing
of a change from the file system (a watch on the session's folder) would
be where to start.

#### Status is read off the screen

`AgentScreen.status` in `Sources/Manija/Agents.swift` matches the title
and the last lines of the screen against one set of rules for every agent.
"Error" is the least reliable: it needs the failure to be among the last
lines. An agent whose wording changes can be misread until the rules follow.
While an agent is showing one of its sub-agents, the status is that
sub-agent's screen, not the main conversation's. The rules for Codex 0.172,
OpenCode 2.3 and Pi 1.5 (OpenCode's "Permission required" prompt, Pi's
"⠹ Working" line, which it draws on screen rather than in its title) were
taken from their real screens in tmux, not from the app.

What the screen says is then weighed against what the agent has running
(`TerminalSession.settleStatus`): an agent at its prompt with a sub-agent at
work shows as working, and one with a background task as "in background".
When several apply, the order is error, waiting for you, working, done, in
background, idle. Done goes before in background on purpose: a turn that
ended unseen has something to read, while a background task needs nothing
until it reports.

#### Sub-agents are listed only while they run, from files no agent documents

`SubAgents` in `Sources/Manija/SubAgents.swift` reads each agent's own
records, none of which is a documented format; if one changes with a release,
that agent's rows stop appearing and nothing else breaks. A sub-agent that has
finished is dropped, though the agent can still open it.

- **Claude Code**: the `subagents/agent-<id>.meta.json` files under a
  conversation. One that ended its turn to wait on a shell of its own counts
  as finished, though Claude Code still lists it.
- **Codex**: each sub-agent's own rollout, whose header names the
  conversation that started it (`session_id`) and its place in the team
  (`agent_path`). It is at work from its last `task_started` to a
  `task_complete` or `turn_aborted`. Only rollouts of the last two days
  written since the agent started are looked at. Finding the conversation
  itself is a match (see [Agent resume](#agent-resume)), so two Codex agents
  started in one folder before either was asked anything can show each
  other's.
- **OpenCode**: the sessions under the current one in `session_v2`, busy since
  they were last idle. OpenCode 1 kept no such times, so its sub-agents are
  not listed. The current session is matched the same way as Codex's.
- **Pi** has no sub-agents of its own. Its example `subagent` extension runs
  each as another `pi` process under the agent, and those are what is listed.
  What each was asked is read from that tool's calls in the session file,
  and shown only when the pending tasks and the processes are as many (a
  chain runs one step at a time without saying which, and a parallel run
  past four tasks starts them in batches); otherwise they are listed as
  "sub-agent". Another extension that does it differently is not seen, and
  any `pi` started under the agent by other means is listed too.
- **Codex's and Pi's sub-agents are read from what was added to their
  files** (`TailLog`), not from the end of the file again at every change.
  The first read of a Codex rollout takes its last 256 KB and of a Pi
  session its last 512 KB: a Codex turn whose start is further back is
  taken as still going while the file is being written, and a Pi call
  made further back, with no result yet, is not listed. A Pi call with no
  result is dropped when a later message of the agent's asks for
  sub-agents: its turn was stopped, and kept, it would stand between the
  calls and the processes adding up, so every sub-agent after it would be
  a "sub-agent" with no title. That takes it that the calls waiting at
  once are of one message, which is how an agent's turn goes and was not
  checked against Pi's code. At most 64 open calls are kept per session,
  the newest. Tested on made-up files (`SubAgentFiles`), not against a
  running Codex or Pi.

#### Background tasks are found by how each agent runs commands

**Claude Code.** `ClaudeBackground` in `Sources/Manija/Background.swift` takes the shells
directly under Claude Code's process whose script sources its shell
snapshot, and reads the command from the `eval` that ends it. None of this
is documented: if Claude Code changes how it wraps commands, no task shows,
and nothing else breaks. Read from a real Claude Code 2.1.340, with a Bash
call run in the background and a Monitor.

- A command's kind is told by where its output goes: a task's
  `tasks/<id>.output` file for a command, anything else for a Monitor. A
  command run with `!` at the prompt, if it took the same shell, would count
  as a Monitor while it ran.
- A command the conversation does not record as sent to the background (one
  moved there with ctrl+b, one a sub-agent sent there, or one further back
  than the 4 MB read) counts only while the agent is at its prompt with no
  sub-agent at work (`BackgroundTask.left`), and goes by its command, not
  its description. Until then it may be the command a turn is waiting on.
  A sub-agent's commands run under the agent's process as the agent's own
  do, also while the agent is back at its prompt, and each one a sub-agent
  ran was listed as a background command while it lasted. So one moved to
  the background with ctrl+b is not listed while a sub-agent works, and
  shows again when it is done. `swift test` covers the rule (`Background`);
  it was not tried in the app with a real sub-agent in the background.
- Of the commands a conversation records as sent to the background, the
  128 newest are known (`Newest`): the conversation does not say when one
  has ended, so none is ever taken off. One still running after 128 more
  were started is found by its process all the same, and then counts and
  is named as one the conversation does not record.
- A `/loop` waiting for its next turn (`ScheduleWakeup`) and a scheduled
  task (`CronCreate`) have no process, and do not count. A sub-agent started
  in the background counts as a sub-agent, so the agent shows as working.
- Closing the terminal or quitting is said to stop these tasks. The shells
  run in process groups of their own, so the terminal's hangup does not reach
  them, but Claude Code ends them as it exits: a background `sleep` was gone
  once its terminal in tmux was closed.
- Its footer also counts them ("1 shell · ↓ to manage"); that is not read.

**Codex.** `CodexBackground` reads its background terminals from its
rollout and confirms each by its process. Read from a real Codex 0.174.0
with app server 0.175.0, with one command run with a terminal and one
without; Codex's own commands, approved to run outside its sandbox, since
its sandbox could not start them inside the one these checks ran in.

- Every Codex shares one app server (the first one started runs it, and it
  outlives them), so a process under it is taken for a session only by its
  arguments: the session's command as the last one (`zsh -c <command>`), or
  as all of them (`sleep 900`, when the shell runs it in its place). A
  command the shell rewrites otherwise, or one run inside Codex's sandbox
  if that changes its arguments, is not found, and does not count. Two
  agents running the same command can be given each other's process.
- Its rollout is read back 4 MB the first time. A session started further
  back has no known command, and does not count.
- Its states are read as the source of Codex 0.174.0 defines them
  (`WorldStateItem`, `CommandSessionsState`): a whole one is all there is,
  so with no `command_sessions` in it there are none, and any other is a
  merge patch on the one before, where null takes a session away. The
  conversations on this Mac hold 23 whole states, none with sessions, and
  3 patches that take one away. `swift test` covers both with lines made
  up to that shape (`Background`); it was not tried in the app with a real
  Codex.
- Codex lists 16 sessions in a state at most, those with the lowest
  numbers (`MAX_SESSIONS` in the same source). With more open, the newest
  are not listed, and do not count. Read in the source, not tried.
- The command is read out of the JavaScript of its `exec` call
  (`tools.exec_command({cmd:"…"})`), a double-quoted string only; one the
  model wrote another way is not read. With several such calls in one
  script, the sessions its output names are matched to them in order, and
  to none when the counts differ.
- Closing a Codex's terminal ends its background terminals only when its
  app server lets the conversation go: about 50 seconds after, when tried.
  Until then they keep running, under no agent Manija can see.
- OpenCode's Shell and Terminals tabs and Pi were not looked at.

A task is listed by one line, 120 characters at most
(`BackgroundTask.heading`): what the agent called it, or the first line of
its command. Under the pointer its row shows the first 8 lines of the
command, 600 characters at most (`BackgroundTask.tip`). `swift test` covers
both (`Background`); neither was seen in the app.

#### Showing a sub-agent presses keys in the agent's terminal

No agent has a command, option or socket that opens a sub-agent, so
`TerminalSession.show` in `Sources/Manija/Model.swift` presses the keys a
person would, choosing each from what the screen shows. The keys were tried by
hand in tmux against Claude Code 2.1.333, Codex 0.172.0 and OpenCode 2.3.0,
and the parsers against those screens. The click itself has been tried in the
app for Claude Code only (2.1.334), so the app's way of sending ⌥→ and ctrl+x
has not.

- **Codex**: ⌥→ until the end of its status line names the sub-agent
  (`/root/<name>`) or "Main" (`CodexThreads`). It stops when a press changes
  nothing, which is what happens with text at its prompt, where ⌥→ moves the
  cursor instead. A status line configured without the thread shows no name,
  and then nothing is pressed.
- **OpenCode**: escape until no picker is open (a sub-agent's session keeps
  it open, and closing it goes back to the session that started it), then
  ctrl+x ↓, ← to its Subagents tab, ctrl+a if it lists those done, ↓ to the
  row and enter (`OpenCodePicker`). The row the arrows are on is shown only
  by its colour, so the walk relies on OpenCode starting at the first row
  when opened from the main session, as its code does. The list shows five
  rows; a sub-agent further down is not reached. The picker lists what
  OpenCode itself counts as running, which was seen to lag its database for a
  few seconds: a sub-agent Manija lists can be missing from it, and then the
  picker is closed again and only the terminal is shown.
- **Pi** has no view of its sub-agents: a click shows its terminal only.

For Claude Code it reads the list it draws under its prompt (`SubAgentPanel`)
and presses Down, Up and Enter. A row shows a sub-agent's description only
until the sub-agent starts on a tool; from then on it shows what that tool is
doing ("Pinging localhost 200 times"), which two of them can share. So the row
opened is checked against the description Claude Code puts on the prompt's
top border while a sub-agent is on screen (`──── Wait one ─`), and when it is
another's the next likeliest row is opened. Seen in Claude Code 2.1.334, by
hand in tmux and with clicks in the app. Known limits:

- Nothing happens while the agent has a question up, or when the list is not
  the last thing on its screen.
- With several lines typed at the prompt, Down moves within them and never
  reaches the list; it gives up after five presses, leaving the cursor lower.
- The likeliest row is one that shows the description, else the row at the
  sub-agent's place in Manija's list (oldest first), else the rest top to
  bottom. Claude Code's own order is not always Manija's: two started at once
  were seen listed in the order they were asked for, not the order their
  files were made. A wrong guess shows another sub-agent for a moment on the
  way.
- Two with the same description are told apart by order only; the border
  cannot tell them apart, and the first one opened is kept.
- When the border shows no description, or one cut to under six characters,
  the row opened is taken as the one.
- If Claude Code changes the list's marks (`⏺`, `◯`, `❯`), its `main` row or
  the border, a click only goes to the terminal, or to the likeliest row.
- **The screen is read again before each key**, as the agents' timer reads
  it, and nothing more is pressed once the agent has a question up (a
  permission, a choice), where the same keys would answer it. One that
  comes up between that read and the key still gets the key. Not tried
  against a real question.

#### Mode is read off the screen too, and from Codex's rollout

`ModeSpec` in `Sources/Manija/Modes.swift` holds, for each agent, the pattern
its screen shows while in a mode and the options that start it in one. The
patterns for Claude Code (2.1.333), Codex (0.172.0), OpenCode (2.3.0) and Pi
(1.5.2, with its plan-mode example extension) were taken from their real
screens. What follows from this:

- **Codex shows only plan mode on screen.** Its permissions come from the
  rollout it writes them to, with each turn and as soon as `/permissions`
  changes them (`CodexSettings`), and before its first turn from its command
  line. Its default (ask for approval) shows no tag, as Claude Code's does
  not. A permission profile of the person's own shows as the preset it is
  closest to.
- **Pi's `--plan` is not seen.** Pi renames its process, which writes over
  its arguments (see [Agent resume](#agent-resume)), so plan mode is known
  only from the "⏸ plan" its extension puts in the footer.
- **Gemini CLI, Cursor Agent and the other agents show no mode.** Each needs
  an entry in `ModeSpec.all`, written from its real screen.
- **OpenCode's "build" counts as asking** and "build auto" as not. What it
  really asks for depends on the permissions in its configuration, which are
  not read.
- **A mode not listed shows** under whatever name the agent gives it, so a
  new or renamed mode is still shown. No mode has a colour of its own.
- **The tag is only in the right panel's Agents tab**, not in the sidebar or
  on the terminal's header.

#### The model badge is read from records no agent documents

`ModelSpec` in `Sources/Manija/AgentModel.swift` says, for each agent, where
its model and effort are found. Claude Code's (2.1.337) and Codex's (0.172.0)
come from their files, Pi's (1.7.0) and OpenCode's (2.3.0) from their
screens; the field names were taken from real files and screens, and from
Pi's footer source, and none of it was seen in the app. A renamed field shows
no badge, with no error. What follows from this:

- **Claude Code's badge follows its answers.** After `/model` or `/effort`
  it changes with the next answer, not at once. A new conversation (`/clear`)
  keeps the last one's until it answers. Before the first answer it shows
  `--model` and `--effort` if given, else nothing: the default in its
  settings, and `ANTHROPIC_MODEL`, are not read.
- **Claude Code's fast mode is taken from `usage.speed` being "fast"**, a value
  not seen here: every answer read had "standard". If fast mode writes
  something else, it is never shown.
- **Ultracode is read from what `/effort ultracode on` prints**, the only
  record of it ("Ultracode on (this session only)…", "Ultracode off"). It is
  counted from when the process started, as it lasts no longer. Turned on
  over Remote Control, or by the word "ultracode" in a prompt (for that one
  turn), nothing is printed and it is not shown. The first look at a
  conversation reads back from its end only to the newest answer, so one
  turned on before that answer is missed; an agent started in Manija is
  looked at within a second of starting, before it answers, so this takes
  one that was running before it was recognized.
- **Codex's effort is shown only when written down.** A turn without one uses
  the model's default, which Codex does not record, and then no effort is
  shown. Its fast tier is taken from `service_tier` being "fast" or
  "priority"; only "default" was seen.
- **Pi's and OpenCode's come off the screen.** Pi's footer cuts the model
  when the terminal is narrow, and the cut name is shown. OpenCode's effort
  (its "variant") was not seen on screen or in its database, so none is
  shown; its model is read from the line its mode is.
- **Gemini CLI, Cursor Agent and the others show no model.** None was found
  in a file per session: Cursor keeps only a default for new chats
  (`cli-config.json`), Gemini CLI's chat files have no model. Their footers
  may show it; each is one more entry in `ModelSpec.all`, written from its
  real screen.

### Usage

- **The card has not been seen in a running app.** It compiles. The reading
  behind it was run on its own against this Mac's accounts: three Claude Code
  folders came out as two accounts with their limits, and Codex's were read
  from its files. The card's layout, folding, the switch in Settings and the
  collector stopping when no card is on screen were not exercised, nor were
  the folded line's tooltips, which name each figure's agent and account.
- **The usage card can show under every tab of the right panel**, not
  only Agents ("Show in every tab" in Settings, under "Show plan usage",
  off by default). It sits under the panel's tabs, not inside one, so it
  stays put when the tab changes. Not seen in a running app either.
- **`showUsage` is read under its old name until 0.1.14-alpha.** The
  setting was renamed `usageShown` in 0.1.4-alpha, so the usage keys share
  a prefix. `Settings.migrate`, run at launch, moves a value under the old
  key to the new one (the old key wins, as only an older version or a
  script writes it). From 0.1.14-alpha on, ten versions later, drop the
  `showUsage` entry of `Settings.renamed`, and `migrate` with its call at
  the top of `main.swift`, before `AppDelegate()`, if no entry is left.
- **Claude Code's limits come from an endpoint that is not documented**
  (`api/oauth/usage`, the one its own `/usage` reads) and from the name its
  Keychain entry happens to have. Either can change with a release; the card
  then says why under the account and shows no numbers.
- **The endpoint refuses often (HTTP 429)**, more so with claude-monitor or
  another reader on the same account. The last numbers stay, with the reason
  under them, until a read succeeds; an account never read shows none. An
  account whose source answered with anything but numbers is asked again
  after twice as long each time, four minutes to half an hour
  (`UsageStore.wait`), or when the endpoint says to, an hour at most; one
  good read puts it back to two minutes. So after a long outage of the
  endpoint its numbers can be half an hour behind its coming back. No
  answer at all, as with no network, is not counted: the account is asked
  again every two minutes, and its numbers are back within that of the
  network.
- **Usage is read only while a card's window can be watched** (`Sight`,
  `UsageStore.watch`): not for a window minimized, covered or on another
  desktop, nor with the display asleep. The numbers are then as old as the
  last time one was, and are read at once when it is again if an account
  of that window was last asked about more than two minutes before: its
  own accounts, since another window's card may have been read all the
  while. A window that starts out of sight is read once before that is
  known. Claude Code's login is read from the Keychain once for a
  collection, where it was read twice for each account. The waits are
  tested (`Pacing`); none of this was seen in a running app.
- **An idle Claude Code's login expires and is not renewed here**, so its
  numbers stop updating until that agent, or another on the account, works
  again. Renewing would take the login from under the running agent.
- **Codex's numbers are as old as the account's last turn**, since they are
  what Codex wrote down, and only the newest rollout files of the last few
  days are looked at. Its Session and Weekly windows were not seen: the one
  real account here is on the free plan, which has a monthly one.
- **An agent with an API key in its environment is left out**, even when it
  is in fact running on its plan login with the key unused.
- **A new account can take a minute to show numbers**: a collection within
  the last minute makes the next one wait, as in claude-monitor.
- **The other eleven agents have no usage.** See
  [agent-support.md](agent-support.md#usage) for why; each is one
  more `UsageSpec` in `Sources/Manija/Usage.swift` once a source is found.
  Pi and OpenCode logged in to a subscription are among them: see
  [Decisions](#decisions).
- **The throttle is per app.** The development and the production app each
  keep their own, and neither knows of claude-monitor's.
- **The Credits line has not been seen with real credits, nor in a running
  app.** No account here uses any. Claude Code's fields are from a real answer
  with them turned off (its own copy, `cachedUsageUtilization` in
  `.claude.json`, 2.1.358): `used` was there at 0, `limit` was null and is
  taken to have the same shape as `used`. If it does not, the line says what
  was spent without the limit. Codex's are from its source
  (`protocol.rs`) and a free account's rollout with none.
- **Codex's credits in use are a guess.** It notes what is left, not what was
  used, so they are taken to be in use while a limit of the plan is at 100%.
  They are as old as the account's last turn, like its limits.
- **Limit resets are not shown.** Claude Code and Codex can both give an
  account a reset of its limits, but the card does not say whether one is
  held. What is known, from the strings in Claude Code 2.1.341 and Codex
  0.174.0 and one read of a real account on 2026-12-09:
  - Claude Code's `/limit-reset` (`cedar_ember` inside it) asks the same
    endpoint with `?cedar_ember=1&skip_spend=1`. That one request returns the
    usual `limits` and a `cedar_ember` block: `eligible`,
    `ineligible_reason`, `at_limit`, `exhausted`, `grants`, `next_grant_id`,
    `weekly_resets_at`, `cooldown_until`, `event_props`. Without the flag,
    the key is there but null. Kinds of reset are `5-hour`, `weekly`, `full`
    and `fable`. Its text says the 5-hour one "uses weekly limit", one a
    week, and others are held until a date ("first expires", "use by"),
    some only usable at a limit. No price appears, and buying more is
    another feature (`/usage-credits`). So a reset seems free of money but
    not of usage, which is not confirmed: what each grant holds
    (`billing_path`, `use_requires_limit` are among the names in the
    binary) was not seen, as the account read held none.
  - It answered `"eligible": false, "ineligible_reason": "surface"` to a
    request from curl. The server seems to decide by which client asks, so
    Manija would likely be refused too. Getting around that means passing
    for Claude Code, which Manija should not do.
  - Codex calls them rate limit reset credits. `chatgpt.com/backend-api/wham/usage`
    returns `rate_limit_reset_credits.available_count`, and
    `/wham/rate-limit-reset-credits` the details (`reset_type`,
    `granted_at`, a status of available, redeeming or redeemed, and when
    one expires, "Does not expire" among them). They are granted, labelled
    "Full reset", and kept apart from the paid `credits` balance, so they
    look free. Neither endpoint was called.
  - Codex writes no resets into its rollout files, which are all Manija
    reads of it. Showing them means asking the ChatGPT backend with the
    login in `auth.json`, the first request made for Codex, and whether it
    too refuses a client other than Codex is unknown.

### Agent resume

- **Credentials are never saved or typed.** Variables whose name has KEY,
  TOKEN, SECRET, PASSWORD, CREDENTIAL or HEADER as one of its words
  (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `ANTHROPIC_CUSTOM_HEADERS`, which
  carries a gateway's login) are recorded by name only
  (`AgentConfig.isCredential`). A count such as `CLAUDE_CODE_MAX_OUTPUT_TOKENS`
  is not one. A session that had one has its command typed but not run, so it
  does not start under the default account; set the variable and press
  Return. An API key given as a command-line option is dropped the same way.
  Keeping them in the Keychain would close this. A setting that only looks
  like a credential (`CLAUDE_CODE_API_KEY_HELPER_TTL_MS`) is treated as one
  too, which errs on the side of not typing it.
- **Some ways of starting an agent are not typed back.** A saved command is
  typed only in the forms the app writes (`AgentResume.isSound`): the agent
  itself, or `node`, `bun` or `deno` running its script with only long
  options before it, or a package runner. An agent started with a short
  interpreter option (`node -r …`) or under Python comes back as a shell. No
  resumable agent is started that way today; one that is would add its form
  there.
- **A saved command is typed only if it is one the app would have
  written, to its last word** (`AgentResume.isSound`). After the agent's
  name, or the interpreter and its script, come the words that resume a
  session and options from the agent's own list of those passed again,
  each with its values, and nothing else: only the start was checked
  before, so a state file someone else wrote could have had a prompt or an
  option of their choosing typed and run. The first word is a name for the
  shell to find or a whole path; one relative to the folder, or with `=`
  in it, is refused. What an interpreter runs is a whole path, an option
  that takes a value has one, and a path stands for a session only with
  Pi, which goes by its session's file. So an agent started by a path
  relative to its folder (`./node_modules/.bin/claude`) is not started
  again. An agent whose record does not pass comes back as a shell.
- **An option whose value reads as a login is left out, and the command is
  then typed but not run**, as with a credential in the environment: a key
  or token by its shape (`sk-…`, `ghp_…`, `Bearer …`, a signed token), an
  address with a password in it, JSON written in place with a name a login
  goes by (`--mcp-config '{… "headers": …}'`, `--settings '{"env": …}'`), a
  `name=value` whose name says so (`-c model_providers.x.api_key=…`). It is
  a guess (`AgentResume.holdsSecret`), on the side of leaving out. An
  option that only looks like one is left for the person to type again:
  Codex's `-c model_providers.x.env_key=NAME` names a variable and holds
  no key. A login in a shape not thought of is saved and typed. A file an
  option names by its path is never read, whatever it holds.
- **The state file is its owner's alone to read** (mode 0600, written
  beside itself and moved into place; `AppSnapshot.write`). One an earlier
  version wrote keeps the mode it had until the app next saves, at the
  next switch away from it.
- **Pi, OpenCode, Cursor Agent and Codex are matched, not known.** None
  records which process is in which session. The match can pick the wrong one
  when a process has moved between sessions of the same folder, and Cursor
  Agent's is not narrowed by folder at all. Codex holds its rollout open only
  when run with `--no-daemon`; by default its background server does, and its
  session is matched among the folder's rollouts, its sub-agents' left out.
  Only rollouts whose `thread-writer-locks/<id>.lock` is there are matched:
  the app server (0.175.0) keeps one for each conversation it has open and
  removes it when one is closed, as `/new` does. Without that, a Codex that
  started a new conversation was matched to its first one. A lock left
  behind by a server that crashed lets a closed conversation be matched
  again. Started as `codex resume <id>`, it is taken to stay in that one even
  after `/new`.
- **Pi comes back without the options it was started with.** Pi renames its
  process "pi", which writes over its arguments in memory, so they cannot be
  read: it is resumed as `pi --session <file>`, and an option such as
  `--provider` or `--model` is not passed again. Its environment, and with it
  `PI_CODING_AGENT_DIR`, is still read. (`ProcessDetails` skips the zeros
  left where the arguments were.)
- **An agent with no session yet** (nothing said to it) comes back as a shell.
  For Claude Code this is checked against its transcript on disk.
- **Only an agent in the foreground when state was last saved is resumed.**
  One that had exited comes back as a plain shell.
- **Only Claude Code has been resumed by the app.** The commands Manija
  types for Codex (`codex resume <id>`), OpenCode (`opencode --session <id>`)
  and Pi (`pi --session <file>`) were run by hand against real sessions of
  Codex 0.172.0, OpenCode 2.3.0 and Pi 1.5.2, and their stores read as they
  lay them out; Cursor Agent was tested with stand-in processes against a
  store laid out like the real one.
- **Other agents are not resumed.** Amp, Gemini CLI, Copilot CLI, Droid and
  Qwen each have a resume command; none was installed to check against. Each
  is one more `ResumeSpec` in `Sources/Manija/Resume.swift`.
- **The command is typed in POSIX shell syntax.** zsh, bash (3.2 and later),
  sh, dash, ksh, tcsh and fish read it back as written; each is in the
  `Quoting` test, and all ran it with oh-my-zsh's paste handling, vi modes and
  fish's own paste. Nushell and elvish have no `&&`, which the command uses
  when the agent's folder is not the shell's, and none of nushell, elvish and
  PowerShell reads `'\''` as a quote; PowerShell also takes a word starting
  with `@` (`@openai/codex` under `npx`) as splatting. A plain `claude --resume
  <id>` needs none of that. In the app, in a VM, none of nushell 0.117,
  elvish 0.22, PowerShell 7.7 and xonsh 0.19 started the agent from a line
  with a quoted folder. Suggested fix: read the shell's name off the process
  at the prompt and write that shell's syntax.
- **Started from another terminal app, the app inherits that app's
  environment.** Variables an agent passes to its children are cleared at
  startup (`AgentResume.forgetLaunchingAgent`). Others are not: cmux's
  variables and its `claude`/`codex` shims on the PATH stay, so an agent typed
  in Manija goes through cmux's wrapper. Launched from the Dock or
  Finder, none of this applies.

### Right panel

- **Processes lists the foreground program only.** A job in the background
  (`&`, Ctrl-Z) is not listed, since the shell is back at its prompt. A shell
  started by hand inside another shows as a process unless it has the shell
  integration.
- **Processes shortens only the executable.** A long path given as an argument
  is shown as typed and cut off at the end of the line.
- **Git follows the agent's folder, when the agent says where it is.** For
  Claude Code that is the folder in its session file, so a session that moved
  into a worktree shows the worktree. For other agents it is the process's own
  folder. An agent that stays in the main clone and works on a worktree
  elsewhere (`git -C …`) cannot be told apart, and the tab shows the main
  clone.
- **The agents' marks are copies, kept up by hand.** A vendor that changes
  its mark keeps the old one here until `AgentLogos.swift` is updated. Crush
  has none (Charm publishes no mark for it) and shows the sparkles symbol.
  Factory's repository, where Droid's mark comes from, states no license:
  the mark is used only as Factory's trademark, to name the agent, and is
  the first to drop if Factory objects. Only Claude Code's mark has been
  seen in the app with the agent running; the others were drawn and looked
  at outside it.
- **The worktree icon is looked up once per folder.** A folder that becomes
  a worktree, or stops being one, while an agent stays in it keeps its icon
  until the agent's folder changes or the app restarts.
- **Git re-reads every 3 seconds while its tab is showing** and Manija is
  the app in front, with no way to turn that off; with another app in front,
  every 20 seconds, and at once on coming back (`Refresh.pause` in
  `Sources/Manija/Support.swift`). While its window cannot be watched at
  all (minimized, covered, on another desktop, the display asleep) it is
  not read, and is read at once when the window can be: until that read
  lands the tab shows what it last read. On a very large repository each
  `git status` may be felt.
  A git that has not finished after 30 seconds is stopped, with whatever
  it started (`Subprocess.run` ends its process group), and the tab then
  says it is not a repository until the next read. One that cannot be
  stopped at all, waiting on a disk that does not answer, holds that read
  for as long as it waits, as it always did. A diff git did not give (it
  ran out of time, or ended with an error) leaves the row as it was and is
  asked for again at the next look.
- **A repository's filter drivers still run.** The Git tab reads whatever
  repository the terminal is in, a downloaded archive with a `.git` folder
  included, and a repository's own config can name programs for git to run.
  `Git.run` (`Sources/Manija/Git.swift`) turns off `core.fsmonitor`, which
  `git status` would run, takes every diff with `--no-ext-diff
  --no-textconv`, fetches nothing and takes no folder for a repository
  that has no `.git` (the next two entries); tests show none of those runs
  anything (`repositoryConfigRunsNothing`, `GitInAFolderNotTrusted`). A
  `filter.<name>.clean`
  driver set for a path in `.gitattributes` cannot be turned off by name and
  still runs when `git status` has to compare a file's contents. A shell
  prompt that shows the git branch runs the same command in the same folder.
  A fix would read the repository's filter settings first and refuse to
  read a repository that has any the person did not set globally.
- **A partial clone is read only as far as it has been fetched.** Git
  fetches an object it lacks by running what the repository's own config
  names for its remote (`remote.<name>.uploadpack`), which in a downloaded
  folder is any command: with HEAD's object missing `git status` ran it,
  seen on this Mac with git 2.54. So the tab's git fetches nothing
  (`GIT_NO_LAZY_FETCH`). In a real partial clone a read that needs an
  object not fetched yet fails. Tried on 2026-12-31 with git 2.98 in a
  clone made with `--filter=blob:none` and moved back two commits with
  `reset --soft`, so that the file staged was one whose earlier text had
  never been fetched: the files were listed as ever, the staged ones had
  no line counts, any of them (one count is taken for them all), and that
  file's diff opened empty and was asked for again at every look. A clone
  without its trees (`--filter=tree:0`) was not tried: a status that
  cannot read one would say the folder is no repository.
- **A terminal inside a bare repository has no Git tab.** A folder laid
  out as one (`HEAD`, `objects`, `refs`, `config`) inside another
  repository is a repository to git, with a config of its own that no
  `.git` announces, and it ran the same command from there. Git is told to
  take none (`safe.bareRepository=explicit`), so in a real bare repository
  the tab says it is not a repository. A work tree made with `git worktree
  add` is read as before, tried on this Mac.
- **The built-in fsmonitor is off for the tab's reads too**, so on a
  repository that relies on `core.fsmonitor=true` to make `git status` fast
  the tab's reads take as long as without it. Telling the built-in daemon from
  a program would take one more `git config` per read.
- **Git is read-only.** No staging, committing or discarding. A diff is plain
  unified text, cut off after 400 lines, or after 2 MB of it when its lines
  are very long, with a line that says more follows.
- **A section lists its first 200 files** (`GitPanel.rows`), with a row
  under them that says how many more there are and lists a thousand more
  at a click. Every file was a row before, drawn again at each read: a
  work tree with tens of thousands of untracked files held the main
  thread every 3 seconds. Tested for how many are listed; the row was not
  clicked in a running app.
- **Git's answer is read up to 16 MB** (`Git.outputLimit`) and git is
  stopped there. A status longer than that, hundreds of thousands of
  files, is taken as far as it came, and the count beside the section has
  a `+` after it.
- **An open diff is taken again only when something it depends on
  changed**: the file's size and dates, the index's, and the log of where
  `HEAD` has been (`Git.DiffStamp`). A change that moves none of them
  leaves the diff as it was until the row is closed and opened: a file
  written again with the same size inside the same nanosecond, or `HEAD`
  moved in a repository that keeps no reflog. Tested with a file changed
  on disk; an open diff seen in the VM on 2026-12-31, not watched through
  a change.
- **Agents and Processes cover the window only**, not the other windows.
- **Outputs are read for Claude Code only.** The reading is the same for any
  agent that writes its conversation as JSON lines (`OutputLog` in
  `Sources/Manija/Outputs.swift`); another agent is one more `OutputsSpec`.
  Codex's rollouts were looked at: files it changes are in `item_completed`
  items of type `FileChange`, images it viewed in `ImageView`, the files its
  commands read in `CommandExecution.parsed_cmd`, and each turn's answer in
  `task_complete`; it writes no pull request record, so those would come
  from its messages' text.
- **Outputs see only what the agent's records say.** A file written by a
  command (`cp`, `curl -o`, a script's output) is listed only when Claude
  Code puts it in Bash's `bashEditDiff`, or when the agent names it in what
  it says (next). A link counts when Claude fetched
  it or wrote it in a reply; links in a tool's output, and in what the person
  typed, are left out. An artifact counts when its link is in the result of a
  call that publishes or edits one. A file that was read and then changed is
  listed once, as changed.
- **What a command made is listed when the agent names it**, under "Named"
  (`AgentOutput.mentions`, `AgentOutput.named`): what is in a code span, or
  where a Markdown link leads, in what it says, when a file or a folder by
  that name is on disk. A conversation that built PDFs with a script listed
  the script and the files it read, and neither the PDFs nor their folder.
  What it leaves out, and what was chosen:
  - A path in plain words, outside a code span or a link, is not looked
    for: it may have spaces in it, and where it ends is a guess. Nor is a
    pattern (`out/*.pdf`).
  - It has to be there when its line is read. One named before it was made
    and not again after is not listed; nor is one gone by the time the
    conversation is read, while one that goes later stays, struck through,
    until the app starts again.
  - A name that does not start at the root is looked for in the folder its
    line was said in (`cwd`) and nowhere else: not in the project's folder,
    when the agent has moved from it.
  - Code in a repository and a repository's own folders are not listed
    when named (`CodeChanges.repositories`: in a work tree, not ignored, of
    a type that is code, as a folder's name is): every answer about code
    names some. So a folder in a repository is listed only when git ignores
    it, as it does what a build makes. Outside a repository everything it
    names is listed, code too.
  - Not the folder it works in, one above it, or one above the home
    folder. Any other folder is listed, the system's too (`/tmp`).
  - What a sub-agent names is not taken (`isSidechain`), nor what the
    person or a tool's output names.
  - A file it named is listed once, as named, and no longer under Changed
    or Read. One of its own (its scratchpad, memory, plans) is there too,
    not under Agent. One file is one row by whatever name it was given, in
    every section: another case, on a disk that takes either, or a link to
    it (`Outputs.Status.File`, the disk and the number `stat` gives; named
    before changed before read). So two names for one file, hard links,
    are one row as well, and the row has the name as the agent spelled it.
    No two rows of the conversation it was written for were one file.
  - Named is not newest first, as the other sections are, but in the order
    of what the work was for (`Outputs.ranked`): what is still there before
    what is gone; files before folders; what an answer that ended a turn
    named (`stop_reason` `end_turn`) before what was named in passing,
    between calls of its tools; a document or a picture before text, and
    text before code (`CodeChanges.rank`, by the file's type); then the
    newest; and of one answer's, the first said. Newest first put two
    notes changed minutes before, and three folders, above the PDFs the
    work was for, which fell under "Show all". The cost: an old picture
    stays above a text written now, and a folder is under every file, the
    one that holds them too. The last answer before a person's next
    message was marked `end_turn` 335 times of 345, in 40 conversations
    of Claude Code 2.1.330 to 2.1.345 on this Mac; one marked otherwise
    counts as said in passing.
  - A folder goes by when it was named, not by its own time, which changes
    with whatever is put in it, by Finder too. An app, or any other folder
    Finder shows as one file, is among the folders.
  - Each such piece of text is looked for on disk as its line is read: 27
    of them in that conversation's 12 answers, 1.1 ms in all, and 46 in the
    34 answers of one about code, 1.2 ms, in a debug test build on this
    Mac. Not measured in the app.
  - A name on a volume that does not answer (a network share gone away)
    holds the reading up while the disk is asked, as a file read from one
    already did each time the tab looked.
  - "Named" is a choice of word for the heading.

  `swift test` covers it (`OutputLinks`, `ClaudeOutputLines`,
  `CodeOrContent`). The list was drawn to a picture off screen, with
  made-up rows, in Dark and Light, and looked at. The reading was run on
  that conversation (23 MB), read-only: it lists the two PDFs still
  there first, then four files of text and code, then the folder the PDFs
  are in and eight more folders. Not tried in the VM. The development
  build was looked at by hand once, which is where the first order, newest
  first, was found wrong; the order above was not looked at there. No row
  was clicked: a folder is to open in Finder as any other does
  (`Opening.open`).
- **Outputs are listed by when they were last named, or a file by when it
  last changed on disk if that is later** (`Outputs.read`, one `stat` a
  file each read, in place of the check that it is there). So a file a
  script, a build or the person changed since moves up, and its row's time
  is that change. Anything else that touches a file counts too: a formatter,
  or a `git checkout` that rewrites it, puts it on top. A file only read
  goes by the later of the two, not its disk time alone, or one read a
  minute ago and unchanged for a year would sink. Pull requests, artifacts
  and links have no date to look at and go by the conversation alone: a
  push to a pull request does not move it.
- **Code or content is told by the file's type alone.** The system's types
  decide (`CodeChanges.isCode`), with a source-code type asked for first,
  so `.ts` is TypeScript rather than a video. A type the system does not
  know is code, which takes in Go, Rust, Kotlin and the like, and any prose
  format outside the short list kept for those it lacks (`mdx`, `rst`,
  `adoc`, `asciidoc`, `org`, `textile`, `rdoc`, `pod`). HTML, JSON, YAML,
  CSS and other text that is not plain are code: an HTML report checked into
  a repository is left to the Git tab. A repository's own say
  (`.gitattributes`' `linguist-documentation`) is not read.
- **Whether git ignores a file is asked once per file**, with `git
  check-ignore` through `Git.run`, a hundred files a call, and kept until the
  app quits, or until 4,096 answers are held, when all are let go. A file
  that comes to be ignored, or stops being, keeps its place until then. A name with a quote, a backslash or a control character
  in it comes back from git quoted and is taken as not ignored. A repository
  git cannot be run in has none of its files taken for code. The work tree a
  file is in is found by looking for `.git` up from it, as `Worktree` does,
  without running git.
- **The agent's own folders**: its configuration folder, as resuming finds
  it (`LiveSession.root`); folders in there its files are shown by
  (`OutputsSpec.folders`: Claude Code's `plans`, and the `memory` beside the
  session's file); and a workspace its conversation names
  (`AgentOutput.Kind.workspace`; for Claude Code the scratchpad of its
  `environment` record). A file in two goes by the deeper, so a memory file
  reads "memory", not the configuration folder's path. Memory and plans
  are where Claude Code keeps them by default: settings that move them
  elsewhere are not read, and files there are listed with everyone else's. Files elsewhere that are still the agent's, such
  as Claude Code's background task output under `/tmp/claude-<uid>` outside
  the scratchpad, are listed with everyone else's. `/tmp` and
  `/private/tmp` are taken for one place; other links are not followed.
- **The Git tab finds the agent's other repositories by reading its
  conversation**, as the Outputs tab does and with the same cache, every 3
  seconds while it is showing, for agents whose outputs are read (Claude
  Code). One it changed a file in only from a shell command that Claude Code
  did not record in `bashEditDiff` is not found. Each one listed is read
  with `git status` on every look, so an agent that worked in many
  repositories makes each look that much longer.
- **A repository picked in the Git tab is kept for its terminal only**, in
  the window and not saved: another terminal starts at its own, and coming
  back to the first shows the one picked.
- **The Git tab's pull requests are matched by repository, not branch.**
  It shows those the agent's conversation named whose GitHub repository is
  one of the shown repository's remotes (from its config, nothing asked of
  GitHub). Claude Code's `pr-link` record names no branch, and the branch
  its lines carry is the session folder's, which was wrong for a pull
  request opened from a worktree. So one opened for another branch of the
  same repository shows too.
- **Merged pull requests are known only as far as the last fetch.** Both
  tabs leave out a pull request once it is merged, which they take it to be
  when the remote's default branch, as the
  clone last fetched it (`refs/remotes/<remote>/HEAD`, else its `main` or
  `master`), has the commit GitHub made for it: `Merge pull request #N
  from ...` or a squash's `... (#N)`, among its newest 5,000 first-parent
  commits. Nothing is asked of GitHub (`Git.mergedPullRequests`). So one
  merged since the last fetch or pull is still listed; one merged by
  rebasing, or squashed with its subject edited to drop the number, always
  is; and one closed without merging is listed like one still open. So is
  one merged into a branch other than the default: a stacked pull request
  merged into the one below it, or one merged into `develop` while the
  default is `main`, even after `develop` lands. Each repository is looked
  at again every ten seconds at most, and a log that failed (thirty
  seconds and more) not until its branch moves. The numbers are taken as
  the remote's own: a fork whose default branch was
  synced from its upstream carries the upstream's numbers, so a pull
  request on the fork with the same number would be wrongly left out. The
  Outputs tab looks only in the repositories the Git tab shows (the
  terminal's and those the agent changed a file in), so a pull request on
  a repository with no clone among them is always listed.
- **The Git tab's latest pull request comes from the end of the
  conversation, on trust until the rest is read.** Claude Code writes its
  `pr-link` record again on later turns, so the tab reads back from the end
  of the file until it finds one (at most 4 MB), then only what is added
  (`LatestLog`): a few milliseconds once, however long the conversation.
  Its earlier pull requests, and those only named in the conversation,
  join as the Outputs reading catches up, which takes a few looks for a
  conversation of tens of megabytes. Once it has, a latest one that reading
  did not find is dropped (below), so a wrong one can show for those few
  looks.
- **A pull request is the conversation's only from a command's result,
  never from `pr-link`.** Claude Code writes `pr-link` from what it reads
  off a command's output (`gitOperation`), and keeps writing it every turn:
  a command whose text mentions `gh pr create` and prints other pull
  requests' addresses (one reading conversations, say) made it name one it
  never opened, for good. So the Outputs reading takes the `gitOperation`
  of the result, and one it says was made only when its address is a line
  of the output on its own, as `gh pr create` prints it
  (`ClaudeOutputs.pullRequest`), and only when it is the one pull
  request's address in that output, and the command did not read
  conversations (below). A `gh pr create` run with other pull requests'
  addresses printed in the same output is not listed.
- **Links the agent repeats from other conversations are left out.** An
  agent that reads conversation files (working on this app, say) and
  quotes a link from one would list another session's link as its own.
  A tool call whose command, path or pattern names Claude Code's folder
  for them (`/.claude…` followed by `/projects`, `/sessions` or `.jsonl`,
  but not its own `tool-results`, `memory` or a `.claude/worktrees` folder;
  never a publishing call; `ClaudeOutputs.readsConversations`) has the
  links in its result kept aside, and the agent's text giving one of them
  later is not taken as an output. A configuration folder named without `.claude` is not seen; a
  link of the agent's own that it also read there is left out; and links
  a sub-agent read there and put in its report, which the main agent then
  repeats, are still listed.
- **Sections folded in the Outputs tab are not kept.** They start as they
  always do (Read and Agent closed, the rest open) whenever the terminal in
  front changes, the same as "Show all".
- **A link is shown by its title only when its address reads as ids.**
  The title is the one the conversation gives it, nothing is asked of the
  site: the words of a Markdown link, `[title](url)`, in what the agent
  wrote (the latest it gave, which a later bare mention keeps), else the
  page title a web search it ran gave for that address.
  Whether an address reads as ids is a guess from the words of its path and
  query (`AgentOutput.isReadable`): a long number, a word of letters and
  several digits, letters with hardly a vowel, or a very long word. A
  readable address with a title keeps showing its site and path. A bare
  link the agent gave with no search behind it has no title, and one
  given different words in two places shows the latest. A link with
  parentheses in its address is cut at the first one, title or not.
- **An artifact's title is the one its conversation was told.** Read from
  the publishing call's result on disk, never asked of claude.ai: a page
  renamed later keeps its old title here, and one published with no title
  in its result shows "Artifact" and the start of its id. Outputs make no
  network requests at all.
- **Outputs leave secret-looking links out**: sign-in pages (`oauth`,
  `/authorize`, `/login`, `/callback`) and any link whose query has a name
  with token, code, key, secret, signature, sig, password, auth, credential
  or session in it (`AgentOutput.isSecret`). A link that carries one some
  other way is listed.
- **Outputs are the current conversation's only.** After `/clear` or
  `/resume` the tab follows the new one; the old one's are not kept. At most
  400 of each kind are kept per file, the oldest dropped.
- **A long conversation is read a piece at a time**: at most 8 MB a look,
  every 2 seconds while the tab is showing (every 20 while another app is in
  front), so a 70 MB one takes about 18 seconds to list in full, with a
  spinner until then. Once caught up a look reads only what was added
  since. Where each file was read to is kept by conversation, for the 32
  read last (`OutputLog.conversations`), each with all of its files, its
  sub-agents' with its own: more conversations than that looked at in
  turn, which takes as many windows with the tab showing, would each be
  read again from the start. It was first kept by file, for 128 of them,
  and a review found that a conversation of more files than that kept
  none: read in the same order at every look, each was forgotten just
  before its turn. The same holds for what is remembered of a file by its
  date (`FileMemo`, 512 files): a conversation that started more
  sub-agents than that since its agent did has their files read at every
  look, as all of them were before. A line longer than 4 MB is skipped to
  its end (`OutputLog.longest`), and what it named is not listed.
- **The record names are Claude Code 2.1.334's** (`pr-link`, `gitOperation`,
  `bashEditDiff`, `structuredPatch`). They are not documented and can change
  in any release; one renamed lists nothing of its kind, with no error.
- **The agent row in two lines was drawn, and run in the VM in one theme.**
  The row (`AgentRowView` in `Sources/Manija/AgentRow.swift`) was laid out
  off screen from made-up agents and looked at (`AgentRows.pictures`,
  [building.md](building.md)): in all twenty-four themes in a panel 400
  points wide, and in Cyan Dark, Light, Yellow Light and Green Light at 340,
  270 and 200, its narrowest, as well, where its second line gives way
  (`AgentRowFacts.lines`, which `swift test` holds to its order). On
  2026-12-13 a release build was run in the VM with four Claude Code agents,
  in Cyan Dark: the rows in a panel 480 and 200 points wide, a click on
  another row, which takes the folder's line with it, and a click on the
  folder's icon, which opened the folder in Finder. Not tried in the app:
  that click for a folder that is a package, or a file, or gone
  (`Opening.ofFolder`, which `swift test` holds to selecting the first two
  in Finder and doing nothing for the third); the tooltips; and any other
  theme.
- **The two-line row costs more to lay out than the one it replaced, and
  that was timed off screen only.** A second line that does not fit is
  measured against up to six ways to write it (`ViewThatFits`), where it
  was two. Eight rows laid out again all at once, in a release build, in a
  window never shown, took 2.0 ms with the old row at any width; with this
  one 2.9 ms in a panel 400 points wide, 3.1 at 340, 3.8 at 270 and 4.4 at
  200 (medians of 1000, two runs each, on one Mac, 2026-12-13). So a turn
  that lays every row out again, as each step of dragging the panel's edge
  does, takes about twice as long as it did in a narrow panel, and about 0.5
  ms a row there. It was not measured in the app with agents at work, nor in
  the VM ([performance.md](performance.md)); one title changing lays out
  less than this. Working the widths out once (the texts' sizes, kept as
  `SelectableLabel` keeps its own) and picking the line by sum would bring
  it back down.
- **The row's quiet tone is faint on the row in front in the light colored
  themes.** The model and the mode are in the theme's `dim`, a tone under
  the space's `muted`, which they were in before. Worked out from the
  palettes, `dim` on the panel is 3.2 to 6.6 to 1 across the themes, and on
  the selected row's fill 2.8 to 4.4: under 3 to 1 in Yellow, Green, Cyan
  and Orange Light, where `muted` is 4.0 or more (WCAG asks 4.5 of text this
  size). It reads in the pictures, less easily than the rest, which is what
  a tone down was for; nobody with poor sight has looked at it. `dim` is
  also what a Processes row's space and a sub-agent's kind are in, so
  darkening it in the light themes would lift all three; `muted` on the row
  in front alone would lift only this one.
- **A folder's mark with Option held was tried in the app on the Git tab's
  header only.** With Option held, a click on a folder's mark opens a
  terminal there (`TerminalOpener` in `Sources/Manija/Outputs.swift`). On
  2026-12-14 a release build was run in the VM on the Git scene, which has
  no agent: such a click on the mark over the Git tab's header opened a
  terminal in the repository, in a new tab after a tab already split
  across, and on the right of a tab with one terminal, where what was typed
  next went to it; a plain click still opened the folder in Finder; and New
  Terminal Here in the header's menu opened one too. Not tried in the app,
  each needing an agent there: the agent row's icon; the Outputs rows,
  their folder mark and the click with Option held on a row that is a
  folder or a file that is gone, which the row's tap hears and not a
  button; and the list of repositories, which has to close as the terminal
  opens (`RepositoryChoices.close`), or it would keep the keyboard. The
  tooltips were not looked at. `swift test` holds where the terminal goes
  and the folder it starts in
  (`ViewerTabs.aTerminalOpensInAFolderWhereAFileWould`,
  `ViewerFiles.aTerminalOpensInTheNearestFolder`), not the click.
- **A real Option key turning a folder's mark into a terminal's was not
  seen in the app.** agent-desktop cannot hold a key down while a capture
  is taken, and the Option key it presses reaches the app with no key
  marked as down. So on 2026-12-14 the VM ran a copy of the app made for
  the look, never kept, that took a click's keys for the key's as well: the
  mark over the Git tab's header, on show all the while, went from a folder
  to a terminal and back as clicks came with Option and without, and the
  app heard the Option key change while a terminal had the keyboard.
  `swift test` draws the mark off screen before, while and after Option is
  down (`AgentRows.aFolderMarkIsATerminalsWhileOptionIsDown`). Not seen at
  all: the agent row's icon, which follows the key only with the pointer on
  its row, and the marks in the list of repositories.
- **The circle behind a folder's mark under the pointer was looked at on
  the Git tab's header only**, in the VM on 2026-12-14, in Dark and Yellow
  Light (`markHighlight` in `Sources/Manija/Outputs.swift`): 24 points
  across around the 20 of the mark, there with the pointer on the mark and
  gone with it beside it. Not looked at: the agent row's, 18 points across
  so as to stop a point short of the path, on the fill of the row in front;
  one on an Outputs row, over the row's own tone; a terminal's mark in it;
  and any other theme.
- **The viewer's own folder button only shows the file in Finder.** It is
  in the viewer's header, not in the panel, and was left as it was: no
  terminal with Option held, and a mark that does not change.
- **Only the row in front shows its folder.** The others give it in their
  tooltip, where it can be neither copied nor opened, and which does not say
  whether it is a git worktree: click the row first. A row's menu with Copy
  Path and Open in Finder would reach it without that; `AgentRowView` is
  where it would go.
- **An agent that does not title its terminal has a row led by whatever the
  title is**: the shell's title (often the folder or the command), or
  "Terminal" when nothing set one. Which agent it is is still in its mark, on
  the row's second line.
- **An agent's title can carry its own mark** (Claude Code's "✳", a spinner
  frame while it works), which then sits beside the row's status icon. It is
  shown as the tab shows it, not stripped.
- **A sub-agent row and the Processes rows keep their old layout**: no
  badges, and in Processes the space as plain text.

### Window title

- **A long title is not centred.** The brand row shows the title alone, on
  the sidebar's centre line, with no logo. Centring needs as much room on
  its right as the window buttons take on its left, so a title too long
  for that, or any title in a narrow sidebar, starts after the buttons
  instead and is cut with an ellipsis at the edge; it changes place as
  the sidebar is dragged across that width.
- **A renamed window in the development app no longer says Manija Dev** in
  its sidebar or in the Window menu; only the menu bar still does.

### Emoji

- **The picker leaves out skin tones and joined emoji** (families,
  professions). It lists single-character emoji and flags from what the system
  knows; the rest would need a bundled Unicode data file.
- **The grid is in Unicode order**, weather and nature first, not smileys
  first as the system picker has it.
- **Names are Unicode's own**, so a few read oddly as a space's name ("Ear Of
  Maize").

### Performance

#### Most of the memory is graphics that libghostty keeps

With twelve terminals open, about 490 MB of the app's footprint was
measured, of which some 400 MB is graphics memory (IOSurfaces and Metal
buffers) that libghostty allocates. A terminal in a tab out of view stops
drawing (`isSurfaceVisible`); with the whole window out of sight the
footprint was about 215 MB. The app's own heap was about 40 MB. How that
memory divides among the terminals is not known. It was put at around
30 MB a terminal, but the drop with the window out of sight was the same
with eight agents as with these twelve terminals (489 to 213 MB,
[performance.md](performance.md#windows-and-animation)), which reads as a
cost of the window or the process more than of each terminal. Measuring
one terminal more and one fewer is where to start. Releasing a hidden
terminal's buffers would have to happen in libghostty: taking its surface
down and making it again would end its shell, which the surface runs.

#### The terminal in view is drawn on the main thread

The package draws a surface from a display link delivered to the main
thread (`TerminalSurfaceCoordinator.tick`, then `ghostty_surface_draw`):
with a busy agent on screen that was 5 to 18% of the main thread's time.
Ghostty's own app draws on a renderer thread. Anything else the main thread
does (SwiftUI, the agents' timer) delays the next frame, which is why the
rest of the app keeps its work there small; moving the drawing itself would
have to happen in libghostty-spm.

#### An agent's title still costs a little while it animates

Coding agents animate a spinner in their window title, about ten frames a
second while they work. The sidebar, the tabs and the Agents tab show a
changing title at most four times a second, and not at all while no window
of the app can be seen (`TitlePace` in `Sources/Manija/Model.swift`). Each
change still reaches the package's own `TerminalSurfaceView`, which observes
the whole `TerminalViewState`: with eight agents at work and the app hidden
that was about 4% of a CPU of the 7% left. Only libghostty-spm can narrow what
that view observes.

#### What the app uses at rest was not measured again in the running app

The installed 0.1.10-alpha was sampled on this Mac with 68 terminals open,
45 of them agents and one at work: 21% of a CPU, 13 of it the agents' timer
on the main thread and 5 the reads of their files
([performance.md](performance.md#what-is-looked-at-again-and-again)). What
was changed since was timed with `Benchmarks.look` only, against one agent's
real screen size and files: a look at an agent that has not changed went
from 1,011 µs to a comparison, and a read of its files from 363 µs every
second to 244 µs every ten. Not measured: the app itself after the change,
at rest and with agents at work, which needs a build run with as many
terminals in the VM, or the next release read in Activity Monitor.

#### Every terminal is still looked at twice a second

A look at an agent whose screen has not changed still asks the terminal
which process group is in front, reads its screen from libghostty to
compare it, and asks the kernel about the agent's process: some 10 to
25 µs for each of the first two, going by the samples of 0.1.10-alpha, not
timed apart. For 68 terminals that should be under 1% of a CPU, seen or not.
libghostty knows when a screen changed (it asks for a frame then), but the
package says so for a whole window's terminals at once, not for each: with
that, a screen that did not change would not be read at all.

#### The Git tab runs git every three seconds while it can be watched

Each look runs five `git` processes for the terminal in front (where its
repository is, its status, its line counts staged and not, its remotes):
25 ms of CPU in this repository, under 1% of a CPU, more in a large one.
Every ten seconds two to four more for each remote on GitHub, for the pull
requests merged there, and one more for each open diff whose file changed.
Every 20 seconds while another app is in front, and none while the window
cannot be watched (`Refresh.pause`). Left as it is: only what `git status`
reads says that a file changed. Watching the folder for changes would be
where to start.

#### Display-link threads start and stop about nine times a second

Seen in the same samples, with one agent at work in the tab in front: 90
`CVDisplayLink` threads in ten seconds, each one or two frames long. They
do next to nothing (2 samples of 1,269 at work), and which link it is, the
package's or SwiftUI's, was not found.

#### The pointer over a terminal was timed in a test, not in the app

What a move of the pointer costs with Command held
([performance.md](performance.md#the-pointer-over-a-terminal)) was timed
with `PointerBenchmarks`, on a terminal with no shell in a window never
shown. Not measured: the same in the running app, with a window shown and
agents at work.
Left as it is: over text with no spaces in it, each cell the pointer
reaches with Command held still takes about 0.1 ms on the main thread,
most of it in going through the row a character at a time
(`WrappedPath.joined`); and a look at the disk that the pointer has
already moved on from is not stopped, it ends by itself.

#### No benchmark of the running app is kept

The numbers in [performance.md](performance.md) came from a harness that is
not in the repository: a probe built into a copy of the app that timed the
main thread, a stand-in agent, and scripts that ran each build in the VM and
on this Mac. A change that slows the app down is found only if someone
measures it by hand. A start would be the probe behind a build flag and the
stand-in agent under `scripts/`, run through `../manija-vm`.

#### What the pass of 2026-12-31 saves was reasoned from the code, not measured

A pass over the app for speed, memory and power changed what follows, each
from reading the code. Nothing was timed, sampled or weighed before or
after, in the VM or on this Mac, and the figures given when each was
proposed were estimates. What to measure: the footprint with many agents
after long turns, a drag of the window's edge with many tabs, a change of
tab with many terminals, and the app at rest with its window covered.

- Less kept: 4 MB of scrollback and 32 MB of pictures a terminal, a page
  let go after ten minutes out of view, 48 MB of pictures between pages,
  git's answers read as they come and cut at a size.
- Less done at a look: a job with no agent in it listed every five
  seconds, Codex's and Pi's files read from where they were left, the
  Outputs reader's place kept for the files read last, an open diff taken
  only when its file changed, the Git tab's rows capped, the Keychain
  asked once a collection.
- Less drawn: rows and panes compared before they are drawn again, hidden
  tabs sized once a resize settles, and a running time that counts seconds
  for its first two minutes and then changes once a minute (`RunningTime`),
  where three kinds of row counted seconds for as long as they showed.
- Nothing while unseen: the Git and Outputs tabs, a file in the viewer and
  the usage card wait while their window cannot be watched (`Sight`).

#### A window counts as watched by what macOS says of it and of the main display

`Sight` is the window's occlusion together with whether the main display
is awake and the session is the one at the screen, asked twice a second on
the agents' timer and at each change of occlusion. With the main display
asleep and another awake, or the Mac watched from elsewhere with its own
display asleep, the panels wait though someone may be reading them. Not
tried: display sleep, fast user switching, Screen Sharing, a second
display. A terminal's drawing does not go by it, only by occlusion as
before, and neither does the agents' timer (see Decisions).

#### One agent at work keeps every terminal in view of its window drawing

libghostty-spm wakes all of a window's surfaces when one of them has
something new, so with one agent writing, each terminal showing in that
window is drawn again, changed or not. Found by reading the package on
2026-12-31, not measured. Nothing here can narrow it: a wake-up for the
one surface would be a change in the package, and it has not been raised
with its authors.

#### Four smaller costs were left as they are

Proposed in the same pass and turned down, so still there: the cursor
blinks by default, which has a terminal at rest drawn again at each blink;
the reads on a timer run at user-initiated priority, not a lower one;
`Info.plist` has no `NSSupportsAutomaticGraphicsSwitching`, which on an
Intel Mac with two graphics cards may keep the stronger one on (no such
Mac here); and the state is saved at every switch away from the app,
changed or not. None was measured.

### Not verified

- **macOS 14, 15 and 26.** The deployment target is macOS 14 and the compiler
  finds no API newer than that, but the app has only been run on macOS 27.
  `MainWindow.placeTrafficLights` in `Sources/Manija/main.swift` moves the
  window buttons by resizing AppKit's private title bar container view, which
  is laid out differently from one macOS version to the next; that is the first
  place to look if the buttons are misplaced or clipped on another version.
- **Intel Macs.** The production app has an x86_64 slice and it passes the
  build's checks, but it has never been run: there is no Intel Mac here and
  this Mac has no Rosetta for macOS programs.
- **The production build has only been started, not used.** Its Apple silicon
  slice was launched, stayed up and saved its state on quitting; nothing in it
  was clicked through. It is optimized and stripped, which the development
  build that gets used every day is not.
- **The build is not the same on two machines.** Two builds on one machine
  are identical, on the maintainer's Mac and on GitHub's runner alike. But
  the same commit (2b195d5) built on both, each with Xcode 27.2 (27B52) on
  macOS 27.0.1, gave two digests: of the 133 files only the binary,
  `Contents/MacOS/Manija`, differs. Its code starts 128 bytes later in the
  Apple silicon half and 192 in the Intel half on the runner, and its UUID
  differs. The cause is search paths: the link records paths inside Xcode's
  own folder, which is `/Applications/Xcode_27.2.app` on the runner and
  `/Applications/Xcode.app` here, and the runner's link has one more, of
  108 to 155 characters. The script deletes them all before the app is
  signed, but the room the linker made for them stays, and the UUID is a
  hash of the whole output. Relinking a local build with one more path of
  that length gave the runner's binary in every byte but the UUID and the
  hash of the page that holds it; which path the runner adds is not known.
  Nothing else of either machine is in it: no name, time or setting. A
  release therefore cannot be checked by building its tag at home; it is
  checked against another run of the workflow (see [Decisions](#decisions)).
- **The check for the build machine in the bundle reads bytes.** It looks
  for paths in any spelling and for the macOS build, as plain text. Text kept
  as UTF-16 or compressed, in `.car`, `.nib` and `.icns` files, is not seen,
  and neither are the user and host names alone, which can be ordinary words.
  An audit of the 0.1.0-alpha build found nothing of either machine in the
  app, the zip, the feed or the notes.
- **Changes made without running the app.** The following compile but were not
  exercised in a running app: the paste and clipboard confirmation sheet;
  hiding the terminals of tabs that are not showing (so they take no drops or
  pointer events) and the focus hand-over that goes with it; the custom drag
  type for reordering spaces and the reset of a drag dropped outside the
  sidebar; and the privacy descriptions in `Info.plist`. If dragging a
  space no longer reorders the list, the drag type
  (`DragItem` in `Sources/Manija/Views.swift`) is the place to look.
- **Interactions added without being clicked through.** These compile and, where
  noted in their commits, were rendered or driven by a script, but were not
  used by hand: dragging the window by the lower part of the tab bar; dragging
  the sidebar's and the right panel's edges; the emoji popover; the right
  panel's rows, toggle and shortcut; expanding a file in the Git tab; the
  agent wording of the close warning; dragging the dividers between a tab's
  terminals, which was driven in the VM (both dividers, the 120pt stop, and
  the places coming back after a restart) but whose resize pointer was not
  seen.
- **The audit of December 2026 was tested, not run in the app.** Its changes
  compile and `swift test` covers their logic, but no window was opened with
  them: the state saved in the background when the app goes to the back
  (and the save that still waits on quitting and on closing the last
  window); sub-agents and an agent's folder read off the main thread, once
  a second; an agent's process read once rather than twice a second; the
  stricter check of a saved command before it is typed; and the paste sheet
  naming invisible characters. If the Agents tab stops listing sub-agents or
  shows the shell's folder for an agent, `TerminalSession.readFiles` in
  `Sources/Manija/Model.swift` is the place to look.
- **The pass of 2026-12-31 was run in the VM only in part.** A release
  build of it was staged there with shells and no agent. Seen: tabs and
  spaces changing with their marks right, the window resized with a tab
  out of view, the Git tab with a diff open, the Processes tab's running
  times going from seconds to minutes, and a link a script named opening a
  file in the viewer and selecting an app in Finder. Not seen, for want of
  an agent or an account in the scene: the usage card and its waits, a
  resize with agents, a sub-agent walk stopped by a question, an agent's
  saved command refused or typed without an option, the paste sheet with a
  long paste (it shows its start and its end, with the count of what is
  between), a page let go after ten minutes, and anything with the window
  out of sight. Those stand on `swift test` alone (`HardeningTests`,
  `ResumeTests`, `PanelTests`). So does what a review of the change had
  fixed after that build was staged: where the Outputs tab keeps its place,
  a page let go whose file is gone, a diff git did not give, usage for a
  window back in sight, and the tighter check of a saved command.
- **The quit warnings were not seen in a running app.** Their wording and
  which terminals count are covered by `swift test` (`QuitWarning` in
  `Sources/Manija/Confirm.swift`), and the app builds, but ⌘Q was not pressed
  with programs or agents running: the two alerts, Cancel being the default on
  the agents' one, and quitting going through after "Quit" are untried. An
  agent's status is the one last read off its screen, up to a timer tick old.
- **The tab bar and the panel's tabs were swiped by a program, not a
  trackpad.** In the title bar a horizontal scroll view made its content
  6.5 points taller than itself, the part of the bar above it, and a
  trackpad scrolled the tabs up into that and left them there. Each strip is
  now as tall as the bar and ignores the safe area (`TabBar` and
  `RightPanel` in `Sources/Manija/Views.swift`). A throwaway build in the VM
  fed trackpad-style scroll events, with phases, to the scroll view under
  each strip: before the change the content moved and stayed, after it
  stayed put, and the bar looked the same. A real trackpad on a real
  desktop was not tried, and neither was a bar with more tabs than fit,
  which still has to scroll sideways.
- **A double click on the top bars was clicked by a program, in the VM on
  macOS 27, not by hand.** It zoomed the window and brought it back from
  blank parts of the brand row (beside the title, each side), of the tab bar
  (near its top edge and near its bottom, after the last tab, beside the
  window buttons with the sidebar hidden, and across the bar of a window
  with no space), of the row of the right panel's tabs (each end), and of
  the room under the sidebar's list, also after the list had grown. It
  did not from a row of that list, the gutter beside one, the 14 points
  under the last one, the Spaces row, the + button (two tabs opened), a tab, a panel tab, the
  sidebar button, the panel button (its second click lands on bare bar,
  the button having moved away, and still nothing), the title (it renames)
  or the field that opens there, in full screen, or after a drag of the
  window by the bar followed by one click. With the system setting written as
  `None` it did nothing, and as `Minimize` it minimized. Not tried: `Fill`,
  which is answered as a zoom (see [Decisions](#decisions)); a trackpad's
  tap; a second display; and a window whose zoomed size is the size it
  already has, where a zoom has nothing to go back to. Which part of a bar
  does nothing else is SwiftUI's call, not a list kept by hand: the double
  click is a gesture on the bar (`zoomsWindow` in
  `Sources/Manija/Views.swift`), which a button or a tab inside it takes
  first. If a control added to a bar zooms the window when clicked twice,
  it is drawing without taking clicks of its own.
- **Renaming a window was compiled, not used.** Not tried in a running app:
  the double click on the brand row (it sits in the part of the window that
  drags it and that AppKit treats as the title bar), the field taking the
  keyboard, Rename Window in the Window menu, and the title coming back after
  a restart. `BrandRow` in `Sources/Manija/Views.swift` is the place to look.

### Production build

- **Signed ad hoc, not notarized.** There is no Developer ID (see
  [Decisions](#decisions)). Built and installed on the same Mac, it runs.
  Downloaded with a browser or sent by AirDrop, macOS refuses to open it until
  the person allows it in System Settings > Privacy & Security > Open Anyway;
  [installing.md](installing.md) and the release notes give the steps. Installed with
  `scripts/install.sh` it is not held back, because `curl` does not mark what
  it downloads. The signature changes whenever the binary does, so macOS asks
  again for the privacy permissions (Documents, Desktop and so on) that
  programs in its terminals had been given, after each update. A Developer ID
  signature in `scripts/build-prod.sh` would close both.
- **The Open Anyway steps are written from Apple's description, not seen.**
  On macOS 27 `spctl --assess` rejects a copy of the app marked as downloaded,
  as expected, but nobody has clicked through the refusal and System Settings
  with it. The wording in [installing.md](installing.md), on the website and
  in `scripts/release.sh` may be off on some macOS version.
- **The installer has only been run against files on this Mac**, not against
  a GitHub release: the download, the digest check, the refusals and the copy
  work, and the copy carries no quarantine mark. Against the first release,
  finding the latest version (it follows the redirect of `releases/latest`)
  has not run, and the copy it installed was not opened.
- **The installer's digest check guards against a damaged download only.**
  `SHA256SUMS` comes from the same release as the zip, so whoever could
  replace one could replace the other. Building the tag and comparing the
  `sha256` line is the check that says something about the source.
- **One release has been made, 0.1.0-alpha (build 62), on 2026-12-02.** Its
  run got the key from the environment `release`, published, and found
  `appcast.xml` and the zip served at `releases/latest/download`. Downloaded
  from there afterwards, the zip matched `SHA256SUMS`, and the zip's and the
  feed's signatures were valid under `SUPublicEDKey`. No installed copy has
  read that feed yet, and none can take an update from it until a second
  release.
- **Taking a release back has never been tried.** `scripts/yank.sh` turns a
  published release into a draft and makes the one before it the latest;
  there has been no release to try it on. That GitHub then serves the older
  `appcast.xml` at `releases/latest/download` is what its description says.
- **A tag whose run failed stays.** It is not moved or deleted, so the
  version number is spent and the fix goes out as the next one.
- **Sparkle's framework is not built here.** It is the binary Sparkle
  publishes, at the version `Package.resolved` pins, copied in untouched;
  the package manager checks its digest. The build is reproducible in that
  the same pin gives the same bytes, not in that anyone compiled them. It
  carries its headers too, which nothing uses.
- **The terminal library is not built here either.**
  `GhosttyKit.xcframework` is a binary that libghostty-spm's maintainer
  builds from Ghostty's source and publishes with the package, a new one
  most weeks. Nothing here builds it again to compare, so the app trusts
  that build as it trusts its compiler; the package manager checks the
  digest the package itself names. `Package.swift` names one version
  exactly, so a new binary comes in only when that line is changed on
  purpose. Sparkle is still named from 2.10.1 up, with `Package.resolved`
  holding its version: `swift package update` moves it, and the production
  build takes what the file pins.
- **An Xcode the build looks for is checked for Apple's signature on five
  of its tools** (`scripts/xcode.sh`: `xcodebuild`, the Swift compiler and
  build tool, `clang`, `ld`), and `/Applications` is looked in before
  Spotlight is asked: a bundle that calls itself Xcode, left anywhere on
  the disk, is otherwise what could compile a release. The one
  `DEVELOPER_DIR` names, or `xcode-select` points at, is taken as it is.
  The rest of the bundle, and what those tools load, is not checked.
  Passed with this Mac's Xcode; one from the App Store was not tried.
- **No Homebrew cask.** Homebrew's own cask repository is dropping apps that
  do not pass Gatekeeper, so it would need the Developer ID first.
- **The bundled licenses cover Ghostty, libghostty-spm, DisplayLink and Sparkle only.**
  The libraries and fonts Ghostty itself builds in are not covered by the
  notices the terminal package ships (its README says so); theirs are not in
  `Contents/Resources/Licenses`. A fix would start from
  `src/build/SharedDeps.zig` in Ghostty at the commit the package pins.
- **Reproducibility depends on a linker workaround.** The production build
  links with `-objc_stubs_small` because the linker of Xcode 27.2
  (ld-27106.1) otherwise gives one of two binaries at random from the same
  objects: it makes two import slots for `objc_msgSend` and which stub uses
  which varies. With the option, six builds in a row were identical; without
  it, the build at commit 23da6fc gave two results in three tries, so
  `--check-reproducible` could pass by luck. Another Xcode may not need it, or
  may vary somewhere else.
- **One object of the terminal library is marked macOS 15.** In the prebuilt
  `libghostty.a`, `libcxx-verbose-abort-compat.o` is built for macOS 15 and
  the other 135 for macOS 13; the app says macOS 14. It links without a
  warning and looks like a small compatibility shim, but on macOS 14 it is
  one more thing that has not been run.
- **The binary says it was built with the macOS 14 SDK.** The Swift package
  build records the deployment target as the SDK version, in the development
  build as well, though the SDK used is the current one. AppKit turns on newer
  behavior by that version, so the app gets the macOS 14 behavior on every
  macOS. That is what has been running all along; a build through an Xcode
  project would record the real SDK and may look or act differently.
- **No hardened runtime.** It is not needed without notarization and has not
  been tried with the programs the terminals start. With it, those programs
  can be given the microphone, the camera, AppleScript and so on only if the
  app is signed with the matching entitlements.
- **`--install` only looks for a running copy at the path it installs to.** A
  copy of the app started from somewhere else is not noticed.

### Updates

Sparkle, set up in `Sources/Manija/Updates.swift`, `Resources/Info.plist` and
`scripts/release.sh`. The reasons are under [Decisions](#decisions).

- **An update has been seen on screen once, with a test copy.** In a macOS
  27.2 virtual machine, a copy of the production app in /Applications,
  changed only to read a feed from a server in the same machine and to trust
  a throwaway key, showed Sparkle's question at the second launch, was
  offered a build one higher from Check for Updates…, installed it with
  Install and Relaunch and came back as the new version, with the switch in
  Settings following the answer. Before that, a copy outside /Applications
  installed an update when it quit and refused the same zip with one byte
  changed. Not seen: an update signed with the real key, and one with agents
  or programs running, where the quit warning should come first.
- **Sparkle has never read the feed from GitHub.** It is published, and
  `curl` follows the redirects of `releases/latest/download/appcast.xml` to
  it; that Sparkle does too has not been seen. The test feed was plain http
  on the same machine.
- **Whether macOS asks before an update replaces the copy in /Applications
  was not noted.** It guards the apps there (App Management in Privacy &
  Security). The test update went through; if it asked on the way, nobody
  wrote it down.
- **macOS asks again for the privacy permissions after each update**, as
  after any new copy of an app signed ad hoc (see Production build). With
  updates a click away, that is now each time.
- **Losing the signing key cannot be undone.** It is in the maintainer's
  keychain, in one backup, exported on 2026-12-02, and in the secrets of the
  GitHub environment `release`, which cannot be read back. If both go, so do every
  installed copy's updates: [releasing.md](releasing.md#the-feed-and-the-signing-key)
  says what follows. There is no way to change keys without a Developer ID.
- **Every release goes to everyone.** There are no channels: a copy of
  `0.1.0` is offered `0.2.0-alpha` when that is the latest release. Sparkle
  has channels (`sparkle:channel` in the appcast and a delegate in the app)
  if alphas should become opt-in.
- **Nothing checks that version names go up.** The updater orders releases
  by build number, the count of commits, and `scripts/release.sh` checks only
  that every earlier release is behind the new commit. A lower name on a
  later commit is offered as an update. A release from a branch that does not
  contain the earlier tags is refused by the script, so there is no way to
  patch an old version on the side.
- **The update window's notes have not been seen.** The appcast carries
  what is new as a list inside the signed feed itself, taken from
  `CHANGELOG.md`, so nothing else needs signing. The test update in the
  virtual machine had none, so how Sparkle shows them is not known. An item
  is one line of plain text: Markdown in it would show as typed.
- **The whole zip is downloaded each time**, about 11 MB. Sparkle can make
  delta updates; nothing here does.
- **The appcast names the latest release only.** A copy on a macOS too old
  for the latest release is offered nothing, not the last one it could run.
- **The stricter feed has not met a real update.** The app no longer takes
  an unsigned feed once a signed one has failed to verify for twenty days,
  which is Sparkle's own way out (`SUSignedFeedFailureExpirationInterval`
  is 0), and it reads the feed's address from `Info.plist` alone, whatever
  `SUFeedURL` its defaults hold (`FeedSource`). Read in Sparkle 2.10.1's
  source and tested for the address; no update was run with either, so the
  next release is the trial. If a release's feed is ever published
  unsigned, or signed wrong, installed copies stay where they are until a
  good one is published.
- **The Intel half of the updater has never run**, like the rest of the Intel
  slice.

### Distribution

The README, the Homebrew cask, and what the app's side has to keep in step
with the website. The website's own gaps are in its repository,
[Aguantadero-Labs/manija-web](https://github.com/Aguantadero-Labs/manija-web),
in `docs/gaps.md` there.

- **The website says some things a second time.** The list of agents, what
  each gets, the install steps and the requirements are written out in the
  website's `site/index.html` and in the README as well as in the docs, and
  nothing keeps them in step, now across two repositories.
  [agent-support.md](agent-support.md) and [installing.md](installing.md) are
  the ones to trust; a change there needs the same change in the README and
  the site.
- **The README's pictures are the website's**, loaded from
  `https://manija.sh/img/`. Moving or renaming one there breaks the README.
  The README shows whatever the website serves now, not the pictures of its
  own commit, so an older README on GitHub shows today's pictures, and a
  picture retaken for a change that is not released yet shows on the README
  as soon as the website is published. Nothing checks that every picture the
  README names exists on the site.
- **The Homebrew cask can lag a release by up to an hour**, and longer if
  GitHub has turned its workflow off. The workflow in
  [Aguantadero-Labs/homebrew-tap](https://github.com/Aguantadero-Labs/homebrew-tap)
  runs hourly, and GitHub turns a scheduled workflow off after 60 days
  without activity in its repository, which a quiet stretch between releases
  can reach. [releasing.md](releasing.md#releasing-the-next-version) says how
  to run it, and turn it back on, by hand. In the meantime `brew install`
  gives the previous release, which then updates itself.
- **The Homebrew cask leans on Homebrew 7.** It uses `postflight_steps` and
  Homebrew's reading of the installed app's version for `auto_updates` casks,
  both checked with Homebrew 7.0.19 on 2026-12-03: a fresh install opens
  without being held back, a copy Sparkle has already updated is not listed
  by `brew outdated` and is only noted by `brew upgrade`, and an older copy is
  upgraded. Older Homebrew is not checked.
- **The tap refuses a release whose file changed under the same version,
  and still follows a new version whoever published it.** `scripts/bump.sh`
  there stops with an error and leaves the cask alone when the latest
  release has the cask's version and another digest, so a file swapped by
  someone who can write to the releases no longer reaches Homebrew. The
  same person can publish a new version, which the tap follows: it does
  not check the zip's EdDSA signature, and GitHub's immutable releases are
  not turned on (they may get in the way of `scripts/yank.sh`; not tried).
  A file replaced on purpose needs the cask changed by hand. Tried with
  the cask's digest altered, on 2026-12-31.
- **The installer checks more and trusts the same.** `scripts/install.sh`
  takes HTTPS only, from GitHub and wherever GitHub sends it on to, refuses
  a version that is not one, and checks that the zip holds the version
  asked for and that the copy it made verifies. The digest it compares
  still comes from the same release as the zip, and the script itself from
  this repository's `main`: whoever can write to either is trusted. Run on
  2026-12-31 from a local copy of the app into a scratch folder, with
  another version inside and with a version that is none; not run against
  GitHub.
- **`scripts/release.sh` and the release workflow were not run after they
  changed.** A run with no option signs nothing, as `--unsigned` did;
  `--sign` is what it used to do, and `--publish` is as it was. The
  workflow's release job now asks for a tag pushed, and its first step for
  a run the maintainer started. Read, and `sh -n`: the next release is the
  first run of both. If a condition is wrong the job is skipped, or stops
  at that step, and nothing is published.

## Decisions

- **Find in a terminal is libghostty's search, not one of the app's.** It
  runs on a thread of its own, the renderer draws the marks, and it keeps
  up with new output. A search written here would read the scrollback on
  the main thread, where the terminal is drawn
  ([performance.md](performance.md)), and would be a second thing to keep
  right. The cost is that the search has only what libghostty gives it: no
  regular expressions, and its own colors.
- **Too many tabs get arrows over the ends of the bar, and keep their
  width.** The other way is tabs that narrow until they all fit, as a
  browser's do. A terminal's tab is told from the others by its folder, and
  a narrow one shows the start of a path that many share. Scrolling was
  there already; the arrows say that there is more and bring it in.
- **The viewer draws Markdown with Foundation's parser and a text view, not
  a web view or a package.** `AttributedString(markdown:)` reads CommonMark
  with GitHub's tables and strikethrough and names the block each run is
  in; `MarkdownReader` lays those out as one `NSAttributedString` in a
  TextKit 1 `NSTextView`, whose table blocks draw the boxes of code, quotes
  and rules as well as tables. So there is nothing to bundle or keep up to
  date, the page takes the window's theme, and its text selects across
  blocks. A web view with a JavaScript renderer would draw pictures and
  HTML too, at the cost of a second process per page and a script to ship.
  Three things the parser does not do are done here: front matter between
  `---` lines is taken off first (it reads as a rule and a heading), task
  boxes are made from `[ ]` and `[x]`, and the empty cells of a table, for
  which the parser gives nothing, are put back.
- **A page draws the pictures that are files on this computer, and never
  fetches one from a web address.** Opening a page makes no request to
  anyone. A page is often written by an agent or comes with a cloned
  repository, and a picture fetched as the page opens tells its server the
  file was opened, and can carry in its address whatever the page's author
  put there. The cost is a README whose badges and hosted screenshots stay
  links. A button to load them for one page would be the middle way.
- **Only Markdown and plain text open in the viewer; code and data keep
  opening in their own apps.** A click in Outputs on a `.swift`, `.json`,
  `.yaml` or `.csv` file opened an editor or Numbers before, which shows
  them better than a page of plain letters would (`FileFormat.of`). A file
  with no extension is taken only by name (`README`, `LICENSE`), so a
  `Makefile` or a `.env` is not.
- **A link in a page opens a web address, or a file the viewer shows; any
  other file is shown in Finder, not opened.** A page is often written by
  an agent, and a click on a link in it should not start a program or a
  script (`ViewerPane.follow`).
- **A link a program named in a terminal opens what a link in a page
  does**: a web address, or a file the viewer shows, and anything else is
  selected in Finder (OSC 8; `TerminalSession.openFile`). Its words and
  its address are both the program's, and only the words are on the
  screen, so it is not given the trust of a path the person can read
  there, which still opens in its app. The address shows in the pane's
  corner while Command is held over it, as a browser shows a link's. The
  cost is that a PDF or a picture listed by `ls --hyperlink` is shown in
  Finder, one step from open.
- **A file someone else named is opened in an app picked here, and only
  if it is read, not run** (`Opening`; a path clicked with Command held in
  a terminal, Open in Outputs, the viewer header's button for its own
  app). Left to the system (`NSWorkspace.open(_:)`) it opens as a
  double-click in Finder would: on this Mac `.sh` opens in Ghostty and
  `.command` in cmux, which run them, an app or an installer starts, a
  file with no extension that can be run runs, and a link named `notes.md`
  opens what it leads to. So the app is the one for the kind its own name
  says, and only for kinds that are read: text, pictures, films and sound,
  documents (PDF, Word, Keynote). A script of any language opens as text,
  in the app for plain text, whatever app its kind has. A folder opens in
  Finder. Everything else is only selected in Finder: apps and other
  packages (by what a link leads to, not its name), programs, files with
  no extension that can be run, installers, disk images, archives,
  configuration profiles, Terminal settings, `.webloc` and `.fileloc`
  files, and kinds the system has no type for. That is a list of what is
  read rather than of what runs, so a kind not thought of is shown, not
  opened. A few kinds are read by their type and acted on by their apps,
  and are named to be shown (`Opening.acted`): a web archive, which Safari
  draws as the site it names from a file anyone could have written, a Java
  Web Start file, a provisioning profile, a calendar file, a contact card,
  a playlist, a mail message. HTML and SVG still open in the browser: an
  agent's `report.html` is the usual case, and the browser treats it as it
  does any page a link leads to. Whether Safari gives a web archive its
  named site's cookies was not checked. A file given its own app in Finder's Get Info, for that file
  alone, opens in the app for its kind instead. A link in a page still
  only shows such a file in Finder (above).
- **A page reads only the kinds of picture a page usually has** (PNG,
  JPEG, GIF, HEIC, WebP; `Pictures.kinds`). Every picture a page names is
  read as it opens, from wherever on this computer the page says, and a
  page can come with a cloned repository: the readers of the rarer kinds
  are where flaws have been found. A screenshot in TIFF stays its
  description.
- **A picture says how many pixels it has before it is read, and one of
  more than 64 million is not** (`Pictures.pixels`). That many take
  256 MB to read, before the picture is made small; a few kilobytes of
  file can claim a thousand million. Past it are a panorama, a scan at
  full size and a 200-megapixel photo, which show as their description.
  The pictures kept between pages went from 200 MB to 48: a page
  keeps its own while it shows, and the rest are for the next page only.
- **A file's page is let go after ten minutes out of view, its tab kept.**
  A tab left that long is mostly one left for good, and its page is the
  largest thing a viewer holds. Shorter would read and lay out again a
  file someone is going back and forth to; never, as before, held every
  page until its tab closed.
- **Links in a page are underlined, in every theme.** In Dark, Light and
  the greys the accent is the text's color, or nearly; the underline is
  NSTextView's own way of showing a link. Where the accent is the text's
  color the search shows a match by its letters in the text's color and
  the rest quieter (`Palette.accentIsText`), and another window's mark is
  its bars' color where its accent would not show on this window
  (`Palette.mark`).
- **A file opens on the right of the tab in front when that tab is not
  split across, and in a new tab otherwise** (`Space.openFile`). Beside the
  terminal it was opened from, the whole height, both are read at once; a
  tab holds two across at most, so one already split across has no such
  room, and the file is not squeezed under a terminal or put in place of
  one. It was a tab of its own at first, which hid the terminal. The file
  takes the keyboard, as a new terminal in a split does. A second file from
  the same terminal therefore opens in a new tab, and a third beside the
  second.
- **The right panel stays with the terminal a viewer was opened from.**
  The panel follows the terminal with the keyboard; were a viewer no
  terminal's, clicking a file in Outputs would empty the list it was
  clicked in (`Space.panelTerminal`).
- **The agents' timer looks at every agent twice a second, seen or not,
  and a look at one that has not changed is a comparison.** With 45 agents
  open the timer was most of what the app used at rest
  ([performance.md](performance.md#what-is-looked-at-again-and-again)).
  Stopping it for windows out of sight would lose the "done" of a turn
  that ends unseen, which is when it matters. Slowing it while no window
  can be seen would stretch what is counted in looks: an agent has to look
  calm twice in a row, and a restored one is given so many looks to come
  up. So the timer stays as it is, and each look keeps what the screen
  said for as long as its bytes and the title are the same
  (`TerminalSession.readScreen`), which changes nothing that is shown.
  Looking at quiet terminals of unwatched windows every five seconds, and
  counting time in place of looks, was proposed again on 2026-12-31 and
  turned down for the same reason: a turn under five seconds that starts
  and ends unseen, in an agent that changes neither its title nor its
  scroll bar, would show idle and not done.
- **A quiet agent's files are read every ten seconds, not watched.** A
  watch on each session's folder would say at once when something is
  written, and cost nothing meanwhile; it is also one more thing open for
  every agent, per kind of agent and where each keeps its files, to keep
  right when a conversation moves to another file. The screen already
  says when an agent does something, so the files are read every second
  from then until it has been still for ten (`FilesPace`), and what could
  be missed is in [A quiet agent's files are read every ten
  seconds](#a-quiet-agents-files-are-read-every-ten-seconds).
- **The agents' spinners turn in Core Animation, not in SwiftUI.** A
  SwiftUI animation that repeats forever has SwiftUI compute every frame on
  the main thread, for every agent at work, in the sidebar and the Agents
  tab alike. With eight agents at work and the other changes here in
  place, handing the turn to Core Animation (`Spinner` in
  `Sources/Manija/Agents.swift`), which runs it outside the app, took the
  app from about 27% of a CPU to 20%, and the main thread from half busy to
  a third.
- **A terminal draws only while its tab shows and its window can be seen.**
  The package stops drawing a window it hears go out of sight (minimized,
  hidden, covered), but takes every new window to be in sight until it
  hears otherwise. A window restored to another desktop, or covered before
  it was first drawn, never told it, and drew its terminal at the display's
  rate for nobody: with an agent at work that was a tenth of the main
  thread and the graphics memory of a drawn terminal. `TerminalSession.setWindowSeen`
  (`Sources/Manija/Model.swift`) adds the window's own word, from
  `windowDidChangeOcclusionState` and, in case a change goes unheard, from
  the agents' timer every half second.
- **A terminal keeps 4 MB of scrollback and 32 MB of pictures, set here
  and not left to libghostty** (10 MB and 320 MB a screen). With tens of
  agents open each terminal's history adds up, and the pictures are a size
  any program can fill. Both figures were picked, not measured: 4 MB is
  still tens of thousands of lines, and 32 MB several full screens of
  picture. A setting for the scrollback was the other choice, left until
  someone runs short.
- **A tab out of view is sized after a resize settles, and an agent that
  draws its whole screen again is sized at most every 96 ms.** Every
  terminal of a window was given every step of a drag, hidden ones too,
  and each new size is a signal to the program in it. Sizing nothing until
  the drag ends was the other choice: the terminals showing would then
  jump once at the end. The package's throttle is used for the agents it
  was made for and not for shells, which follow a resize line by line and
  read as broken when held back.
- **Rows and panes are compared by what they show, and which is in front
  stays with the window and the space.** Keeping "shown" and "in front" on
  each terminal's own model would let a row read only its own flag, at the
  price of a flag that can go stale and show two rows in front. Passing
  the answer in and comparing it (`Equatable`) gives most of the same with
  one place that knows.
- **A terminal's title is shown at most four times a second, and not while
  no window can be seen.** With eight agents animating their titles, the
  redraws cost about a fifth of a CPU, hidden or not; paced, about 4%. The
  spinner in an agent's title turns more slowly in the sidebar and the tabs
  than in its own screen; its words show within a quarter of a second, and
  everything held back shows as soon as a window is seen again. The status
  is read from the title as it is, never from the paced one.
- **Titles held back are shown at most three in a turn, turns 50 ms
  apart** (`TitlePace`). Each on its own timer, the titles of all the
  agents came due in the same turn of the run loop, and laying out all
  their rows at once took 17 to 33 ms in the VM, a dropped frame of the
  terminal about once a second. One a turn, no turn was long, but each
  turn's fixed cost added up to a third more CPU. Three a turn kept both:
  in the VM, with eight agents and the window in front, 26% of a CPU and
  no stall over 16 ms, against 41% unpaced and 44% before this pass. With
  more than fifteen agents at work, each title is shown less often.
- **Views read a terminal's title and folder from `TerminalSession`, not
  from `TerminalViewState`.** The package's state object also publishes its
  scrollbar, grid size, focus, bell and font size, and SwiftUI redraws every
  view that observes it on any of them: while output streams, every turn of
  the run loop. `TerminalSession` copies the two values the views show
  (`title`, `reportedFolder`) as they change, and the rows, tabs and
  headers read those.
- **The Git and Outputs tabs slow down while another app is in front, and
  stop while their window cannot be watched.**
  Nobody is reading them then, and each look runs git several times and
  reads the agent's conversation. They look every 20 seconds instead of
  every 2 or 3, and at once when Manija comes back to the front. With
  Manija in front they used to keep their pace for a window minimized,
  covered or on another desktop, and with the display asleep; they, a file
  in the viewer and the usage card now wait for the window (`Sight`) and
  look at once when it can be watched. A panel then shows its last reading
  for the moment that look takes. The agents' status is not slowed or
  stopped: a turn that ends while the person is elsewhere is what the
  "done" status is for.
- **The libghostty surface handle is still looked up by reflection on every
  use.** Caching it would save a little of each agent look, but the package
  can free the surface (`TerminalSurface.free`) while the object that held
  it lives on, and a kept pointer would then point at freed memory. The
  whole timer took about 0.3% of the main thread's time with twelve
  terminals.

- **The search lists the window it was opened in first, whatever matches
  better elsewhere.** A better match in another window comes after the
  poorest one here: what is in front of the person is what they most likely
  mean, and going to another window moves them more.
- **The search does things as well as going to them, after everything
  else.** An action (`SearchResult.Kind.action`: the File menu's new
  window, space, terminal and splits, and the themes) does something to
  the window the search is open in. The File menu's are sent as the menu
  sends them, so they behave the same, and a split the place cannot take is
  not listed. Actions come after every
  place, those of other windows included, since going somewhere is what the
  search is for. Every theme matches most single letters in "Switch Theme",
  so an action shows only when each word of the query starts a word of its
  name (or alias), and never for an empty query; places keep matching
  anywhere. The word-start rule is applied after matching, so a query that
  extends another still narrows among everything the shorter one matched.
  Among actions, those with each word in them as typed come before those it
  is spread over, whatever the scores; places keep the score alone, which
  already favors letters together.
- **The search is ⌘P, and ⌘⇧P.** ⌘K, the usual search shortcut in web
  apps, is libghostty's clear screen, and the app's menu would take it from
  every terminal. ⌘P is quick open in VS Code, Zed and Sublime Text, and
  ⌘⇧P their command palette (and Ghostty's), so either finds it.
- **The search lists once and runs one query at a time.** Listing every
  window's spaces and terminals on each keystroke, with a task per source,
  held up typing. Now the titles are listed and folded once when it opens
  (`SearchIndex`), a keystroke cancels the query under way and waits for it
  to stop, a query that extends the last one looks only among what that one
  matched, and the list is redrawn once per query. Its field is an AppKit
  `NSTextField` (`SearchField` in `Sources/Manija/SearchView.swift`) rather
  than SwiftUI's, which lets the arrows, Return and Escape reach the search
  through the field's own commands and takes the keyboard from the terminal
  as soon as it is shown. Return is also taken when it ends the editing
  outright, as a typed line break does.
- **The search will not read agent sessions.** It finds an agent by its
  terminal's title and the agent's name, which Manija already shows, and
  never opens what the agent keeps on disk: its conversations, transcripts or
  history (`~/.claude/projects` and the like), nor a terminal's screen or
  scrollback. Those hold code, secrets and whatever was pasted into them,
  and a search box is no reason to read them. A source for them is not a gap
  to fill. The Outputs and Git tabs do read the conversation, for the one
  agent in front and only while one of them is showing, and keep only
  names: paths and links, never what was said or written. The search does not list those either.

- **A press on a tab that moves reorders the tab; anywhere else on the bar it
  still drags the window.** The window follows the press itself rather than
  using drag and drop: the bar is inside the title bar, where AppKit and
  `MainWindow.sendEvent` both take a moving press for a window drag before
  any view could start one.
- **A terminal moved to another space becomes a tab there and does not take
  the window to that space.** The space it lands in will show it next; the one
  in front stays in front.
- **An agent's row leads with its terminal's title, not the agent's name.**
  Ten Claude Code agents all said "Claude Code" first, and what tells them
  apart is what each is doing. The title is `TerminalSession.tabTitle`
  (`Sources/Manija/Model.swift`), the one rule the tab bar, the sidebar and
  the row share, so the three cannot disagree. The name moved to a badge,
  and from there to the agent's mark (below).
- **An agent's row is two lines, and only the row in front shows its
  folder.** It was four in a panel at its usual width: the title, the
  folder, three badges and the model, seven facts of one weight in a block
  a hundred points tall for each agent. Now the title and the status are
  followed by one line, the space at its start and, a tone down at its end,
  the agent's mark with its model and its mode. The agent's name went: the
  mark says which agent it is, and on ten Claude Code agents the name said
  the same thing ten times. It is still shown before a model is known and
  for an agent with no mark, and it is in the tooltip. The folder went to a
  third line on the row in front, the one most likely to be copied or
  opened, and to the tooltip on the others. The other layout tried kept
  every fact on three lines (the space and the folder, then the agent and
  its mode); two lines were picked over it, with the folder given up. When
  the second line does not fit, the space gives up its name before anything
  after it gives up a word: its emoji still says which space it is, and the
  sidebar has the name. The lines are as far apart as they were (9 points),
  so the Processes rows, spaced the same, still match.
- **The folder's icon opens the folder, and the path beside it does not.**
  A click on the path picks the row and a drag selects it, so the icon is
  the one place a click can mean "open" without taking either away. It goes
  through `Opening.openFolder`: the folder is the one the agent says it
  works in, or before that is read the one its terminal reports, which any
  program in it can set to anything (OSC 7). So only a folder is opened; one
  that is a package (an app, a project) is selected in Finder, and so is a
  file, which `Opening.open` would have opened in its app. The Git tab's
  Open in Finder and the Outputs tab's folder of a file that is gone go the
  same way since 2026-12-13: they gave the folder to `NSWorkspace.open`,
  which opens a package in its app, so a file named inside an app the agent
  had made, and gone, ran that app on a click.
- **With Option held, a folder's mark opens a terminal there in place of
  Finder** (`TerminalOpener`): the agent row's icon, the Outputs rows'
  folder mark and the Git tab's two. Option, as on a Mac it is the key that
  gives a control or a menu item its other action; Command with a click
  already opens a link in a terminal here, and elsewhere opens a thing in a
  new tab or window, which this only sometimes is. The terminal goes where
  a file opens, by the same code (`Space.openTerminal`, `Space.place`): on
  the right of the tab in front when that tab is not split across, else in
  a new tab after it. It takes the keyboard, as a new terminal in a split
  does, so the right panel is the new terminal's from then on: opened from
  Outputs, the list that was clicked gives way to "No agent here". A file's
  viewer keeps the panel on the terminal it came from (above); a terminal
  cannot, being one. It starts in the folder itself; in a file's folder,
  for a file's row or a terminal that reports a file as its folder; and for
  a file that is gone, in the nearest folder still there (`nearestFolder`),
  which is the one a plain click shows in Finder. A package is a folder
  like any other here: a shell started in an app runs nothing of it, where
  Finder would have opened it. A row's menu has it as New Terminal Here,
  beside Show in Finder.
- **While Option is down, a folder's mark under the pointer is a
  terminal's, and nothing else follows the key** (`OptionKey`). The app
  hears the modifier keys change through one monitor
  (`AppDelegate.followOption`), not through the window's `sendEvent`, where
  Command is heard for the shortcut hints: the list of repositories is a
  window of its own. A mark reads the key only while the pointer is on its
  row. The Outputs and Git marks are only there then, and the agent row's
  icon is told when (`rowHovered`). So Option pressed while typing in a
  terminal, with an arrow or as Meta, sets a value nobody reads and draws
  nothing again: 37 ns a change in a release build, timed in a program of
  its own on one Mac on 2026-12-14; with the pointer on a row, one icon is
  drawn again. It was not measured in the app with agents at work
  ([performance.md](performance.md)). Following the key in every mark, or
  redrawing the panel on it, was what this avoids. The key let go while a
  menu is up, or while another app is in front, is not told to the app: a
  mark asks the keyboard as the pointer comes onto its row
  (`OptionKey.look`), and the app does when it comes to the front, and
  takes the key for up when it leaves it.
- **A folder's mark has a circle behind it while the pointer is on it, in
  the tone of a row in front** (`markHighlight`). The mark is a button
  inside a row that is one too, and the row's tone under the pointer says
  nothing of which of the two a click is for. `ThemeColors.selected` and
  not `hover`, the tone every other button here takes: the mark sits on a
  row that already has `hover`, or on the agent row in front, where a
  second coat of `hover` hardly shows. The circle is wider than the mark
  and no part of its size, so no row grows by it.
- **The agent's badge shows the mark of the company or project behind it,
  in one colour.** It replaced one "sparkles" symbol for every agent, which
  told none apart at a glance. The marks are vector path data in
  `Sources/Manija/AgentLogos.swift`, drawn in the badge's own tone, so
  colour is still kept for the status; the usage card shows the same marks.
  They are the vendors' marks rather than each command line tool's own (the
  OpenAI knot for Codex, Gemini's star for Gemini CLI): those are the ones
  people know at ten points. Most come from lobe-icons, one MIT set with a
  consistent 24-point grid; Aider's and Factory's are from their own
  repositories, since no icon set has them. Crush has no published mark and
  keeps the symbol, as would any agent added without one. The mode's badge
  keeps its SF Symbol (`AgentMode.Kind.symbol`) and the space's its emoji.
- **A running time counts seconds for two minutes, then minutes**
  (`RunningTime`: `0:37`, then `2m`, `1h 05m`), for a sub-agent, a
  background task and a process alike. A time that ticks by the second
  wakes the main thread every second for as long as its row shows, and
  past the first minutes nobody reads the seconds.
- **A section of the Git tab lists 200 files and offers the rest.** A lazy
  list was the other choice. A cap is the smaller change, and a work tree
  with thousands of untracked files is one whose list nobody reads to its
  end: the count says how many there are, and a row asks for more.
- **The Git tab has no count beside its name**, where Agents and Processes
  have one. Those two count what the app reads anyway, twice a second; a
  count of changed files would have git run every few seconds whenever the
  panel is open, rather than only while the Git tab is showing, and with it
  any filter driver the repository names (see Gaps, Right panel).
- **A worktree is told from a folder by its `.git` file, not by running
  git.** A linked worktree has a `.git` file naming `<repository>/worktrees/
  <name>`, where a repository's main folder has a `.git` folder
  (`Worktree.mainFolder` in `Sources/Manija/Git.swift`). Reading it is a few
  file checks, done off the main thread once per folder an agent works in,
  and runs none of a repository's config. A submodule's `.git` file points
  into `modules/` and is not taken for a worktree.
- **The agent's path is a text view of its own, not SwiftUI's selectable
  text.** `.textSelection(.enabled)` keeps every click on the text, so the
  path, a third of the row, stopped picking the row. `SelectableLabel`
  (`Sources/Manija/Views.swift`) lets a press that selects nothing through
  as a click and gives keyboard focus back to the terminal that had it.

- **The website is a repository of its own**, `Aguantadero-Labs/manija-web`,
  with its pictures and films and the notes on how they are made, so this one
  holds the app alone: its history, its clones and its pull requests carry
  no images or website changes, and a change to the site needs no review of
  the app. The cost is that the README loads its pictures from the website's
  address (see Gaps, Distribution) and that what the site repeats from the
  docs is kept in step across two repositories. Its history up to the move
  was carried over with it.
- **The README sells, `docs/` documents.** The README is a short page with
  screenshots, the install command and a list of links; how things work, how
  to build and what is missing are in `docs/`, with [README.md](README.md)
  there as the index. The long README it replaced was all of that in one
  page, which nobody arriving at the repository reads to the end.
- **What is new in a version is written in `CHANGELOG.md`**, by hand, in the
  commit that sets the version, and `scripts/release.sh` stops without it.
  The same lines open the release notes on GitHub and go into the appcast
  for the update window, so they are written once.
- **Problems come in as GitHub issues, through a form**
  (`.github/ISSUE_TEMPLATE/bug.yml`) that asks for the versions, the steps
  and macOS's own crash report. The app reports no crashes itself: that
  would be telemetry. Discussions stay off, so questions and ideas are plain
  issues. There is no `SECURITY.md` and no `CONTRIBUTING.md` yet, and
  GitHub's private vulnerability reporting is off: someone who finds a hole
  has only a public issue to say so.
- **The repository's description, homepage and topics are settings on
  GitHub**, not files here. They were set for the first release to the
  README's line, https://manija.sh, and seven topics.

- **A program may replace the clipboard without asking, unless Settings says
  to ask.** Agents copy through the terminal all the time and the sheet on each
  copy got in the way, so "Warn when copying from a terminal" is off by default
  (`Settings.warnOnCopy`, checked in `confirmClipboard`). With it off, any
  program in a terminal, one reached over ssh included, can put text on the
  clipboard unseen; the paste check still catches text that would run commands
  when pasted back into a terminal. Reading the clipboard stays refused. The
  settings window and the switch compile but were not tried in a running app.
- **Quitting asks two different questions.** With programs running it says
  they will be killed, and Quit is the default button. An agent with nothing
  under way (idle, done or in error, no sub-agents) is not a program and asks
  nothing, because its conversation is resumed at the next launch; with only
  such agents open, ⌘Q quits at once. That holds for every agent the app
  recognizes, also the ones it cannot resume yet (see
  [Agent resume](#agent-resume)) and when Resume Agents on Launch is off:
  those quit unasked and do not come back on their own. With an agent that is working,
  stopped on a question, or has sub-agents running, it says whose work will be
  interrupted, as a critical alert that lists each one, with Cancel as the
  default so Return does not go through it. An agent "waiting" was taken to
  mean one stopped on a question for the person; an agent waiting on its own
  background task with nothing on screen to show it reads as idle. Nothing
  running: no question.
- **Resume Agents on Launch is still in the File menu**, not in Settings, which
  holds this one switch for now.

- **Two apps, told apart by bundle identifier.** The development build is
  `dev.manija.app.dev` and keeps its state in its own folder
  (`AppSnapshot.fileURL` in `Sources/Manija/Persistence.swift`). The
  production folder is used only by the exact production identifier, so
  anything else, a bare binary included, falls to the development one. A
  change being tried, or a change to the saved format, cannot damage the
  windows of the app in /Applications. The development build names itself
  Manija Dev in its window, menus and sidebar (`AppIdentity` in the same
  file): with the same name and icon on screen, a session opened in one was
  looked for in the other. The icon is still the same for both.
- **The production build compiles in one fixed folder**,
  `/private/tmp/manija-prod-build`, from a copy of the sources. Mapping
  paths away with compiler options was not enough: in release builds the
  compiler still writes the length of a source file's full path into the code
  (seen at a `DispatchQueue.sync` call in libghostty-spm), so the same sources
  in two folders gave two binaries. Only one production build can run at a
  time on a Mac because of it.
- **No Developer ID for now.** Releases are signed ad hoc and not notarized.
  The Apple Developer Program costs US$99 a year, and a notarized app needs a
  signature with a timestamp, so the download would no longer be the same,
  byte for byte, as a build of its tag. The price is the Open Anyway steps for
  anyone who downloads with a browser. Changing this takes a Developer ID
  Application certificate, the hardened runtime with its entitlements (not
  yet tried, see Production build), `notarytool` and `stapler` in
  `scripts/release.sh`, and a way to compare a signed download with a local
  build that sets the signature aside.
- **Updates are Sparkle's work.** It is what Mac apps outside the App Store
  use, it brings the checking, the downloading, the window and the swap of
  the bundle, and it is MIT licensed. It is the first dependency that ships
  as a framework beside the binary, so the binary has one search path again,
  into its own bundle. Its framework goes in as Sparkle ships it and is not
  signed again: every program in it comes signed ad hoc, which is what this
  app is, and untouched bytes can be compared with Sparkle's release.
- **An update is trusted for its EdDSA signature and nothing else.** With no
  Developer ID the code signature says only that the bundle is whole. So the
  app checks the zip against `SUPublicEDKey` before unpacking it
  (`SUVerifyUpdateBeforeExtraction`) and takes no feed the key did not sign
  (`SURequireSignedFeed`), however long a signed one has been failing
  (`SUSignedFeedFailureExpirationInterval` is 0, where Sparkle's own is to
  take an unsigned feed after twenty days) and from the address in
  `Info.plist` alone (`FeedSource`; Sparkle would read one from the app's
  defaults first, which anything running as the person can write): GitHub,
  or whoever got into the account, can
  withhold an update but cannot give installed copies another one, nor point
  them elsewhere. The cost is that a test copy is pointed at another feed
  by changing its `Info.plist`, not its defaults, and that nothing ends a
  feed's failure but a good feed. Whether a copy may install updates by
  itself is as Sparkle has it (`SUAllowsAutomaticUpdates` is not set). That held while the private key was only in the maintainer's
  keychain. It is now also a secret on GitHub, for a release's run to sign
  with, so whoever controls the account and pushes a `v*` tag can sign: the
  signature still guards against a changed download and a changed feed, and
  no longer against the GitHub account itself. `scripts/release.sh` stops before
  building when the key it was given is not the one in `Info.plist`.
- **The signing key is kept away from the build.** The package manager and
  the build run the dependencies' manifests and code, which can read the
  environment and put what they find into the app; a key that leaked that
  way could never be replaced. So `scripts/release.sh` takes the key out of
  its environment before it starts anything, keeps GitHub's token from the
  build as well, and writes the key to a file only while Sparkle's tool signs
  with it. The checkout leaves no token in `.git/config`.
- **The appcast is a file of each release**, read at
  `releases/latest/download/appcast.xml`. It needs no other place to publish
  to, no branch and no website deploy, and it goes up in the same step as the
  zip it names. The script writes it by hand instead of running Sparkle's
  `generate_appcast`: one item, the same bytes whenever it is made.
- **No release is marked as a pre-release on GitHub**, the ones named
  `-alpha` and `-beta` included, and each is published as the latest.
  `releases/latest` skips pre-releases, so the feed, `scripts/install.sh` and
  the website's download link would all stay on an older release, or find
  none while the first release is `0.1.0-alpha`. The name says what it is.
- **Versions are semantic versions with a `v` tag; the build number puts
  them in order.** `CFBundleShortVersionString` is `0.1.0-alpha`, then
  `0.1.0`, and so on, and is what people see. Sparkle compares
  `CFBundleVersion`, which has to be a number, so a suffix cannot go there:
  it stays the count of commits, which goes up with every commit and so with
  every release made from a later one. Apple describes the short version as
  three numbers; a suffix there is fine outside the App Store.
- **The app updates itself only where its `Info.plist` names a feed.** The
  production app's does. `scripts/build-app.sh` takes the feed out, so the
  development app starts no updater and shows no menu item; a bare binary has
  no `Info.plist`. It is not tied to the bundle identifier, so a copy with
  another identifier and its own feed can be used to test updates.
- **Looking for updates is asked, not assumed.** Sparkle asks at the second
  launch, and the answer is the switch in Settings. Nothing is sent but the
  request for the feed: system profiling is off.
- **The installer script stays.** It is still the way to a first copy that
  macOS does not hold back; after that the app updates itself.
- **Homebrew installs from a tap of the project's own**,
  `Aguantadero-Labs/homebrew-tap` (kept beside this clone as `../manija-tap`),
  not from Homebrew's main cask list, which wants notarized apps. Named
  `homebrew-tap` so that the install is one line,
  `brew install aguantadero-labs/tap/manija`, and so other casks could join.
- **The cask takes the quarantine off, as the script does.** Without it, the
  app Homebrew installs would need the System Settings steps of a browser
  download. The trust is the same as the script's: the release on GitHub.
- **Updates stay Sparkle's; Homebrew is told so.** The cask says
  `auto_updates true` and reads the app's own signed feed for `livecheck`, so
  Homebrew does not reinstall a copy Sparkle has updated. It has no
  `uninstall quit:`: brew is often run inside Manija, and quitting it would
  close the terminal doing the upgrade.
- **The tap takes a version's digest once.** The same version with another
  digest is an error there, not a bump: a release is not changed after it
  is published, so a file that differs is a mistake or someone else's
  doing. Checking the EdDSA signature in the tap would also stop a new
  version from someone with the releases and not the key; it needs
  Sparkle's tool or the same arithmetic in the tap's workflow, and was
  left for when there is more than one person to distrust.
- **The tap follows releases by looking, not by being told.** An hourly
  workflow there reads the latest release and its `SHA256SUMS`. Being told by
  this repository's release workflow would need a token able to write to the
  tap among the secrets that sign releases; looking needs none. It follows
  the latest release down as well as up, so a release taken back takes the
  cask back too.
- **A release is made by pushing a tag, and GitHub Actions builds it.** Its
  Mac runners cost nothing for a public repository. Every published version
  then has its tag on GitHub, since the tag is what starts it, and no release
  depends on one Mac being at hand. The workflow runs the same
  `scripts/release.sh` a Mac would, names its Xcode, and at the end compares
  what GitHub serves as the latest release with what it made. The price is
  the signing key on GitHub. It is a secret of the environment `release`,
  which only `v*` tags can use (Settings > Environments), so no run by hand
  and no workflow on a branch can read it, and the tag ruleset keeps those
  tags to the maintainer. Nothing asks for an approval between the tag and
  the release; the environment can be made to, if more people get to write.
- **The build GitHub makes is the reference.** A release is what the
  workflow built from the tag, and checking one means running the workflow
  again, on a fork if need be, and comparing digests. A build on another Mac
  is not expected to match: paths differ on every computer and some of them
  shape the binary, and chasing each one is not worth a release. What is
  still asked of the build is that two runs in the same place match, which
  the script checks every time, and that nothing of the machine that built
  it ends up in the app other than through its layout. On a fork the
  workflow builds without signing, so anyone can do the check. That a fork's
  run gives the release's digest has not been tried: the image and the
  Xcode are the same, and the folder the checkout lands in depends on the
  fork's name, which the staging folder is there to take out of the build.
- **A run by hand signs nothing**, here as on a fork. It used to, which
  left signed builds of commits that were not released in public artifacts
  for 90 days, and gave the key to any workflow on any branch. The job
  that reads the key asks for a tag pushed (`github.event_name`): a run
  started by hand from a `v*` tag passed the check of the tag alone and
  could have signed. The price is that signing is tried only by a
  release's run, and by `scripts/release.sh --sign` on the maintainer's
  Mac.
- **`scripts/release.sh` signs only when asked**, with `--publish` or
  `--sign`. A trial run signed as a matter of course, and left in
  `build/release` a feed and a zip that any installed copy would take as
  an update, of a commit never released. The cost is that a trial no
  longer tries the signing unless told to.
- **The workflows name their actions by commit**, here, in the tap and in
  the website's repository, with the release each is in beside it. A tag
  can be moved to other code, and here that code runs beside the signing
  key. The cost is that a newer release of an action is taken by hand
  ([releasing.md](releasing.md#where-it-is-built)).
- **Only the maintainer releases**, for now. A tag ruleset on GitHub,
  "Release tags", lets only the repository's admins create, move or delete a
  `v*` tag, and `sergiokas` is the only admin; the workflow also stops a run
  whose tag `sergiokas` did not push, or that someone else started again
  (`github.actor` and `github.triggering_actor`). The ruleset is a setting of the repository,
  not a file here: Settings > Rules > Rulesets. Being an admin gets around
  it, so it guards against others and against nothing the maintainer does.
- **A release is taken back by making it a draft**, not by deleting it or its
  tag. The files and the notes stay for the maintainers, it can be put back,
  and the tag keeps saying the version was published. Installed copies are
  not taken back with it: the updater never goes to a lower build, so the
  cure is always a later release.
- **Commits go straight to `main`, and only the maintainer's do, except a
  release's.** The repository is public and nobody else can write to it:
  the organization's members get read access, and there are no other
  collaborators. Anyone else forks and opens a pull request. `main` has no
  branch protection, which is what lets the maintainer commit directly; it
  is due when someone else gets write access.
- **A release goes through a pull request, here and on the website, and
  nothing enforces it.** Since 0.1.5-alpha the docs and the `Version` commit
  go in a `Release <version>` pull request, merged with a merge commit and
  then tagged, and the website's changes in a `Website for <version>` one,
  merged once the release is published; both carry the label `release`
  ([releasing.md](releasing.md#releasing-the-next-version)). A release can
  then be found as one change, and the site no longer describes a version
  before it can be downloaded, as it did for a few minutes with 0.1.4-alpha.
  Branch protection was left off on purpose: it would also stop the
  maintainer's direct commits, and a release pushed straight to `main` still
  tags and builds. The tap's hourly bump keeps committing to its `main`
  directly, being mechanical and checked by its workflow.
- **A pull request does not decide a version.** The version changes only in
  the commit that starts a release, and nothing is released by merging.
  [releasing.md](releasing.md#reviewing-pull-requests) lists what a pull
  request from someone else leaves alone: the version, the updater's
  settings, the workflows and scripts, the dependencies, the download links
  and the license. Reviews are done by the maintainer and by AI reviewers,
  and the list is written for both. Nothing enforces it: no check fails a
  pull request that touches those files, and no file tells an AI reviewer to
  read the list before it starts.
- **Versions are `-alpha` for now, then `-beta`, and plain from `1.0.0`.** A
  number is used once, also when its release failed or was taken back.
  [releasing.md](releasing.md) has the rules.
- **The release zip has a versioned name**, `Manija-<version>.zip`, so two
  downloads do not get mixed up. `scripts/install.sh` finds the version from
  where `releases/latest` redirects to, so it needs neither the GitHub API nor
  a fixed file name.
- **The licenses in the bundle are copied from the dependencies at build
  time**, not kept as a file in this repository, so an update of a dependency
  brings its own text and the build stops if one is missing.

- **Usage is read by the app, not by a window or an agent.** `UsageStore`
  collects the accounts of every card on screen once, so an account is asked
  about once however many agents, folders and windows it is in. Its pace
  began as claude-monitor's: every two minutes, never two collections
  within a minute, Retry-After honoured, the last good numbers kept on
  failure. Since 2026-12-31 it parts from it in two ways, to ask less: an
  account is read only while a card showing it is in a window that can be
  watched, and one whose read failed is asked again after twice as long
  each time, up to half an hour, with a Retry-After of an hour at most.
  Numbers behind a covered window are as old as when it was last seen.
- **Usage shows limits, and credits only while they are used**: percent used
  and the reset, per account, and a Credits line when the account is spending
  beyond its plan, since a plan at 100% then says little. Other cost, tokens
  and history are claude-monitor's business and were left out on purpose.
- **Credits are shown only from what is read for the limits anyway.** Claude
  Code's prepaid balance and Codex's spending have endpoints of their own;
  asking them would be a second request per account, so they are left out.
- **What each agent is supported for is kept in one table**,
  [agent-support.md](agent-support.md), updated in the same change
  as the code's own tables.
- **The Agents list is sorted by who needs the person**: error, waiting,
  done, working, idle, and within each the one whose status changed last
  first, so only an agent something happened to moves. It is not re-sorted while
  the pointer is over it, so a row cannot move from under a click; it catches
  up, animated, when the pointer leaves. An agent that starts meanwhile goes
  last until then.
- **What is known of each agent is kept in one table per feature, keyed by
  the agent.** `ModeSpec.all`, `ResumeSpec.all`, `SubAgentSpec.all` and
  `UsageSpec.all` take `Agent.claudeCode` and the like as keys, so a name
  mistyped in quotes cannot quietly turn a feature off, and no feature tests
  `agent.name == "Claude Code"` for itself. Where an agent's configuration
  and account are (`AgentConfig.all`) is said once and read by resume, usage
  and sub-agents alike, instead of usage and sub-agents borrowing it from
  resume. The variables each agent sets for its children are on the agent,
  and the ones that mean it is off its plan on its usage entry.
- **Nothing on the timer touches a file on the main thread.** Each process
  of a terminal's foreground job is read in full once, then only its name is
  checked twice a second; an agent's sub-agents and folder are read off the main
  thread once a second and kept, so the Agents rows draw from what was read
  rather than reading as they draw. Saving when the app goes to the back reads
  the agents and writes the file off the main thread too; quitting and
  closing the last window still wait for it, since the app ends right after.
- **The tests are Swift Testing, in the package**, and cover what needs no
  window. The views and the terminal itself are not tested: they need
  libghostty's surface, which needs a window.
- **Sub-agents are read from the agents' files and processes, not from
  hooks or extensions**, for the same reason as resume below: nothing is
  installed into the agent. Codex's are read from rollouts rather than from
  its `state_5.sqlite`, whose `thread_spawn_edges` has the same links: the
  rollouts are what resume already reads, and the database's name carries a
  version that changes when Codex migrates it. Pi's are its child processes,
  since Pi records nothing of them but a tool call.
- **No usage for Pi or OpenCode, even on a subscription login.** Both run on
  whichever provider they are given, most of which have no plan to be a share
  of. Logged in to one that has (ChatGPT, Copilot), neither writes its limits
  anywhere; reading them would mean asking that service with the login the
  agent keeps, and the only things Manija asks the internet are Claude's
  usage and whether there is a new version.
- **Agent resume reads the live process; it installs nothing.** Herdr learns
  sessions from hooks it installs into each agent and cmux from shims on the
  PATH; neither records the environment, which is what tells one account from
  another. Reading the session, options, folder and account variables off the
  running process holds however the agent was started.
- **The resume command is typed into the shell**, as `env NAME=value command`,
  rather than run in place of the shell or given to the terminal as
  environment. The variables then apply to that one command, and the shell is
  there when the agent exits.
- **A saved command is typed only when it is word for word what the app
  writes, and without any option that reads as a login.** The state file
  is a file anything running as the person can write, and what it holds
  is typed into a shell and run. Checking every word against the agent's
  own list of options means an agent started in a way not thought of
  comes back as a shell; guessing at logins means an option that only
  looks like one is left for the person to type. Both err toward typing
  less. Keeping such options in the Keychain would give them back.
- **Git goes through the `git` command**, not a library. The Swift libraries
  wrap libgit2, a heavy dependency that can disagree with the person's own git
  config. The command is run with optional locks off so polling cannot block
  a commit.
- **The Git tab's git fetches nothing and takes no folder for a bare
  repository.** The tab reads whatever folder a terminal is in, or says it
  is in, with nobody having asked, and a repository's config can name a
  command for each of those two (`remote.<name>.uploadpack` when an object
  is missing; any setting of a bare-laid folder found inside another
  repository). Both ran one on this Mac. A partial clone not read past
  what it holds, and no tab inside a bare repository, are the price, taken
  over asking the person before each folder is read.
- **The emoji picker is the app's own.** The system picker cannot hand a
  choice back: it only types into the focused text field, and every way of
  catching that fought with the terminal for the keyboard.
- **A new space is named after its emoji** and follows the emoji until it is
  renamed by hand. New spaces draw from picture emoji only; the picker offers
  all of them.
- **Themes, the sidebar width and the right panel belong to the window**, not
  to the app or the space, and are saved with it.
- **A terminal moved to another window stays with the libghostty app of the
  window it was opened in, and is given the new window's colors by itself.**
  A surface cannot change apps, and its shell and screen live in it, so the
  space takes its terminals' views along (`TerminalSession.carryView`: the
  view is held while SwiftUI lets go of it in one window and asks for it in
  the other, `makePlatformView`) and nothing is started again. The new
  window's config is given to each moved surface alone
  (`ghostty_surface_update_config`, `TerminalSession.wear`). An app gives
  every one of its surfaces its config whenever it is themed, those in
  other windows too, so every change of theme goes over the terminals of
  every window and puts back what such a terminal should wear
  (`WindowState.dress`). The alternatives cost something all the time: one
  libghostty app per space, or per terminal, means more of them to tick and
  a font atlas each, for a move that happens now and then; one app for
  every window would give them all one theme. A window that closed keeps
  its app alive for as long as a terminal opened in it lives on elsewhere.
  A config for a surface is written to a file and read back by libghostty,
  0.3 ms each time in a debug test build on this Mac. A move, or a change
  of theme, makes it once for all the terminals of a window that take it
  (`TerminalLook.sharing`). A terminal moved before it had a surface takes
  its config later, on the agents' timer, and makes its own.
- **A space dragged to another window moves when it is let go, not as it
  passes over.** Within a window the list reorders under the pointer, which
  moves no terminal. Across windows each pass would take the terminals'
  views to the other window and size their surfaces to it, and back again
  if the drag went on; so the window only draws a line where the space
  would land, and the terminals move once. Nothing watches the pointer
  meanwhile: the sidebars hear of the drag as they do of any other. The
  move is made a turn of the run loop after the drop, so the drag is over
  before the row it was dragged by leaves its window.
- **A window whose last space moves out closes**, where one whose last
  space is closed stays open and empty (a gap above). Moved, the work is in
  the other window, and an empty one left behind is only something to
  close. For the same reason the only space of a window is not offered a
  new window: it has one.
- **A space moved to a new window gets the theme any new window would**:
  another one at random, dark or light like the window it left, unless
  that is turned off in Settings. Its terminals change color with it.
- **A new window takes a random theme of the same kind** as the window it
  was opened from, dark for dark and light for light, one no open window has
  while there is one (Settings, "Randomize new window theme", on by
  default): windows opened one after another can be told apart at once.
  Off, it takes that window's theme. The first window, and windows coming
  back from a saved state, keep theirs.
- **Dark and Light are black and white**, with subtle greys for the bars,
  edges and quieter text, and an accent of white or black. Grey is the pair
  of mid greys between them, set by hand like them; Grey Light's terminals
  are near-white all the same, as every light theme's are. Ash, nearly grey with
  a sage tint, comes from the colors' formula with a light tint.
- **The Theme menu is two rows of swatches**, the dark themes and the light
  ones (a palette menu, `NSMenu.presentationStyle = .palette`), not a list
  of names: the list had grown to 24 themes and 11 separators. A swatch is
  the theme's sidebar and bars with a dot of its accent: the accent alone
  would make Dark and Light, and each color's pair, look the same. A line
  under the rows names the swatch under the pointer, or the window's theme,
  since the swatches show no tooltip (one set on them never appeared in the
  VM).
- **A double click on the bars at the top of a window does what macOS does
  for one on a title bar**, as chosen in System Settings > Desktop & Dock:
  zoom (and back), minimize, or nothing (`TitleBarDoubleClick` in
  `Sources/Manija/Support.swift`). The app reads that choice and acts on it
  itself, because the bars are its own views and AppKit has no call that
  means "a double click on the title bar". So "Fill", the fourth choice,
  zooms: macOS offers no way to ask for a fill, and a window of this app
  zooms to the whole screen anyway; the margins of tiled windows are the
  difference. The three bars at the top answer it, and so does the bare
  room under the sidebar's list of spaces, added on request on 2026-12-10:
  under the list only, measured from where the list ends
  (`Sidebar` in `Sources/Manija/Views.swift`), so that a double click that
  misses a row by a little, beside it or just under the last one, does not
  resize the window. The Spaces row under the title, the headers of
  terminals and files, and the empty parts of the panels do not: they are
  content.
- **Scroll bars lie over the content, with no track, unless System Settings
  says Always.** macOS draws a scroll bar one of two ways: over the content,
  showing while it scrolls, or in a track beside it, there all the time.
  Left on Automatic (System Settings > Appearance, Show scroll bars) it is
  the track whenever a mouse is connected: a strip in the system's grey,
  square at both ends, down the edge of the sidebar and of the right panel,
  which took room from the rows and looked like nothing else in the window.
  Since 2026-12-13, on request, the app asks AppKit for the first kind
  (`ScrollBars` in `Sources/Manija/Support.swift`): at launch it puts
  `AppleShowScrollBars` among the defaults of the launch arguments, which
  are read before the person's own and are never saved. It holds for every
  scroll view of the app, so for the viewer's pages, the search, Settings
  and the update window as well. Always is left as it is: someone who chose
  to see scroll bars all the time keeps them, track and all. The other ways
  were to set the kind on each scroll view, which SwiftUI gives no way to
  do; to save the setting in the app's own defaults, where it would outlive
  the code; and to draw the bars here. The choice is read once, at launch:
  one changed in System Settings while the app runs is taken up when the
  app is next opened. Checked in the VM, whose pointer is a mouse and whose
  setting is Automatic, with the sidebar's list and the Agents tab's in a
  window too short for them: no track, and the bar over the rows while they
  scroll. Not with a mouse connected to a Mac.
- **A window's title belongs to the window** and is saved with it, like its
  theme. It replaces the app's name in the brand row and, in the Window menu
  and Mission Control, the "space — app" name as a whole. Emptying it gives
  the window back the app's name.
- **A tab splits at most once each way.** No deeper layouts.
- **A tab has one divider each way, not one per split.** With both columns
  split down, dragging the line across either moves both, so the terminals
  stay in level rows; the same goes for two rows split across. A tab's first
  split each way starts at half, and a second one lines up with the first
  (`SplitShares` in `Sources/Manija/Model.swift`). A drag stops 120pt short
  of either edge (`Theme.paneMinLength`).
- **The window drags by the whole height of its top bars** through
  `sendEvent`. A toolbar would have made the title bar taller, but it took the
  clicks meant for the tabs.
- **The logo is drawn, not photographed.** `Resources/logo.svg` replaced a
  shop's product photo, which is still in the first commit's history.
- **The license is Apache 2.0.** Anyone may do anything with the code, but
  every copy and fork has to keep the license and the `NOTICE` file, which
  holds the credit, and a fork has to say which files it changed. It also
  keeps the name and logo out of the grant and gives a patent license. It
  replaced the license the project started with, before the first release,
  because that one asked only for a copyright line to be kept. 0BSD was
  dropped earlier for asking for no credit at all. GPL-3.0 would have kept
  forks open but was turned down, as were AGPL-3.0 and FSL: keeping companies
  from selling it was wanted, but no open source license can exclude a kind of
  user. Source files carry no license header. The upkeep is in
  [licensing.md](licensing.md).
- **The name and the logo are not licensed with the code.** The README says a
  fork needs its own name and logo and may say it is based on Manija, and
  section 6 of the license grants no right to either. It is an unregistered
  claim: no trademark has been filed.
- **`make run` opens the development app and does not quit one already
  running.** Quitting Manija Dev would close the terminals open in it, so a
  running copy is only brought to the front and keeps the old build until it
  is quit by hand. The Makefile's targets are aliases for
  `scripts/build-app.sh` and `open`, nothing more.
