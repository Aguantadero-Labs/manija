import AppKit
import GhosttyTerminal
import Observation
import SwiftUI

/// Where a find bar's Return, ⌘G and arrows go.
enum FindStep {
    /// Return, ⌘G: in a terminal the match above the one picked, from the
    /// newest up; in a page the one below.
    case next
    /// Back the other way (⇧Return, ⇧⌘G).
    case previous
}

/// What a find bar shows and asks of: a terminal's find (`TerminalFind`)
/// or a page's in the viewer (`PageFind`).
@MainActor
protocol FindModel: AnyObject, Observable {
    /// Whether the bar shows.
    var shown: Bool { get }
    /// What is typed, as it can be searched for.
    var query: String { get }
    /// How many matches there are; nil before that is known.
    var total: Int? { get }
    /// Which match is picked, from 0; nil while none is.
    var selected: Int? { get }
    var keyboard: FindKeyboard { get }
    /// Whether the next match is the one above, as in a terminal.
    var nextIsAbove: Bool { get }

    func type(_ text: String)
    func move(_ step: FindStep)
    func close()
}

extension FindModel {
    var nextIsAbove: Bool { false }

    /// Whether there is a match to go to.
    var hasMatches: Bool { (total ?? 0) > 0 }

    /// Whether Find Next and Find Previous have something to act on.
    var canMove: Bool { shown && !query.isEmpty }

    /// Whether the bar's field is being typed in.
    var hasKeyboard: Bool { keyboard.isHeld }

    /// What the bar says beside the field: which match is picked of how
    /// many, how many there are when none is, that there are none, or
    /// nothing while there is no text or the search has yet to count.
    var count: String? {
        guard !query.isEmpty, let total else { return nil }
        if total == 0 { return "No matches" }
        if let selected, selected < total { return "\(selected + 1) of \(total.formatted())" }
        return total == 1 ? "1 match" : "\(total.formatted()) matches"
    }
}

/// A find bar's hold on the keyboard, through its field.
@MainActor
final class FindKeyboard {
    /// The bar's field, while there is one.
    private weak var field: NSTextField?
    /// The keyboard was asked for before the bar had a field in a window.
    private var wanted = false
    /// Told that the field took the keyboard, by a click on it too: the tab
    /// follows, or its keys go on acting on the pane beside this one.
    var onFocus: (() -> Void)?

    var isHeld: Bool { field?.currentEditor() != nil }

    /// The field took the keyboard. Told once the click is done with, and
    /// not when the keyboard has gone on elsewhere by then.
    func taken() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isHeld else { return }
            self.onFocus?()
        }
    }

    func take() {
        guard let field, let window = field.window else { return wanted = true }
        // Taking it selects the text, also when it had it already.
        window.makeFirstResponder(field)
    }

    /// The bar's field is in a window: it takes the keyboard if the bar was
    /// opened for it, and not when what it searches is only shown again.
    func mounted(_ field: NSTextField) {
        self.field = field
        guard wanted else { return }
        wanted = false
        field.window?.makeFirstResponder(field)
    }

    /// It is no longer to be taken.
    func forget() { wanted = false }

    /// Out of view: what is typed next would go to a field nobody sees.
    func letGo() {
        wanted = false
        if isHeld { field?.window?.makeFirstResponder(nil) }
    }
}

/// A terminal's find bar (⌘F): what is typed in it, and what the search
/// says of it. The searching is libghostty's own. It runs on a thread of
/// its own over the screen and the scrollback, marks every match on the
/// terminal and scrolls to the one picked; this asks for it with binding
/// actions and shows what it reports. It matches the text as typed,
/// whatever the case of its ASCII letters.
@MainActor
@Observable
final class TerminalFind: FindModel {
    /// Whether the bar shows.
    private(set) var shown = false
    /// What is typed, as it can be searched for (`needle(from:)`). It stays
    /// when the bar closes, and is there selected when it opens again.
    private(set) var query = ""
    /// How many matches there are, as far as the search has counted; nil
    /// before it says. This and `selected` are what the bar shows: they
    /// follow the search's reports at a pace (`show`).
    private(set) var total: Int?
    /// Which match is picked, counted from the newest, the lowest on the
    /// terminal; nil while none is.
    private(set) var selected: Int?

