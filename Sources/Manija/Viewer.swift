import AppKit
import os
import SwiftUI
import UniformTypeIdentifiers

/// How the viewer shows a file, by its name: Markdown drawn as a page, or
/// plain text as written. Nil for what it does not show, which opens in its
/// own app as before: code, data (JSON, YAML, CSV), pictures, anything else.
enum FileFormat: Sendable {
    case markdown, plain

    private static let markdownTypes: Set<String> = ["md", "markdown", "mdown", "mkd", "mdx"]
    /// Text the system has no type for, or none that says it is plain.
    private static let plainTypes: Set<String> = ["rst", "adoc", "asciidoc", "org", "textile", "rdoc", "pod", "log", "out", "err"]
    /// Files that are prose by their name alone.
    private static let plainNames: Set<String> = [
        "README", "LICENSE", "LICENCE", "NOTICE", "CHANGELOG", "CHANGES", "AUTHORS", "CONTRIBUTORS", "COPYING",
        "TODO", "NOTES", "INSTALL", "HISTORY", "NEWS",
    ]

    static func of(_ path: String) -> FileFormat? {
        let name = (path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return plainNames.contains(name.uppercased()) ? .plain : nil }
        if markdownTypes.contains(ext) { return .markdown }
        if plainTypes.contains(ext) { return .plain }
        // Asked first, as `CodeChanges.isCode` does: one extension can name two types.
        if let source = UTType(filenameExtension: ext, conformingTo: .sourceCode), !source.isDynamic { return nil }
        guard let type = UTType(filenameExtension: ext), !type.isDynamic, type.conforms(to: .plainText),
              !type.conforms(to: .delimitedText) else { return nil }
        return .plain
    }
}

/// How a file or folder someone else named is opened outside Manija: a
/// path clicked in a terminal, a file in the right panel, the viewer's
/// button for its own app. Never with `NSWorkspace.open(_:)` alone, which
/// opens it as a double-click in Finder would: a `.command` or `.sh` file
/// runs in a terminal app, an app or an installer starts, a file with no
/// extension that can be run runs, and a link named `notes.txt` opens what
/// it leads to. The app is picked here, by the name the path has, and only
/// for kinds of file that are read, not run.
enum Opening: Equatable {
    /// In the app the system has for its kind: a picture, a PDF, a page,
    /// a document, a film, text.
    case inItsApp(UTType)
    /// In the app for plain text: a script, or a file with no extension.
    case asText
    /// A folder, opened in Finder.
    case folder
    /// Only selected in Finder: what would run if opened (an app, an
    /// installer, a program), or a kind nothing here is known to only read.
    case shown

    /// How the file or folder at `path` opens; nil when nothing is there.
    static func of(_ path: String) -> Opening? {
        let url = URL(fileURLWithPath: path)
        // What it is, from what it leads to; which app, from its own name.
        let what = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isRegularFileKey])
        guard let what else { return nil }
        if what.isDirectory == true { return what.isPackage == true ? .shown : .folder }
        guard what.isRegularFile == true else { return .shown }
        let ext = (path as NSString).pathExtension
        guard !ext.isEmpty else { return FileManager.default.isExecutableFile(atPath: path) ? .shown : .asText }
        guard let type = UTType(filenameExtension: ext), !type.isDynamic else { return .shown }
        // A script's app may be a terminal, which runs it: as text instead.
        if type.conforms(to: .script) { return .asText }
        if type.conforms(to: .executable) || acted.contains(where: { type.conforms(to: $0) }) { return .shown }
        return read.contains { type.conforms(to: $0) } ? .inItsApp(type) : .shown
    }

    /// The kinds of file whose apps show them.
    private static let read: [UTType] = [.text, .image, .audiovisualContent, .compositeContent]
    /// Kinds that are text or a document by their type, and whose apps do
    /// more with them than show them: a configuration or provisioning
    /// profile is installed; Safari draws a web archive as the site it
    /// names, from a file anyone could have written; a Java Web Start file
    /// names a program to fetch and run; a calendar file and a contact card
    /// are added to the person's own; a playlist is played from wherever its
    /// lines point. A page (HTML, SVG) still opens in the browser
    /// (docs/gaps.md).
    private static let acted: [UTType] = [
        "com.apple.mobileconfig", "com.apple.provisionprofile", "com.apple.mobileprovision", "com.sun.java-web-start",
    ].compactMap { UTType($0) } + [.webArchive, .calendarEvent, .contact, .playlist, .emailMessage, .internetLocation]

    /// How what is meant to be a folder opens: in Finder when it is one, and
    /// only selected there when it is anything else. A package would open
    /// in its app, or run; and what a terminal reports as its folder (OSC 7)
    /// is whatever the program in it wrote, which can be a file.
    static func ofFolder(_ path: String) -> Opening? {
        of(path).map { $0 == .folder ? .folder : .shown }
    }

    /// Opens the file or folder at `path` as `of` says; nothing when it is
    /// not there.
    @MainActor static func open(_ path: String) { open(path, as: of(path)) }

    /// Opens the folder at `path` in Finder, as `ofFolder` says.
    @MainActor static func openFolder(_ path: String) { open(path, as: ofFolder(path)) }

    @MainActor private static func open(_ path: String, as how: Opening?) {
        let workspace = NSWorkspace.shared
        let url = URL(fileURLWithPath: path)
        let app: URL?
        switch how {
        case nil: return
        case let .inItsApp(type): app = workspace.urlForApplication(toOpen: type)
        case .asText: app = workspace.urlForApplication(toOpen: .plainText)
        case .folder: app = workspace.urlForApplication(withBundleIdentifier: "com.apple.finder")
        case .shown: app = nil
        }
        guard let app else { return workspace.activateFileViewerSelecting([url]) }
        workspace.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// A file open in a tab in place of a terminal: Markdown, or plain text.
@MainActor
@Observable
final class FileViewer: Identifiable {
    let id = UUID()
    let path: String
    let format: FileFormat
    /// Where the terminal it was opened from was: a tab opened from its tab
    /// starts there.
    let folder: String?
    /// The terminal it was opened from, which the right panel keeps showing
    /// while this tab is in front.
    var origin: TerminalSession.ID?
    /// Markdown as it is written, not drawn.
    var showsSource = false
    /// How much larger than their usual size its letters are.
    private(set) var zoom: CGFloat = 1
    /// Its find bar (⌘F), shown or not.
    let find = PageFind()

    /// Larger or smaller by a step, as a terminal's letters are; nil for the
    /// usual size.
    func zoom(by steps: Int?) {
        let next = steps.map { min(max(((zoom + 0.1 * CGFloat($0)) * 10).rounded() / 10, 0.6), 3) } ?? 1
        if next != zoom { zoom = next }
    }

    init(path: String, folder: String? = nil, origin: TerminalSession.ID? = nil) {
        self.path = path
        format = FileFormat.of(path) ?? .plain
        self.folder = folder
        self.origin = origin
    }

    var name: String { (path as NSString).lastPathComponent }
}

/// A file a piece of text names: a path a terminal's screen shows, or a link
/// in a Markdown file.
enum ViewerLink {
    /// A line, or a line and a column, after a path: `notes.md:12:4`.
    private static let position = try! NSRegularExpression(pattern: #"(:\d+){1,2}$"#)

    /// The file `text` names that the viewer shows, by its full path. A path
    /// that does not start at the root is looked for in each of `folders`.
    static func file(_ text: String, in folders: [String]) -> String? {
        existing(text, in: folders) { FileFormat.of($0) != nil && FileText.stamp(of: $0) != nil }
    }

    /// The file or folder `text` names that is there and that `accept`
    /// takes: as written, then without a line number after it, then without
    /// the punctuation a sentence put after it. A `file:` address is its
    /// path; any other address names no file.
    static func existing(_ text: String, in folders: [String], where accept: (String) -> Bool = { _ in true }) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("file:") {
            guard let url = URL(string: text), url.isFileURL, isThisMac(url.host ?? "") else { return nil }
            text = url.path
        } else if text.contains("://") {
            return nil
        }
        var candidates = [text]
        let whole = NSRange(text.startIndex..., in: text)
        if let match = position.firstMatch(in: text, range: whole), let range = Range(match.range, in: text) {
            candidates.append(String(text[..<range.lowerBound]))
        }
        var bare = Substring(text)
        while let last = bare.last, ".,;:!?)]}>'\"`".contains(last) { bare = bare.dropLast() }
        if bare.count < text.count { candidates.append(String(bare)) }
        for candidate in candidates where !candidate.isEmpty {
            let expanded = (candidate as NSString).expandingTildeInPath
            let places = expanded.hasPrefix("/") ? [expanded] : folders.map { ($0 as NSString).appendingPathComponent(expanded) }
            for path in places.map({ ($0 as NSString).standardizingPath })
                where FileManager.default.fileExists(atPath: path) && accept(path) { return path }
        }
        return nil
    }

    /// Whether a `file:` address's host is this computer: none, `localhost`,
    /// or its own name, as `ls --hyperlink` writes it (`file://mac.local/…`).
    /// Any other host is a file somewhere else, never looked for.
    static func isThisMac(_ host: String) -> Bool {
        let host = host.lowercased()
        if host.isEmpty || host == "localhost" { return true }
        return host == ownHost || host == ownHost + ".local" || host + ".local" == ownHost
    }

    /// This computer's name as `gethostname` gives it, which asks no one.
    private static let ownHost: String = {
        var name = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN) + 1)
        guard gethostname(&name, name.count - 1) == 0 else { return "localhost" }
        let host = String(cString: name).lowercased()
        return host.isEmpty ? "localhost" : host
    }()

    /// Where a link in a page leads.
    enum Target: Equatable {
        /// A web or mail address, for the browser or the mail app.
        case address(URL)
        /// A file the viewer shows, for a tab.
        case page(String)
        /// Any other file there, shown in Finder and never opened: a page
        /// is often written by an agent, and a click in it starts nothing.
        case shown(String)
    }

    /// Where `link`, in the page at `path`, leads; nil for nowhere.
    static func target(_ link: String, from path: String) -> Target? {
        if let url = address(link) { return .address(url) }
        let named = parts(link).file
        guard !named.isEmpty else { return nil }
        let folders = [(path as NSString).deletingLastPathComponent]
        if let file = file(named, in: folders) { return .page(file) }
        return existing(named, in: folders).map { .shown($0) }
    }

    /// `link` as a web or mail address, for the browser or the mail app;
    /// nil for any other kind, a `file:` one among them.
    static func address(_ link: String) -> URL? {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
        return url
    }

    /// A link in a page as its two parts: the file it names, and the place
    /// in it after a `#`, still as the link has it.
    static func parts(_ link: String) -> (file: String, fragment: String?) {
        let pieces = link.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let file = pieces.first ?? ""
        return (file.lowercased().hasPrefix("file:") ? file : file.removingPercentEncoding ?? file, pieces.count > 1 ? pieces[1] : nil)
    }

    /// The place in the page at `path` that `link` names, when it names
    /// one: `#steps`, or the page's own file with a place after it.
    static func place(_ link: String, inPage path: String) -> String? {
        let (file, fragment) = parts(link)
        guard let fragment else { return nil }
        if file.isEmpty { return fragment }
        let folder = (path as NSString).deletingLastPathComponent
        return existing(file, in: [folder]) == (path as NSString).standardizingPath ? fragment : nil
    }
}

