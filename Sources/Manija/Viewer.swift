import AppKit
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
        existing(text, in: folders) { FileFormat.of($0) != nil && !isDirectory($0) }
    }

    /// The file or folder `text` names that is there and that `accept`
    /// takes: as written, then without a line number after it, then without
    /// the punctuation a sentence put after it. A `file:` address is its
    /// path; any other address names no file.
    static func existing(_ text: String, in folders: [String], where accept: (String) -> Bool = { _ in true }) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("file:") {
            guard let url = URL(string: text), url.isFileURL, ["", "localhost"].contains(url.host ?? "") else { return nil }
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

    static func stamp(of path: String) -> Stamp? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value,
              let modified = attributes[.modificationDate] as? Date else { return nil }
        return Stamp(size: size, modified: modified)
    }

    static func read(_ path: String, limit: Int = limit) -> FileText {
        guard !isDirectory(path), let handle = FileHandle(forReadingAtPath: path) else { return FileText(problem: .missing) }
        defer { try? handle.close() }
        var data = (try? handle.read(upToCount: limit + 1)) ?? Data()
        let cut = data.count > limit
        if cut {
            data = data.prefix(limit)
            // To the end of a line, which is also the end of a character.
            if let end = data.lastIndex(of: UInt8(ascii: "\n")) { data = data.prefix(through: end) }
        }
        // UTF-16 says so at its start; anything else with a zero byte is no text.
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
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
        raised = color(palette.raised)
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

/// Markdown drawn as a page of styled text. Foundation reads it
/// (CommonMark with GitHub's tables and strikethrough) and names the block
/// each piece of text is in; this lays those blocks out.
enum MarkdownReader {
    /// On the text of a code block, all of it: the parser's number for the block.
    static let codeKey = NSAttributedString.Key("dev.manija.code")

    static func render(_ source: String, look: ReaderLook) -> NSAttributedString {
        let (front, body) = frontMatter(source)
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard let parsed = try? AttributedString(markdown: body, options: options) else {
            return PlainReader.render(source, look: look)
        }
        var page = Page(look: look)
        if let front { page.code(front, id: -1, enclosing: [], indent: 0, color: look.muted) }
        for run in parsed.runs {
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
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }), end > 1 else {
            return (nil, source)
        }
        let front = lines[1 ..< end].joined(separator: "\n").replacingOccurrences(of: "\r", with: "")
        return (front, lines[(end + 1)...].joined(separator: "\n"))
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

        /// How far a list item is set in from the one around it.
        private var step: CGFloat { 26 * look.scale }

        init(look: ReaderLook) { self.look = look }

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
            line.append(inline(text, marks: marks, link: link, image: image))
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
                // A picture is its description, linked to the picture.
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
            for component in components.reversed() {
                switch component.kind {
                case .orderedList: ordered = true
                case .unorderedList: ordered = false
                case let .listItem(ordinal):
                    depth += 1
                    indent += step
                    item = (component.identity, ordinal, ordered, depth)
                case .blockQuote:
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
            guard let progress = table else { return }
            for empty in progress.next ..< max(progress.next, column) {
                put(NSAttributedString(), row: progress.row, column: empty, header: progress.row == 0, alignment: .left)
            }
            table?.next = max(progress.next, column)
        }

        private mutating func put(_ text: NSAttributedString, row: Int, column: Int, header: Bool, alignment: NSTextAlignment) {
            guard let progress = table else { return }
            let box = NSTextTableBlock(table: progress.table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
            box.setBorderColor(look.dim.withAlphaComponent(0.3))
            box.setWidth(1, type: .absoluteValueType, for: .border)
            box.setWidth(5, type: .absoluteValueType, for: .padding)
            box.setWidth(10, type: .absoluteValueType, for: .padding, edge: .minX)
            box.setWidth(10, type: .absoluteValueType, for: .padding, edge: .maxX)
            if header { box.backgroundColor = look.raised }
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            style.lineSpacing = 2
            style.textBlocks = progress.enclosing + [box]
            append(text, style)
            table?.cells.append((box, column, ceil(text.size().width)))
        }

        /// Ends the table being laid out, if one is: its last row is made
        /// whole, and each column gets a share of the width by how wide its
        /// text is, a long one no more than five times a short one.
        mutating func closeTable() {
            guard let progress = table else { return }
            fill(to: progress.columns)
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
private struct ReaderPage {
    /// The file as it was when read, the theme, and whether as source.
    let stamp: FileText.Stamp?
    let key: String
    let text: NSAttributedString
    let cut: Bool
    let problem: FileText.Problem?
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
    /// Shows another file, one a link in this one names.
    let open: (String) -> Void
    @State private var page: ReaderPage?

    private struct Look: Hashable {
        let shown: Bool
        let key: String
    }

    private var key: String { "\(theme.palette.id) \(viewer.showsSource) \(viewer.zoom)" }

    var body: some View {
        VStack(spacing: 0) {
            ViewerHeader(viewer: viewer, cut: page?.cut == true)
            theme.border.frame(height: 1)
            ZStack {
                if let page, page.problem == nil {
                    ReaderText(
                        text: page.text,
                        column: viewer.format == .markdown && !viewer.showsSource ? 760 * viewer.zoom : nil,
                        look: ReaderLook(theme.palette),
                        shown: shown,
                        follow: follow,
                        zoom: { viewer.zoom(by: $0) }
                    )
                } else if let problem = page?.problem {
                    PanelEmpty(
                        symbol: problem == .missing ? "questionmark.folder" : "doc.questionmark",
                        title: problem == .missing ? "No longer there" : "Not text",
                        hint: problem == .missing ? shortPath(viewer.path) : "Open it in its own app, from the header."
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(theme.background)
        .clipShape(RoundedRectangle(cornerRadius: Theme.paneRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.paneRadius).strokeBorder(theme.border, lineWidth: 1))
        .task(id: Look(shown: shown, key: key)) {
            guard shown else { return }
            while !Task.isCancelled {
                await load()
                await Refresh.pause(2)
            }
        }
    }

    /// Reads and draws the file off the main thread, unless what is shown
    /// is the file as it is now, in this theme.
    private func load() async {
        let (path, format, source, wanted, palette) = (viewer.path, viewer.format, viewer.showsSource, key, theme.palette)
        let zoom = viewer.zoom
        let (stamp, shownKey) = (page?.stamp, page?.key)
        let known = page != nil
        let drawn = await Task.detached(priority: .userInitiated) { () -> Drawn? in
            let now = FileText.stamp(of: path)
            if known, now == stamp, shownKey == wanted { return nil }
            let file = FileText.read(path)
            let look = ReaderLook(palette, scale: zoom)
            let text = file.problem != nil ? NSAttributedString()
                : format == .markdown && !source ? MarkdownReader.render(file.text, look: look)
                : PlainReader.render(file.text, look: look)
            return Drawn(page: ReaderPage(stamp: now, key: wanted, text: text, cut: file.cut, problem: file.problem))
        }.value
        guard let drawn, !Task.isCancelled else { return }
        page = drawn.page
    }

    /// A link in the page: a web address opens in the browser, a file the
    /// viewer shows opens in a tab, and any other file there is shown in
    /// Finder, not opened. A link to a place in the page itself does nothing.
    private func follow(_ link: String) {
        if let url = URL(string: link), let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
            NSWorkspace.shared.open(url)
            return
        }
        let target = link.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard !target.isEmpty else { return }
        let folders = [(viewer.path as NSString).deletingLastPathComponent]
        let named = target.lowercased().hasPrefix("file:") ? target : target.removingPercentEncoding ?? target
        if let file = ViewerLink.file(named, in: folders) {
            open(file)
        } else if let other = ViewerLink.existing(named, in: folders) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: other)])
        }
    }
}

/// A viewer's header: the file's name and folder, as a terminal's header
/// has its folder, and what can be done with it. It has nothing to close it
/// with: a viewer is its whole tab, and the tab has that.
struct ViewerHeader: View {
    @Environment(\.theme) private var theme
    let viewer: FileViewer
    /// Only the start of the file is shown.
    let cut: Bool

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
            button("arrow.up.forward.square", "Open in its own app") { NSWorkspace.shared.open(URL(fileURLWithPath: viewer.path)) }
            button("folder", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: viewer.path)]) }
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

/// A viewer under its space in the sidebar, as a terminal alone in its tab is.
struct ViewerRow: View {
    @Environment(\.theme) private var theme
    let viewer: FileViewer
    let active: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "doc.text")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.dim)
                .frame(width: 13)
            Text(viewer.name)
                .font(.system(size: 13))
                .foregroundStyle(active ? theme.foreground : theme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.leading, 30)
        .padding(.trailing, 8)
        .frame(height: 28)
        .background(active || hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovered = $0 }
        .help(shortPath(viewer.path))
        .contextMenu {
            Button("Close Tab", action: close)
        }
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
    let follow: (String) -> Void
    /// Larger or smaller letters by a step; nil for the usual size.
    var zoom: (Int?) -> Void = { _ in }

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
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let page = scroll.documentView as? PageView else { return }
        let coordinator = context.coordinator
        coordinator.follow = follow
        page.onZoom = zoom
        page.look = look
        if page.column != column {
            page.column = column
            page.fit()
        }
        page.linkTextAttributes = [.foregroundColor: look.accent, .cursor: NSCursor.pointingHand]
        page.selectedTextAttributes = [.backgroundColor: look.selection]
        if coordinator.text !== text {
            // The file changed, or the theme: the same place stays in view.
            let first = coordinator.text == nil
            let place = scroll.contentView.bounds.origin
            coordinator.text = text
            page.textStorage?.setAttributedString(text)
            page.hover(at: nil)
            if !first {
                page.layoutManager?.ensureLayout(forBoundingRect: CGRect(origin: place, size: scroll.contentView.bounds.size),
                                                 in: page.textContainer ?? NSTextContainer())
                scroll.contentView.scroll(to: place)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        // Out of AppKit's sight with its tab, as a terminal is: the page on
        // top of the others would take the pointer meant for the one showing.
        if scroll.isHidden == shown { scroll.isHidden = !shown }
        if shown, !coordinator.shown {
            // With its tab in front it has the keyboard: to scroll, and to copy.
            DispatchQueue.main.async { [weak scroll, weak page] in
                guard let scroll, let page, !scroll.isHidden, let window = scroll.window else { return }
                window.makeFirstResponder(page)
            }
        }
        coordinator.shown = shown
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: NSAttributedString?
        var shown = false
        var follow: (String) -> Void = { _ in }

        func textView(_: NSTextView, clickedOnLink link: Any, at _: Int) -> Bool {
            if let link = (link as? URL)?.absoluteString ?? link as? String { follow(link) }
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
            guard index < storage.length,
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
