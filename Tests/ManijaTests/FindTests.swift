import AppKit
import Foundation
import GhosttyTerminal
@testable import Manija
import Testing

/// What of a typed or pasted text the find bar searches for.
@Suite struct FindNeedles {
    @Test func aLineIsSearchedForAsTyped() {
        #expect(TerminalFind.needle(from: "needle") == "needle")
        // Blanks at the ends are searched for too, and so are these.
        #expect(TerminalFind.needle(from: "  a:b \"c\" \\d ") == "  a:b \"c\" \\d ")
        #expect(TerminalFind.needle(from: "") == "")
    }

    @Test(arguments: ["one\ntwo", "one\r\ntwo", "\n\none\ntwo", "one\rtwo", "one\u{2028}two"])
    func onlyTheFirstLineWithAnythingOnItIsKept(pasted: String) {
        #expect(TerminalFind.needle(from: pasted) == "one")
    }

    @Test func aTabIsABlankAndOtherControlCharactersGo() {
        #expect(TerminalFind.needle(from: "a\tb") == "a b")
        #expect(TerminalFind.needle(from: "a\u{1B}[31mb\u{7}\u{0}") == "a[31mb")
        // Not a control character: an emoji keeps its joiners.
        #expect(TerminalFind.needle(from: "👩‍💻 café") == "👩‍💻 café")
    }

    @Test func itIsNoLongerThanTheLimit() {
        let long = String(repeating: "a", count: TerminalFind.limit + 50)
        #expect(TerminalFind.needle(from: long).count == TerminalFind.limit)
    }

    /// A whole scrollback can be selected and searched for (⌘E): only its
    /// first line is read, and a line of any length only so far.
    @Test func aTextOfAnyLengthGivesTheStartOfItsFirstLine() {
        let row = "drwxr-xr-x  12 user  staff  384 Dec 11 10:02 Sources "
        let lines = String(repeating: row + "\n", count: 20000)
        #expect(TerminalFind.needle(from: lines) == row)
        let line = String(repeating: row, count: 20000)
        #expect(TerminalFind.needle(from: line) == String(line.prefix(TerminalFind.limit)))
        // Blank lines before it, however many, are passed over.
        #expect(TerminalFind.needle(from: String(repeating: "\r\n", count: 20000) + "one\ntwo") == "one")
        // Characters of several scalars each are counted whole.
        let coders = String(repeating: "👩‍💻", count: TerminalFind.limit + 50)
        #expect(TerminalFind.needle(from: coders) == String(repeating: "👩‍💻", count: TerminalFind.limit))
    }

    /// A line is read `reach` scalars in. One with more to a character than
    /// any real text gives fewer characters than the limit, each whole.
    @Test func aLineIsReadOnlySoFar() {
        let marks = String(repeating: "\u{301}", count: TerminalFind.reach)
        // The one character it holds is cut short, and so left out.
        #expect(TerminalFind.needle(from: "e" + marks + "x") == "")
        #expect(TerminalFind.needle(from: "ab" + marks + "x") == "a")
        // What comes after that much is not looked at: here, the line's end.
        let far = String(repeating: "a", count: TerminalFind.reach) + "\nnext"
        #expect(TerminalFind.needle(from: far) == String(repeating: "a", count: TerminalFind.limit))
    }

    @Test func needlesAreAlikeButForTheCaseOfASCIILetters() {
        #expect(TerminalFind.alike("Needle", "nEEDLE"))
        #expect(!TerminalFind.alike("needle", "needl"))
        // Ghostty folds ASCII alone, and compares bytes.
        #expect(!TerminalFind.alike("É", "é"))
        #expect(!TerminalFind.alike("@", "`"))
        #expect(!TerminalFind.alike("[", "{"))
    }
}

/// The find bar against a stand-in for libghostty's search: the binding
/// actions it asks for, and what it shows of the reports that come back, in
/// the order a real surface was seen to send them.
@MainActor
@Suite struct Finding {
    /// A find whose actions are noted down. `pause`: how long a short
    /// needle waits. `pace`: how long the bar keeps a count; none, so each
    /// report shows at once.
    private func find(pause: TimeInterval = 60, pace: TimeInterval = 0) -> (TerminalFind, () -> [String]) {
        let find = TerminalFind(pause: pause, pace: pace)
        var actions: [String] = []
        find.perform = { action in
            actions.append(action)
            return true
        }
        return (find, { defer { actions = [] }; return actions })
    }

    @Test func typingSearchesAndTheCountIsShown() {
        let (find, actions) = find()
        find.open()
        #expect(find.shown)
        // Nothing typed: nothing to search for.
        #expect(actions() == [])
        find.type("needle")
        #expect(actions() == ["search:needle"])
        #expect(find.count == nil)
        find.report(.total(3))
        #expect(find.count == "3 matches")
        #expect(find.hasMatches)
        find.report(.total(1))
        #expect(find.count == "1 match")
    }