/// A path a program broke over several rows. Claude Code wraps its text
/// itself, so to the terminal each row is a line of its own: a click gives
/// only the piece on the row clicked, and a piece that reads as no path
/// (`docs/long-na` with `me.md` under it) is no link at all. The pieces are
/// put together here in every way they may go; which one is meant is told
/// by which is on disk (`ViewerLink.existing`).
enum WrappedPath {
    /// The most rows looked at above the one clicked, and below it.
    static let reach = 4
    /// How near the right edge a row that was broken ends: programs leave
    /// room for a margin and a scroll bar.
    private static let margin = 8
    /// What opens before a path: `Read(/a/b`, a quote.
    private static let openers = "([{<\"'`"
    /// What a sentence puts after one.
    private static let closers = ".,;:!?)]}>'\"`"
    /// Room for what may follow a path and is not of it: a `:line:column`,
    /// and what a sentence puts after.
    private static let room = 32

    /// One piece of a path: its row, and which of the row's characters.
    struct Piece: Equatable {
        let row: Int
        let characters: Range<Int>
    }

    /// One way the pieces may go together.
    struct Joined: Equatable {
        let path: String
        /// Where its pieces are, top to bottom: one when it is the piece
        /// on its own, none when that was not found in its row.
        let pieces: [Piece]
    }

    /// A path broken over rows that is on disk.
    struct Found: Equatable {
        /// The file or folder, by its full path.
        let path: String
        let pieces: [Piece]
    }

    /// What `link` may be, the likeliest first. `rows` are the rows around
    /// the click, `row` the one clicked and `character` the place in it.
    static func candidates(_ link: String, rows: [String], row: Int, character: Int, columns: Int) -> [String] {
        joined(link, rows: rows, row: row, character: character, columns: columns).map(\.path)
    }

    /// `candidates`, with where the pieces of each are.
    ///
    /// A piece can be there on its own, as the folder a path is broken
    /// after is, so longer ones go before it, but only when the rows they
    /// join are filled: in a list, `docs/` above `plan.md` is two names.
    static func joined(_ link: String, rows: [String], row: Int, character: Int, columns: Int) -> [Joined] {
        let link = link.trimmingCharacters(in: .whitespaces)
        let alone = [Joined(path: link, pieces: [])]
        guard rows.indices.contains(row), !link.isEmpty, let piece = range(of: link, in: rows[row], at: character) else { return alone }
        let lines = rows.map(content)
        let line = lines[row]
        guard line.startIndex <= piece.lowerBound, piece.upperBound <= line.endIndex else { return alone }
        // A row's content shares its indices with the row.
        func span(_ range: Range<String.Index>, of row: Int) -> Piece {
            let from = rows[row].distance(from: rows[row].startIndex, to: range.lowerBound)
            return Piece(row: row, characters: from ..< from + rows[row].distance(from: range.lowerBound, to: range.upperBound))
        }
        /// What the path has on one side of the piece, and in which rows.
        typealias Side = (text: String, filled: Bool, pieces: [Piece])

        // Down: the piece runs to the end of its row, and each next row
        // starts with more of it.
        let rest = line[piece.upperBound...]
        var ends: [Side] = [("", true, [])]
        if !rest.contains(where: \.isWhitespace) {
            var text = String(rest), filled = true, at = row, below: [Piece] = []
            while at + 1 < lines.count, !lines[at + 1].isEmpty {
                filled = filled && isFilled(rows[at], lines[at], columns)
                at += 1
                let run = lines[at].prefix { !$0.isWhitespace }
                text += run
                guard mayBeOnDisk(text) else { break }
                // Without what a sentence put after it, so that a line
                // number before that is at the end: `plan.md:12,`.
                let bare = text.reversed().drop { closers.contains($0) }.reversed()
                let whole = below + [span(run.startIndex ..< run.endIndex, of: at)]
                ends.append((text, filled, whole))
                // Tried first: its pieces are the path and no more.
                if bare.count < text.count {
                    let kept = max(run.count - (text.count - bare.count), 0)
                    ends.append((String(bare), filled, below + [span(run.startIndex ..< run.index(run.startIndex, offsetBy: kept), of: at)]))
                }
                below = whole
                if run.count < lines[at].count { break }
            }
        }
        // Up: the same, from the start of its row.
        let lead = line[..<piece.lowerBound]
        var starts: [Side] = [("", true, [])]
        if !lead.contains(where: \.isWhitespace) {
            var text = String(lead), filled = true, at = row, above: [Piece] = []
            while at > 0, !lines[at - 1].isEmpty {
                at -= 1
                filled = filled && isFilled(rows[at], lines[at], columns)
                let from = lines[at].lastIndex(where: \.isWhitespace).map { lines[at].index(after: $0) } ?? lines[at].startIndex
                let run = lines[at][from...]
                if let open = run.lastIndex(where: { openers.contains($0) }) {
                    let after = run.index(after: open)
                    let opened = String(run[after...]) + text
                    if mayBeOnDisk(opened) { starts.append((opened, filled, [span(after ..< run.endIndex, of: at)] + above)) }
                }
                text = run + text
                guard mayBeOnDisk(text) else { break }
                above.insert(span(from ..< run.endIndex, of: at), at: 0)
                starts.append((text, filled, above))
                if run.count < lines[at].count { break }
            }
        }
        var sure: [Joined] = [], unsure: [Joined] = []
        for start in starts.reversed() {
            for end in ends.reversed() where !(start.text.isEmpty && end.text.isEmpty) {
                // The clicked row's own piece, to the side the path goes on.
                let own = (start.text.isEmpty ? piece.lowerBound : line.startIndex) ..< (end.text.isEmpty ? piece.upperBound : line.endIndex)
                let path = start.text + link + end.text
                guard mayBeOnDisk(path) else { continue }
                let pieces = (start.pieces + [span(own, of: row)] + end.pieces).filter { !$0.characters.isEmpty }
                let whole = Joined(path: path, pieces: pieces)
                if start.filled, end.filled { sure.append(whole) } else { unsure.append(whole) }
            }
        }
        return sure + [Joined(path: link, pieces: [span(piece, of: row)])] + unsure
    }

    /// What may be a path at `character` of `row`, for a place the
    /// terminal takes for no link, the likeliest first: the characters
    /// around it up to a space, whole, and from what opens before them
    /// (`Read(docs/plan.md`); each without what a sentence put after it,
    /// then with it.
    static func words(in row: String, at character: Int) -> [String] {
        let line = content(row)
        guard character >= 0, let at = row.index(row.startIndex, offsetBy: character, limitedBy: row.endIndex),
              line.startIndex <= at, at < line.endIndex, !row[at].isWhitespace else { return [] }
        let from = line[..<at].lastIndex(where: \.isWhitespace).map { line.index(after: $0) } ?? line.startIndex
        let to = line[at...].firstIndex(where: \.isWhitespace) ?? line.endIndex
        var start = from
        while start < at, openers.contains(row[start]) { start = row.index(after: start) }
        var starts = [start]
        if let open = row[start ..< at].lastIndex(where: { openers.contains($0) }) { starts.append(row.index(after: open)) }
        var end = to
        while end > row.index(after: at), closers.contains(row[row.index(before: end)]) { end = row.index(before: end) }
        var words: [String] = []
        for start in starts {
            for end in [end, to] where !words.contains(String(row[start ..< end])) { words.append(String(row[start ..< end])) }
        }
        return words
    }

    /// Whether the word at `character` of `row` is the first or the last
    /// in it. Only such a one goes on in the rows around it, so for any
    /// other those rows need not be read.
    static func isAtAnEnd(of row: String, at character: Int) -> Bool {
        let line = content(row)
        guard character >= 0, let at = row.index(row.startIndex, offsetBy: character, limitedBy: row.endIndex),
              line.startIndex <= at, at < line.endIndex else { return false }
        return !line[..<at].contains(where: \.isWhitespace) || !line[at...].contains(where: \.isWhitespace)
    }

