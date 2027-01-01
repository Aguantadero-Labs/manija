# Keeping Manija fast

What to check before a feature that runs often, shows something that
changes, or reads what an agent writes. Each rule here comes from a cost
that was measured in the app, and from a fix that was measured again.
Limits that only libghostty-spm can lift are in [gaps.md](gaps.md#performance).

## The main thread draws the terminal

libghostty-spm draws the terminal in view on the main thread, from a display
link. Any work there (SwiftUI layout, a timer, parsing a file) can delay the
next frame. Keep each turn of the run loop short: a turn over 16 ms drops a
frame of whatever terminal is in front.

## Rules

### What a view reads

- **Do not observe `TerminalViewState` from the app's views.** It publishes
  scrollbar, grid size, focus and bell about once a run-loop turn while
  output streams, so every view that reads any of it is recomputed that
  often. Read what `TerminalSession` keeps instead: `title`,
  `reportedFolder`, `tabTitle`, `headerFolder`. If a view needs something
  else from the state, add a copy to `TerminalSession` and set it only when
  it changes.
- **Set an observed property only when its value changes**
  (`if next != title { title = next }`). Observation tells every reader on
  every set, even when the value is the same.
- **Show an agent's title through `TerminalSession.title`, which is paced**
  (`TitlePace`). Agents animate a spinner in their title about ten times a
  second, and every row, tab and header that shows it was laid out each
  time. Logic that has to see every change, such as the agent's status or
  the quit warning, reads the raw title.
- **Make a row comparable when its parent is drawn again for reasons that
  are not the row's.** A change of tab, of focus, or Command held draws
  the sidebar and the work area again, and with them a row and a pane for
  every terminal. Give the row what it shows as plain values, make it
  `Equatable` and use `.equatable()` (`TreeRow`, `TabItem`,
  `TerminalPane`): SwiftUI then skips the ones that compare equal. A
  closure never compares equal, so the row builds its own from what it was
  given. Whatever the row shows has to be in the comparison, or it stays
  on screen as it was. Not timed (gaps.md).

### Timers and things that change together

- **Do not give many items a timer each when they update the UI.** Timers
  that start at different times end up firing together, and the updates
  are laid out in one turn. With eight agents, titles each released on
  their own timer took 17 to 33 ms in one turn in the VM, about one dropped
  frame a second. Send them through one scheduler that spreads them over
  turns, as `TitlePace` does.
- **Do not go to the other extreme, one update per turn.** Each turn has a
  fixed SwiftUI cost: one title per turn removed the stalls but used a
  third more CPU than three per turn, 50 ms apart.
- **Pace what can wait with `Refresh.pause`.** The Git and Outputs tabs
  look again every 20 seconds while another app is in front, and at once
  when Manija comes back. A new periodic look should wait the same way
  rather than on a timer of its own.
- **Do not look for a reader who is not there.** Give `Refresh.pause` the
  window's `Sight` (the view's `\.sight`): while the window is minimized,
  covered, on another desktop, or the display is asleep, the look waits,
  and runs at once when the window can be watched. With Manija in front
  the Git tab went on running git every 3 seconds for such a window, and
  the usage card went on asking its endpoint. `NSApp.isActive` says which
  app has the keyboard, not whether anyone can see the window.
- **A time that only grows does not need a second hand for long.** A row
  that counted seconds woke the main thread every second for as long as it
  showed. `RunningTime` counts them for two minutes and then changes once
  a minute.
- **Skip what nobody can see, where nothing is lost by it.** A window out
  of sight draws none of its terminals (`AppDelegate.canBeSeen`). The
  agents' timer still looks at every agent, seen or not: a turn that ends
  unseen has to show as done. So a look at an agent with nothing new has to
  cost next to nothing (below). The timer has 0.1 s of tolerance, so the
  system can group its wake-ups.

### What is looked at again and again

