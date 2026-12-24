import AppKit
import SwiftUI
import Testing
@testable import Manija

/// A viewer on a file, in a window never shown.
@MainActor
private final class Viewed {
    let path: String
    let viewer: FileViewer
    let host: NSView
    let window: NSWindow

    init(_ text: String, name: String = "page.md", palette: Palette = .dark) {
        path = NSTemporaryDirectory() + "manija-tests-\(UUID().uuidString)/" + name
        Scratch.write(text, to: path)
        viewer = FileViewer(path: path)
        host = NSHostingView(rootView: ViewerPane(viewer: viewer, shown: true, open: { _ in })
            .environment(\.theme, ThemeColors(palette: palette)))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 420), styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = host
    }

    func end() {
        window.contentView = nil
        try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent)
    }

    var page: ReaderText.PageView? {
        func look(_ view: NSView) -> ReaderText.PageView? {
            (view as? ReaderText.PageView) ?? view.subviews.lazy.compactMap(look).first
        }
        return look(host)
    }

    /// Waits, ten seconds at most, and has the file looked at meanwhile: the
    /// tests are no app in front, and one that is not looks less often.
    func wait(until condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while !condition(), clock.now < deadline {
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
            try? await Task.sleep(for: .milliseconds(30))
            host.layoutSubtreeIfNeeded()
        }
    }

    /// The text in view.
    var seen: String {
        guard let page, let clip = page.enclosingScrollView?.contentView, let layout = page.layoutManager,
              let container = page.textContainer else { return "" }
        let origin = page.textContainerOrigin
        let box = page.convert(clip.bounds, from: clip).offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: box, in: container)
        guard glyphs.length > 0, layout.boundingRect(forGlyphRange: glyphs, in: container).intersects(box) else { return "" }
        return (page.string as NSString).substring(with: layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
    }

    /// The text marked, a piece for each mark.
    var marks: [String] {
        guard let page, let layout = page.layoutManager else { return [] }
        let text = page.string as NSString
        var found: [String] = []
        var at = 0
        while at < text.length {
            var range = NSRange()
            let color = layout.temporaryAttribute(.backgroundColor, atCharacterIndex: at, longestEffectiveRange: &range,
                                                  in: NSRange(location: 0, length: text.length))
            if color != nil { found.append(text.substring(with: range)) }
            at = NSMaxRange(range)
        }
        return found
    }

    func picture(to path: String) {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

private func lines(_ count: Int) -> String { (1 ... count).map { "line \($0) words\n\n" }.joined() }

@MainActor
@Suite(.serialized) struct AFileWrittenAgain {
    /// Deleted and written again while scrolled down: its text is seen,
    /// where it was, or at its end when it is shorter now.
    @Test(arguments: ["page.md", "page.txt"]) func aDeletedFileComesBack(name: String) async throws {
        let viewed = Viewed(lines(200), name: name)
        defer { viewed.end() }
        await viewed.wait { viewed.page?.string.contains("line 200") == true }
        let page = try #require(viewed.page)
        page.scrollToEndOfDocument(nil)
        #expect(viewed.seen.contains("line 200 "))
        let place = page.scrolled
        #expect(place > 1000)

        try FileManager.default.removeItem(atPath: viewed.path)
        await viewed.wait { page.string.isEmpty }
        #expect(page.string.isEmpty)
        Scratch.write(lines(200), to: viewed.path)
        await viewed.wait { !page.string.isEmpty }
        #expect(viewed.seen.contains("line 200 "))
        #expect(abs(page.scrolled - place) < 2)

        try FileManager.default.removeItem(atPath: viewed.path)
        await viewed.wait { page.string.isEmpty }
        Scratch.write(lines(40), to: viewed.path)
        await viewed.wait { !page.string.isEmpty }
        #expect(viewed.seen.contains("line 40 "))
    }

    /// The same between two looks at it, when it never seems gone.
    @Test func aFileWrittenShorterIsStillSeen() async throws {
        let viewed = Viewed(lines(200))
        defer { viewed.end() }
        await viewed.wait { viewed.page?.string.contains("line 200") == true }
        let page = try #require(viewed.page)
        page.scrollToEndOfDocument(nil)
        try FileManager.default.removeItem(atPath: viewed.path)
        Scratch.write("only this\n", to: viewed.path)
        await viewed.wait { page.string.contains("only this") }
        #expect(viewed.seen.contains("only this"))
    }

    /// A long log read near its end stays where it is as more is written,
    /// with what is selected; cut short, its end is seen.
    @Test func aLongLogGrows() async throws {
        let text = (1 ... 20000).map { "entry \($0) of a log with some words after it\n" }.joined()
        let viewed = Viewed(text, name: "long.log")
        defer { viewed.end() }
        await viewed.wait { viewed.page?.string.isEmpty == false }
        let page = try #require(viewed.page)
        let last = (page.string as NSString).range(of: "entry 20000 ")
        page.reveal(last)
        page.setSelectedRange(last)
        let place = page.scrolled
        for more in 1 ... 3 {
            let length = page.string.count
            Scratch.write(text + (1 ... more * 50).map { "later \($0)\n" }.joined(), to: viewed.path)
            await viewed.wait { page.string.count > length }
            #expect(viewed.seen.contains("entry 20000 "))
            #expect(abs(page.scrolled - place) < 2)
            #expect(page.selectedRange() == last)
        }
        #expect(page.string.hasSuffix("later 150\n"))
        Scratch.write((1 ... 9000).map { "entry \($0) of a log with some words after it\n" }.joined(), to: viewed.path)
        await viewed.wait { !page.string.contains("later") }
        #expect(viewed.seen.contains("entry 9000 "))
    }
}

@MainActor
@Suite(.serialized) struct FindingInAPage {
    @Test func everyMatchWhateverItsCase() {
        #expect(PageFind.ranges(of: "ab", in: "AB xab Ab").map(\.location) == [0, 4, 7])
        #expect(PageFind.ranges(of: "aa", in: "aaaaa").map(\.location) == [0, 2])
        #expect(PageFind.ranges(of: "É", in: "🙂 é").map(\.location) == [3])
        #expect(PageFind.ranges(of: "", in: "a").isEmpty)
        #expect(PageFind.ranges(of: "a.c", in: "abc").isEmpty)
    }

    @Test func typingPicksAndMovingGoesAround() async throws {
        let viewed = Viewed(lines(200))
        defer { viewed.end() }
        await viewed.wait { viewed.page?.string.isEmpty == false }
        let page = try #require(viewed.page)
        let find = viewed.viewer.find
        find.open()
        await viewed.wait { find.hasKeyboard }
        #expect(find.hasKeyboard)
        find.type("LINE 15")
        // 15, and 150 to 159.
        await viewed.wait { find.count != nil }
        #expect(find.count == "1 of 11")
        #expect(viewed.marks.first == "line 15")
        #expect(viewed.seen.contains("line 15 "))

        find.move(.next)
        #expect(find.count == "2 of 11")
        #expect(viewed.seen.contains("line 150 "))
        #expect(viewed.marks.count >= 6)
        find.move(.previous)
        find.move(.previous)
        #expect(find.count == "11 of 11")
        find.move(.next)
        #expect(find.count == "1 of 11")
        #expect(viewed.seen.contains("line 15 "))

        find.type("nowhere")
        await viewed.wait { find.count == "No matches" }
        #expect(find.count == "No matches")
        #expect(viewed.marks.isEmpty)
        find.move(.next)

        find.type("line 199")
        await viewed.wait { find.count == "1 of 1" }
        #expect(viewed.seen.contains("line 199 "))
        find.close()
        #expect(!find.shown)
        #expect(viewed.marks.isEmpty)
        #expect((page.string as NSString).substring(with: page.selectedRange()) == "line 199")
        #expect(viewed.window.firstResponder === page)
    }

    /// Return pressed before the search is done counts from what it picks,
    /// and one for a text typed over since does not.
    @Test func movingWaitsForTheSearch() async throws {
        let viewed = Viewed(lines(30))
        defer { viewed.end() }
        await viewed.wait { viewed.page?.string.isEmpty == false }
        let find = viewed.viewer.find
        find.open()
        find.type("words")
        find.move(.next)
        find.move(.next)
        #expect(find.count == nil)
        await viewed.wait { find.count != nil }
        #expect(find.count == "3 of 30")

        find.type("line")
        find.move(.previous)
        find.type("word")
        await viewed.wait { find.query == "word" && viewed.marks.contains("word") }
        #expect(find.count == "3 of 30")

        find.close()
        viewed.page?.setSelectedRange(NSRange(location: 0, length: 0))
        viewed.page?.scroll(to: 0)
        find.open()
        find.move(.previous)
        await viewed.wait { find.count != nil }
        #expect(find.count == "30 of 30")
    }

    @Test func theSelectionIsSearchedFor() async throws {
        let viewed = Viewed(lines(30))
        defer { viewed.end() }
        await viewed.wait { viewed.page?.string.isEmpty == false }
        let page = try #require(viewed.page)
        let find = viewed.viewer.find
        #expect(!find.openWithSelection())
        #expect(!find.shown)
        page.setSelectedRange((page.string as NSString).range(of: "words", options: .backwards))
        #expect(find.openWithSelection())
        await viewed.wait { find.count != nil }
        #expect(find.count == "30 of 30")
    }

    /// A file written while the bar is open is searched again, and the page
    /// does not scroll for it.
    @Test func aFileThatChangesIsSearchedAgain() async throws {
        let viewed = Viewed(lines(100))
        defer { viewed.end() }
        await viewed.wait { viewed.page?.string.isEmpty == false }
        let page = try #require(viewed.page)
        let find = viewed.viewer.find
        find.open()
        find.type("words")
        await viewed.wait { find.count == "1 of 100" }
        find.move(.next)
        page.scroll(to: 1500)
        let place = page.scrolled
        Scratch.write(lines(120), to: viewed.path)
        await viewed.wait { find.total == 120 }
        #expect(find.count == "2 of 120")
        #expect(abs(page.scrolled - place) < 2)
        #expect(!viewed.marks.isEmpty)

        try FileManager.default.removeItem(atPath: viewed.path)
        await viewed.wait { find.total == 0 }
        #expect(find.count == "No matches")
        Scratch.write(lines(120), to: viewed.path)
        await viewed.wait { find.total == 120 }
        #expect(find.count == "2 of 120")
    }

    /// One letter in a page as long as is read: only what is near the view
    /// is marked, and the last match is found where it is.
    @Test func aLongPage() async throws {
        let line = "The quick brown fox jumps over the lazy dog, each sentence here being seen.\n"
        let viewed = Viewed(String(repeating: line, count: 25000) + "the end\n", name: "long.txt")
        defer { viewed.end() }
        await viewed.wait { viewed.page?.string.isEmpty == false }
        let find = viewed.viewer.find
        find.open()
        find.type("e")
        await viewed.wait { find.total != nil }
        #expect(find.total == 25000 * 12 + 2)
        #expect(!viewed.marks.isEmpty)
        #expect(viewed.marks.count < 5000)
        find.move(.previous)
        #expect(viewed.seen.contains("the end"))
    }

    /// A match anywhere in a page too long to be laid out whole.
    @Test(arguments: ["long.txt", "long.md"]) func aMatchFarDownALongPage(name: String) async throws {
        let filler = " with words enough after it that some of the lines wrap at the width there is, and some do not"
        let text = (1 ... 12000).map { "row \($0)." + ($0 % 3 == 0 ? filler + filler : "") + "\n\n" }.joined()
        let viewed = Viewed(text, name: name)
        defer { viewed.end() }
        await viewed.wait { viewed.page?.string.isEmpty == false }
        let find = viewed.viewer.find
        find.open()
        for row in [40, 6000, 6020, 11999, 300, 9000, 2, 12000, 7001] {
            find.type("row \(row).")
            await viewed.wait { viewed.marks == ["row \(row)."] }
            #expect(viewed.seen.contains("row \(row)."))
            #expect(viewed.marks == ["row \(row)."])
        }
    }

    /// Drawn to pictures, to look at: set `MANIJA_FIND_PICTURE` to a folder.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MANIJA_FIND_PICTURE"] != nil))
    func picture() async throws {
        let folder = try #require(ProcessInfo.processInfo.environment["MANIJA_FIND_PICTURE"])
        let text = """
        # Find word here

        A word, a [linked word](https://example.com) and `code word`.

        > A quoted word.

        | Word | Other |
        | --- | --- |
        | a word | b |

        ```
        let word = 1
        ```
        """
        for (name, palette) in [("dark", Palette.dark), ("light", Palette.light)] {
            let viewed = Viewed(text, palette: palette)
            defer { viewed.end() }
            await viewed.wait { viewed.page?.string.isEmpty == false }
            viewed.viewer.find.open()
            viewed.viewer.find.type("word")
            await viewed.wait { viewed.viewer.find.total != nil }
            viewed.viewer.find.move(.next)
            try await Task.sleep(for: .milliseconds(200))
            viewed.picture(to: folder + "/find-\(name).png")
        }
    }
}

/// A terminal and a file side by side: the tab follows the keyboard into
/// either's find bar, as it does into the pane itself.
@MainActor
@Suite(.serialized) struct AFindBarBesideAnotherPane {
    /// The file, given the keyboard by its tab as the window does.
    private struct Pane: View {
        let space: Space
        let viewer: FileViewer

        var body: some View {
            ViewerPane(viewer: viewer, shown: true, active: space.activeTab?.focusedID == viewer.id,
                       open: { _ in }, focus: { space.focus(viewer.id) })
        }
    }

    private func find<Kind: NSView>(_: Kind.Type, in view: NSView) -> Kind? {
        (view as? Kind) ?? view.subviews.lazy.compactMap { find(Kind.self, in: $0) }.first
    }

    private func window(_ view: some View) -> (NSWindow, NSView) {
        let host = NSHostingView(rootView: view.environment(\.theme, ThemeColors(palette: .dark)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 420), styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = host
        return (window, host)
    }

    private func wait(_ host: NSView, until condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while !condition(), clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
        }
    }

    @Test func aFilesFieldTurnsTheTabToItAndKeepsTheKeyboard() async throws {
        let path = NSTemporaryDirectory() + "manija-tests-\(UUID().uuidString)/page.md"
        Scratch.write(lines(30), to: path)
        defer { try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let app = AppStore()
        let space = try #require(app.newWindow().activeSpace)
        let terminal = try #require(space.activeTerminal)
        let viewer = space.openFile(path)
        let (window, host) = window(Pane(space: space, viewer: viewer))
        defer { window.contentView = nil }
        await wait(host) { self.find(ReaderText.PageView.self, in: host)?.string.isEmpty == false }
        viewer.find.open()
        await wait(host) { viewer.find.hasKeyboard }
        let field = try #require(find(FindField.Field.self, in: host))

        // The terminal is clicked, and then the field.
        window.makeFirstResponder(nil)
        space.focus(terminal.id)
        try await Task.sleep(for: .milliseconds(100))
        #expect(space.activeTerminal === terminal)
        window.makeFirstResponder(field)
        await wait(host) { space.activeViewer === viewer }
        #expect(space.activeViewer === viewer)
        // The page, given the keyboard by its tab, leaves it to the field.
        try await Task.sleep(for: .milliseconds(200))
        #expect(viewer.find.hasKeyboard)
    }

    @Test func aTerminalsFieldTurnsTheTabToIt() async throws {
        let app = AppStore()
        let space = try #require(app.newWindow().activeSpace)
        let terminal = try #require(space.activeTerminal)
        let viewer = space.openFile("/a/plan.md")
        #expect(space.activeViewer === viewer)
        let (window, host) = window(FindBar(find: terminal.find))
        defer { window.contentView = nil }
        await wait(host) { self.find(FindField.Field.self, in: host) != nil }
        window.makeFirstResponder(try #require(find(FindField.Field.self, in: host)))
        await wait(host) { space.activeTerminal === terminal }
        #expect(space.activeTerminal === terminal)
    }
}