    /// Whether `text` may name something on disk, by its length alone: no
    /// name there is longer than `NAME_MAX`, nor a whole path than
    /// `PATH_MAX`. Counted in scalars, which are never more than the bytes
    /// or the UTF-16 units a volume counts. Text with no spaces in it (a
    /// key, a minified file) fills every row, and each would go with the
    /// next: this stops it after a row or two, before it is joined every
    /// way and the disk asked for each.
    static func mayBeOnDisk(_ text: some StringProtocol) -> Bool {
        var name = 0, whole = 0
        for scalar in text.unicodeScalars {
            whole += 1
            name = scalar == "/" ? 0 : name + 1
            if name > Int(NAME_MAX) + room || whole > Int(PATH_MAX) + room { return false }
        }
        return true
    }

    /// Every way the piece at `character` of `rows[row]` may go with the
    /// rows around it, the likeliest first. `links` is what the piece may
    /// be, the likeliest first; one that is not there is left out.
    static func ways(_ links: [String], rows: [String], row: Int, character: Int, columns: Int) -> [Joined] {
        links.filter { !$0.contains("://") }.flatMap {
            joined($0, rows: rows, row: row, character: character, columns: columns).filter { !$0.pieces.isEmpty }
        }
    }

    /// The file or folder the first of `ways` on disk names, looked for in
    /// `folders`, when that one is broken over rows. Nil when none is on
    /// disk, and when a piece alone is: that is a whole path, the
    /// terminal's own to underline and to open.
    static func found(_ ways: [Joined], in folders: [String]) -> Found? {
        for way in ways {
            guard let path = ViewerLink.existing(way.path, in: folders) else { continue }
            return way.pieces.count > 1 ? Found(path: path, pieces: way.pieces) : nil
        }
        return nil
    }

    /// Where `link` is in `row`, around the character clicked.
    private static func range(of link: String, in row: String, at character: Int) -> Range<String.Index>? {
        var from = row.startIndex
        while let found = row.range(of: link, range: from ..< row.endIndex) {
            let start = row.distance(from: row.startIndex, to: found.lowerBound)
            if start <= character, character < start + link.count { return found }
            from = row.index(after: found.lowerBound)
        }
        return nil
    }

    /// A row without its margins, a box's sides or a scroll bar.
    private static func content(_ row: String) -> Substring {
        var row = Substring(row)
        while let first = row.first, isEdge(first) { row = row.dropFirst() }
        while let last = row.last, isEdge(last) { row = row.dropLast() }
        return row
    }

    /// Space, or a line or block drawn with characters.
    private static func isEdge(_ character: Character) -> Bool {
        character.isWhitespace || character.unicodeScalars.allSatisfy { (0x2500 ... 0x259F).contains($0.value) }
    }

    private static func isFilled(_ row: String, _ content: Substring, _ columns: Int) -> Bool {
        row.distance(from: row.startIndex, to: content.endIndex) >= columns - margin
    }
}

/// A file's text, as much of it as the viewer shows.
struct FileText: Sendable, Equatable {
    /// What tells one writing of a file from the next.
    struct Stamp: Equatable, Sendable {
        let size: UInt64
        let modified: Date
    }

    enum Problem: Sendable { case missing, binary }

    var text = ""
    /// The file is longer than `limit`: this is its start, to the end of a line.
    var cut = false
    var problem: Problem?

    /// The most of a file that is read and laid out.
    static let limit = 2 << 20

    /// Of the file a link leads to, not of the link: nil for anything that
    /// is not a file on disk.
    static func stamp(of path: String) -> Stamp? {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        return Stamp(size: UInt64(max(info.st_size, 0)), modified: Date(timeIntervalSince1970: modified))
    }

    /// The start of a file, `count` bytes at most; nil when it is not
    /// there. Only a file on disk is read, and what was opened is what is
    /// asked: a name can lead to a pipe or a terminal (a link in a
    /// repository, say), where opening waits for a writer and reading takes
    /// what was typed for someone else.
    static func start(of path: String, count: Int) -> Data? {
        fileStart(path, limit: count)
    }

    static func read(_ path: String, limit: Int = limit) -> FileText {
        guard var data = start(of: path, count: limit + 1) else { return FileText(problem: .missing) }
        let cut = data.count > limit
        // UTF-16 says so at its start; anything else with a zero byte is no text.
        let little = data.starts(with: [0xFF, 0xFE]), big = data.starts(with: [0xFE, 0xFF])
        if cut {
            data = data.prefix(limit)
            // To the end of a line, which is also the end of a character:
            // in UTF-16 a line ends in two bytes, at an even place.
            if little || big {
                let newline: [UInt8] = little ? [0x0A, 0x00] : [0x00, 0x0A]
                var end = data.count - data.count % 2 - 2
                while end >= 2, !(data[data.startIndex + end] == newline[0] && data[data.startIndex + end + 1] == newline[1]) { end -= 2 }
                if end >= 2 {
                    data = data.prefix(end + 2)
                } else {
                    // One long line: cut at a whole unit, and not between
                    // the two halves of a character outside the first plane.
                    data = data.prefix(data.count - data.count % 2)
                    let high = little ? data.last : data.dropLast().last
                    if let high, (0xD8 ... 0xDB).contains(high) { data = data.dropLast(2) }
                }
            } else if let end = data.lastIndex(of: UInt8(ascii: "\n")) {
                data = data.prefix(through: end)
            }
        }
        if little || big {
            guard let text = String(data: data, encoding: .utf16) else { return FileText(problem: .binary) }
            return FileText(text: text, cut: cut)
        }
        if data.prefix(8192).contains(0) { return FileText(problem: .binary) }
        return FileText(text: String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self), cut: cut)
    }
}

// MARK: - Drawing

/// The colors and fonts a page is drawn with: its window's theme.
struct ReaderLook {
    let foreground, muted, dim, accent, border, raised, selection: NSColor
    /// How much larger than their usual size its letters are: 1 for that size.
    let scale: CGFloat
    let body, mono: NSFont

    init(_ palette: Palette, scale: CGFloat = 1) {
        self.scale = scale
        body = .systemFont(ofSize: 14 * scale)
        mono = .monospacedSystemFont(ofSize: 12.5 * scale, weight: .regular)
        let color = { (hex: UInt32) in
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        foreground = color(palette.foreground)
        muted = color(palette.muted)
        dim = color(palette.dim)
        accent = color(palette.accent)
        border = color(palette.border)
        // What sets code and a table's head apart from the page: in Light
        // the raised color is the page's own white, and its bars' grey is used.
        raised = color(palette.raised == palette.background ? palette.chrome : palette.raised)
        selection = color(palette.selection)
    }

    func heading(_ level: Int) -> NSFont {
        let sizes: [CGFloat] = [25, 20, 17, 15, 14, 13]
        return .systemFont(ofSize: sizes[min(max(level, 1), 6) - 1] * scale, weight: level <= 2 ? .bold : .semibold)
    }

    static func with(_ trait: NSFontDescriptor.SymbolicTraits, _ font: NSFont) -> NSFont {
        NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(trait)), size: font.pointSize) ?? font
    }
}

/// Plain text, as written, in the terminal's kind of letters.
enum PlainReader {
    static func render(_ text: String, look: ReaderLook) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        return NSAttributedString(string: text, attributes: [
            .font: look.mono, .foregroundColor: look.foreground, .paragraphStyle: style,
        ])
    }
}

/// A picture in a page, at its own size or as wide as its line has room.
final class PagePicture: NSTextAttachment {
    /// Its size when there is room for all of it.
    var natural = CGSize.zero
    /// What it was read from, for the page drawn after this one to take it
    /// again rather than read it again.
    var kept: Pictures.Kept?

    override func attachmentBounds(for _: NSTextContainer?, proposedLineFragment line: CGRect, glyphPosition _: CGPoint,
                                   characterIndex _: Int) -> CGRect {
        guard natural.width > 0, line.width > 0 else { return CGRect(origin: .zero, size: natural) }
        let fit = min(1, line.width / natural.width)
        return CGRect(x: 0, y: 0, width: (natural.width * fit).rounded(.down), height: (natural.height * fit).rounded(.down))
    }
}

/// The pictures a Markdown file shows in place: files on this computer
/// only. One at a web address is never fetched, as opening a page must not
/// tell anyone it was opened.
enum Pictures {
    /// The largest file read as a picture, the most pixels kept of its
    /// longer side (the widest column, 760 points, on a Retina display),
    /// the most pictures drawn in one page, and the most memory they take
    /// together in it.
    static let fileLimit = 30 << 20
    static let side = 1600
    static let most = 100
    static let budget = 256 << 20
    /// The most pixels a picture may say it has and still be read: making
    /// it small takes it whole in memory first, four bytes a pixel, and a
    /// file of a few kilobytes can say it has a thousand million.
    static let pixels = 64_000_000.0

    /// The kinds of picture read: those a page usually has. Any other is
    /// its description: a page from a cloned repository has every picture
    /// it names read as the page opens, and the rarer formats' readers are
    /// where flaws have been found.
    static let kinds = Set([UTType.png, .jpeg, .gif, .heic, .heif, .webP].map(\.identifier))

    /// A picture as it was read: from which file, as it was then, and how
    /// much memory it takes.
    final class Kept: @unchecked Sendable {
        let path: String
        let stamp: FileText.Stamp
        let image: NSImage
        let bytes: Int
        init(path: String, stamp: FileText.Stamp, image: NSImage, bytes: Int) {
            (self.path, self.stamp, self.image, self.bytes) = (path, stamp, image, bytes)
        }
    }