    @Test func returnGoesUpFromTheNewestAndShiftReturnBack() {
        let (find, actions) = find()
        find.open()
        find.type("needle")
        find.report(.total(3))
        _ = actions()
        find.move(.next)
        #expect(actions() == ["navigate_search:next"])
        find.report(.selected(0))
        #expect(find.count == "1 of 3")
        find.move(.previous)
        #expect(actions() == ["navigate_search:previous"])
        find.report(.selected(2))
        #expect(find.count == "3 of 3")
    }

    @Test func noMatchesIsSaid() {
        let (find, _) = find()
        find.open()
        find.type("zzz")
        // A first search with nothing to find reports its count once.
        find.report(.total(0))
        #expect(find.count == "No matches")
        #expect(!find.hasMatches)
    }

    /// Ghostty answers a new needle with the end of the search before it,
    /// a count of none and no pick, and only then counts again.
    @Test func aNewNeedleKeepsTheOldCountUntilItsOwnComes() {
        let (find, actions) = find()
        find.open()
        find.type("needle")
        find.report(.total(3))
        find.report(.selected(1))
        _ = actions()
        find.type("needl")
        #expect(actions() == ["search:needl"])
        // Still the old needle's: one more match of it scrolled in.
        find.report(.total(4))
        #expect(find.count == "2 of 3")
        find.report(.total(0))
        #expect(find.count == "2 of 3")
        find.report(.selected(nil))
        #expect(find.count == "3 matches")
        find.report(.total(7))
        #expect(find.count == "7 matches")
    }

    @Test func twoNeedlesInARowWaitForTheSecondOnesCount() {
        let (find, _) = find()
        find.open()
        find.type("one")
        find.report(.total(5))
        find.type("two")
        find.type("three")
        // The answer to "two", then to "three".
        for event: TerminalSearchEvent in [.total(0), .selected(nil), .total(2), .total(0)] { find.report(event) }
        #expect(find.count == "5 matches")
        find.report(.selected(nil))
        find.report(.total(0))
        #expect(find.count == "No matches")
    }

    /// Ghostty takes it for the same search and reports nothing.
    @Test func anotherCaseOfTheSameLettersIsNotSearchedAgain() {
        let (find, actions) = find()
        find.open()
        find.type("needle")
        find.report(.total(3))
        _ = actions()
        find.type("NEEDLE")
        #expect(actions() == [])
        #expect(find.count == "3 matches")
        // And the needle after it is still one that replaces a search.
        find.type("NEEDLES")
        find.report(.total(0))
        #expect(find.count == "3 matches")
        find.report(.selected(nil))
        find.report(.total(1))
        #expect(find.count == "1 match")
    }

    @Test func emptyingTheFieldStopsTheSearch() {
        let (find, actions) = find()
        find.open()
        find.type("needle")
        find.report(.total(3))
        _ = actions()
        find.type("")
        #expect(actions() == ["search:"])
        #expect(find.count == nil)
        // A count still on its way says nothing; the stop's own reports do no harm.
        find.report(.total(3))
        find.report(.total(nil))
        find.report(.selected(nil))
        #expect(find.count == nil)
        #expect(find.total == nil)
        // The next needle is a first search again: its count comes at once.
        find.type("hay")
        find.report(.total(9))
        #expect(find.count == "9 matches")
    }

    @Test func oneOrTwoLettersWaitForTheTypingToStop() async throws {
        let (find, actions) = find(pause: 0.05)
        find.open()
        find.type("n")
        find.type("ne")
        #expect(actions() == [])
        try await Task.sleep(for: .milliseconds(200))
        #expect(actions() == ["search:ne"])
        // Three are searched for at once.
        find.type("nee")
        #expect(actions() == ["search:nee"])
    }

    @Test func returnSearchesForAShortNeedleAtOnceAndThenMoves() {
        let (find, actions) = find()
        find.open()
        find.type("ne")
        #expect(actions() == [])
        find.move(.next)
        #expect(actions() == ["search:ne"])
        find.move(.next)
        #expect(actions() == ["navigate_search:next"])
    }

    @Test func closingEndsTheSearchAndOpeningSearchesAgain() {
        let (find, actions) = find()
        find.open()
        find.type("needle")
        find.report(.total(3))
        _ = actions()
        find.close()
        #expect(!find.shown)
        #expect(actions() == ["end_search"])
        #expect(find.total == nil)
        // What the search says as it ends, and after.
        for event: TerminalSearchEvent in [.ended, .total(nil), .selected(nil)] { find.report(event) }
        #expect(!find.shown)
        // Closed, it neither moves nor searches.
        find.move(.next)
        find.type("needles")
        #expect(actions() == [])
        // What was typed is searched for again, as a first search.
        find.open()
        #expect(find.query == "needles")
        #expect(actions() == ["search:needles"])
        find.report(.total(2))
        #expect(find.count == "2 matches")
    }

