import AppKit
import Foundation
import GhosttyTerminal
import Testing
@testable import Manija

/// A terminal of libghostty's own with no shell: what is written to it is
/// its screen. Its view is in a window, never shown, with a `WrappedLinks`
/// wired as a terminal wires its own (`TerminalSession.init`); the pointer
/// and the keys are the events given to the view.
@MainActor
private final class LinkScreen {
    let controller = Palette.dark.makeTerminalController()
    let session = InMemoryTerminalSession(write: { _ in }, resize: { _ in })
    let state: TerminalViewState
    let view: TerminalHostView
    let window: NSWindow
    let links: WrappedLinks
    private(set) var columns = 0

    init(width: CGFloat, height: CGFloat) {
        state = TerminalViewState(controller: controller)
        view = TerminalHostView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.delegate = state
        view.controller = controller
        view.configuration = TerminalSurfaceOptions(backend: .inMemory(session))
        window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        links = WrappedLinks(state: state)
        links.attach(to: view)
        view.links = links
        links.held = { .command }
        state.onHoverLink = { [weak links] in links?.hovers($0) }
    }

    /// Waits for the terminal to be as wide as its surface. It takes its
    /// size on a thread of its own, after the surface has it, and what is
    /// written before that is broken at the width it had.
    func ready() async throws {
        await Self.wait { state.surfaceSize != nil && state.surface != nil }
        columns = Int(try #require(state.surfaceSize).columns)
        let line = String(repeating: "x", count: columns)
        await Self.wait {
            session.receive(Data(("\u{1B}[2J\u{1B}[H" + line).utf8))
            session.waitForPendingOutput()
            return cells(0, 0 ... columns - 1)?.text == line
        }
        try #require(cells(0, 0 ... columns - 1)?.text == line)
    }

    func close() {
        window.contentView = nil
    }

    func cells(_ row: Int, _ range: ClosedRange<Int>) -> TerminalCellText? {
        state.surface?.readCells(row * columns + range.lowerBound ... row * columns + range.upperBound, columns: columns, viewport: true)
    }

    /// Clears the screen, writes `rows` (none wider than it), and waits
    /// for the last of them to be there.
    func show(_ rows: [String]) async {
        session.receive(Data(("\u{1B}[2J\u{1B}[H" + rows.joined(separator: "\r\n")).utf8))
        session.waitForPendingOutput()
        guard let last = rows.lastIndex(where: { !$0.isEmpty }) else { return }
        let text = rows[last].trimmingCharacters(in: .whitespaces)
        await Self.wait { cells(last, 0 ... columns - 1)?.text.trimmingCharacters(in: .whitespaces) == text }
    }

    /// A point inside a cell, in the view's own coordinates.
    func point(_ row: Int, _ column: Int) -> NSPoint {
        let start = cells(row, column ... column)?.firstBaseline ?? .zero
        return NSPoint(x: start.x + 1, y: view.bounds.height - (start.y - 2))
    }

    func event(_ type: NSEvent.EventType, _ row: Int, _ column: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: view.convert(point(row, column), to: nil), modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
        ))
    }

    /// Waits for what is read on another thread, five seconds at most.
    static func wait(until condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
    }
}