    /// Those read already, by path: a page drawn again as its file is
    /// written does not read its pictures again, nor does another page
    /// that shows the same one.
    private static let kept: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        // What outlives the pages: a page keeps its own pictures itself
        // (`shown(in:)`), so this is for the next page to show the same ones.
        cache.totalCostLimit = 48 << 20
        return cache
    }()

    /// The files that could not be read as a picture, as they were then: a
    /// page that names one is drawn again at each change to it, and the file
    /// was read whole each time to find out the same.
    private static let refused = OSAllocatedUnfairLock(initialState: LastUsed<String, FileText.Stamp>(limit: 256))

    /// The pictures a page shows, by their file's path: the page drawn
    /// again after it takes them from it, however many the cache keeps.
    static func shown(in page: NSAttributedString) -> [String: Kept] {
        var found: [String: Kept] = [:]
        page.enumerateAttribute(.attachment, in: NSRange(location: 0, length: page.length)) { value, _, _ in
            if let kept = (value as? PagePicture)?.kept { found[kept.path] = kept }
        }
        return found
    }

    /// The file a picture's address names, when it is one on disk.
    static func file(_ link: String, in folder: String) -> String? {
        let named = ViewerLink.parts(link).file
        guard !named.isEmpty else { return nil }
        return ViewerLink.existing(named, in: [folder]) { path in
            FileText.stamp(of: path).map { $0.size <= UInt64(fileLimit) } ?? false
        }
    }

    /// The picture at an address, made small enough to keep; nil for one
    /// that is not a file here or not a picture.
    static func load(_ link: String, in folder: String) -> NSImage? { read(link, in: folder)?.image }

    /// The picture at an address as it was read; `shown`: those of the
    /// page drawn before, taken again while their file is unchanged.
    static func read(_ link: String, in folder: String, shown: [String: Kept] = [:]) -> Kept? {
        guard let path = file(link, in: folder), let stamp = FileText.stamp(of: path) else { return nil }
        if let known = shown[path], known.stamp == stamp { return known }
        if let known = kept.object(forKey: path as NSString), known.stamp == stamp { return known }
        if refused.withLock({ $0.use(path) }) == stamp { return nil }
        guard let read = decode(path, stamp: stamp) else {
            refused.withLock { $0.keep(stamp, for: path) }
            return nil
        }
        kept.setObject(read, forKey: path as NSString, cost: read.bytes)
        return read
    }

    /// Whether a picture of this many pixels is read (`pixels`).
    static func fits(width: Double, height: Double) -> Bool {
        width > 0 && height > 0 && width * height <= pixels
    }

    private static func decode(_ path: String, stamp: FileText.Stamp) -> Kept? {
        guard let data = FileText.start(of: path, count: fileLimit),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              // Told from its first bytes, before anything else of it is read.
              let kind = CGImageSourceGetType(source) as String?, kinds.contains(kind),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, fits(width: width, height: height),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: side,
              ] as CFDictionary)
        else { return nil }
        // A point for each pixel, or fewer where the file says it is
        // denser, as a screenshot of a Retina display does (144 to an inch).
        let density = max(1, ((properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72) / 72)
        let longer = max(width, height) / density
        let shrink = longer / Double(max(small.width, small.height))
        let image = NSImage(cgImage: small, size: NSSize(width: Double(small.width) * shrink, height: Double(small.height) * shrink))
        return Kept(path: path, stamp: stamp, image: image, bytes: small.bytesPerRow * small.height)
    }
}

/// Markdown drawn as a page of styled text. Foundation reads it
/// (CommonMark with GitHub's tables and strikethrough) and names the block
/// each piece of text is in; this lays those blocks out.
enum MarkdownReader {
    /// On the text of a code block, all of it: the parser's number for the block.
    static let codeKey = NSAttributedString.Key("dev.manija.code")
    /// On the text of a heading: its name in a link to it (`#install`).
    static let anchorKey = NSAttributedString.Key("dev.manija.anchor")

    /// A heading's name in a link to it, by GitHub's rules: in small
    /// letters, each space a hyphen, and nothing else kept but letters,
    /// digits, hyphens and underscores.
    static func slug(_ heading: String) -> String {
        var slug = String.UnicodeScalarView()
        for scalar in heading.lowercased().unicodeScalars {
            if scalar == " " {
                slug.append("-")
            } else if scalar == "-" || scalar == "_" || CharacterSet.alphanumerics.contains(scalar) {
                slug.append(scalar)
            }
        }
        return String(slug)
    }

    /// The heading of a page that the end of a link names (`install`,
    /// `Instalaci%C3%B3n`), whatever its capitals: its text's range.
    static func anchor(_ fragment: String, in page: NSAttributedString) -> NSRange? {
        let wanted = (fragment.removingPercentEncoding ?? fragment).lowercased()
        guard !wanted.isEmpty else { return nil }
        var found: NSRange?
        page.enumerateAttribute(anchorKey, in: NSRange(location: 0, length: page.length)) { name, range, stop in
            guard name as? String == wanted else { return }
            found = range
            stop.pointee = true
        }
        return found
    }

    /// `folder`: where the file is, for the pictures it shows by a path
    /// from there; with none, a picture is its description.
    /// `shown`: the pictures of the page drawn before, taken again while
    /// their files are unchanged.
    static func render(_ source: String, look: ReaderLook, folder: String? = nil,
                       shown: [String: Pictures.Kept] = [:]) -> NSAttributedString {
        let (front, body) = frontMatter(source)
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard let parsed = try? AttributedString(markdown: body, options: options) else {
            return PlainReader.render(source, look: look)
        }
        var page = Page(look: look, folder: folder, shown: shown)
        if let front { page.code(front, id: -1, enclosing: [], indent: 0, color: look.muted) }
        for run in parsed.runs {
            // Nobody waits for it any more: the file or the size changed again.
            if Task.isCancelled { break }
            page.add(String(parsed[run.range].characters), intent: run.presentationIntent,
                     marks: run.inlinePresentationIntent ?? [], link: run.link, image: run.imageURL)
        }
        page.flush()
        page.closeTable()
        return page.out
    }

