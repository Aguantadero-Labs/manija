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

    /// A page laid out as the viewer lays it out, 900 points wide.
    @MainActor
    private func laidOut(_ markdown: String, palette: Palette = .dark, scale: CGFloat = 1) -> ReaderText.PageView {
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
        page.textStorage?.setAttributedString(MarkdownReader.render(markdown, look: look))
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
            let page = laidOut(FileText.read(path).text, palette: palette, scale: palette.isDark ? 1 : 1.3)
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

    @Test func aFileOpensInATabOfItsOwn() throws {
        let space = Space(name: "A", emoji: "🌵", controller: controller)
        space.newTab()
        space.newTab()
        let first = try #require(space.tabs.first)
        space.selectTab(first.id)
        let terminal = try #require(space.activeTerminal)

        // After the tab in front, and in front itself.
        let viewer = space.openFile("/a/plan.md")
        #expect(space.tabs.map { $0.viewer?.path } == [nil, "/a/plan.md", nil])
        #expect(space.activeTab?.viewer === viewer)
        #expect(space.activeTerminal == nil)
        // The right panel stays with the terminal it was opened from.
        #expect(space.panelTerminal === terminal)
        #expect(space.terminals.count == 2)

        // It has its tab to itself.
        #expect(space.activeTab?.canSplit(.horizontal) == false)
        #expect(!space.split(.horizontal))

        // Opened again, it is the same tab; another file from it is the same terminal's.
        space.selectTab(first.id)
        #expect(space.openFile("/a/plan.md") === viewer)
        #expect(space.tabs.count == 3)
        let other = space.openFile("/a/notes.txt")
        #expect(other.origin == terminal.id)
        #expect(space.tabs.map { $0.viewer?.path } == [nil, "/a/plan.md", "/a/notes.txt", nil])

        // Closed, the tab after it comes to the front.
        space.closeTab(try #require(space.activeTab).id)
        space.closeTab(try #require(space.tabs.first { $0.viewer != nil }).id)
        #expect(space.tabs.count == 2)
        #expect(space.tabs.allSatisfy { $0.viewer == nil })
    }

    @Test func aViewerComesBackWithItsSpace() throws {
        let space = Space(name: "A", emoji: "🌵", controller: controller)
        space.newTab()
        space.newTab()
        space.openFile("/a/plan.md")
        let data = try JSONEncoder().encode(space.snapshot)
        let saved = try JSONDecoder().decode(SpaceSnapshot.self, from: data)
        #expect(saved.savedTabs.map(\.layout.file) == [nil, nil, "/a/plan.md"])
        #expect(saved.savedTabs.last?.layout.origin == 1)

        let restored = Space(restoring: saved, controller: controller)
        #expect(restored.tabs.map { $0.viewer?.path } == [nil, nil, "/a/plan.md"])
        #expect(restored.activeTab?.viewer != nil)
        #expect(restored.panelTerminal === restored.terminals[1])
        #expect(restored.terminals.count == 2)
    }
}
