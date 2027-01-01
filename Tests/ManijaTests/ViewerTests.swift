import AppKit
import Foundation
@testable import Manija
import Testing

@Suite struct ViewerFiles {
    @Test func whatTheViewerShows() {
        #expect(FileFormat.of("/a/plan.md") == .markdown)
        #expect(FileFormat.of("/a/Plan.MARKDOWN") == .markdown)
        #expect(FileFormat.of("/a/notes.txt") == .plain)
        #expect(FileFormat.of("/a/build.log") == .plain)
        #expect(FileFormat.of("/a/fix.patch") == .plain)
        #expect(FileFormat.of("/a/guide.rst") == .plain)
        #expect(FileFormat.of("/a/LICENSE") == .plain)
        // Code, data and pictures open in their own apps, as before.
        for other in ["main.swift", "run.sh", "data.json", "config.yaml", "table.csv", "video.ts", "shot.png", "page.html",
                      "Makefile", ".env", "report.pdf"] {
            #expect(FileFormat.of("/a/\(other)") == nil, "\(other)")
        }
    }

    @Test func aPathOnTheScreenNamesAFile() {
        Scratch.folder { folder in
            Scratch.write("# Plan", to: folder + "/docs/plan.md")
            Scratch.write("let a = 1", to: folder + "/main.swift")
            let plan = folder + "/docs/plan.md"
            #expect(ViewerLink.file("docs/plan.md", in: [folder]) == plan)
            #expect(ViewerLink.file("./docs/plan.md", in: [folder]) == plan)
            #expect(ViewerLink.file(plan, in: []) == plan)
            // With a line number, or the end of a sentence, after it.
            #expect(ViewerLink.file("docs/plan.md:12", in: [folder]) == plan)
            #expect(ViewerLink.file("docs/plan.md:12:3", in: [folder]) == plan)
            #expect(ViewerLink.file("docs/plan.md).", in: [folder]) == plan)
            #expect(ViewerLink.file("file://" + plan, in: []) == plan)
            // In the second folder when not in the first.
            #expect(ViewerLink.file("plan.md", in: [folder, folder + "/docs"]) == plan)
            // Not what is not there, a folder, code, or a web address.
            #expect(ViewerLink.file("docs/gone.md", in: [folder]) == nil)
            #expect(ViewerLink.file("docs", in: [folder]) == nil)
            #expect(ViewerLink.file("main.swift", in: [folder]) == nil)
            #expect(ViewerLink.file("https://example.com/plan.md", in: [folder]) == nil)
            #expect(ViewerLink.existing("main.swift", in: [folder]) == folder + "/main.swift")
        }
    }

    @Test func webAndMailAddresses() {
        #expect(ViewerLink.address("https://example.com/a?b=1") == URL(string: "https://example.com/a?b=1"))
        #expect(ViewerLink.address("HTTP://example.com") != nil)
        #expect(ViewerLink.address("mailto:a@example.com") != nil)
        for other in ["file:///etc/hosts", "docs/plan.md", "/a/b", "ssh://host", "javascript:alert(1)", "x-apple.systempreferences:"] {
            #expect(ViewerLink.address(other) == nil, "\(other)")
        }
    }

    /// What a ⌘-click on a path, or a file in the right panel, opens: what
    /// is read in its app, scripts as text, and nothing that would run.
    @Test func openingAFileNeverRunsIt() throws {
        try Scratch.folder { folder in
            for name in ["shot.png", "report.pdf", "notes.txt", "plan.md", "data.json", "page.html", "film.mov", "main.swift"] {
                Scratch.write("x", to: folder + "/" + name)
                guard case .inItsApp = Opening.of(folder + "/" + name) else { Issue.record("\(name): \(String(describing: Opening.of(folder + "/" + name)))"); continue }
            }
            for name in ["run.sh", "go.command", "tool.py", "build.zsh", "LICENSE"] {
                Scratch.write("x", to: folder + "/" + name)
                #expect(Opening.of(folder + "/" + name) == .asText, "\(name)")
            }
            for name in ["setup.pkg", "disk.dmg", "a.terminal", "a.webloc", "a.fileloc", "a.mobileconfig", "a.exe", "a.jar", "a.unknownkind"] {
                Scratch.write("x", to: folder + "/" + name)
                #expect(Opening.of(folder + "/" + name) == .shown, "\(name)")
            }
            // A program with no extension, by what it can do.
            let program = folder + "/install"
            Scratch.write("#!/bin/sh", to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program)
            #expect(Opening.of(program) == .shown)
            // Folders in Finder, but not an app, which is one.
            try FileManager.default.createDirectory(atPath: folder + "/docs", withIntermediateDirectories: true)
            try FileManager.default.createDirectory(atPath: folder + "/Thing.app/Contents", withIntermediateDirectories: true)
            #expect(Opening.of(folder + "/docs") == .folder)
            #expect(Opening.of(folder + "/Thing.app") == .shown)
            // A link opens by its own name: one named as text, as text;
            // one named as a folder that leads to an app, never.
            try FileManager.default.createSymbolicLink(atPath: folder + "/notes2.txt", withDestinationPath: folder + "/go.command")
            #expect(Opening.of(folder + "/notes2.txt") == .inItsApp(.plainText))
            try FileManager.default.createSymbolicLink(atPath: folder + "/stuff", withDestinationPath: folder + "/Thing.app")
            #expect(Opening.of(folder + "/stuff") == .shown)
            #expect(Opening.of(folder + "/gone.txt") == nil)
        }
    }

    /// What a folder's icon opens: a folder in Finder, and nothing else. A
    /// terminal's folder is what the program in it reports, and the folder
    /// nearest a file that is gone can be an app.
    @Test func openingAFolderOpensNothingElse() throws {
        try Scratch.folder { folder in
            try FileManager.default.createDirectory(atPath: folder + "/docs", withIntermediateDirectories: true)
            try FileManager.default.createDirectory(atPath: folder + "/Thing.app/Contents", withIntermediateDirectories: true)
            Scratch.write("x", to: folder + "/page.html")
            Scratch.write("x", to: folder + "/run.sh")
            try FileManager.default.createSymbolicLink(atPath: folder + "/stuff", withDestinationPath: folder + "/Thing.app")
            #expect(Opening.ofFolder(folder + "/docs") == .folder)
            // Each of these opens in an app, or as text, when it is named as a file.
            for name in ["Thing.app", "page.html", "run.sh", "stuff"] {
                #expect(Opening.ofFolder(folder + "/" + name) == .shown, "\(name)")
            }
            #expect(Opening.ofFolder(folder + "/gone") == nil)
        }
    }

    /// Where a terminal opens for what a folder's icon stands for: the
    /// folder, a file's folder, and for what is gone the nearest folder
    /// still there.
    @Test func aTerminalOpensInTheNearestFolder() throws {
        try Scratch.folder { folder in
            try FileManager.default.createDirectory(atPath: folder + "/docs/Thing.app/Contents", withIntermediateDirectories: true)
            Scratch.write("x", to: folder + "/docs/plan.md")
            #expect(nearestFolder(to: folder + "/docs") == folder + "/docs")
            #expect(nearestFolder(to: folder + "/docs/plan.md") == folder + "/docs")
            #expect(nearestFolder(to: folder + "/docs/gone/deeper/report.pdf") == folder + "/docs")
            // A file taken for a folder, as a terminal can report its own to be.
            #expect(nearestFolder(to: folder + "/docs/plan.md/under") == folder + "/docs")
            // An app is a folder to a shell, and nothing runs by being in it.
            #expect(nearestFolder(to: folder + "/docs/Thing.app") == folder + "/docs/Thing.app")
            try FileManager.default.createSymbolicLink(atPath: folder + "/link", withDestinationPath: folder + "/docs")
            #expect(nearestFolder(to: folder + "/link") == folder + "/link")
            #expect(nearestFolder(to: "/") == "/")
            #expect(nearestFolder(to: "/manija-none-\(UUID().uuidString)/a/b") == "/")
            // No place: a path from nowhere in particular.
            #expect(nearestFolder(to: "docs/plan.md") == nil)
            #expect(nearestFolder(to: "") == nil)
        }
    }

