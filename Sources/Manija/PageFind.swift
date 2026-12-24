import AppKit
import Observation

/// The find bar of a file in the viewer (⌘F): what is typed in it, and the
/// matches in the page as it is shown, Markdown drawn or as written. The
/// page is searched off the main thread, and searched again when its text
/// changes. Matches are counted from the top, whatever the case of their
/// letters.
@MainActor
@Observable
final class PageFind: FindModel {
    private(set) var shown = false
    private(set) var query = ""
    private(set) var total: Int?
    private(set) var selected: Int?

    /// The page searched; set as it is made.
    @ObservationIgnored weak var page: ReaderText.PageView?
    @ObservationIgnored let keyboard = FindKeyboard()

    /// Where in the text each match is, from the top.
    @ObservationIgnored private var matches: [NSRange] = []
    /// Where the next search picks from: the first match at this place or
    /// after it. The match picked, once there is one.
    @ObservationIgnored private var anchor = 0
    @ObservationIgnored private var searching: Task<Void, Never>?
    /// Whether the search under way scrolls to what it picks: one for what
    /// was typed does, one because the file changed does not.
    @ObservationIgnored private var reveals = false
    /// How far down (up, below 0) to go from what the search under way
    /// picks: Return pressed before it is done.
    @ObservationIgnored private var steps = 0

    // MARK: Searching

    /// Every match of `needle`, from the top, none over another. Stops
    /// early, with what it has, when nobody waits for it any more.
    nonisolated static func ranges(of needle: String, in text: String) -> [NSRange] {
        guard !needle.isEmpty else { return [] }
        let text = text as NSString
        var found: [NSRange] = []
        var at = 0
        while at < text.length, !Task.isCancelled {
            let range = text.range(of: needle, options: .caseInsensitive, range: NSRange(location: at, length: text.length - at))
            guard range.location != NSNotFound, range.length > 0 else { break }
            found.append(range)
            at = NSMaxRange(range)
        }
        return found
    }

    /// Lets a page's text, which nothing changes once drawn, be read off
    /// the main thread.
    private struct Text: @unchecked Sendable {
        let text: NSAttributedString
    }

    private func search(reveal: Bool) {
        searching?.cancel()
        searching = nil
        reveals = reveals || reveal
        guard shown, let page else { return }
        guard !query.isEmpty else { return settle([], counted: false) }
        let (needle, text) = (query, Text(text: page.text))
        searching = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { Self.ranges(of: needle, in: text.text.string) }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.searching = nil
            self.settle(found, counted: true)
        }
    }

    private func settle(_ found: [NSRange], counted: Bool) {
        matches = found
        let count = counted ? found.count : nil
        if total != count { total = count }
        let first = found.isEmpty ? nil : found.firstIndex { $0.location >= anchor } ?? 0
        pick(first.map { index(steps, from: $0) }, reveal: reveals || steps != 0)
        reveals = false
        steps = 0
    }

    /// The match `steps` below one, or above it, around at the ends.
    private func index(_ steps: Int, from index: Int) -> Int {
        let moved = (index + steps) % matches.count
        return moved < 0 ? moved + matches.count : moved
    }

    private func pick(_ index: Int?, reveal: Bool) {
        if selected != index { selected = index }
        page?.mark(matches, picked: index)
        guard let index else { return }
        anchor = matches[index].location
        if reveal { page?.reveal(matches[index]) }
    }

    /// The page shows other text: what was found in the one before is
    /// nowhere in it.
    func textChanged() {
        matches = []
        if shown { search(reveal: false) }
    }

    // MARK: The bar

    func type(_ text: String) {
        let needle = TerminalFind.needle(from: text)
        guard needle != query else { return }
        query = needle
        steps = 0
        search(reveal: true)
    }

    /// Down to the next match or up to the previous one, around at the ends.
    /// With a search under way, from what it picks, once it is done.
    func move(_ step: FindStep) {
        guard shown else { return }
        let down = step == .next ? 1 : -1
        guard searching == nil else { return steps += down }
        guard let selected, !matches.isEmpty else { return }
        pick(index(down, from: selected), reveal: true)
    }

    /// Shows the bar with the keyboard, its text selected. `text`: what to
    /// search for, as the page's selection (⌘E); else what was last typed.
    func open(with text: String? = nil) {
        let opening = !shown
        if opening { shown = true }
        if opening || text != nil { anchor = page?.reading ?? 0 }
        if let text { query = TerminalFind.needle(from: text) }
        if opening || text != nil {
            steps = 0
            search(reveal: true)
        }
        keyboard.take()
    }

    /// Searches for what is selected in the page; false when nothing is.
    func openWithSelection() -> Bool {
        guard let page, page.selectedRange().length > 0 else { return false }
        open(with: (page.string as NSString).substring(with: page.selectedRange()))
        return true
    }

    /// Puts the bar away. The marks go, the page stays where it is, and the
    /// match picked is left selected.
    func close() {
        guard shown else { return }
        let typing = keyboard.isHeld
        searching?.cancel()
        searching = nil
        reveals = false
        shown = false
        keyboard.forget()
        if let selected, matches.indices.contains(selected) { page?.setSelectedRange(matches[selected]) }
        settle([], counted: false)
        if typing, let page { page.window?.makeFirstResponder(page) }
    }

    /// Its page goes out of view, or comes back: out of view the bar lets
    /// go of the keyboard.
    func setInView(_ inView: Bool) {
        if !inView { keyboard.letGo() }
    }
}