    /// Runs a binding action on the terminal's surface; false when it did
    /// nothing. Set by the terminal.
    @ObservationIgnored var perform: (String) -> Bool = { _ in false }
    /// Told when the bar closes while its field has the keyboard: the
    /// terminal takes it back.
    @ObservationIgnored var onClose: (() -> Void)?

    /// How long a needle of one or two characters waits for more typing.
    @ObservationIgnored private let pause: TimeInterval
    /// The needle the search has now; nil while none runs.
    @ObservationIgnored private var sent: String?
    /// Needles sent in place of another whose search has yet to report.
    /// Ghostty answers each first with the end of the search before it, a
    /// count of none and then `selected(nil)`; until that, what it reports
    /// is still about the old needle.
    @ObservationIgnored private var stale = 0
    /// The needle waiting to be sent.
    @ObservationIgnored private var waiting: DispatchWorkItem?

    /// How long the bar keeps a count before it takes the next.
    @ObservationIgnored private let pace: TimeInterval
    /// The count and the pick as the search last reported them.
    @ObservationIgnored private var heard: (total: Int?, selected: Int?) = (nil, nil)
    /// When the bar last took them, by the system's uptime, and the turn
    /// in which it takes them next while it has to wait.
    @ObservationIgnored private var showed = -TimeInterval.infinity
    @ObservationIgnored private var showing: DispatchWorkItem?
    /// Whether its terminal is in view.
    @ObservationIgnored private var inView = true

    init(pause: TimeInterval = 0.3, pace: TimeInterval = 0.1) {
        self.pause = pause
        self.pace = pace
    }

    // MARK: What is searched for

    /// The longest text searched for.
    nonisolated static let limit = 1000
    /// How much of a line is read for it, in scalars: more than `limit`
    /// characters of any real text come to, joined emoji and all.
    nonisolated static let reach = limit * 16

    /// What of a typed or pasted text can be searched for: its first line
    /// with anything on it, a tab as a blank and no other control
    /// character, none of which a terminal's line holds, and no more than
    /// `limit` characters. Blanks at its ends are kept: they are searched
    /// for too.
    ///
    /// The text can be a whole scrollback, selected and sent here with ⌘E,
    /// so it is read no further than the end of that line, or `reach`
    /// scalars into it: splitting all of it into lines to keep the first
    /// took 0.1 to 0.6 s for 10 MB, on the main thread. A line that long
    /// gives what whole characters its first `reach` scalars hold.
    nonisolated static func needle(from text: String) -> String {
        var needle = String.UnicodeScalarView()
        var read = 0
        var cut = false
        for scalar in text.unicodeScalars {
            if endsLine(scalar) {
                if read > 0 { break }
                continue
            }
            guard read < reach else {
                cut = true
                break
            }
            read += 1
            if scalar == "\t" {
                needle.append(" ")
            } else if scalar.properties.generalCategory != .control {
                needle.append(scalar)
            }
        }
        var kept = Substring(String(needle))
        // Stopped inside the line: its last character may be part of one.
        if cut { kept = kept.dropLast() }
        return String(kept.prefix(limit))
    }