@MainActor
@Suite struct LinksBrokenOverRows {
    @Test func everyPieceIsUnderlinedAndAClickOnAnyOpensThePath() async throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("manija-tests-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: made, withIntermediateDirectories: true)
        let folder = (made as NSString).resolvingSymlinksInPath
        defer { try? FileManager.default.removeItem(atPath: folder) }

        let screen = LinkScreen(width: 1200, height: 500)
        defer { screen.close() }
        let view = screen.view, links = screen.links
        links.folders = { [folder] }
        var opened: [String] = []
        links.open = { opened.append($0) }
        var own: [String?] = []
        screen.state.onHoverLink = {
            own.append($0)
            links.hovers($0)
        }
        try await screen.ready()
        let columns = screen.columns

        // A list item as Claude Code breaks it, at the right edge: its
        // first row has no dot and its second no slash, so libghostty
        // takes neither for a link. Under it, a path from the root, whose
        // first row libghostty does take.
        let name = "notes/" + String(repeating: "a-long-name-", count: columns / 12) + "of-the-file.md"
        let cut = name.index(name.startIndex, offsetBy: columns - 4)
        let rooted = folder + "/" + String(repeating: "long-", count: columns / 5) + "name.md"
        try #require(folder.count < columns - 8)
        let rootedCut = rooted.index(rooted.startIndex, offsetBy: columns - 4)
        Scratch.write("# Notes", to: folder + "/" + name)
        Scratch.write("# Rooted", to: rooted)
        await screen.show([
            "Where it is", "  - \(name[..<cut])", "    \(name[cut...]) (the rest)", "plain words",
            "  - \(rooted[..<rootedCut])", "    \(rooted[rootedCut...])", "",
        ])
        try #require(screen.cells(5, 0 ... columns - 1)?.text.hasSuffix("name.md") == true)

        func event(_ type: NSEvent.EventType, _ row: Int, _ column: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try screen.event(type, row, column, flags)
        }
        #expect(view.viewportCell(at: screen.point(1, 10)) == TerminalViewportCell(column: 10, row: 1))
        // The cells a line is under: the row above it, and its two ends.
        func under(_ line: CGRect) -> [TerminalViewportCell?] {
            [line.minX + 1, line.maxX - 1].map { view.viewportCell(at: NSPoint(x: $0, y: view.bounds.height - (line.minY - 3))) }
        }
        let last = name.count - (columns - 4) + 3
        let both = [
            [TerminalViewportCell(column: 4, row: 1), TerminalViewportCell(column: columns - 1, row: 1)],
            [TerminalViewportCell(column: 4, row: 2), TerminalViewportCell(column: last, row: 2)],
        ]

        // With Command held over either row, both pieces are underlined,
        // and nothing beside them.
        for (row, column) in [(1, 10), (2, 6)] {
            view.mouseMoved(with: try event(.mouseMoved, row, column, .command))
            await LinkScreen.wait { links.lines.count == 2 }
            #expect(links.lines.map(under) == both)
            // Without it, nothing is.
            view.mouseMoved(with: try event(.mouseMoved, row, column, []))
            #expect(links.lines.isEmpty)
        }
        #expect(own.allSatisfy { $0 == nil })
        // Words that name no file are not underlined, nor the words after the path.
        for (row, column) in [(3, 2), (2, last + 3), (1, 2)] {
            view.mouseMoved(with: try event(.mouseMoved, row, column, .command))
            try? await Task.sleep(for: .milliseconds(50))
            #expect(links.lines.isEmpty)
        }

        // A click on the second row, which is no link to libghostty, opens it.
        view.mouseDown(with: try event(.leftMouseDown, 2, 6, .command))
        view.mouseUp(with: try event(.leftMouseUp, 2, 6, .command))
        #expect(opened == [folder + "/" + name])
        // One without Command, or beside the path, opens nothing.
        view.mouseDown(with: try event(.leftMouseDown, 2, 6, []))
        view.mouseUp(with: try event(.leftMouseUp, 2, 6, []))
        view.mouseDown(with: try event(.leftMouseDown, 3, 2, .command))
        view.mouseUp(with: try event(.leftMouseUp, 3, 2, .command))
        #expect(opened.count == 1)

        // The empty cells after the path's last row are not the path:
        // nothing is underlined from there, and a click opens nothing.
        try #require(rooted.count - (columns - 4) + 4 < columns - 6)
        #expect(view.viewportCell(at: screen.point(5, columns - 3)) == TerminalViewportCell(column: columns - 3, row: 5))
        view.mouseMoved(with: try event(.mouseMoved, 5, columns - 3, .command))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(links.lines.isEmpty)
        view.mouseDown(with: try event(.leftMouseDown, 5, columns - 3, .command))
        view.mouseUp(with: try event(.leftMouseUp, 5, columns - 3, .command))
        // Nor is the space after a word that word.
        view.mouseDown(with: try event(.leftMouseDown, 2, last + 1, .command))
        view.mouseUp(with: try event(.leftMouseUp, 2, last + 1, .command))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(opened.count == 1)

        // The path from the root: libghostty underlines the piece on its
        // first row itself, so with the pointer there only the second
        // row's is drawn here, and with it on the second both are.
        view.mouseMoved(with: try event(.mouseMoved, 4, 10, .command))
        await LinkScreen.wait { links.lines.count == 1 && own.last != nil }
        #expect(own.last == String(rooted[..<rootedCut]))
        #expect(links.lines.map(under).map { $0.map { $0?.row } } == [[5, 5]])
        view.mouseMoved(with: try event(.mouseMoved, 5, 6, .command))
        await LinkScreen.wait { links.lines.count == 2 }
        #expect(links.lines.map(under).map { $0.map { $0?.row } } == [[4, 4], [5, 5]])
        // A click on the piece libghostty has is taken here, and opens once.
        view.mouseDown(with: try event(.leftMouseDown, 4, 10, .command))
        view.mouseUp(with: try event(.leftMouseUp, 4, 10, .command))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(opened == [folder + "/" + name, rooted])

        // The lines go when their rows are written over.
        view.mouseMoved(with: try event(.mouseMoved, 5, 6, .command))
        await LinkScreen.wait { links.lines.count == 2 }
        screen.session.receive(Data("\u{1B}[2J\u{1B}[H".utf8))
        screen.session.waitForPendingOutput()
        await LinkScreen.wait { links.lines.isEmpty }
        #expect(links.lines.isEmpty)
    }
}