    /// The settings a file starts with between two `---` lines, apart from
    /// the rest: read as Markdown they are a rule and a heading.
    static func frontMatter(_ source: String) -> (front: String?, body: String) {
        guard source.hasPrefix("---\n") || source.hasPrefix("---\r\n") else { return (nil, source) }
        // A file written on Windows ends its lines in "\r\n", which Swift
        // takes for one character: no "\n" alone would split it.
        let unix = source.contains("\r\n") ? source.replacingOccurrences(of: "\r\n", with: "\n") : source
        let lines = unix.split(separator: "\n", omittingEmptySubsequences: false)
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }), end > 1 else {
            return (nil, source)
        }
        return (lines[1 ..< end].joined(separator: "\n"), lines[(end + 1)...].joined(separator: "\n"))
    }

    /// The page as it is built, a block at a time.
    private struct Page {
        let look: ReaderLook
        let out = NSMutableAttributedString()

        /// The block being gathered: its runs come one after another.
        private var blockID: Int?
        private var components: [PresentationIntent.IntentType] = []
        private var line = NSMutableAttributedString()

        /// The quotes and code blocks made so far, by the parser's number
        /// for them: every paragraph of one shares its box.
        private var boxes: [Int: NSTextBlock] = [:]
        /// List items that have their bullet or number already.
        private var marked: Set<Int> = []
        /// The names its headings have so far, each with how many times
        /// it has come again.
        private var names: [String: Int] = [:]
        /// Whether the last block was a list item's.
        private var afterItem = false
        /// Room owed above the next block, by the one before it.
        private var owed: CGFloat = 0

        private struct TableProgress {
            let id: Int
            let table: NSTextTable
            let columns: Int
            let enclosing: [NSTextBlock]
            var row: Int
            var next = 0
            /// Each cell's box, with its column and how wide its text is.
            var cells: [(box: NSTextTableBlock, column: Int, width: CGFloat)] = []
        }

        private var table: TableProgress?

        /// How many quotes, one in another, are drawn as such.
        private static let quoteDepth = 8
        /// How many lists, one in another, are set in each from the last.
        private static let listDepth = 8

        /// How far a list item is set in from the one around it.
        private var step: CGFloat { 26 * look.scale }

        /// Where the file is, the pictures of the page before, and how
        /// many of its pictures are drawn so far, and how much memory they take.
        let folder: String?
        let shown: [String: Pictures.Kept]
        private var pictures = 0
        private var bytes = 0

        init(look: ReaderLook, folder: String? = nil, shown: [String: Pictures.Kept] = [:]) {
            (self.look, self.folder, self.shown) = (look, folder, shown)
        }

        /// A box around paragraphs: a quote's bar, a code block's
        /// background, a rule's line. A table of one cell, as the layout
        /// draws the edges and background of a table's cells only.
        private static func box() -> NSTextBlock {
            let table = NSTextTable()
            table.numberOfColumns = 1
            return NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)
        }

        // MARK: Runs

        mutating func add(_ text: String, intent: PresentationIntent?, marks: InlinePresentationIntent, link: URL?, image: URL?) {
            guard let intent, let inner = intent.components.first else {
                // HTML between blocks: shown as written, a comment not at all.
                flush()
                html(text)
                return
            }
            if inner.identity != blockID {
                flush()
                blockID = inner.identity
                components = intent.components
            }
            if let image, let picture = picture(image, described: text, link: link) {
                line.append(picture)
                return
            }
            line.append(inline(text, marks: marks, link: link, image: image))
        }

        /// A picture from a file on this computer, in place. Any other is
        /// left to be its description, linked to it.
        private mutating func picture(_ address: URL, described text: String, link: URL?) -> NSAttributedString? {
            guard let folder, pictures < Pictures.most, bytes < Pictures.budget,
                  let read = Pictures.read(address.absoluteString, in: folder, shown: shown), bytes + read.bytes <= Pictures.budget
            else { return nil }
            pictures += 1
            bytes += read.bytes
            let image = read.image
            let attachment = PagePicture()
            attachment.image = image
            attachment.kept = read
            attachment.natural = CGSize(width: image.size.width * look.scale, height: image.size.height * look.scale)
            let placed = NSMutableAttributedString(attachment: attachment)
            var attributes: [NSAttributedString.Key: Any] = [.font: look.body]
            if !text.isEmpty { attributes[.toolTip] = text }
            if let link { attributes[.link] = link }
            placed.addAttributes(attributes, range: NSRange(location: 0, length: placed.length))
            return placed
        }

        private func inline(_ text: String, marks: InlinePresentationIntent, link: URL?, image: URL?) -> NSAttributedString {
            var text = text
            var font = look.body
            var color = look.foreground
            for component in components {
                switch component.kind {
                case let .header(level): font = look.heading(level)
                case .codeBlock: font = look.mono
                case .tableHeaderRow: font = ReaderLook.with(.bold, font)
                case .blockQuote: color = look.muted
                default: break
                }
            }
            var attributes: [NSAttributedString.Key: Any] = [:]
            if marks.contains(.inlineHTML) {
                // A tag is not shown, but what it encloses is; `<br>` breaks the line.
                text = text.lowercased().hasPrefix("<br") ? "\u{2028}" : ""
            } else if marks.contains(.lineBreak) {
                text = "\u{2028}"
            } else if marks.contains(.softBreak) {
                text = " "
            }
            if marks.contains(.stronglyEmphasized) { font = ReaderLook.with(.bold, font) }
            if marks.contains(.emphasized) { font = ReaderLook.with(.italic, font) }
            if marks.contains(.code) {
                let bold = font.fontDescriptor.symbolicTraits.contains(.bold)
                font = .monospacedSystemFont(ofSize: (font.pointSize * 0.9).rounded(), weight: bold ? .semibold : .regular)
                attributes[.backgroundColor] = look.raised
            }
            if marks.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                color = look.dim
            }
            if let link { attributes[.link] = link }
            if let image {
                // A picture not drawn is its description, linked to the picture.
                attributes[.link] = image
                if text.isEmpty { text = image.lastPathComponent }
            }
            attributes[.font] = font
            attributes[.foregroundColor] = color
            return NSAttributedString(string: text, attributes: attributes)
        }

        // MARK: Blocks

        /// Ends the block being gathered and lays it out.
        mutating func flush() {
            guard blockID != nil, let inner = components.first else { return }
            let (line, components) = (self.line, self.components)
            blockID = nil
            self.components = []
            self.line = NSMutableAttributedString()

            // From the outside in: how far lists set it in, and the boxes
            // of the quotes around it.
            var indent: CGFloat = 0
            var enclosing: [NSTextBlock] = []
            var ordered = false
            var depth = 0
            var item: (identity: Int, ordinal: Int, ordered: Bool, depth: Int)?
            var quotes = 0
            for component in components.reversed() {
                switch component.kind {
                case .orderedList: ordered = true
                case .unorderedList: ordered = false
                case let .listItem(ordinal):
                    depth += 1
                    // Deeper than that, a list is set in no further: each
                    // level is a step more, and a page of lists nested a
                    // thousand deep pushed its text far out of the column.
                    if depth <= Self.listDepth { indent += step }
                    item = (component.identity, ordinal, ordered, depth)
                case .blockQuote:
                    // A quote deeper than that reads as the one around it:
                    // each box is laid out inside the last, and a page of
                    // quotes hundreds deep took seconds to lay out.
                    quotes += 1
                    if quotes > Self.quoteDepth { continue }
                    if boxes[component.identity] == nil {
                        closeTable()
                        space(11, in: enclosing)
                        let box = Self.box()
                        box.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
                        box.setBorderColor(look.dim.withAlphaComponent(0.45), for: .minX)
                        box.setWidth(13, type: .absoluteValueType, for: .padding, edge: .minX)
                        box.setWidth(indent, type: .absoluteValueType, for: .margin, edge: .minX)
                        boxes[component.identity] = box
                    }
                    if let box = boxes[component.identity] { enclosing.append(box) }
                    // Inside the quote, measured from its own edge.
                    indent = 0
                    item = nil
                default: break
                }
            }

            if case let .tableCell(column) = inner.kind, cell(line, column: column, components: components, enclosing: enclosing) { return }
            closeTable()

            switch inner.kind {
            case .codeBlock:
                var text = line.string
                while text.hasSuffix("\n") { text.removeLast() }
                boxes[inner.identity] = code(text, id: inner.identity, enclosing: enclosing, indent: indent, color: look.foreground, box: boxes[inner.identity])
            case .thematicBreak:
                space(16, in: enclosing)
                let rule = Self.box()
                rule.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
                rule.setBorderColor(look.dim.withAlphaComponent(0.45), for: .minY)
                rule.setWidth(indent, type: .absoluteValueType, for: .margin, edge: .minX)
                let style = NSMutableParagraphStyle()
                style.minimumLineHeight = 1
                style.maximumLineHeight = 1
                style.textBlocks = enclosing + [rule]
                out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 1), .paragraphStyle: style]))
                owed = 16
                afterItem = false
            case let .header(level):
                let style = NSMutableParagraphStyle()
                style.textBlocks = enclosing
                style.paragraphSpacingBefore = gap(level <= 2 ? 26 : 20)
                style.paragraphSpacing = 2
                style.headIndent = indent
                style.firstLineHeadIndent = indent
                line.addAttribute(MarkdownReader.anchorKey, value: name(line.string), range: NSRange(location: 0, length: line.length))
                append(line, style)
                afterItem = false
            default:
                let style = NSMutableParagraphStyle()
                style.textBlocks = enclosing
                style.lineSpacing = 3
                style.headIndent = indent
                style.firstLineHeadIndent = indent
                var text = line
                if let item, marked.insert(item.identity).inserted {
                    // Its bullet or number, set against the text: a number's
                    // right edge lines up with those above and below it.
                    var mark = item.ordered ? "\(item.ordinal)." : ["•", "◦", "▪"][min(item.depth, 3) - 1]
                    for (box, done) in [("[ ] ", "☐"), ("[x] ", "☑"), ("[X] ", "☑")] where text.string.hasPrefix(box) {
                        text.deleteCharacters(in: NSRange(location: 0, length: 4))
                        mark = done
                    }
                    let marker = NSMutableAttributedString(string: "\t\(mark)\t", attributes: [
                        .font: look.body, .foregroundColor: look.dim,
                    ])
                    marker.append(text)
                    text = marker
                    style.firstLineHeadIndent = indent - step
                    style.tabStops = [
                        NSTextTab(textAlignment: .right, location: indent - 8),
                        NSTextTab(textAlignment: .left, location: indent),
                    ]
                    style.paragraphSpacingBefore = gap(afterItem ? 5 : 11)
                } else {
                    style.paragraphSpacingBefore = gap(item != nil ? 6 : 11)
                }
                append(text, style)
                afterItem = item != nil
            }
        }

        /// A heading's name in a link, with a number after one the page
        /// has already: `steps`, `steps-1`, `steps-2`.
        private mutating func name(_ heading: String) -> String {
            let slug = MarkdownReader.slug(heading)
            var name = slug
            while names[name] != nil {
                names[slug, default: 0] += 1
                name = "\(slug)-\(names[slug] ?? 0)"
            }
            names[name] = 0
            return name
        }

        private mutating func append(_ text: NSAttributedString, _ style: NSParagraphStyle) {
            let block = NSMutableAttributedString(attributedString: text)
            // The end of its line, in its last letter's font but with none
            // of its marks: code's background would run on to the edge.
            let font = block.length > 0 ? block.attribute(.font, at: block.length - 1, effectiveRange: nil) : nil
            block.append(NSAttributedString(string: "\n", attributes: [.font: font ?? look.body]))
            block.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: block.length))
            out.append(block)
        }

        /// The room above a block that leaves it to its paragraph's style:
        /// its own, or what the block before is owed if that is more. None
        /// at the top of the page.
        private mutating func gap(_ own: CGFloat) -> CGFloat {
            defer { owed = 0 }
            return out.length == 0 ? 0 : max(own, owed)
        }

        /// The room above a block in a box, where room in its paragraph's
        /// style would be inside the box: a line of its own, that high.
        private mutating func space(_ own: CGFloat, in enclosing: [NSTextBlock]) {
            let height = gap(own)
            guard height > 0 else { return }
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = height
            style.maximumLineHeight = height
            style.textBlocks = enclosing
            out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 1), .paragraphStyle: style]))
        }

        /// Code, in a box of its own, marked as one block (`codeKey`) so the
        /// page can copy it.
        @discardableResult
        mutating func code(_ text: String, id: Int, enclosing: [NSTextBlock], indent: CGFloat, color: NSColor,
                           box known: NSTextBlock? = nil) -> NSTextBlock {
            let box = known ?? Self.box()
            if known == nil {
                space(11, in: enclosing)
                box.backgroundColor = look.raised
                box.setBorderColor(look.border)
                box.setWidth(1, type: .absoluteValueType, for: .border)
                box.setWidth(9, type: .absoluteValueType, for: .padding)
                box.setWidth(12, type: .absoluteValueType, for: .padding, edge: .minX)
                box.setWidth(12, type: .absoluteValueType, for: .padding, edge: .maxX)
                box.setWidth(indent, type: .absoluteValueType, for: .margin, edge: .minX)
            }
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 2
            style.textBlocks = enclosing + [box]
            out.append(NSAttributedString(string: text + "\n", attributes: [
                .font: look.mono, .foregroundColor: color, .paragraphStyle: style, MarkdownReader.codeKey: id,
            ]))
            owed = 13
            afterItem = false
            return box
        }

        private mutating func html(_ text: String) {
            closeTable()
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !(text.hasPrefix("<!--") && text.hasSuffix("-->")) else { return }
            let style = NSMutableParagraphStyle()
            style.paragraphSpacingBefore = gap(11)
            style.lineSpacing = 2
            out.append(NSAttributedString(string: text + "\n", attributes: [
                .font: look.mono, .foregroundColor: look.dim, .paragraphStyle: style,
            ]))
            afterItem = false
        }

        // MARK: Tables

        /// Lays out one cell; false when the block is in no table after all.
        private mutating func cell(_ text: NSAttributedString, column: Int, components: [PresentationIntent.IntentType],
                                   enclosing: [NSTextBlock]) -> Bool {
            var row = 0
            var header = false
            var found: (id: Int, columns: [PresentationIntent.TableColumn])?
            for component in components {
                switch component.kind {
                case .tableHeaderRow: header = true
                case let .tableRow(index): row = index
                case let .table(columns): found = (component.identity, columns)
                default: break
                }
            }
            guard let found, column < found.columns.count else { return false }
            if table?.id != found.id {
                closeTable()
                space(13, in: enclosing)
                let grid = NSTextTable()
                grid.numberOfColumns = found.columns.count
                grid.collapsesBorders = true
                grid.hidesEmptyCells = false
                table = TableProgress(id: found.id, table: grid, columns: found.columns.count, enclosing: enclosing, row: row)
            }
            // The parser gives nothing for an empty cell: those skipped are
            // put in, or every cell after them would be a column out.
            if table?.row != row {
                fill(to: found.columns.count)
                table?.row = row
                table?.next = 0
            }
            fill(to: column)
            let alignment: NSTextAlignment = switch found.columns[column].alignment {
            case .center: .center
            case .right: .right
            default: .left
            }
            put(text, row: row, column: column, header: header, alignment: alignment)
            table?.next = column + 1
            return true
        }

        private mutating func fill(to column: Int) {
            // Its numbers only: holding the table itself here would have
            // each cell added copy all the cells before it.
            guard let next = table?.next, let row = table?.row else { return }
            for empty in next ..< max(next, column) {
                put(NSAttributedString(), row: row, column: empty, header: row == 0, alignment: .left)
            }
            table?.next = max(next, column)
        }

        private mutating func put(_ text: NSAttributedString, row: Int, column: Int, header: Bool, alignment: NSTextAlignment) {
            guard let grid = table?.table, let enclosing = table?.enclosing else { return }
            let box = NSTextTableBlock(table: grid, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
            box.setBorderColor(look.dim.withAlphaComponent(0.3))
            box.setWidth(1, type: .absoluteValueType, for: .border)
            box.setWidth(5, type: .absoluteValueType, for: .padding)
            box.setWidth(10, type: .absoluteValueType, for: .padding, edge: .minX)
            box.setWidth(10, type: .absoluteValueType, for: .padding, edge: .maxX)
            if header { box.backgroundColor = look.raised }
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            style.lineSpacing = 2
            style.textBlocks = enclosing + [box]
            append(text, style)
            table?.cells.append((box, column, ceil(text.size().width)))
        }

        /// Ends the table being laid out, if one is: its last row is made
        /// whole, and each column gets a share of the width by how wide its
        /// text is, a long one no more than five times a short one.
        mutating func closeTable() {
            guard let columns = table?.columns else { return }
            fill(to: columns)
            guard let done = table else { return }
            table = nil
            var widths = [CGFloat](repeating: 0, count: done.columns)
            for cell in done.cells { widths[cell.column] = max(widths[cell.column], cell.width) }
            widths = widths.map { min(max($0, 60), 300) + 22 }
            let total = widths.reduce(0, +)
            for cell in done.cells {
                cell.box.setValue(100 * widths[cell.column] / total, type: .percentageValueType, for: .width)
            }
            owed = 13
            afterItem = false
        }
    }
}