    /// Whether a scalar ends a line. These are the scalars
    /// `Character.isNewline` goes by, and each is a character by itself
    /// (or half of a "\r\n"), so lines end here where they would if the
    /// text were split by its characters.
    private nonisolated static func endsLine(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0A ... 0x0D, 0x85, 0x2028, 0x2029: true
        default: false
        }
    }

    /// Whether Ghostty takes two needles for the same search: alike but for
    /// the case of their ASCII letters. It reports nothing for the second.
    nonisolated static func alike(_ one: String, _ other: String) -> Bool {
        func lowered(_ byte: UInt8) -> UInt8 { byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte }
        return one.utf8.elementsEqual(other.utf8) { lowered($0) == lowered($1) }
    }

    /// Takes what is typed in the field.
    func type(_ text: String) {
        let needle = Self.needle(from: text)
        guard needle != query else { return }
        query = needle
        if shown { search(atOnce: false) }
    }

    /// Searches for what is typed. One or two characters match all over a
    /// long scrollback, so unless `atOnce` they wait for the typing to stop,
    /// as they do in Ghostty's own bar.
    private func search(atOnce: Bool) {
        waiting?.cancel()
        waiting = nil
        guard !atOnce, !query.isEmpty, query.count < 3 else { return send() }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.send() }
        }
        waiting = work
        DispatchQueue.main.asyncAfter(deadline: .now() + pause, execute: work)
    }

    private func send() {
        waiting = nil
        let needle = query
        guard !needle.isEmpty else {
            // No needle stops the search, and what it marked goes.
            if sent != nil { _ = perform("search:") }
            return forget()
        }
        if let sent, Self.alike(sent, needle) { return self.sent = needle }
        let replaces = sent != nil
        guard perform("search:" + needle) else { return }
        if replaces { stale += 1 }
        sent = needle
    }

    /// No search runs any more.
    private func forget() {
        sent = nil
        stale = 0
        showing?.cancel()
        showing = nil
        heard = (nil, nil)
        if total != nil { total = nil }
        if selected != nil { selected = nil }
    }

    // MARK: What the search says

    /// Takes a report of Ghostty's search. A count or a pick comes from the
    /// search's thread, a turn of the run loop or more after it was asked for.
    func report(_ event: TerminalSearchEvent) {
        switch event {
        case let .started(needle):
            open(with: needle)
        case .ended:
            // Its own key for it (Escape, with the keyboard in the terminal).
            if shown { hide() }
        case let .total(count):
            // One still on its way from a search since stopped says nothing.
            guard stale == 0, sent != nil || count == nil else { return }
            heard.total = count
            show()
        case let .selected(index):
            guard stale == 0 else {
                if index == nil {
                    stale -= 1
                    heard.selected = nil
                    show()
                }
                return
            }
            heard.selected = index
            show()
        }
    }

    /// Gives the bar what the search last reported: at once when it took
    /// nothing in the last `pace`, else when that has gone by, and then
    /// only the latest. libghostty counts again as its terminal's text
    /// changes and every report is passed on, so while output with matches
    /// in it pours in the bar would be drawn again for each one. Out of
    /// view it takes nothing until it is back (`setInView`).
    private func show() {
        guard inView, showing == nil, heard.total != total || heard.selected != selected else { return }
        let wait = showed + pace - ProcessInfo.processInfo.systemUptime
        guard wait > 0 else { return showNow() }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.showNow() }
        }
        showing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func showNow() {
        showing = nil
        guard inView, heard.total != total || heard.selected != selected else { return }
        showed = ProcessInfo.processInfo.systemUptime
        if heard.total != total { total = heard.total }
        if heard.selected != selected { selected = heard.selected }
    }

    // MARK: Moving, opening and closing

    var nextIsAbove: Bool { true }

    /// Goes to the next match or the previous one, around from the last to
    /// the first. A needle still waiting is searched for first, and the
    /// next press moves.
    func move(_ step: FindStep) {
        guard shown else { return }
        if waiting != nil { return search(atOnce: true) }
        guard sent != nil else { return }
        _ = perform(step == .next ? "navigate_search:next" : "navigate_search:previous")
    }

    /// Shows the bar and gives its field the keyboard, its text selected.
    /// `text`: what to search for, as the terminal's selection (⌘E); else
    /// what was last typed there is searched for again.
    func open(with text: String? = nil) {
        let opening = !shown
        if opening { shown = true }
        if let text { query = Self.needle(from: text) }
        if opening || text != nil { search(atOnce: true) }
        keyboard.take()
    }

    /// Puts the bar away and ends the search: what it marked on the
    /// terminal goes, and the terminal stays where the search left it.
    func close() {
        guard shown else { return }
        let typing = hasKeyboard
        hide()
        _ = perform("end_search")
        if typing { onClose?() }
    }

    private func hide() {
        waiting?.cancel()
        waiting = nil
        keyboard.forget()
        shown = false
        forget()
    }

    // MARK: The keyboard

    @ObservationIgnored let keyboard = FindKeyboard()

    /// Its terminal goes out of view, or comes back. Out of view the bar
    /// lets go of the keyboard, or what is typed next would go to a field
    /// nobody sees, and takes no count, which nobody would read; back in
    /// view it takes the latest.
    func setInView(_ inView: Bool) {
        self.inView = inView
        guard !inView else { return show() }
        keyboard.letGo()
    }
}