/// What a move of the pointer over a terminal's text costs on the main
/// thread, with Command held and without. Off unless MANIJA_BENCH=1, as
/// `Benchmarks` is: it prints times, and says nothing a test should check.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MANIJA_BENCH"] == "1"))
struct PointerBenchmarks {
    private func time(_ label: String, _ work: (Int) -> Void) {
        var worst: UInt64 = 0
        let start = DispatchTime.now().uptimeNanoseconds
        for index in 0 ..< 1000 {
            let from = DispatchTime.now().uptimeNanoseconds
            work(index)
            worst = max(worst, DispatchTime.now().uptimeNanoseconds - from)
        }
        let each = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        print("BENCH pointer, \(label): \(String(format: "%.1f", each)) µs, the slowest \(String(format: "%.1f", Double(worst) / 1000)) µs")
    }

    @Test func aMoveOverText() async throws {
        let screen = LinkScreen(width: 1600, height: 900)
        defer { screen.close() }
        let links = screen.links
        links.folders = { [NSTemporaryDirectory()] }
        try await screen.ready()
        let columns = screen.columns
        print("BENCH pointer: \(columns) columns")

        // Sentences that fill their rows, and text with no spaces in it,
        // as a key or a minified file is.
        let words = String(repeating: "some words of a sentence that goes on and on, ", count: columns / 40 + 2)
        let sentences = Array(repeating: String(words.prefix(columns - 12)) + " last-word", count: 20)
        let unbroken = Array(repeating: String(String(repeating: "0123456789abcdef", count: columns / 16 + 1).prefix(columns - 1)), count: 20)
        // Two cells of one word, by the middle of the row.
        let letters = Array(sentences[0])
        let middle = try #require((columns / 2 ..< columns - 14).first { !letters[$0].isWhitespace && !letters[$0 + 1].isWhitespace })

        func run(_ name: String) {
            let inside = [screen.point(10, middle), screen.point(10, middle + 1)]
            let end = [screen.point(10, columns - 4), screen.point(10, columns - 5)]
            time("\(name): a move with no key held") { links.moved(to: inside[$0 % 2], flags: []) }
            time("\(name): a move inside one cell") { _ in links.moved(to: inside[0], flags: .command) }
            time("\(name): to another cell, mid row") { links.moved(to: inside[$0 % 2], flags: .command) }
            time("\(name): to another cell, in the row's last word") { links.moved(to: end[$0 % 2], flags: .command) }
            links.moved(to: nil, flags: [])
        }
        await screen.show(sentences)
        run("sentences")
        await screen.show(unbroken)
        run("text with no spaces")

        // The same sentences while more of them come in: every read of
        // the screen then waits for the terminal.
        await screen.show(sentences)
        final class Flow: @unchecked Sendable { var stop = false }
        let flow = Flow(), session = screen.session
        let more = Data((sentences.joined(separator: "\r\n") + "\r\n").utf8)
        Thread.detachNewThread {
            while !flow.stop {
                session.receive(more)
                session.waitForPendingOutput()
            }
        }
        try? await Task.sleep(for: .milliseconds(200))
        run("sentences coming in")
        flow.stop = true
        // The looks at the disk that were started end.
        try? await Task.sleep(for: .seconds(1))
    }
}
