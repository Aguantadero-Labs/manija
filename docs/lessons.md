# What reviews found, as rules

Mistakes found by reviewing Manija's code, each written as a rule so the
next change does not make it again. Rules about speed are in
[performance.md](performance.md). Why things work as they do, and what is
still missing, is in [gaps.md](gaps.md).

## Files and links someone else named

Manija opens what it did not choose: a path an agent prints in a terminal,
a link in a page an agent wrote, the pictures a page from a cloned
repository names.

- **Never give such a file to `NSWorkspace.open(_:)`.** The system opens it
  as a double-click in Finder would: a file with no extension that can be
  run runs in Terminal, and a symbolic link opens what it leads to, such as
  a `.command` script. Use `Opening.open`: it picks the app from the
  file's own name, and only for kinds that are read, not run; a script
  opens as text, since its app may be a terminal; it opens the file with
  `open(_:withApplicationAt:configuration:)`, and only selects anything
  else in Finder. A link in a page that leads to a file
  the viewer does not show is revealed in Finder, not opened
  (`ViewerPane.follow`).
- **Open a folder only when it is one.** `NSWorkspace.open(_:)` opens a
  folder that is a package in its app, and an app runs. The Outputs tab
  opened the folder nearest a file that was gone that way: a file named
  inside an app the agent had made, and deleted, ran the app on a click.
  And a terminal's folder is what the program in it reports (OSC 7), which
  can be a file: the agent row's folder icon would have opened it in its
  app. Use `Opening.openFolder`, which opens a folder in Finder and only
  selects anything else there.
- **Read only the kinds of file needed, told from their bytes.** Check
  `CGImageSourceGetType` against a short list (`Pictures.kinds`) before
  reading anything else from a picture. The name says nothing: a PNG named
  `.tiff` is a PNG. The decoders for rarer formats are where security flaws
  have been found.
- **Read only regular files.** `FileText.stamp` is nil for anything that is
  not a file on disk. A name can lead to a pipe or a device, where opening
  waits.
- **A `file:` address names a computer.** Take it only when its host is
  empty, `localhost`, or this Mac's name (`ViewerLink.isThisMac`), which
  `ls --hyperlink` writes as `file://name.local/…`. Never look for a file
  on any other host.
- **A kind that is read by its type can still be acted on by its app.**
  `Opening` went by four broad types (text, pictures, films, documents),
  and under them are a web archive, which Safari draws as the site it
  names, a calendar file, a contact card, a provisioning profile, a Java
  Web Start file and a playlist. Name such kinds to be shown
  (`Opening.acted`), and check a new broad type for what else it covers.
- **A link's words are not where it leads.** A program names both for an
  OSC 8 link, and only the words are on the screen. Open for it what a
  link in a page opens, the viewer's files, and show anything else in
  Finder (`TerminalSession.openFile` with `named`); show the address
  itself where the person can read it (`LinkTarget`), with nothing in it
  hidden (`visibleClipboardText`).
- **A repository's config is someone else's too.** Git can run what it
  names without being asked to: a remote's `uploadpack` when an object is
  missing, and any setting of a folder laid out as a bare repository with
  no `.git` to announce it. Run git through `Git.run` and nothing else:
  it fetches nothing, takes no bare folder, and turns off the settings
  that run programs. A new kind of read gets a test that a marker command
  in the repository's config did not run (`GitInAFolderNotTrusted`).
- **Read what an agent or a repository names as a file of a known size**
  (`regularFile`, `fileStart`), wherever it is read. `FileText` did; a
  dozen other readers opened the path as it came, and a pipe under that
  name makes a read wait for good.
- **Check all of what will be typed, not how it starts.** A saved resume
  command was checked for its launcher and typed whole, so the state file
  could carry a prompt or any option after the agent's name. Parse the
  rest against the list of what the app writes and take nothing else
  (`AgentResume.isSound`). And hold every word that is run to the same
  rule, with every option given its value: the first word had to be a name
  or a whole path while the script an interpreter runs did not, and an
  option left without its value took the next word for it.
- **A login can be an option's value.** Variables were kept out of the
  state file by their names; `--mcp-config` with headers written in place,
  or an address with a password, was saved and typed back on screen. Leave
  out a value that reads as one (`AgentResume.holdsSecret`), and write
  the file for its owner alone (`AppSnapshot.write`).
- **Before pressing a key for the person, read the screen again.** The
  keys that walk to a sub-agent would answer a permission question that
  came up after the walk began. Each key is pressed only if the screen
  has no question on it then (`TerminalSession.show`).