// MARK: - Views

/// What a pane shows of its file, drawn for one theme.
struct ReaderPage {
    /// The file as it was when read, the theme, and whether as source.
    let stamp: FileText.Stamp?
    let key: String
    /// What it was drawn from, to tell a file written again with the same
    /// text in it, or one that grew past what is read.
    let file: FileText
    let text: NSAttributedString
    var cut: Bool { file.cut }
    var problem: FileText.Problem? { file.problem }

    /// The page with nothing in it, for a file out of view for a while:
    /// read and drawn again when it is next shown. Under no theme's key,
    /// so that it is: with its own, a file gone meanwhile has no stamp
    /// either, and the empty page passed for the file as it is now.
    var emptied: ReaderPage { ReaderPage(stamp: nil, key: "", file: FileText(), text: NSAttributedString()) }

    /// The page to show of a file after `shown`, the one showing: nil when
    /// that is the file as it is now, in this theme and size (`key`).
    /// `source`: Markdown as written.
    static func drawn(_ path: String, format: FileFormat, source: Bool, key: String, palette: Palette, zoom: CGFloat,
                      after shown: ReaderPage?) -> ReaderPage? {
        let now = FileText.stamp(of: path)
        if let shown, now == shown.stamp, shown.key == key { return nil }
        let file = FileText.read(path)
        // Gone between the two looks: with the stamp it had, the same file
        // put back (moved away and back keeps its date) would not be read.
        let stamp = file.problem == .missing ? nil : now
        // The same text as is shown (a log past what is read grows
        // without its start changing): the page stays as it is, and
        // with it what is selected.
        if let shown, shown.key == key, shown.file == file {
            return ReaderPage(stamp: stamp, key: key, file: file, text: shown.text)
        }
        if Task.isCancelled { return nil }
        let look = ReaderLook(palette, scale: zoom)
        let text = file.problem != nil ? NSAttributedString()
            : format == .markdown && !source
            ? MarkdownReader.render(file.text, look: look, folder: (path as NSString).deletingLastPathComponent,
                                    shown: shown.map { Pictures.shown(in: $0.text) } ?? [:])
            : PlainReader.render(file.text, look: look)
        return ReaderPage(stamp: stamp, key: key, file: file, text: text)
    }
}

/// Lets a page drawn off the main thread come back to it.
private struct Drawn: @unchecked Sendable {
    let page: ReaderPage
}

/// A file in a tab, framed as a terminal is: a header over its text. It is
/// read when its tab comes to the front and every 2 seconds while it stays
/// there, and drawn again only when it has changed.
struct ViewerPane: View {
    @Environment(\.theme) private var theme
    let viewer: FileViewer
    let shown: Bool
    /// One of several in its tab, and the one with the keyboard.
    var focused = false
    /// The one its tab gives the keyboard to, its tab showing.
    var active = false
    /// Shows another file, one a link in this one names.
    let open: (String) -> Void
    /// Told that its page took the keyboard, by a click on it.
    var focus: () -> Void = {}
    /// Closes it, when it shares its tab: alone, the tab is what closes.
    var close: (() -> Void)?
    @Environment(\.sight) private var sight
    @State private var page: ReaderPage?

    /// How long a file out of view keeps its page, in seconds. A page is
    /// its text drawn and laid out, megabytes for a long one, and a tab
    /// left for this long is mostly one left for good.
    static let kept: Double = 600

    private struct Look: Hashable {
        let shown: Bool
        let key: String
    }

    private var key: String { "\(theme.palette.id) \(viewer.showsSource) \(viewer.zoom)" }

    var body: some View {
        VStack(spacing: 0) {
            ViewerHeader(viewer: viewer, cut: page?.cut == true, close: close)
            theme.border.frame(height: 1)
            ZStack {
                // A file that is no text, or no longer there, still has a
                // page, empty, to take the keyboard its tab gives it: else
                // the tab says the file has it while the terminal keeps it.
                if let page {
                    ReaderText(
                        text: page.text,
                        column: viewer.format == .markdown && !viewer.showsSource ? 760 * viewer.zoom : nil,
                        look: ReaderLook(theme.palette),
                        shown: shown,
                        active: active,
                        focus: focus,
                        place: { ViewerLink.place($0, inPage: viewer.path) },
                        follow: follow,
                        zoom: { viewer.zoom(by: $0) },
                        find: viewer.find
                    )
                }
                if let problem = page?.problem {
                    PanelEmpty(
                        symbol: problem == .missing ? "questionmark.folder" : "doc.questionmark",
                        title: problem == .missing ? "No longer there" : "Not text",
                        hint: problem == .missing ? shortPath(viewer.path) : "Open it in its own app, from the header."
                    )
                    // A click goes through to the page, which takes the keyboard.
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                if viewer.find.shown { FindBar(find: viewer.find).padding(8) }
            }
        }
        .onChange(of: shown, initial: true) { _, shown in viewer.find.setInView(shown) }
        .background(theme.background)
        .clipShape(RoundedRectangle(cornerRadius: Theme.paneRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.paneRadius).strokeBorder(focused ? theme.accent : theme.border, lineWidth: 1))
        .task(id: Look(shown: shown, key: key)) {
            guard shown else {
                // Its text gone, the page says where it was scrolled to
                // and goes back there (`ReaderText.Coordinator.left`).
                try? await Task.sleep(for: .seconds(Self.kept))
                if !Task.isCancelled, let page, page.text.length > 0 { self.page = page.emptied }
                return
            }
            while !Task.isCancelled {
                await load()
                await Refresh.pause(2, sight: sight)
            }
        }
    }

    /// Reads and draws the file off the main thread, unless what is shown
    /// is the file as it is now, in this theme.
    private func load() async {
        let (path, format, source, wanted, palette) = (viewer.path, viewer.format, viewer.showsSource, key, theme.palette)
        let zoom = viewer.zoom
        let shown = page.map { Drawn(page: $0) }
        let work = Task.detached(priority: .userInitiated) { () -> Drawn? in
            ReaderPage.drawn(path, format: format, source: source, key: wanted, palette: palette, zoom: zoom, after: shown?.page)
                .map { Drawn(page: $0) }
        }
        // Asked for another size or theme meanwhile, or closed: this one
        // stops (a key held down for larger letters asks many times).
        let drawn = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard let drawn, !Task.isCancelled else { return }
        page = drawn.page
    }

    /// A link in the page: a web address opens in the browser, a file the
    /// viewer shows opens in a tab, and any other file there is shown in
    /// Finder, not opened. A link to a place in the page itself does not
    /// come here: the page scrolls to it (`ReaderText.place`).
    private func follow(_ link: String) {
        switch ViewerLink.target(link, from: viewer.path) {
        case let .address(url): NSWorkspace.shared.open(url)
        case let .page(file): open(file)
        case let .shown(other): NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: other)])
        case nil: break
        }
    }
}