    @Test func readingAFile() {
        Scratch.folder { folder in
            Scratch.write("one\ntwo\nthree\n", to: folder + "/a.txt")
            #expect(FileText.read(folder + "/a.txt") == FileText(text: "one\ntwo\nthree\n"))
            // A long one is cut at the end of a line.
            #expect(FileText.read(folder + "/a.txt", limit: 6) == FileText(text: "one\n", cut: true))
            #expect(FileText.read(folder + "/gone.txt").problem == .missing)
            #expect(FileText.read(folder).problem == .missing)
            FileManager.default.createFile(atPath: folder + "/b.txt", contents: Data([0x89, 0x50, 0, 0, 1]))
            #expect(FileText.read(folder + "/b.txt").problem == .binary)
            #expect(FileText.stamp(of: folder + "/a.txt")?.size == 14)
            #expect(FileText.stamp(of: folder + "/gone.txt") == nil)
        }
    }

    /// A name can lead elsewhere: only a file on disk is read, and none of
    /// these is waited on.
    /// A UTF-16 file longer than is read is cut at the end of a line, as
    /// UTF-16 writes it, and still read as text.
    @Test func aLongUTF16FileIsCutAtALine() {
        Scratch.folder { folder in
            for (encoding, name) in [(String.Encoding.utf16LittleEndian, "le"), (.utf16BigEndian, "be")] {
                let bom: [UInt8] = encoding == .utf16LittleEndian ? [0xFF, 0xFE] : [0xFE, 0xFF]
                // "Ċ" is U+010A: its low byte is a newline's.
                let text = String(repeating: "aĊ line\n", count: 20)
                FileManager.default.createFile(atPath: folder + "/\(name).txt", contents: Data(bom) + (text.data(using: encoding) ?? Data()))
                let read = FileText.read(folder + "/\(name).txt", limit: 101)
                #expect(read.problem == nil, "\(name)")
                #expect(read.cut, "\(name)")
                #expect(read.text.hasSuffix("aĊ line\n"), "\(name)")
                #expect(read.text.replacingOccurrences(of: "\u{FEFF}", with: "").count % 8 == 0, "\(name)")
            }
        }
    }

    /// A `file:` address of this computer by its own name, as `ls
    /// --hyperlink` writes it, names a file; one of another computer none.
    @Test func aFileAddressOfThisComputer() {
        Scratch.folder { folder in
            Scratch.write("x", to: folder + "/a.md")
            var name = [CChar](repeating: 0, count: 256)
            gethostname(&name, 255)
            let host = String(cString: name)
            #expect(ViewerLink.file("file://\(host)\(folder)/a.md", in: []) == folder + "/a.md")
            #expect(ViewerLink.file("file://localhost\(folder)/a.md", in: []) == folder + "/a.md")
            #expect(ViewerLink.file("file://elsewhere.example\(folder)/a.md", in: []) == nil)
        }
    }

    @Test func whatIsNoFileIsNotRead() {
        Scratch.folder { folder in
            Scratch.write("one\n", to: folder + "/a.txt")
            // A pipe nobody writes to, a terminal, and a link to each.
            #expect(mkfifo(folder + "/pipe.md", 0o600) == 0)
            #expect(symlink(folder + "/pipe.md", folder + "/linked.md") == 0)
            #expect(symlink("/dev/tty", folder + "/tty.md") == 0)
            #expect(symlink("/dev/zero", folder + "/zero.md") == 0)
            for name in ["pipe.md", "linked.md", "tty.md", "zero.md"] {
                #expect(FileText.read(folder + "/" + name).problem == .missing, "\(name)")
                #expect(FileText.stamp(of: folder + "/" + name) == nil, "\(name)")
                #expect(ViewerLink.file(name, in: [folder]) == nil, "\(name)")
            }
            // A link to a file is that file, and is seen to change with it.
            #expect(symlink(folder + "/a.txt", folder + "/link.txt") == 0)
            #expect(FileText.read(folder + "/link.txt") == FileText(text: "one\n"))
            #expect(FileText.stamp(of: folder + "/link.txt")?.size == 4)
            Scratch.write("one\ntwo\n", to: folder + "/a.txt")
            #expect(FileText.stamp(of: folder + "/link.txt")?.size == 8)
        }
    }
}

@Suite struct MarkdownPages {
    private let look = ReaderLook(.dark)