- **Show the end of what will run as well as its start.** The paste sheet
  showed a long paste's first 4,000 characters; the command can be the
  last line. It shows both ends and counts what is between
  (`visibleClipboardText`).
- **Compare files by where they really are.** `/tmp` is `/private/tmp`.
  Resolve both paths with `resolvingSymlinksInPath` (`Space.viewer(showing:)`).
  It resolves only a path that exists, so a test of it needs a real file
  (`aFileOpenElsewhereIsShownThere`).

## Builds, releases and updates

- **A condition on the ref is not one on the event.** The job that signs
  asked for a tag (`github.ref_type`), which a run started by hand from a
  tag also has. Ask for the event (`github.event_name == 'push'`). And
  `github.actor` is who started the first run: one started again by
  someone else keeps it, so ask `github.triggering_actor` as well.
- **A default can undo a requirement.** With `SURequireSignedFeed`,
  Sparkle still takes an unsigned feed after twenty days of failures
  unless `SUSignedFeedFailureExpirationInterval` is 0, and reads the
  feed's address from the app's defaults before `Info.plist`. Read what a
  dependency does when the strict path fails.
- **A script that can sign does not sign unless told to.** A trial run of
  `scripts/release.sh` left a signed feed and zip of an unreleased commit
  on disk, which every installed copy would have taken as an update.
- **Name an action by its commit**, with its release in a comment. A tag
  can be moved, and the code it then names runs with the job's secrets.
- **Do not let a search pick the compiler.** `scripts/xcode.sh` took the
  first bundle Spotlight called Xcode, wherever it was. Look in
  `/Applications` first and check Apple's signature on the tools.
- **A new digest for the same version is an error, not a bump.** The tap
  wrote whatever digest the latest release had into the cask.

## Text read from files

- **Split lines on `"\r\n"` too.** In Swift `"\r\n"` is a single
  `Character`, so `split(separator: "\n")` leaves a file with Windows line
  endings in one piece. Make the endings `"\n"` first
  (`MarkdownReader.frontMatter`).
- **Cut a file where its encoding allows.** Cutting UTF-16 at a byte count
  can split a character, and the text then failed to decode and read as
  "Not text". Cut at a line end at an even offset, else at a whole unit and
  never inside a surrogate pair (`FileText.read`).

## Colors and themes

- **Do not mark anything with the accent alone.** In Dark, Light and the
  two greys the accent is the text's color, or nearly. A link or a
  matched letter also needs an underline, a weight or another
  color. Check `Palette.accentIsText`.
- **A theme's color shown on another theme's window needs checking
  there.** A light window's black accent disappears on a dark window's
  background. Use `Palette.mark(on:)`, which falls back to the theme's bars
  or text, and test every pair of themes (`ThemeContrast`), not just the
  two plain ones.
- **A fill that sets something apart must differ from the page.** In Light
  the raised color is the page's own white, so code and table headers
  had no fill. Fall back to the bars' color (`ReaderLook.raised`).

## Model and views

- **A shortcut's check has to match what it acts on.** ⌘] and ⌘[ were
  checked against a tab's terminals but moved through its panes, so they did
  nothing in a tab with a terminal and a file. Count what the action moves
  through (`tab.panes`).
- **A limit on results applies to the kind there can be many of.** Search's
  limit of 100 cut off the actions listed after the places. Limit the places
  and keep every action after them (`SearchIndex.search`).
- **Look for an open file everywhere it can be.** Opening a file checked
  only the space in front, so a file open in another space or window opened
  a second time. Search the window's spaces, then the other windows
  (`WindowState.showFile`).
- **Scroll a page only as far as it goes, and lay it out before asking how
  far that is.** A file written again shorter kept the place it was scrolled
  to, below its new end, and looked empty. The height of a text view with
  `allowsNonContiguousLayout` is a guess: one of 6,200 points said 740. Use
  `PageView.show(_:at:)` and `PageView.scroll(to:)`.
- **At its limit, a list of what was read drops its oldest, not everything.**
  The launches read from a conversation were emptied when they passed 128,
  the one just read with them, so the newest task lost its name; Codex's
  calls did the same at 64, where the one dropped was the call still
  waiting for its output. Keep the newest (`Newest`). Emptying is for a
  cache, whose entries are made again when asked for.
- **An agent at its prompt may still have a sub-agent at work.** Whether a
  turn is under way was read off the agent's screen alone, so each command
  a sub-agent ran in the background of an idle prompt was listed as a
  background task. What asks "is anything waiting on this" counts the
  sub-agents too (`BackgroundTask.left`).