    @Test func ghosttysOwnKeysOpenAndCloseIt() {
        let (find, actions) = find()
        // ⌘E: the terminal's selection, searched for at once however short.
        find.report(.started(needle: "ab\nc"))
        #expect(find.shown)
        #expect(find.query == "ab")
        #expect(actions() == ["search:ab"])
        // ⌘F with the bar open asks for nothing new.
        find.report(.started(needle: nil))
        #expect(actions() == [])
        // Escape in the terminal: the search is already ended.
        find.report(.ended)
        #expect(!find.shown)
        #expect(actions() == [])
        // And every Escape after it, with no search, changes nothing.
        find.report(.ended)
        #expect(!find.shown)
    }

    /// As when output with matches in it pours in: the first count shows
    /// at once, and of those that follow only the latest, a pace later.
    @Test func countsThatKeepComingAreShownAtAPace() async throws {
        let (find, _) = find(pace: 0.2)
        find.open()
        find.type("needle")
        find.report(.total(1))
        #expect(find.count == "1 match")
        for count in 2 ... 50 { find.report(.total(count)) }
        find.report(.selected(0))
        #expect(find.count == "1 match")
        try await Task.sleep(for: .milliseconds(600))
        #expect(find.count == "1 of 50")
        // One that waits is not shown once the search has stopped.
        find.report(.total(51))
        find.type("")
        #expect(find.count == nil)
        try await Task.sleep(for: .milliseconds(400))
        #expect(find.total == nil)
        // The next search's first count shows at once again.
        find.type("hay")
        find.report(.total(9))
        #expect(find.count == "9 matches")
    }

    @Test func noCountIsTakenWhileTheTerminalIsOutOfView() {
        let (find, _) = find()
        find.open()
        find.type("needle")
        find.report(.total(3))
        find.setInView(false)
        find.report(.total(4))
        find.report(.selected(1))
        #expect(find.count == "3 matches")
        find.setInView(true)
        #expect(find.count == "2 of 4")
    }

    @Test func aTerminalWithNoSurfaceIsNotCountedAsSearching() {
        let find = TerminalFind()
        find.open()
        find.type("needle")
        // Nothing took the action, so a count cannot be for it.
        find.report(.total(3))
        #expect(find.count == nil)
        #expect(!find.hasMatches)
    }
}

/// The find bar on a terminal's own libghostty surface.
@MainActor
@Suite struct FindingInATerminal {
    @Test func aTerminalHasItsOwnFindAndLibghosttyEndsIt() {
        let controller = Palette.dark.makeTerminalController()
        let one = TerminalSession(folder: NSTemporaryDirectory(), controller: controller)
        let other = TerminalSession(folder: NSTemporaryDirectory(), controller: controller)
        one.find.open()
        #expect(one.find.shown)
        #expect(!other.find.shown)
        // libghostty reports the end to the terminal it ended in.
        one.state.onSearch?(.ended)
        #expect(!one.find.shown)
    }

    /// The count stands on the order libghostty reports in: a new needle
    /// is answered with a count of none, then "no match picked", then its
    /// own count (`TerminalFind.report`). This runs the bar on a surface
    /// of libghostty's own, with no shell: what is written to it is its
    /// screen. Its view is in a window, never shown, or it has no surface.
    @Test func aNewNeedleIsCountedOnALiveSurface() async {
        let controller = Palette.dark.makeTerminalController()
        let session = InMemoryTerminalSession(write: { _ in }, resize: { _ in })
        let state = TerminalViewState(controller: controller)
        let view = AppTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        view.delegate = state
        view.controller = controller
        view.configuration = TerminalSurfaceOptions(backend: .inMemory(session))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        defer { window.contentView = nil }

        // Wired as a terminal wires its own (`TerminalSession.init`).
        let find = TerminalFind(pace: 0)
        var reports: [TerminalSearchEvent] = []
        // What the bar said once it had each report.
        var said: [String?] = []
        find.perform = { view.performBindingAction($0) }
        state.onSearch = { event in
            reports.append(event)
            find.report(event)
            said.append(find.count)
        }
        session.receive(Data("needle one\r\nhay\r\nNEEDLE two\r\nhay\r\nhay\r\n".utf8))
        session.waitForPendingOutput()

        find.open()
        find.type("needle")
        await Self.wait { find.count == "2 matches" }
        #expect(find.count == "2 matches")

        // Another needle: its own count, and not the first one's kept.
        reports = []
        find.type("hay")
        await Self.wait { find.count == "3 matches" }
        #expect(find.count == "3 matches")
        // The order the count stands on; a count on the way to the last may come between.
        #expect(reports.prefix(2) == [.total(0), .selected(nil)])
        #expect(reports.last == .total(3))

        // A pick, by what the bar said as it came, not by what it says
        // later: libghostty takes back one made this soon after a search
        // that began as its screen was written to.
        find.move(.next)
        await Self.wait { said.contains("1 of 3") }
        #expect(said.contains("1 of 3"))

        find.close()
        #expect(reports.last == .ended)
        #expect(!find.shown)
    }

    /// Waits for what a search's own thread reports, ten seconds at most.
    private static func wait(until condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
    }
}