The agents' timer looks at every terminal twice a second, for as long as
the app runs. With 68 terminals open, 45 of them agents and one at work,
it used 13% of a CPU and the reads of the agents' files another 5%, of the
21% the app used in all (0.1.10-alpha, sampled on this Mac): each look read
everything again, and for all but one agent found what it had found before.

- **Compare before reading again.** An agent at rest shows the same screen
  for hours. A look compares the bytes of its screen and its title with the
  last look's, and reads its status, mode and model only when they differ
  (`TerminalSession.readScreen`): 1,011 µs a look before, 0.1 µs to compare
  a screen that has not changed, 100 µs to read one that has.
- **Read only the part of a text that is used.** The status goes by a
  screen's last 14 lines. The whole screen was put in lower case and split
  to get them, twice a look; they are read from its end now
  (`AgentScreen.recent`), 31 µs.
- **Look for plain text as bytes** (`AgentScreen.holds`). `String.contains`
  goes through both strings a character at a time, working out where each
  one ends: some twenty of those over the bottom of a screen were close to
  half of a look. Try a pattern only on text that has what it starts from.
- **Read files at the pace of what goes on** (`FilesPace`). An agent's
  files are read every second while it works, has a sub-agent or a command
  of its own running, or its screen changed in the last ten seconds; else
  every ten seconds, and each quiet agent on a look of its own. What an
  agent does next shows on its screen first.
- **Ask the kernel about one process, not all of them.** Listing a process
  group (`proc_listpids`) goes through every process there is; whether the
  agent found last time is still in the group in front is one `getpgid`
  (`TerminalSession.agentInFront`). That spared the terminals with an
  agent; one running anything else (a server, a log, an editor) still had
  its job listed at every look. A job with no agent in it is listed at
  every look for ten seconds and every five after that (`JobPace`).
- **A file's dates are one `lstat`** (`fileDates`): 1.7 µs.
  `FileManager.attributesOfItem` also reads the names of its owner and
  group and its extended attributes, 44 µs a file, and an agent's read went
  through every sub-agent its conversation ever had.
- **Keep what was worked out from something that never changes.** A
  process's start, as Claude Code writes it, took 60 µs to read as a date,
  three times for each read of an agent's files (`Stores.processStart`).

### Windows and animation

- **Tell every window that holds terminals when it can be seen**
  (`TerminalSession.setWindowSeen`, from
  `AppDelegate.windowDidChangeOcclusionState`). libghostty-spm assumes a
  new window can be seen until told otherwise. A window hidden, covered or
  on another desktop before its first occlusion change drew at the
  display's rate and held its graphics memory: 489 MB instead of 213 MB
  with eight agents.
- **Animate anything that keeps moving with Core Animation**, as the
  spinner icon does (`CABasicAnimation`). A SwiftUI `repeatForever`
  animation recomputes its view on the main thread every frame, for as
  long as it is on screen.

### Reading what an agent writes

- **Read a file an agent keeps appending to with `TailLog`**
  (`Sources/Manija/Support.swift`). It reads back from the end until it
  finds a line with one of its markers, then reads only the bytes appended
  since. Do not use `FileMemo` with `lastLines` on such a file. It reads a
  fixed window again on every look while the agent writes (12 ms a look on
  a 29 MB Codex rollout, against 46 µs with `TailLog`). It also loses the
  answer once a long turn writes more than the window after it: Codex's
  badges went away mid-turn that way.
- **Match bytes before parsing JSON.** Give `TailLog` markers, so only the
  lines that hold one reach the fold. In the fold, parse only the lines
  that can still change the answer: past Claude Code's newest answer, only
  an ultracode switch is parsed, because older answers are often the
  largest lines in the file. A marker of plain words lets other lines
  through: "session ID", there for the outputs of Codex's commands, is also
  in the list of tools Codex writes into a conversation, 36 KB a line. So
  that fold checks what kind of line it has before it parses
  (`CodexBackground.tells`): 0.05 ms against 0.19 ms to parse such a line,
  timed in a program of its own.