/// The find bar, over the top right corner of its terminal or page: the
/// field, the count, the match above and the one below, and close.
struct FindBar: View {
    @Environment(\.theme) private var theme
    let find: any FindModel

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.dim)
                .padding(.trailing, 7)
            FindField(find: find, text: find.query, color: NSColor(theme.foreground), placeholderColor: NSColor(theme.dim))
            if let count = find.count {
                Text(count)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
            }
            Group {
                arrow("chevron.up", find.nextIsAbove ? .next : .previous)
                arrow("chevron.down", find.nextIsAbove ? .previous : .next)
            }
            .disabled(!find.hasMatches)
            .opacity(find.hasMatches ? 1 : 0.4)
            IconButton(systemName: "xmark", size: 10, help: "Close (Esc)") { find.close() }
        }
        .padding(.leading, 10)
        .padding(.trailing, 3)
        .frame(height: 32)
        .frame(maxWidth: 340)
        // The bars' color, not the raised one: in Light that is the
        // terminal's own white. The shadow is the shape's alone.
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.chrome)
                .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.16), radius: 8, y: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border, lineWidth: 1))
    }

    private func arrow(_ symbol: String, _ step: FindStep) -> some View {
        IconButton(systemName: symbol, size: 10, help: step == .next ? "Next Match (Return)" : "Previous Match (⇧Return)") {
            find.move(step)
        }
    }
}

/// The find bar's text field, one line. An AppKit field, as the search's
/// is (`SearchField`): it takes the keyboard when told to, and Return,
/// ⇧Return and Escape reach the find instead of the text.
struct FindField: NSViewRepresentable {
    let find: any FindModel
    let text: String
    let color: NSColor
    let placeholderColor: NSColor

    private static let font = NSFont.systemFont(ofSize: 13)

    func makeCoordinator() -> Coordinator { Coordinator(find) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.find = find
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Self.font
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: Field, context _: Context) {
        if field.stringValue != text { field.stringValue = text }
        if field.textColor != color {
            field.textColor = color
            (field.currentEditor() as? NSTextView)?.insertionPointColor = color
        }
        if field.placeholderAttributedString?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor != placeholderColor {
            field.placeholderAttributedString = NSAttributedString(
                string: "Find", attributes: [.foregroundColor: placeholderColor, .font: Self.font]
            )
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        let find: any FindModel

        init(_ find: any FindModel) { self.find = find }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            find.type(field.stringValue)
            // What is not searched for (a line break, a tab) does not stay
            // in the field either. Text still being composed is left alone.
            if field.stringValue != find.query, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
                field.stringValue = find.query
            }
        }

        /// A line break that came as text, not as a key, ends the editing:
        /// it goes to the next match all the same, and the field keeps the
        /// keyboard.
        func controlTextDidEndEditing(_ note: Notification) {
            guard note.userInfo?["NSTextMovement"] as? Int == NSTextMovement.return.rawValue,
                  let field = note.object as? NSTextField, find.shown else { return }
            find.move(.next)
            DispatchQueue.main.async {
                // Taking the keyboard back selects the text, which Return
                // as a key does not: the caret goes back to its end.
                guard field.window?.makeFirstResponder(field) == true else { return }
                field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
            }
        }

        func control(_: NSControl, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                find.move(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? .previous : .next)
            case #selector(NSResponder.cancelOperation(_:)):
                find.close()
            // Tab would hand the keyboard to whatever view comes next.
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
                break
            default:
                return false
            }
            return true
        }
    }

    final class Field: NSTextField {
        weak var find: (any FindModel)?

        /// In a window, it is the field its find gives the keyboard to.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.find?.keyboard.mounted(self)
            }
        }

        /// The caret in the theme's text color, which the system's may not read on.
        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            if became, let editor = currentEditor() as? NSTextView, let textColor { editor.insertionPointColor = textColor }
            if became { find?.keyboard.taken() }
            return became
        }
    }
}