/// A viewer's header: the file's name and folder, as a terminal's header
/// has its folder, and what can be done with it. Alone in its tab it has
/// nothing to close it with, as the tab has that; beside a terminal it has
/// a button to close it, always shown: one that came and went with the
/// pointer moved the buttons beside it.
struct ViewerHeader: View {
    @Environment(\.theme) private var theme
    let viewer: FileViewer
    /// Only the start of the file is shown.
    let cut: Bool
    var close: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text")
                .font(.system(size: 11))
                .foregroundStyle(theme.dim)
            Text(viewer.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.foreground)
                .lineLimit(1)
                .layoutPriority(1)
            Text(shortPath((viewer.path as NSString).deletingLastPathComponent))
                .font(.system(size: 12))
                .foregroundStyle(theme.dim)
                .lineLimit(1)
                .truncationMode(.head)
            if cut {
                Text("first \(FileText.limit >> 20) MB")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.dim)
                    .lineLimit(1)
                    .fixedSize()
                    .help("The file is longer: open it in its own app to see the rest")
            }
            Spacer(minLength: 0)
            if viewer.format == .markdown {
                button(viewer.showsSource ? "doc.richtext" : "chevron.left.forwardslash.chevron.right",
                       viewer.showsSource ? "Show it drawn" : "Show it as written") { viewer.showsSource.toggle() }
            }
            button("arrow.up.forward.square", "Open in its own app") { Opening.open(viewer.path) }
            button("folder", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: viewer.path)]) }
            if let close { button("xmark", "Close", action: close) }
        }
        .padding(.horizontal, 10)
        .frame(height: Theme.paneHeaderHeight)
        .background(theme.background)
        .contextMenu {
            Button("Copy Path") { copyText(viewer.path) }
        }
    }

    private func button(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(theme.dim)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A page of styled text that scrolls, can be selected to be copied, and
/// has links that are followed. `column`: the most its text spreads, kept
/// in the middle of the room there is; nil for all of it.
struct ReaderText: NSViewRepresentable {
    let text: NSAttributedString
    let column: CGFloat?
    let look: ReaderLook
    let shown: Bool
    /// Its tab gives it the keyboard, and shows.
    var active = false
    /// Told that the page took the keyboard, by a click on it.
    var focus: () -> Void = {}
    /// The place in this page a link names, if it names one: the page
    /// scrolls to that heading, and the link is not followed.
    var place: (String) -> String? = { _ in nil }
    let follow: (String) -> Void
    /// Larger or smaller letters by a step; nil for the usual size.
    var zoom: (Int?) -> Void = { _ in }
    /// What searches it (⌘F).
    var find: PageFind?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1, which lays out the boxes of quotes, code and tables.
        let page = PageView(usingTextLayoutManager: false)
        page.isEditable = false
        page.isSelectable = true
        page.isRichText = true
        page.drawsBackground = false
        page.isVerticallyResizable = true
        page.isHorizontallyResizable = false
        page.autoresizingMask = [.width]
        page.minSize = .zero
        page.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        page.textContainer?.widthTracksTextView = true
        page.textContainer?.lineFragmentPadding = 0
        // A long file is laid out as it is scrolled to, not all at once.
        page.layoutManager?.allowsNonContiguousLayout = true
        page.delegate = context.coordinator
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = page
        page.markAsItScrolls()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let page = scroll.documentView as? PageView else { return }
        let coordinator = context.coordinator
        coordinator.follow = follow
        coordinator.place = place
        page.onZoom = zoom
        page.onFocus = focus
        page.look = look
        page.find = find
        find?.page = page
        find?.keyboard.onFocus = focus
        if page.column != column {
            page.column = column
            page.fit()
        }
        // Only when the theme changes: setting them has the page drawn
        // again, and this runs for every page whenever the tabs do.
        if coordinator.colors.map({ $0.0 != look.accent || $0.1 != look.selection }) ?? true {
            coordinator.colors = (look.accent, look.selection)
            // Underlined as well: in the black and white and the grey
            // themes the accent is the text's own color.
            page.linkTextAttributes = [
                .foregroundColor: look.accent, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand,
            ]
            page.selectedTextAttributes = [.backgroundColor: look.selection]
        }
        if coordinator.text !== text {
            // The file changed, or the theme: the same place stays in view.
            // A file deleted and written again has no text in between, and
            // comes back to its place too.
            let place = coordinator.text == nil ? nil : coordinator.left ?? page.scrolled
            coordinator.text = text
            coordinator.left = text.length == 0 ? place : nil
            page.show(text, at: place)
        }
        // Out of AppKit's sight with its tab, as a terminal is: the page on
        // top of the others would take the pointer meant for the one showing.
        if scroll.isHidden == shown { scroll.isHidden = !shown }
        if active, !coordinator.active {
            // Given the keyboard by its tab, it takes it: to scroll, and to
            // copy. Not from its own find bar, a click on which is what had
            // the tab turn to it.
            DispatchQueue.main.async { [weak scroll, weak page] in
                guard let scroll, let page, !scroll.isHidden, page.find?.hasKeyboard != true, let window = scroll.window else { return }
                window.makeFirstResponder(page)
            }
        }
        coordinator.active = active
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: NSAttributedString?
        /// How far down it was scrolled when its text went, while it has none.
        var left: CGFloat?
        var colors: (NSColor, NSColor)?
        var active = false
        var follow: (String) -> Void = { _ in }
        var place: (String) -> String? = { _ in nil }

        func textView(_ view: NSTextView, clickedOnLink link: Any, at _: Int) -> Bool {
            guard let link = (link as? URL)?.absoluteString ?? link as? String else { return true }
            // A heading of this page is scrolled to; one it does not have
            // is nothing to open either.
            if let place = place(link) {
                (view as? PageView)?.jump(to: place)
            } else {
                follow(link)
            }
            return true
        }
    }

    /// The text view, with its text in a column in the middle. Over the
    /// code block the pointer is on, at its top right, is a button that
    /// copies it.
    final class PageView: NSTextView {
        var column: CGFloat?
        var look: ReaderLook?
        var onZoom: (Int?) -> Void = { _ in }
        var onFocus: () -> Void = {}
        weak var find: PageFind?
        /// What it shows, as it was drawn.
        private(set) var text = NSAttributedString()

        /// A click on the page gives it the keyboard: its tab is told, as
        /// a terminal's is, once the click is done with.
        override func becomeFirstResponder() -> Bool {
            let took = super.becomeFirstResponder()
            if took { DispatchQueue.main.async { [weak self] in self?.onFocus() } }
            return took
        }

        /// The keys that make a terminal's letters larger and smaller, as
        /// Ghostty binds them: ⌘+ (or ⌘=), ⌘- and ⌘0. Only with the
        /// keyboard: a key goes to every view of the window, and a page out
        /// of view, or beside a terminal, must leave it alone.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let held = event.modifierFlags.intersection([.command, .control, .option])
            if event.type == .keyDown, held == .command, window?.firstResponder === self {
                switch event.charactersIgnoringModifiers {
                case "+", "=": onZoom(1); return true
                case "-", "_": onZoom(-1); return true
                case "0": onZoom(nil); return true
                default: break
                }
            }
            return super.performKeyEquivalent(with: event)
        }

        /// Puts other text in the page, in a storage of its own: writing
        /// over the one before took the longer the more was in it, seconds
        /// for a long page. Nothing stays selected: what was could be past
        /// the new end.
        func show(_ text: NSAttributedString) {
            setSelectedRange(NSRange(location: 0, length: 0))
            layoutManager?.replaceTextStorage(NSTextStorage(attributedString: text))
            self.text = text
            // The marks went with the text they were on.
            (matches, picked, marked) = ([], nil, nil)
            hover(at: nil)
            find?.textChanged()
        }

        // MARK: Scrolling

        /// How far down the page is scrolled: 0 at its top.
        var scrolled: CGFloat { (enclosingScrollView?.contentView.bounds.minY ?? 0) - frame.minY }

        /// Puts other text in the page, scrolled as far down as `place`, or
        /// to its end when it is shorter than that now: left below its end,
        /// the page looked empty.
        func show(_ text: NSAttributedString, at place: CGFloat?) {
            if extend(to: text) { return }
            show(text)
            guard let place, place > 0, let layoutManager, let textContainer else { return }
            // Where it ends is a guess until it is laid out, on a short page
            // an eighth of what it comes to.
            layoutManager.ensureLayout(for: textContainer)
            scroll(to: place)
        }

        /// Adds what a plain text has gained at its end, as a log does; false
        /// when it is another text. What is laid out, where it is scrolled
        /// and what is selected stay: laid out again whole, a 1.5 MB log
        /// took 0.23 s at every change.
        private func extend(to next: NSAttributedString) -> Bool {
            guard let storage = textStorage, text.length > 0, next.length > text.length else { return false }
            var (whole, nextWhole) = (NSRange(), NSRange())
            let look = text.attributes(at: 0, effectiveRange: &whole)
            let nextLook = next.attributes(at: 0, effectiveRange: &nextWhole)
            guard whole.length == text.length, nextWhole.length == next.length, (look as NSDictionary).isEqual(to: nextLook),
                  (next.string as NSString).range(of: text.string, options: [.anchored, .literal]).length == text.length
            else { return false }
            clearMarks()
            storage.append(next.attributedSubstring(from: NSRange(location: text.length, length: next.length - text.length)))
            text = next
            (matches, picked) = ([], nil)
            find?.textChanged()
            return true
        }

        /// Scrolls to `top` from the page's top, or as far as it goes.
        func scroll(to top: CGFloat) {
            guard let scroll = enclosingScrollView else { return }
            let clip = scroll.contentView
            // Its height follows the layout a turn later: as it was, a page
            // just drawn ended far above the place asked for.
            sizeToFit()
            let last = max(0, frame.height - clip.bounds.height)
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: frame.minY + min(max(0, top), last)))
            scroll.reflectScrolledClipView(clip)
        }

        // MARK: Finding

        /// The find bar's matches from the top, and the one picked.
        private var matches: [NSRange] = []
        private var picked: Int?
        /// The part of the text whose matches are marked.
        private var marked: NSRange?

        /// The marks' colors, black on these: those libghostty gives a
        /// terminal's matches, in every theme.
        private static let match = NSColor(srgbRed: 1, green: 0.878, blue: 0.51, alpha: 1)
        private static let pick = NSColor(srgbRed: 0.949, green: 0.647, blue: 0.494, alpha: 1)

        /// Marks these matches in place of those before.
        func mark(_ matches: [NSRange], picked: Int?) {
            clearMarks()
            (self.matches, self.picked) = (matches, picked)
            markInView()
        }

        private func clearMarks() {
            guard let marked, let layoutManager else { return }
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: marked)
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: marked)
            self.marked = nil
        }

        /// The text in view.
        private var inView: NSRange? {
            guard let layoutManager, let textContainer, let clip = enclosingScrollView?.contentView else { return nil }
            let seen = convert(clip.bounds, from: clip).offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
            return layoutManager.characterRange(forGlyphRange: layoutManager.glyphRange(forBoundingRect: seen, in: textContainer),
                                                actualGlyphRange: nil)
        }

        /// Marks the matches in view and some way around them. One letter
        /// can match 300,000 times in a long page, and marking them all
        /// took 0.9 s.
        private func markInView() {
            guard !matches.isEmpty, let layoutManager, let seen = inView else { return }
            if let marked, marked.location <= seen.location, NSMaxRange(marked) >= NSMaxRange(seen) { return }
            clearMarks()
            let start = max(0, seen.location - seen.length)
            var end = min(text.length, NSMaxRange(seen) + seen.length)
            // The first match that ends past the start.
            var (low, high) = (0, matches.count)
            while low < high {
                let middle = (low + high) / 2
                if NSMaxRange(matches[middle]) > start { high = middle } else { low = middle + 1 }
            }
            var first = start
            for index in low ..< matches.count {
                let range = matches[index]
                guard range.location < end else { break }
                layoutManager.addTemporaryAttributes([
                    .backgroundColor: index == picked ? Self.pick : Self.match, .foregroundColor: NSColor.black,
                ], forCharacterRange: range)
                first = min(first, range.location)
                end = max(end, NSMaxRange(range))
            }
            marked = NSRange(location: first, length: end - first)
        }

        func markAsItScrolls() {
            guard let clip = enclosingScrollView?.contentView else { return }
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: clip)
        }

        @objc private func moved(_: Notification) { markInView() }

        /// Where a search starts: at what is selected, else at the first
        /// text in view.
        var reading: Int { selectedRange().length > 0 ? selectedRange().location : inView?.location ?? 0 }

        /// Scrolls to a match unless it is in view, clear of the find bar.
        /// The page is laid out as far as the match first, as for a heading
        /// (`top(of:)`): with only the text around it laid out, where it is
        /// was a guess, and the page often stopped somewhere else.
        func reveal(_ range: NSRange) {
            guard let layoutManager, let textContainer, let clip = enclosingScrollView?.contentView else { return }
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(range)))
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let box = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
                .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            let height = clip.bounds.height
            if box.minY >= scrolled + min(48, height / 4), box.maxY <= scrolled + height { return }
            scroll(to: box.midY - height / 3)
        }

        /// Escape closes the find bar with the keyboard in the page too.
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53, let find, find.shown { return find.close() }
            super.keyDown(with: event)
        }

        // MARK: Going to a heading

        /// How far down the page is scrolled for the heading a link names
        /// to be at its top, with the room above it the page's first line
        /// has; nil when no heading has that name.
        func top(of fragment: String) -> CGFloat? {
            guard let layoutManager, let storage = textStorage, let range = MarkdownReader.anchor(fragment, in: storage) else { return nil }
            // A long page is laid out as far as is seen: to the heading
            // first, or where it is would be a guess.
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(range)))
            let glyph = layoutManager.glyphIndexForCharacter(at: range.location)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            // From its letters, not its line: the line has the room above
            // the heading in it.
            let ascent = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)?.ascender ?? 0
            let letters = line.minY + layoutManager.location(forGlyphAt: glyph).y - ascent
            return max(0, textContainerOrigin.y + letters - textContainerInset.height)
        }

        /// Scrolls to the heading a link names, if the page has it.
        func jump(to fragment: String) {
            guard let top = top(of: fragment) else { return }
            scroll(to: top)
            if let window { hover(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
        }

        // MARK: Copying a code block

        /// A button with the arrow over it, not the text's pointer.
        private final class ArrowButton: NSButton {
            override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
        }

        private lazy var copyButton: NSButton = {
            let button = ArrowButton(image: Self.symbol("doc.on.doc"), target: self, action: #selector(copyCode))
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 5
            button.layer?.borderWidth = 1
            button.toolTip = "Copy"
            button.isHidden = true
            addSubview(button)
            return button
        }()

        /// The code block the button is over.
        private var hovered: NSRange?
        private var copied: DispatchWorkItem?

        private static func symbol(_ name: String) -> NSImage {
            (NSImage(systemSymbolName: name, accessibilityDescription: "Copy") ?? NSImage())
                .withSymbolConfiguration(.init(pointSize: 11, weight: .medium)) ?? NSImage()
        }

        /// The code block at a point of the view: its text's range, and
        /// its box.
        func code(at point: NSPoint) -> (range: NSRange, box: CGRect)? {
            guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return nil }
            let origin = textContainerOrigin
            let glyph = layoutManager.glyphIndex(for: NSPoint(x: point.x - origin.x, y: point.y - origin.y), in: textContainer)
            let index = layoutManager.characterIndexForGlyph(at: glyph)
            var range = NSRange()
            // Whether it is code first: how far "not code" goes is asked of
            // every piece of the page, each time the pointer moves.
            guard index < storage.length,
                  storage.attribute(MarkdownReader.codeKey, at: index, effectiveRange: nil) != nil,
                  storage.attribute(MarkdownReader.codeKey, at: index, longestEffectiveRange: &range,
                                    in: NSRange(location: 0, length: storage.length)) != nil,
                  let block = (storage.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.last
            else { return nil }
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let box = layoutManager.boundsRect(for: block, glyphRange: glyphs).offsetBy(dx: origin.x, dy: origin.y)
            return box.contains(point) ? (range, box) : nil
        }

        /// Puts the button on the code block at `point`, or takes it away
        /// when there is none there (or no point).
        func hover(at point: NSPoint?) {
            guard let point, let found = code(at: point) else {
                if hovered != nil { copyButton.isHidden = true }
                hovered = nil
                return
            }
            if hovered != found.range {
                copied?.cancel()
                copyButton.image = Self.symbol("doc.on.doc")
            }
            hovered = found.range
            copyButton.contentTintColor = look?.muted
            copyButton.layer?.backgroundColor = look?.raised.cgColor
            copyButton.layer?.borderColor = look?.dim.withAlphaComponent(0.35).cgColor
            copyButton.frame = CGRect(x: found.box.maxX - 30, y: found.box.minY + 6, width: 24, height: 22)
            copyButton.isHidden = false
        }

        @objc private func copyCode() {
            guard let hovered, let storage = textStorage, NSMaxRange(hovered) <= storage.length else { return }
            var text = storage.attributedSubstring(from: hovered).string
            while text.hasSuffix("\n") { text.removeLast() }
            copyText(text)
            // A tick for a moment, to say it was taken.
            copyButton.image = Self.symbol("checkmark")
            copied?.cancel()
            let back = DispatchWorkItem { [weak self] in self?.copyButton.image = Self.symbol("doc.on.doc") }
            copied = back
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: back)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas where area.owner === self && area.userInfo?["code"] != nil { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self, userInfo: ["code": true]))
        }

        /// Whether the pointer is on the copy button, where it is the arrow:
        /// the text view sets its own pointer, for text, wherever it moves.
        private func isOnButton(_ event: NSEvent) -> Bool {
            hovered != nil && !copyButton.isHidden && copyButton.frame.contains(convert(event.locationInWindow, from: nil))
        }

        override func mouseMoved(with event: NSEvent) {
            if isOnButton(event) { return NSCursor.arrow.set() }
            super.mouseMoved(with: event)
            hover(at: convert(event.locationInWindow, from: nil))
        }

        override func cursorUpdate(with event: NSEvent) {
            if isOnButton(event) { return NSCursor.arrow.set() }
            super.cursorUpdate(with: event)
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            hover(at: nil)
        }

        /// Scrolled from under the pointer, the block there is another.
        override func scrollWheel(with event: NSEvent) {
            super.scrollWheel(with: event)
            if let window { hover(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
        }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            fit()
        }

        /// Room each side of the text: 28pt, or what centres the column.
        func fit() {
            let side = max(28, ((frame.width - (column ?? .greatestFiniteMagnitude)) / 2).rounded(.down))
            if textContainerInset.width != side { textContainerInset = NSSize(width: side, height: 22) }
        }
    }
}