    private func lines(_ markdown: String) -> [String] {
        MarkdownReader.render(markdown, look: look).string.components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    @Test func blocks() {
        let page = lines("""
        # Title

        Some *text* with `code`,
        on two lines.

        - one
        - two
          1. first
          2. second
        - [ ] to do
        - [x] done

        > quoted

        ```
        let a = 1

        let b = 2
        ```
        """)
        #expect(page == [
            "Title", "Some text with code, on two lines.",
            "\t•\tone", "\t•\ttwo", "\t1.\tfirst", "\t2.\tsecond", "\t☐\tto do", "\t☑\tdone",
            "quoted", "let a = 1", "let b = 2",
        ])
    }

    /// The parser gives nothing for an empty cell; the page has one all the same.
    @Test func aTableKeepsItsEmptyCells() {
        let page = MarkdownReader.render("""
        | A | B | C |
        |---|---|---|
        | 1 |   | 3 |
        |   | 5 |   |
        """, look: look)
        var cells: [String: String] = [:]
        page.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: page.length)) { style, range, _ in
            for case let cell as NSTextTableBlock in (style as? NSParagraphStyle)?.textBlocks ?? [] {
                let text = page.attributedSubstring(from: range).string.trimmingCharacters(in: .newlines)
                cells["\(cell.startingRow),\(cell.startingColumn)", default: ""] += text
            }
        }
        #expect(cells == [
            "0,0": "A", "0,1": "B", "0,2": "C",
            "1,0": "1", "1,1": "", "1,2": "3",
            "2,0": "", "2,1": "5", "2,2": "",
        ])
    }

    @Test func frontMatterIsKeptApart() {
        let (front, body) = MarkdownReader.frontMatter("---\nname: a\ntype: b\n---\n# Title\n")
        #expect(front == "name: a\ntype: b")
        #expect(body == "# Title\n")
        #expect(MarkdownReader.frontMatter("---\n\nA rule, then text.\n").front == nil)
        #expect(lines("---\nname: a\n---\n# Title\n") == ["name: a", "Title"])
        // Written on Windows: "\r\n" is one character to Swift.
        let crlf = MarkdownReader.frontMatter("---\r\nname: a\r\ntype: b\r\n---\r\n# Title\r\n")
        #expect(crlf.front == "name: a\ntype: b")
        #expect(crlf.body == "# Title\n")
        #expect(lines("---\r\nname: a\r\n---\r\n# Title\r\n") == ["name: a", "Title"])
    }

    @Test func linksAndHTML() {
        let page = MarkdownReader.render("See [the plan](docs/plan.md) and ![a shot](shot.png).<br>Next <b>bold</b>.\n\n<!-- hidden -->\n", look: look)
        #expect(page.string.trimmingCharacters(in: .newlines) == "See the plan and a shot.\u{2028}Next bold.")
        var links: [String] = []
        page.enumerateAttribute(.link, in: NSRange(location: 0, length: page.length)) { link, _, _ in
            if let link = link as? URL { links.append(link.absoluteString) }
        }
        #expect(links == ["docs/plan.md", "shot.png"])
    }

    /// A picture of `width` by `height` pixels, written as a PNG.
    private func png(_ width: Int, _ height: Int, to path: String) {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: bitmap?.representation(using: .png, properties: [:]))
    }

    /// A picture in a file here is drawn in place; one at a web address,
    /// one that is gone and one that is no picture stay their descriptions.
    @Test func picturesFromFiles() {
        Scratch.folder { folder in
            png(300, 200, to: folder + "/img/a shot.png")
            png(4000, 1000, to: folder + "/wide.png")
            Scratch.write("not a picture", to: folder + "/fake.png")
            #expect(mkfifo(folder + "/pipe.png", 0o600) == 0)
            let page = MarkdownReader.render("""
            One ![a shot](img/a%20shot.png) two ![far](https://example.com/a.png) three ![gone](gone.png) \
            four ![fake](fake.png) five ![pipe](pipe.png) six ![wide](wide.png) seven [![in a link](wide.png)](https://example.com)
            """, look: ReaderLook(.dark, scale: 2), folder: folder)
            #expect(page.string.trimmingCharacters(in: .newlines) == "One \u{FFFC} two far three gone four fake five pipe six \u{FFFC} seven in a link")
            #expect(Pictures.load("wide.png", in: folder)?.size == CGSize(width: 4000, height: 1000))
            var found: [(size: CGSize, tip: String?, link: String?)] = []
            page.enumerateAttribute(.attachment, in: NSRange(location: 0, length: page.length)) { value, range, _ in
                guard let picture = value as? PagePicture else { return }
                found.append((picture.natural, page.attribute(.toolTip, at: range.location, effectiveRange: nil) as? String,
                              (page.attribute(.link, at: range.location, effectiveRange: nil) as? URL)?.absoluteString))
            }
            #expect(found.count == 2)
            // A point for a pixel, times how much larger the letters are.
            #expect(found.first?.size == CGSize(width: 600, height: 400))
            #expect(found.first?.tip == "a shot")
            #expect(found.first?.link == nil)
            // Shown at its own size, whatever is kept of it. One in a
            // link is not drawn: the parser does not say it is a picture.
            #expect(found.last?.size == CGSize(width: 8000, height: 2000))
            // Never wider than its line.
            let picture = page.attribute(.attachment, at: 4, effectiveRange: nil) as? PagePicture
            let bounds = picture?.attachmentBounds(for: nil, proposedLineFragment: CGRect(x: 0, y: 0, width: 300, height: 20),
                                                   glyphPosition: .zero, characterIndex: 4)
            #expect(bounds?.size == CGSize(width: 300, height: 200))
            // With no folder, as before: nothing is read.
            #expect(MarkdownReader.render("![a shot](wide.png)", look: look).string == "a shot\n")
        }
    }

    /// Only the kinds of picture a page usually has are read: a TIFF, say,
    /// stays its description.
    @Test func onlyUsualPicturesAreRead() {
        Scratch.folder { folder in
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 10, pixelsHigh: 10, bitsPerSample: 8,
                                          samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                          bytesPerRow: 0, bitsPerPixel: 0)
            FileManager.default.createFile(atPath: folder + "/shot.tiff", contents: bitmap?.representation(using: .tiff, properties: [:]))
            FileManager.default.createFile(atPath: folder + "/shot.jpg", contents: bitmap?.representation(using: .jpeg, properties: [:]))
            #expect(Pictures.load("shot.tiff", in: folder) == nil)
            #expect(Pictures.load("shot.jpg", in: folder) != nil)
            // A PNG named otherwise is still a PNG, told from its bytes.
            png(10, 10, to: folder + "/png.tiff")
            #expect(Pictures.load("png.tiff", in: folder) != nil)
        }
    }

    /// A page drawn again takes the pictures of the one before while their
    /// files are unchanged, and the pictures of a page stop at its budget.
    @Test func picturesAreTakenAgainAndKeptWithinABudget() {
        Scratch.folder { folder in
            png(3000, 3000, to: folder + "/big.png")
            let first = MarkdownReader.render("![a](big.png)", look: look, folder: folder)
            let shown = Pictures.shown(in: first)
            let kept = shown[folder + "/big.png"]
            #expect(kept != nil)
            // Kept no larger than its side.
            #expect(kept.map { $0.bytes <= Pictures.side * Pictures.side * 4 } == true)
            let again = MarkdownReader.render("Text. ![a](big.png)", look: look, folder: folder, shown: shown)
            #expect(Pictures.shown(in: again)[folder + "/big.png"] === kept)

            let many = Pictures.budget / (kept?.bytes ?? 1) + 3
            for index in 0 ..< many { png(1600, 1600, to: folder + "/p\(index).png") }
            let page = MarkdownReader.render((0 ..< many).map { "![p](p\($0).png)" }.joined(separator: " "), look: look, folder: folder)
            let drawn = Pictures.shown(in: page)
            #expect(drawn.count < many)
            #expect(drawn.values.reduce(0) { $0 + $1.bytes } <= Pictures.budget)
        }
    }

    /// The names of a page's headings, with the text each lies on.
    private func anchors(_ markdown: String) -> [[String]] {
        let page = MarkdownReader.render(markdown, look: look)
        var found: [[String]] = []
        page.enumerateAttribute(MarkdownReader.anchorKey, in: NSRange(location: 0, length: page.length)) { name, range, _ in
            if let name = name as? String { found.append([name, page.attributedSubstring(from: range).string]) }
        }
        return found
    }

    /// A heading is named as GitHub names it, for a link to it.
    @Test func headingsHaveNames() {
        #expect(MarkdownReader.slug("What's new, in 2.0?") == "whats-new-in-20")
        #expect(MarkdownReader.slug("snake_case and kebab-case") == "snake_case-and-kebab-case")
        #expect(MarkdownReader.slug("Instalación rápida") == "instalación-rápida")
        #expect(MarkdownReader.slug("日本語 の 見出し") == "日本語-の-見出し")
        #expect(MarkdownReader.slug("🚀 Launch") == "-launch")
        // On the heading's own text, marks in it or not, and on nothing else.
        #expect(anchors("""
        # Install `now` *fast*

        Text, with [a link](#steps).

        ## Steps

        - one

        ## Steps

        ### Steps

        ## Steps 1
        """) == [
            ["install-now-fast", "Install now fast"], ["steps", "Steps"], ["steps-1", "Steps"], ["steps-2", "Steps"],
            ["steps-1-1", "Steps 1"],
        ])
    }

    @Test func aLinkFindsItsHeading() throws {
        let page = MarkdownReader.render("# Title\n\nText.\n\n## Instalación\n\nMore.\n\n## Title\n", look: look)
        let text = page.string as NSString
        #expect(MarkdownReader.anchor("title", in: page) == NSRange(location: 0, length: 5))
        #expect(MarkdownReader.anchor("Title", in: page) == NSRange(location: 0, length: 5))
        #expect(MarkdownReader.anchor("title-1", in: page) == text.range(of: "Title", options: .backwards))
        #expect(MarkdownReader.anchor("Instalaci%C3%B3n", in: page) == text.range(of: "Instalación"))
        #expect(MarkdownReader.anchor("instalación", in: page) == text.range(of: "Instalación"))
        #expect(MarkdownReader.anchor("gone", in: page) == nil)
        #expect(MarkdownReader.anchor("", in: page) == nil)
        #expect(MarkdownReader.anchor("text", in: page) == nil)
    }

    /// The parser keeps what is after the `#` of a link, and a link is to
    /// this page when it names no file, or this one.
    @Test func aLinkToAPlaceInThePage() {
        let page = MarkdownReader.render("[a](#install) [b](other.md#usage)", look: look)
        var links: [String] = []
        page.enumerateAttribute(.link, in: NSRange(location: 0, length: page.length)) { link, _, _ in
            if let link = link as? URL { links.append(link.absoluteString) }
        }
        #expect(links == ["#install", "other.md#usage"])

        Scratch.folder { folder in
            Scratch.write("# Read me", to: folder + "/README.md")
            Scratch.write("# Other", to: folder + "/docs/other.md")
            Scratch.write("let a = 1", to: folder + "/main.swift")
            let readme = folder + "/README.md"
            #expect(ViewerLink.place("#install", inPage: readme) == "install")
            #expect(ViewerLink.place("README.md#install", inPage: readme) == "install")
            #expect(ViewerLink.place("./README.md#Instalaci%C3%B3n", inPage: readme) == "Instalaci%C3%B3n")
            #expect(ViewerLink.place("../README.md#install", inPage: folder + "/docs/other.md") == nil)
            // Not a link with no place in it, or to another file, or a web address.
            #expect(ViewerLink.place("README.md", inPage: readme) == nil)
            #expect(ViewerLink.place("docs/other.md#usage", inPage: readme) == nil)
            #expect(ViewerLink.place("main.swift#L1", inPage: readme) == nil)
            #expect(ViewerLink.place("https://example.com/README.md#install", inPage: readme) == nil)
            // Another file is found without the place after it.
            #expect(ViewerLink.parts("docs/other.md#usage") == ("docs/other.md", "usage"))
            #expect(ViewerLink.parts("my%20notes.md") == ("my notes.md", nil))
            #expect(ViewerLink.file(ViewerLink.parts("docs/other.md#usage").file, in: [folder]) == folder + "/docs/other.md")
        }
    }

    /// A page laid out as the viewer lays it out, 900 points wide.
    @MainActor
    private func laidOut(_ markdown: String, palette: Palette = .dark, scale: CGFloat = 1, folder: String? = nil) -> ReaderText.PageView {
        let look = ReaderLook(palette, scale: scale)
        let page = ReaderText.PageView(usingTextLayoutManager: false)
        page.frame = CGRect(x: 0, y: 0, width: 900, height: 100)
        page.isVerticallyResizable = true
        page.textContainer?.widthTracksTextView = true
        page.textContainer?.lineFragmentPadding = 0
        page.drawsBackground = true
        page.backgroundColor = NSColor(ThemeColors(palette: palette).background)
        page.linkTextAttributes = [.foregroundColor: look.accent]
        page.look = look
        page.column = 760 * scale
        page.fit()
        page.textStorage?.setAttributedString(MarkdownReader.render(markdown, look: look, folder: folder))
        page.layoutManager?.ensureLayout(for: page.textContainer!)
        page.sizeToFit()
        return page
    }

    /// The pointer on a code block puts the copy button at its top right;
    /// anywhere else takes it away.
    @MainActor
    @Test func theCopyButtonGoesOnTheCodeUnderThePointer() throws {
        let page = laidOut("Text first.\n\n```\nlet a = 1\nlet b = 2\n```\n\nText after.\n\n```\nsecond\n```\n")
        let storage = try #require(page.textStorage)
        let start = (storage.string as NSString).range(of: "let b").location
        let glyph = try #require(page.layoutManager).glyphIndexForCharacter(at: start)
        let line = try #require(page.layoutManager).lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let point = NSPoint(x: page.textContainerOrigin.x + 300, y: page.textContainerOrigin.y + line.midY)

        let found = try #require(page.code(at: point))
        #expect(storage.attributedSubstring(from: found.range).string == "let a = 1\nlet b = 2\n")
        // The whole box, both lines and the room around them, the column wide.
        #expect(found.box.width == 760)
        #expect(found.box.height > line.height * 2)

        page.hover(at: point)
        let button = try #require(page.subviews.first { $0 is NSButton })
        #expect(!button.isHidden)
        #expect(button.frame.maxX == found.box.maxX - 6)
        #expect(button.frame.minY == found.box.minY + 6)

        // On the paragraph above, and off the page's text, there is none.
        #expect(page.code(at: NSPoint(x: point.x, y: page.textContainerOrigin.y + 4)) == nil)
        page.hover(at: NSPoint(x: point.x, y: page.textContainerOrigin.y + 4))
        #expect(button.isHidden)
    }

    /// A link to a heading scrolls it to the top of the page, with the room
    /// above it the page's first line has. In a scroll view, in no window.
    @MainActor
    @Test func aHeadingIsScrolledToTheTop() throws {
        let filler = (1 ... 60).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let page = laidOut("# First\n\n\(filler)\n\n## Second\n\n\(filler)\n")
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 900, height: 300))
        scroll.documentView = page
        let layout = try #require(page.layoutManager)
        let start = (page.string as NSString).range(of: "Second").location
        let line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: start), effectiveRange: nil)

        #expect(page.top(of: "first") == 0)
        let top = try #require(page.top(of: "second"))
        // Inside its line, under the room the line has above its letters.
        #expect(top > line.minY && top < line.maxY - 20)
        #expect(page.top(of: "gone") == nil)

        page.jump(to: "Second")
        #expect(scroll.contentView.bounds.origin.y == top)
        // One the page does not have leaves it where it is.
        page.jump(to: "gone")
        #expect(scroll.contentView.bounds.origin.y == top)
        page.jump(to: "first")
        #expect(scroll.contentView.bounds.origin.y == 0)
    }

    /// Quotes one in another are boxes one in another only so deep: a page
    /// of them hundreds deep took seconds to lay out.
    @Test func quotesAreBoxedOnlySoDeep() {
        let page = MarkdownReader.render(String(repeating: "> ", count: 40) + "deep\n", look: look)
        var most = 0
        page.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: page.length)) { style, _, _ in
            most = max(most, (style as? NSParagraphStyle)?.textBlocks.count ?? 0)
        }
        #expect(most == 8)
        #expect(page.string.contains("deep"))
    }

    /// Lists nested deeper than eight are set in no further.
    @Test func listsAreSetInOnlySoDeep() {
        let source = (0 ..< 40).map { String(repeating: "  ", count: $0) + "- level \($0)\n" }.joined()
        let page = MarkdownReader.render(source, look: look)
        var most: CGFloat = 0
        page.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: page.length)) { style, _, _ in
            most = max(most, (style as? NSParagraphStyle)?.headIndent ?? 0)
        }
        #expect(most > 0)
        #expect(most <= 26 * 8)
        #expect(page.string.contains("level 39"))
    }

    /// A long table takes a time that grows with it, not with its square:
    /// each cell once copied all the cells before it. Four times the rows
    /// took some ten times as long then, and take four times now.
    @Test func aLongTableIsBuiltInTime() {
        func seconds(rows: Int) -> Double {
            let table = "| A | B |\n| - | - |\n" + String(repeating: "| a | b |\n", count: rows)
            var cells = 0
            let took = ContinuousClock().measure {
                cells = MarkdownReader.render(table, look: look).string.components(separatedBy: "\n").count - 1
            }
            #expect(cells == 2 * (rows + 1))
            return Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
        }
        let short = seconds(rows: 3000)
        #expect(seconds(rows: 12000) < short * 7)
    }

    /// A page nobody waits for any more is not drawn to its end.
    @Test func aRenderNobodyWaitsForStops() async {
        let source = String(repeating: "Some *text* here.\n\n", count: 300)
        let whole = MarkdownReader.render(source, look: look).length
        let stopped = await Task.detached { () -> Int in
            withUnsafeCurrentTask { $0?.cancel() }
            return MarkdownReader.render(source, look: ReaderLook(.dark)).length
        }.value
        #expect(stopped < whole)
    }

    /// A page let go while out of view is read again when shown, and says
    /// so when its file is gone by then: neither has a stamp, and the empty
    /// page once passed for the file as it is now.
    @Test func aPageLetGoIsReadAgainEvenWithItsFileGone() throws {
        try Scratch.folder { folder in
            let path = folder + "/a.md"
            func drawn(after shown: ReaderPage?) -> ReaderPage? {
                ReaderPage.drawn(path, format: .markdown, source: false, key: "dark 1", palette: .dark, zoom: 1, after: shown)
            }
            Scratch.write("# One\n", to: path)
            let first = try #require(drawn(after: nil))
            #expect(drawn(after: first) == nil)
            #expect(first.emptied.text.length == 0)
            #expect(drawn(after: first.emptied)?.text.string == "One\n")
            try FileManager.default.removeItem(atPath: path)
            #expect(drawn(after: first.emptied)?.problem == .missing)
        }
    }

    /// What the pane does every two seconds: nothing while the file is as
    /// it was, the same page when it was written again with the same text,
    /// and another when its text, the theme or the size changed.
    @Test func aPageIsDrawnAgainOnlyWhenItChanges() throws {
        try Scratch.folder { folder in
            let path = folder + "/a.md"
            func drawn(after shown: ReaderPage?, key: String = "dark 1", source: Bool = false) -> ReaderPage? {
                ReaderPage.drawn(path, format: .markdown, source: source, key: key, palette: .dark, zoom: 1, after: shown)
            }
            func touch(_ later: TimeInterval) {
                try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: later)], ofItemAtPath: path)
            }
            Scratch.write("# One\n", to: path)
            let first = try #require(drawn(after: nil))
            #expect(first.text.string == "One\n")
            #expect(drawn(after: first) == nil)

            // Another theme or size: drawn again.
            #expect(try #require(drawn(after: first, key: "light 1.1")).text !== first.text)
            #expect(try #require(drawn(after: first, key: "dark 1 source", source: true)).text.string == "# One\n")

            // Written again with the same text: the very page, so what is
            // selected in it stays, and nothing more until it changes.
            touch(60)
            let same = try #require(drawn(after: first))
            #expect(same.text === first.text)
            #expect(drawn(after: same) == nil)

            Scratch.write("# Two\n", to: path)
            touch(120)
            let second = try #require(drawn(after: same))
            #expect(second.text.string == "Two\n")

            // Gone, and back.
            try FileManager.default.removeItem(atPath: path)
            let gone = try #require(drawn(after: second))
            #expect(gone.problem == .missing)
            #expect(drawn(after: gone) == nil)
            Scratch.write("# Two\n", to: path)
            #expect(try #require(drawn(after: gone)).text.string == "Two\n")
        }
    }

    /// Where a click on a link in a page goes: an address to the browser, a
    /// file the viewer shows to a tab, any other file to Finder, and
    /// nothing else anywhere.
    @Test func whereALinkInAPageLeads() throws {
        try Scratch.folder { folder in
            Scratch.write("# Plan", to: folder + "/plan.md")
            Scratch.write("# Other", to: folder + "/docs/other.md")
            Scratch.write("echo hi", to: folder + "/run.sh")
            let page = folder + "/plan.md"
            let site = try #require(URL(string: "https://example.com/a?b=c"))
            #expect(ViewerLink.target("https://example.com/a?b=c", from: page) == .address(site))
            #expect(ViewerLink.target("MAILTO:someone@example.com", from: page) == .address(try #require(URL(string: "MAILTO:someone@example.com"))))
            #expect(ViewerLink.target("docs/other.md", from: page) == .page(folder + "/docs/other.md"))
            #expect(ViewerLink.target("docs/other.md#usage", from: page) == .page(folder + "/docs/other.md"))
            // A script is shown in Finder, never started; so is a folder.
            #expect(ViewerLink.target("run.sh", from: page) == .shown(folder + "/run.sh"))
            #expect(ViewerLink.target("docs", from: page) == .shown(folder + "/docs"))
            for nowhere in ["gone.md", "#top", "javascript:alert(1)", "ssh://host/x", "smb://host/share", "ftp://host/a.md",
                            "file://host/etc/hosts", "x-apple.systempreferences:com.apple.preference.security", "data:text/html,x"] {
                #expect(ViewerLink.target(nowhere, from: page) == nil, "\(nowhere)")
            }
        }
    }

    /// Other text put in a page that had some selected, as when its file
    /// is written again shorter: all of it replaced, nothing selected, and
    /// no copy button left over the code that was.
    @MainActor
    @Test func otherTextReplacesThePage() throws {
        let page = laidOut("Text first.\n\n```\nlet a = 1\n```\n\n" + String(repeating: "More text. ", count: 80))
        let before = try #require(page.textStorage)
        let code = (before.string as NSString).range(of: "let a").location
        let layout = try #require(page.layoutManager)
        let line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: code), effectiveRange: nil)
        page.hover(at: NSPoint(x: page.textContainerOrigin.x + 300, y: page.textContainerOrigin.y + line.midY))
        #expect(page.subviews.contains { $0 is NSButton && !$0.isHidden })
        page.setSelectedRange(NSRange(location: 20, length: before.length - 20))

        page.show(MarkdownReader.render("Short.\n", look: look))
        #expect(page.string == "Short.\n")
        #expect(page.textStorage !== before)
        #expect(page.selectedRange() == NSRange(location: 0, length: 0))
        #expect(!page.subviews.contains { $0 is NSButton && !$0.isHidden })
        page.layoutManager?.ensureLayout(for: try #require(page.textContainer))
        #expect(page.layoutManager?.numberOfGlyphs == 7)
    }

    @MainActor
    @Test func lettersGrowWithTheScale() {
        let usual = MarkdownReader.render("# Title\n\ntext `code`\n", look: ReaderLook(.dark))
        let larger = MarkdownReader.render("# Title\n\ntext `code`\n", look: ReaderLook(.dark, scale: 1.5))
        let sizes = { (page: NSAttributedString) in
            [0, 6, 11].map { (page.attribute(.font, at: $0, effectiveRange: nil) as? NSFont)?.pointSize ?? 0 }
        }
        #expect(sizes(usual) == [25, 14, 13])
        #expect(sizes(larger) == [37.5, 21, 19])

        let viewer = FileViewer(path: "/a/plan.md")
        viewer.zoom(by: 1)
        viewer.zoom(by: 1)
        #expect(viewer.zoom == 1.2)
        viewer.zoom(by: -1)
        #expect(viewer.zoom == 1.1)
        for _ in 0 ..< 40 { viewer.zoom(by: -1) }
        #expect(viewer.zoom == 0.6)
        viewer.zoom(by: nil)
        #expect(viewer.zoom == 1)
    }

    /// Draws a page to a picture, to look at: MANIJA_VIEWER_PICTURE names a
    /// Markdown file, and the picture goes beside it as `<name>.<theme>.png`,
    /// with the copy button on its first code block.
    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MANIJA_VIEWER_PICTURE"] != nil))
    func picture() throws {
        let path = try #require(ProcessInfo.processInfo.environment["MANIJA_VIEWER_PICTURE"])
        for palette in [Palette.dark, .light] {
            let page = laidOut(FileText.read(path).text, palette: palette, scale: palette.isDark ? 1 : 1.3,
                               folder: (path as NSString).deletingLastPathComponent)
            let code = (page.string as NSString).range(of: "struct ")
            if code.location != NSNotFound, let layout = page.layoutManager {
                let line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: code.location), effectiveRange: nil)
                page.hover(at: NSPoint(x: page.textContainerOrigin.x + 300, y: page.textContainerOrigin.y + line.midY))
            }
            let image = try #require(page.bitmapImageRepForCachingDisplay(in: page.bounds))
            page.cacheDisplay(in: page.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(path).\(palette.id).png"))
        }
    }
}

@MainActor
@Suite struct ViewerTabs {
    private let controller = Palette.dark.makeTerminalController()

    /// A layout in a line: T a terminal, F a file, and a split in brackets
    /// with H for side by side and V for one over the other.
    private func shape(_ node: PaneNode) -> String {
        switch node {
        case .leaf: "T"
        case .viewer: "F"
        case let .split(axis, first, second): "(\(axis == .horizontal ? "H" : "V") \(shape(first)) \(shape(second)))"
        }
    }

    private func space() -> Space {
        let space = Space(name: "A", emoji: "🌵", controller: controller)
        space.newTab()
        return space
    }

    /// Beside a terminal alone: on its right, with the keyboard, and the
    /// right panel still the terminal's.
    @Test func aFileOpensOnTheRightOfATerminal() throws {
        let space = space()
        let tab = try #require(space.activeTab)
        let terminal = try #require(space.activeTerminal)
        let viewer = space.openFile("/a/plan.md")
        #expect(space.tabs.count == 1)
        #expect(shape(tab.root) == "(H T F)")
        #expect(tab.shares[.horizontal] == 0.5)
        #expect(tab.focusedID == viewer.id)
        #expect(space.activeViewer === viewer)
        #expect(space.activeTerminal == nil)
        #expect(space.panelTerminal === terminal)
        #expect(viewer.origin == terminal.id)

        // Opened again from the terminal, it is the same one, with the keyboard again.
        space.select(terminal.id)
        #expect(space.activeTerminal === terminal)
        #expect(space.openFile("/a/plan.md") === viewer)
        #expect(shape(tab.root) == "(H T F)")
        #expect(tab.focusedID == viewer.id)
    }

    /// A file open already is shown where it is, by where it really is:
    /// in another space, in another window, or by another way to its path.
    @Test func aFileOpenElsewhereIsShownThere() throws {
        // A file there, as only then is `/private/tmp` known to be `/tmp`.
        let path = "/tmp/manija-plan-\(UUID().uuidString).md"
        Scratch.write("# Plan\n", to: path)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let app = AppStore()
        let first = app.newWindow()
        let space = try #require(first.activeSpace)
        let viewer = space.openFile(path)
        first.newSpace()
        let other = try #require(first.activeSpace)
        #expect(other !== space)
        #expect(other.openFile("/private" + path) === viewer)
        #expect(first.activeSpace === space)
        #expect(space.activeViewer === viewer)
        #expect(other.tabs.flatMap(\.viewers).isEmpty)

        let second = app.newWindow()
        #expect(app.activeWindowID == second.id)
        #expect(second.activeSpace?.openFile(path.replacingOccurrences(of: "/tmp/", with: "/tmp/../tmp/")) === viewer)
        #expect(app.activeWindowID == first.id)
        #expect(second.activeSpace?.tabs.flatMap(\.viewers).isEmpty == true)
    }

    /// A file closed leaves its room to the next one opened, at once.
    @Test func aFileOpensWhereOneWasClosed() throws {
        let space = space()
        let tab = try #require(space.activeTab)
        let terminal = try #require(space.activeTerminal)
        let first = space.openFile("/a/plan.md")
        space.askToClose(first.id)
        #expect(shape(tab.root) == "T")
        #expect(space.activeTerminal === terminal)
        space.openFile("/a/notes.txt")
        #expect(space.tabs.map { shape($0.root) } == ["(H T F)"])
        // And when the terminal had the keyboard as the file was closed.
        space.select(terminal.id)
        space.close(try #require(tab.viewers.first).id)
        space.openFile("/a/more.txt")
        #expect(space.tabs.map { shape($0.root) } == ["(H T F)"])
    }

    /// Beside two terminals one over the other: on their right, the whole height.
    @Test func aFileOpensTheWholeHeightBesideASplitDown() throws {
        let space = space()
        let tab = try #require(space.activeTab)
        #expect(space.split(.vertical))
        space.openFile("/a/plan.md")
        #expect(space.tabs.count == 1)
        #expect(shape(tab.root) == "(H (V T T) F)")
    }

    /// With no room on the right (the tab is split across already): in a
    /// new tab after it. A file opened from that tab goes on its right.
    @Test func aFileOpensInANewTabWhenThereIsNoRoom() throws {
        let space = space()
        space.newTab()
        let first = try #require(space.tabs.first)
        space.selectTab(first.id)
        let terminal = try #require(space.activeTerminal)
        #expect(space.split(.horizontal))
        space.select(terminal.id)

        let viewer = space.openFile("/a/plan.md")
        #expect(space.tabs.map { shape($0.root) } == ["(H T T)", "F", "T"])
        #expect(space.activeTab?.focusedViewer === viewer)
        #expect(space.panelTerminal === terminal)

        // One file beside another fills the tab, and the next has a tab of its own.
        let other = space.openFile("/a/notes.txt")
        #expect(other.origin == terminal.id)
        #expect(space.tabs.map { shape($0.root) } == ["(H T T)", "(H F F)", "T"])
        space.openFile("/a/more.txt")
        #expect(space.tabs.map { shape($0.root) } == ["(H T T)", "(H F F)", "F", "T"])

        // A file beside a terminal, opened when the terminal's tab was split
        // down and across both, has none either.
        space.selectTab(first.id)
        #expect(space.split(.vertical))
        space.openFile("/a/last.md")
        #expect(space.tabs.map { shape($0.root) } == ["(H (V T T) T)", "F", "(H F F)", "F", "T"])
    }

    /// A terminal opened in a folder goes where a file would, with the
    /// keyboard: on the right of a tab not split across, the whole height
    /// of it, else in a new tab after it.
    @Test func aTerminalOpensInAFolderWhereAFileWould() throws {
        try Scratch.folder { folder in
            try FileManager.default.createDirectory(atPath: folder + "/docs", withIntermediateDirectories: true)
            Scratch.write("# Plan\n", to: folder + "/docs/plan.md")
            let space = space()
            space.newTab()
            let first = try #require(space.tabs.first)
            space.selectTab(first.id)
            let terminal = try #require(space.activeTerminal)
            first.shares.horizontal = 0.7

            let beside = try #require(space.openTerminal(in: folder))
            #expect(space.tabs.map { shape($0.root) } == ["(H T T)", "T"])
            #expect(first.terminals.map(\.id) == [terminal.id, beside.id])
            #expect(first.shares[.horizontal] == 0.5)
            #expect(space.activeTerminal === beside)
            #expect(space.panelTerminal === beside)
            #expect(beside.cwd == folder)

            // No room on the right now: a tab of its own after this one, in
            // the folder of the file it was asked for.
            let own = try #require(space.openTerminal(in: folder + "/docs/plan.md"))
            #expect(space.tabs.map { shape($0.root) } == ["(H T T)", "T", "T"])
            #expect(space.activeTab === space.tabs[1])
            #expect(space.activeTerminal === own)
            #expect(own.cwd == folder + "/docs")

            // Beside that one, and for what is gone the nearest folder left.
            let third = try #require(space.openTerminal(in: folder + "/gone/report.pdf"))
            #expect(space.tabs.map { shape($0.root) } == ["(H T T)", "(H T T)", "T"])
            #expect(third.cwd == folder)

            // Beside two one over the other: the whole height. Beside a file: a new tab.
            space.selectTab(try #require(space.tabs.last).id)
            #expect(space.split(.vertical))
            space.openTerminal(in: folder)
            #expect(space.tabs.map { shape($0.root) } == ["(H T T)", "(H T T)", "(H (V T T) T)"])
            space.newTab()
            space.openFile(folder + "/docs/plan.md")
            space.openTerminal(in: folder)
            #expect(space.tabs.map { shape($0.root) } == ["(H T T)", "(H T T)", "(H (V T T) T)", "(H T F)", "T"])

            // A path that names no place opens nothing.
            #expect(space.openTerminal(in: "docs") == nil)
            #expect(space.tabs.count == 5)
        }
    }

    /// What a folder's mark follows to show a terminal's: Option down,
    /// whatever else is held with it.
    @Test func theOptionKeyIsFollowed() {
        let key = OptionKey()
        #expect(!key.held)
        key.follow([.option])
        #expect(key.held)
        key.follow([.option, .shift])
        #expect(key.held)
        key.follow([.command])
        #expect(!key.held)
    }

    /// A file's place splits as a terminal's does, once each way, for a
    /// new terminal in the file's folder; and closes as one does.
    @Test func aFileSplitsAndClosesAsATerminalDoes() throws {
        let space = space()
        let tab = try #require(space.activeTab)
        let terminal = try #require(space.activeTerminal)
        let viewer = space.openFile("/a/plan.md")
        #expect(!tab.canSplit(.horizontal))
        #expect(tab.canSplit(.vertical))
        #expect(space.split(.vertical))
        #expect(shape(tab.root) == "(H T (V F T))")
        let under = try #require(space.activeTerminal)
        #expect(under !== terminal)
        #expect(!tab.canSplit(.vertical))

        // The keyboard goes around all three, the file among them.
        space.focusNeighborPane(1)
        #expect(space.activeTerminal === terminal)
        space.focusNeighborPane(1)
        #expect(space.activeViewer === viewer)

        // A click on a terminal or on the file is told to the tab.
        space.focus(under.id)
        #expect(tab.focusedID == under.id)
        space.focus(viewer.id)
        #expect(tab.focusedID == viewer.id)

        // Closed, its neighbor takes the room and the keyboard.
        space.close(viewer.id)
        #expect(shape(tab.root) == "(H T T)")
        #expect(space.activeTerminal === under)

        // The terminals of a tab closed, a file left in it has the tab to itself.
        space.openFile("/a/notes.txt")
        #expect(space.tabs.map { shape($0.root) } == ["(H T T)", "F"])
        let alone = try #require(space.tabs.last)
        #expect(space.split(.horizontal))
        #expect(shape(alone.root) == "(H F T)")
        space.close(try #require(space.activeTerminal).id)
        #expect(shape(alone.root) == "F")
        #expect(space.activeViewer?.path == "/a/notes.txt")
        space.close(try #require(space.activeViewer).id)
        #expect(space.tabs.map { shape($0.root) } == ["(H T T)"])
    }

    @Test func aViewerComesBackWithItsSpace() throws {
        let space = space()
        space.newTab()
        #expect(space.split(.vertical))
        space.openFile("/a/plan.md")
        let data = try JSONEncoder().encode(space.snapshot)
        let saved = try JSONDecoder().decode(SpaceSnapshot.self, from: data)
        let file = try #require(saved.savedTabs.last?.layout.panes?.last)
        #expect(file.file == "/a/plan.md")
        // Opened from the third terminal of the space, and third in its tab.
        #expect(file.origin == 2)
        #expect(saved.savedTabs.last?.focused == 2)

        let restored = Space(restoring: saved, controller: controller)
        #expect(restored.tabs.map { shape($0.root) } == ["T", "(H (V T T) F)"])
        #expect(restored.activeViewer?.path == "/a/plan.md")
        #expect(restored.panelTerminal === restored.terminals[2])
        #expect(restored.terminals.count == 3)
    }

    /// A tab saved before a file could share one: the file alone in it.
    @Test func aViewerSavedAloneComesBack() throws {
        let saved = try JSONDecoder().decode(SpaceSnapshot.self, from: Data("""
        {"name": "A", "tabs": [{"layout": {"cwd": "/tmp"}, "focused": 0},
                               {"layout": {"cwd": "/tmp", "file": "/a/plan.md", "origin": 0}}], "activeTab": 1}
        """.utf8))
        let restored = Space(restoring: saved, controller: controller)
        #expect(restored.tabs.map { shape($0.root) } == ["T", "F"])
        #expect(restored.activeViewer?.path == "/a/plan.md")
        #expect(restored.panelTerminal === restored.terminals[0])
    }
}

/// A path broken over rows by the program that printed it, as Claude Code does.
@Suite struct WrappedPaths {
    /// The file a click on `link`, where it is in row `row`, opens.
    private func opened(_ link: String, row: Int, of rows: [String], in folders: [String] = [], columns: Int) -> String? {
        let at = rows[row].range(of: link, options: .backwards)!.lowerBound
        let character = rows[row].distance(from: rows[row].startIndex, to: at) + 1
        return WrappedPath.candidates(link, rows: rows, row: row, character: character, columns: columns)
            .lazy.compactMap { ViewerLink.existing($0, in: folders) }.first
    }

    @Test func aClickOnAnyRowOpensTheWholePath() {
        Scratch.folder { folder in
            let plan = folder + "/docs/a-long-name/plan.md"
            Scratch.write("# Plan", to: plan)
            let half = plan.index(plan.startIndex, offsetBy: folder.count + 8)
            let start = String(plan[..<half]), end = String(plan[half...])
            let columns = start.count + 4
            #expect(opened(start, row: 0, of: ["  " + start, "  " + end], columns: columns) == plan)
            #expect(opened(end, row: 1, of: ["  " + start, "  " + end], columns: columns) == plan)
            // With a scroll bar at the right, a line number and more text.
            #expect(opened(start, row: 0, of: ["  " + start + " █", "  " + end + ":12, then    │"], columns: columns) == plan)
            // Opened by a tool's name, or by a quote.
            #expect(opened(end, row: 1, of: ["⏺ Read(" + start, "  " + end + ")"], columns: columns + 5) == plan)
            // Over three rows, from the middle one.
            let cut = start.index(start.startIndex, offsetBy: 10)
            let rows = ["see " + start[..<cut], "  " + start[cut...], "  " + end]
            #expect(opened(String(start[cut...]), row: 1, of: rows, columns: 14) == plan)
        }
    }

    @Test func aRowBrokenAfterAFolderOpensTheFile() {
        Scratch.folder { folder in
            Scratch.write("# Plan", to: folder + "/docs/plan.md")
            let docs = folder + "/docs"
            #expect(opened(docs + "/", row: 0, of: [docs + "/", "plan.md"], columns: docs.count + 1) == folder + "/docs/plan.md")
            // Two names in a list are not one path.
            #expect(opened("./docs/", row: 0, of: ["./docs/", "  plan.md"], in: [folder], columns: 80) == docs)
        }
    }

    /// What is underlined with the pointer on `place` of row `row`, with
    /// nothing there a link to the terminal: the file, and each piece.
    private func found(at place: String, row: Int, of rows: [String], in folder: String, columns: Int) -> (path: String, pieces: [String])? {
        let at = rows[row].range(of: place)!.lowerBound
        let character = rows[row].distance(from: rows[row].startIndex, to: at)
        let links = WrappedPath.words(in: rows[row], at: character)
        let ways = WrappedPath.ways(links, rows: rows, row: row, character: character, columns: columns)
        return WrappedPath.found(ways, in: [folder]).map { found in
            (found.path, found.pieces.map { String(Array(rows[$0.row])[$0.characters]) })
        }
    }

    /// A list item of Claude Code's, as it breaks one at 56 columns: the
    /// path has no folder at its start, its first row no dot and its
    /// second no slash, so neither row is a link to libghostty.
    @Test func aPathNoRowOfWhichIsALinkIsFoundFromEither() {
        Scratch.folder { folder in
            let name = "notes/memory/lessons/what-made-the-long-screen-run-fail-the-agent.md"
            Scratch.write("# Notes", to: folder + "/" + name)
            let cut = name.index(name.startIndex, offsetBy: 52)
            let start = String(name[..<cut]), end = String(name[cut...])
            let rows = ["  Where it is", "  - " + start, "    " + end + " (points 26 to\u{A0}31)", "  - notes/README.md (hours history)"]
            #expect(rows[1].count == 56)
            for (place, row) in [("notes/", 1), ("lessons", 1), (end, 2), ("agent.md", 2)] {
                let found = found(at: place, row: row, of: rows, in: folder, columns: 56)
                #expect(found?.path == folder + "/" + name)
                #expect(found?.pieces == [start, end])
            }
            // What is beside it is no part of it, and a path whole on its
            // row is libghostty's own.
            #expect(found(at: "- ", row: 1, of: rows, in: folder, columns: 56) == nil)
            #expect(found(at: "(points", row: 2, of: rows, in: folder, columns: 56) == nil)
            #expect(found(at: "Where", row: 0, of: rows, in: folder, columns: 56) == nil)
            Scratch.write("# Read me", to: folder + "/notes/README.md")
            #expect(found(at: "README", row: 3, of: rows, in: folder, columns: 56) == nil)
        }
    }

    /// A sentence of Claude Code's broken after a folder, and ended.
    @Test func aPathInASentenceIsUnderlinedWithoutItsFullStop() {
        Scratch.folder { folder in
            Scratch.write("# Form", to: folder + "/work/runs/a-task/forms/task-form.md")
            let rows = [
                "  central runs and review. Next, tell me what Check my",
                "  change said on the corrected description, in work/",
                "  runs/a-task/forms/task-form.md.",
                "",
            ]
            for (place, row) in [("work/", 1), ("runs/", 2), ("task-form", 2)] {
                let found = found(at: place, row: row, of: rows, in: folder, columns: rows[1].count)
                #expect(found?.path == folder + "/work/runs/a-task/forms/task-form.md")
                #expect(found?.pieces == ["work/", "runs/a-task/forms/task-form.md"])
            }
            #expect(found(at: "in ", row: 1, of: rows, in: folder, columns: rows[1].count) == nil)
        }
    }

    /// What a tool was given, in the brackets after its name.
    @Test func aPathAfterWhatOpensItIsFoundFromItsFirstRow() {
        Scratch.folder { folder in
            Scratch.write("# Plan", to: folder + "/docs/a-long-name/plan-of-it.md")
            let rows = ["⏺ Read(docs/a-long-na", "  me/plan-of-it.md)"]
            for (place, row) in [("docs/", 0), ("me/", 1)] {
                let found = found(at: place, row: row, of: rows, in: folder, columns: rows[0].count)
                #expect(found?.path == folder + "/docs/a-long-name/plan-of-it.md")
                #expect(found?.pieces == ["docs/a-long-na", "me/plan-of-it.md"])
            }
        }
    }

    /// Text with no spaces in it fills every row, as a key or a minified
    /// file does. No name on disk is that long, so its rows are not put
    /// together every way; a name as long as one may be still is.
    @Test func rowsTooLongForANameAreNotJoined() {
        let filled = String(String(repeating: "0123456789abcdef", count: 12).prefix(184))
        let rows = Array(repeating: filled, count: 9)
        let ways = WrappedPath.ways(WrappedPath.words(in: filled, at: 90), rows: rows, row: 4, character: 90, columns: 185)
        #expect(ways.map(\.pieces.count) == [1])
        // Narrower rows: three of them are still short enough for a name.
        let narrow = Array(repeating: String(filled.prefix(79)), count: 9)
        let fewer = WrappedPath.ways(WrappedPath.words(in: narrow[4], at: 40), rows: narrow, row: 4, character: 40, columns: 80)
        #expect(fewer.map(\.pieces.count).max() == 3)
        #expect(fewer.allSatisfy { WrappedPath.mayBeOnDisk($0.path) })

        #expect(WrappedPath.mayBeOnDisk("docs/" + String(repeating: "a", count: 255) + ":120:33."))
        #expect(!WrappedPath.mayBeOnDisk("docs/" + String(repeating: "a", count: 300)))
        #expect(WrappedPath.mayBeOnDisk(String(repeating: "a/", count: 500)))
        #expect(!WrappedPath.mayBeOnDisk(String(repeating: "a/", count: 600)))

        Scratch.folder { folder in
            let name = "docs/" + String(repeating: "a-long-name-", count: 20) + "end.md"
            Scratch.write("# Long", to: folder + "/" + name)
            let letters = Array(name)
            let pieces = stride(from: 0, to: letters.count, by: 76).map { String(letters[$0 ..< min($0 + 76, letters.count)]) }
            let rows = pieces.enumerated().map { ($0.offset == 0 ? "  - " : "    ") + $0.element }
            #expect(pieces.count == 4)
            for row in rows.indices {
                let found = found(at: String(pieces[row].prefix(8)), row: row, of: rows, in: folder, columns: 80)
                #expect(found?.path == folder + "/" + name)
                #expect(found?.pieces == pieces)
            }
        }
    }

    /// Only the first word of a row and the last go on in the rows around
    /// it: for any other those rows are not read.
    @Test func onlyAWordAtAnEndOfItsRowGoesOn() {
        let row = "  - see notes/long-na"
        #expect(WrappedPath.isAtAnEnd(of: row, at: 2))
        #expect(!WrappedPath.isAtAnEnd(of: row, at: 5))
        #expect(WrappedPath.isAtAnEnd(of: row, at: 10))
        #expect(!WrappedPath.isAtAnEnd(of: row, at: 40))
        #expect(!WrappedPath.isAtAnEnd(of: "", at: 0))
        // With a box's side and a scroll bar around it.
        #expect(WrappedPath.isAtAnEnd(of: "│ notes/long-na █", at: 4))
    }

    @Test func aPathOnItsOwnRowIsTakenAsItIs() {
        #expect(WrappedPath.candidates("a/b.md", rows: ["one", "see a/b.md now", "two"], row: 1, character: 5, columns: 14) == ["a/b.md"])
        #expect(WrappedPath.candidates("a/b.md", rows: ["other"], row: 0, character: 0, columns: 14) == ["a/b.md"])
    }
}