- **Use the readers that already exist before writing another.** The model
  badge, the Git tab's latest pull request (`LatestLog`), Codex's
  settings and sub-agents and Pi's sub-agent calls all read through
  `TailLog`. `OutputLog` reads forward from the start, for outputs that
  need the whole conversation.
- **Keep the place in the files read last, not in every file until a count
  and then in none** (`LastUsed`). Both readers emptied what they knew at
  64 files, the ones being read included: by the code, a conversation
  with 65 files, its sub-agents' counted, would read its first 8 MB again
  every 2 seconds and never finish listing. At its limit `LastUsed` drops
  the ones it has gone longest without.
- **Size such a map for everything that is gone through in turn.** Keys
  used one after another, round and round, and more of them than the
  limit, are each dropped just before their turn: none is ever found, and
  the map does nothing but cost. `OutputLog` kept its place by file, for
  128 files, and a conversation's files are read in the same order at
  every look, so one of 129 read all of them from the start each time. It
  now keeps one value for a conversation, with all its files in it
  (`LastUsed.change`), and the limit counts conversations.
- **A shape looked for in text someone else wrote is looked for in one
  pass.** A pattern that can start at any place in a long word and runs to
  the word's end before it fails is gone over once for every place: an
  address (`[a-z][a-z0-9+.-]*://…`) looked for in an option's value of a
  hundred kilobytes of hex took minutes, on the main thread at quit. Start
  it from something that is found once (`://` and one character before
  it), or only where a word starts.
- **Open what an agent or a repository names as a file, with a size**
  (`regularFile`, `fileStart`). A name can lead to a pipe, where a read
  waits for a writer that never comes, or to a device that never ends.

### The pointer over a terminal

`WrappedLinks` hears every move of the pointer over a terminal, to find a
path broken over rows under it while Command is held. Timed with
`PointerBenchmarks` on a terminal of libghostty's own, 185 columns wide in
a window never shown, in a release build; not in the app.

- **Do nothing on a move unless a key asks for it.** With no key held a
  move compares the keys and returns, under 0.1 µs. With Command held the
  screen is looked at only when the pointer reaches another cell, as
  libghostty does for its own links: 0.5 µs inside one cell.
- **Read the row under the pointer before the rows around it.** Every read
  of the screen waits for the terminal, several times longer while output
  comes in. Finding the cell is one read. A cell with nothing in it is one
  more and a word in the middle of its row three more; only for the first
  and last words of a row are the rows around it read too, eight of them.
  To another cell mid row took 12 µs and takes 3.7,
  or 39 and 15 while output comes in. In a row's last word it takes 28 µs,
  and 53 while output comes in.
- **Do not put together what cannot be on disk, nor ask the disk for it.**
  Text with no spaces in it (a key, a minified file) fills every row, so
  each went with the next: 25 ways of 23,000 characters in all for each
  cell crossed, 0.2 ms on the main thread and 1.5 ms of looks at the disk
  off it. No name on disk is longer than 255, so the joining stops there
  (`WrappedPath.mayBeOnDisk`): 0.11 ms, and the disk is not asked.
- **Draw a few lines as colors, not in a `Canvas`.** A color is a layer
  with a background and nothing to draw. A `Canvas` is a drawing layer as
  large as all it draws together, 912 by 32 points for two lines in the
  check, drawn again when they change. Seen in the layers each makes in a
  window never shown, not timed.

### Pages and pictures from files

- **Bound what one file can make the app hold.** A Markdown page names its
  pictures, and every one is read as the page opens. Decode each one at the
  size it is shown (`Pictures.side`, 1600 pixels: the widest column on a
  Retina display), not at its file's size. Cap the page's total
  (`Pictures.budget`, 256 MB) as well as the count: at 2000 pixels, 100
  pictures could take 1.6 GB.
- **Keep what is on screen when a page is drawn again.** A page an agent is
  writing changes every few seconds. Its pictures were kept only in an
  `NSCache`, which can let them go at any time, so they were often decoded
  again. The page now takes them from the page it replaces, by path, size and
  date (`Pictures.Kept`), and turns to the cache only after that.
- **Cap what grows with nesting.** Each level of a list or quote indents its
  text further, and a page a thousand levels deep was laid out far outside
  the column. Foundation's parser read those thousand levels in 0.05 s; the
  cost was in drawing them. Stop indenting at a depth (`Page.listDepth`,
  `Page.quoteDepth`).
- **Ask a picture its size before reading it.** Decoding at the size shown
  still reads the picture whole first, four bytes a pixel, and a file of a
  few kilobytes can say it has a thousand million. Read the header's width
  and height and refuse past `Pictures.pixels`; remember a file that was
  refused until it changes, or every draw of its page reads it again.
- **Let go of a page nobody is looking at.** A viewer tab out of view for
  ten minutes drops its laid-out text (`ViewerPane.kept`) and reads the
  file again when shown.

### Everything else

- **Never run a subprocess on the main thread, and run independent ones in
  parallel.** `Git.state` runs its line counts and remotes concurrently.
- **Say how much a subprocess may hand back, and stop all of it.**
  `Subprocess.run` reads up to a limit and then ends the program's whole
  process group, as it does at its time limit: a diff of a large file was
  read whole, held three times over, and then cut to 400 lines, and a
  program stopped alone left what it had started running. Take an open
  diff again only when what it depends on changed (`Git.DiffStamp`).
- **Cap a list that the data can make any length.** The Git tab drew a row
  for every untracked file at each read; a section lists 200 and a row
  that asks for more (`GitPanel.rows`).
- **Make formatters, regular expressions and measurements once.** Date
  formatters, `NSRegularExpression`s and the home folder are static.
  `SelectableLabel` caches its sizes. The agents' timer runs these twice a
  second for every terminal.
- **Take the start of a text without reading the rest.** A terminal's
  selection can be its whole scrollback, megabytes of it. `split` goes through all of
  a text even when only its first piece is kept: the find bar's first line
  took 0.1 to 0.6 s that way, and under 1 ms for the same texts read
  scalar by scalar up to the line's end or a limit (`TerminalFind.needle`).
  Timed in a program of its own, not in the app.

## Measuring a change

What found the problems above, including one introduced by the pass that
fixed the others:

- **Sample the app as it is used, with as many terminals as it has.**
  `sample <pid> 10` on the installed app, open for a day with 68 terminals,
  showed what eight agents in the VM had not: work done for every terminal
  on every look adds up with their number, at rest too. A release has no
  names for the app's own functions; the system's calls under each say
  which it is (`proc_listpids`, `StringProtocol.contains`,
  `attributesOfItem`). Count the samples that are not waiting, by thread.
- **Measure a release build.** A debug build's timings say little about
  what people run.
- **Measure the case people see, with a window in front and agents at
  work.** CPU alone is not enough. Count the main-thread turns over 16 ms
  and look at the slowest 0.1% of delays: the first title pacer used less
  CPU than `main` but dropped a frame about once a second, which only
  those numbers showed. Measure with the app hidden as well: agents
  often work while another app is in front.
- **Use a stand-in agent, not a real one.** It should animate its title at
  about 10 Hz, redraw its screen and append answers of realistic size
  (several KB a line, with model and effort) to a conversation in a home
  folder of its own. Never point a benchmark at the real `~/.claude` or
  `~/.codex`, or at the development app's state.
- **Take runs with a window shown in the VM** (`../manija-vm`), never on
  this Mac. Take three runs or more of each build, after a warm-up, and
  compare ranges, not single numbers.
- **Find out which change did what by building variants**, each with one
  change taken back, and measuring them side by side. That is how the
  aligned titles were found.
- **Check for leaks by churning tabs.** Open and close many tabs (60 were
  used), then count the sessions, views and states left, and run `leaks`
  on the process.
- `Tests/ManijaTests/Benchmarks.swift` times the per-terminal work in
  isolation (`look`: a look at an agent's screen and a read of its files),
  and `PointerBenchmarks` a move of the pointer over a terminal
  ([building.md](building.md)); neither runs the app.
