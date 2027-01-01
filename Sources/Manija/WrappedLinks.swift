import AppKit
import GhosttyTerminal
import Observation
import SwiftUI

/// The paths on a terminal's screen that its program broke over rows
/// (`WrappedPath`). libghostty looks for a link a row at a time, so it
/// underlines one piece of such a path, or none: `docs/long-na` above
/// `me.md` is no path to it on either row. While Command is held over a
/// piece (with Shift too while the program there takes the mouse, as for
/// libghostty's own links), the whole path is looked for on disk here, every
/// piece of it is underlined, and a click on any of them opens it.
@MainActor
@Observable
final class WrappedLinks {
    /// Where the lines under the pieces go, in the terminal view's points
    /// from its top left corner. Empty while no path is under the pointer.
    private(set) var lines: [CGRect] = []

    /// The folders a path that does not start at the root is looked for in.
    @ObservationIgnored var folders: () -> [String] = { [] }
    /// Opens the file or folder found.
    @ObservationIgnored var open: (String) -> Void = { _ in }
    /// The keys held now, whichever app heard them go down or up.
    @ObservationIgnored var held: () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags }
    /// The link libghostty itself has under the pointer, which it
    /// underlines on that row (`hovers`).
    @ObservationIgnored private var own: String?
    /// That link's address, shown in the terminal's corner while it is
    /// under the pointer: a program can put any words on a link it names
    /// (OSC 8), and a click goes to the address, not to the words.
    private(set) var target: String?

    @ObservationIgnored private let state: TerminalViewState
    @ObservationIgnored private weak var view: TerminalView?
    /// The path underlined now.
    @ObservationIgnored private var shown: Shown?
    /// The cell last looked at, so that a move inside it looks at nothing.
    @ObservationIgnored private var looked: TerminalViewportCell?
    /// Counts the looks: an answer from disk is kept only for the latest.
    @ObservationIgnored private var look = 0
    /// The path a press landed on, opened when the button is let go.
    @ObservationIgnored private var pressed: String?
    /// Looks again while a path is underlined: its rows may be written
    /// over, and the key let go in another app.
    @ObservationIgnored private var watch: Timer?

    /// A path under the pointer, and each piece of it in cells.
    private struct Shown {
        let path: String
        let spans: [Span]

        func holds(_ cell: TerminalViewportCell) -> Bool {
            spans.contains { $0.row == cell.row && $0.columns.contains(cell.column) }
        }
    }

    private struct Span {
        let row: Int
        let columns: Range<Int>
        /// What those cells read when it was found.
        let text: String
    }

    init(state: TerminalViewState) {
        self.state = state
    }

    /// The view the pointer's places are given in.
    func attach(to view: TerminalView) {
        self.view = view
    }

    /// The pointer moved, or the keys held changed. `point` is in the
    /// view's own coordinates; nil when the pointer left it.
    func moved(to point: NSPoint?, flags: NSEvent.ModifierFlags) {
        guard let point, asks(flags), let cell = cell(at: point) else { return clear() }
        if let shown, shown.holds(cell) {
            // libghostty's own line is on the row under the pointer.
            let row = looked?.row
            looked = cell
            if row != cell.row { draw() }
            return
        }
        guard cell != looked else { return }
        hide()
        looked = cell
        guard let ways = ways(at: cell) else { return }
        // The disk is asked off the main thread: a path may be on a
        // volume that takes its time to answer.
        look += 1
        let folders = folders(), asked = look
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let found = WrappedPath.found(ways.joined, in: folders) else { return }
            await self?.show(found, from: ways.first, asked: asked)
        }
    }

    /// libghostty has `link` under the pointer, or none. It says so from
    /// inside its own work on the screen, which is read a turn later.
    func hovers(_ link: String?) {
        guard link != own else { return }
        own = link
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.target != self.own { self.target = self.own }
            self.draw()
        }
    }

    /// A press of the mouse's button: true when it is on a path broken
    /// over rows, which then opens when the button is let go
    /// (`released`), and the terminal is to hear of neither.
    func pressed(at point: NSPoint, flags: NSEvent.ModifierFlags) -> Bool {
        pressed = nil
        guard asks(flags), let cell = view?.viewportCell(at: point) else { return false }
        if let shown, shown.holds(cell) {
            pressed = shown.path
        } else if let ways = ways(at: cell) {
            // Not looked at yet, or the disk has not answered: asked now.
            pressed = WrappedPath.found(ways.joined, in: folders())?.path
        }
        return pressed != nil
    }

    /// The button was let go after a press that `pressed` took.
    func released() {
        guard let path = pressed else { return }
        pressed = nil
        clear()
        open(path)
    }

    /// Takes the lines away, and forgets where the pointer was.
    func clear() {
        guard looked != nil || shown != nil else { return }
        looked = nil
        hide()
    }

    private func hide() {
        look += 1
        shown = nil
        watch?.invalidate()
        watch = nil
        draw()
    }

    /// Whether the keys held ask for links, by libghostty's own rule:
    /// Command alone, and with Shift while the program takes the mouse.
    private func asks(_ flags: NSEvent.ModifierFlags) -> Bool {
        guard flags.contains(.command) else { return false }
        let keys = flags.intersection([.command, .shift, .option, .control])
        return keys == (state.isMouseCaptured ? [.command, .shift] : [.command])
    }

    /// The cell under `point`, when that is over the terminal.
    private func cell(at point: NSPoint) -> TerminalViewportCell? {
        guard let view, view.window != nil, !view.isHidden, view.bounds.contains(point) else { return nil }
        return view.viewportCell(at: point)
    }

    /// The ways the piece at `cell` may go with the rows around it, with
    /// the first of those rows; nil when it goes with none.
    private func ways(at cell: TerminalViewportCell) -> (joined: [WrappedPath.Joined], first: Int)? {
        guard let size = state.surfaceSize else { return nil }
        let columns = Int(size.columns), count = Int(size.rows)
        guard cell.row >= 0, cell.row < count, cell.column >= 0, cell.column < columns else { return nil }
        // A cell with nothing in it is no piece of a path, though the
        // count below would take it for the last character before it.
        // Unless libghostty has a link there: one may have a space in it.
        guard own != nil || text(cell.row, cell.column ..< cell.column + 1, of: columns).contains(where: { !$0.isWhitespace }) else { return nil }
        let line = text(cell.row, 0 ..< columns, of: columns)
        // Counted in characters: a wide one before it takes two columns.
        let character = max(text(cell.row, 0 ..< cell.column + 1, of: columns).count - 1, 0)
        let words = WrappedPath.words(in: line, at: character)
        var links = words
        // libghostty's own link first: it may have a space in it.
        if let own, !links.contains(own) { links.insert(own, at: 0) }
        // Most cells are empty or in the middle of their row, and go with
        // no other: the rows around are read for the rest only. Each read
        // waits for the terminal while output comes in.
        guard !links.isEmpty, links.count > words.count || WrappedPath.isAtAnEnd(of: line, at: character) else { return nil }
        let first = max(cell.row - WrappedPath.reach, 0), last = min(cell.row + WrappedPath.reach, count - 1)
        let rows = (first ... last).map { $0 == cell.row ? line : text($0, 0 ..< columns, of: columns) }
        let joined = WrappedPath.ways(links, rows: rows, row: cell.row - first, character: character, columns: columns)
        return joined.contains { $0.pieces.count > 1 } ? (joined, first) : nil
    }

    /// Underlines `found`, whose rows are counted from `first`, when it
    /// is the answer to the latest look: the pointer has not moved to
    /// another cell since, nor the key been let go.
    private func show(_ found: WrappedPath.Found, from first: Int, asked: Int) {
        guard asked == look, let size = state.surfaceSize else { return }
        let columns = Int(size.columns)
        let spans = found.pieces.map { piece in
            let row = piece.row + first
            let from = column(of: piece.characters.lowerBound, row: row, columns: columns)
            let to = column(of: piece.characters.upperBound - 1, row: row, columns: columns) + 1
            return Span(row: row, columns: from ..< to, text: text(row, from ..< to, of: columns))
        }
        let next = Shown(path: found.path, spans: spans)
        // The piece it was found from is under the pointer.
        guard let looked, next.holds(looked) else { return }
        shown = next
        draw()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                if let self { self.check() } else { timer.invalidate() }
            }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    /// Takes the lines away once they are under something else, or no
    /// longer asked for: the key may be let go with another app in front.
    private func check() {
        guard let shown, let size = state.surfaceSize else { return }
        let columns = Int(size.columns)
        let same = shown.spans.allSatisfy { text($0.row, $0.columns, of: columns) == $0.text }
        if !same || !asks(held()) { clear() }
    }

    /// Sets `lines` from what is shown: a line under each piece, but the
    /// one on the pointer's row when libghostty draws its own there.
    private func draw() {
        var next: [CGRect] = []
        if let shown, let size = state.surfaceSize {
            let columns = Int(size.columns)
            // Where a cell's text starts and the line it stands on.
            let start = { [state] (row: Int, column: Int) -> CGPoint? in
                let cell = row * columns + column
                let point = state.surface?.readCells(cell ... cell, columns: columns, viewport: true)?.firstBaseline
                return point.flatMap { $0.y >= 0 ? $0 : nil }
            }
            for span in shown.spans where !(own != nil && span.row == looked?.row) {
                guard let first = start(span.row, span.columns.lowerBound) else { continue }
                // A cell's width, from where the piece's last one starts.
                var width = CGFloat(size.cellWidthPixels) / (view?.window?.backingScaleFactor ?? 2)
                if span.columns.count > 1, let last = start(span.row, span.columns.upperBound - 1), last.x > first.x {
                    width = (last.x - first.x) / CGFloat(span.columns.count - 1)
                }
                let thick = max((width / 8).rounded(), 1)
                next.append(CGRect(x: first.x, y: first.y + thick, width: width * CGFloat(span.columns.count), height: thick))
            }
        }
        if next != lines { lines = next }
    }

    /// What the cells `columns` of the visible row `row` read. Read a row
    /// at a time: a read of several joins the rows the terminal wrapped.
    private func text(_ row: Int, _ columns: Range<Int>, of width: Int) -> String {
        guard !columns.isEmpty else { return "" }
        let cells = row * width + columns.lowerBound ... row * width + columns.upperBound - 1
        return state.surface?.readCells(cells, columns: width, viewport: true)?.text ?? ""
    }

    /// The column the character `index` of a row starts in. They are the
    /// same until a wide character, which takes two columns: then it is
    /// looked for by how many characters the row has up to each column.
    private func column(of index: Int, row: Int, columns: Int) -> Int {
        guard index >= 0, index < columns else { return max(min(index, columns - 1), 0) }
        if text(row, 0 ..< index + 1, of: columns).count == index + 1 { return index }
        var low = 0, high = columns - 1
        while low < high {
            let middle = (low + high) / 2
            if text(row, 0 ..< middle + 1, of: columns).count > index { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

/// Where the link under the pointer leads, in the terminal's bottom left
/// corner, as a browser has it: the address itself, whatever the link's
/// words say, with nothing in it that hides or reorders the rest.
struct LinkTarget: View {
    @Environment(\.theme) private var theme
    let links: WrappedLinks

    /// The most of an address shown: its start, where the site is.
    static let limit = 300

    /// `address` as it is shown: on one line, control and invisible
    /// characters by their picture or code (`visibleClipboardText`).
    static func shown(_ address: String) -> String {
        let text = visibleClipboardText(String(address.prefix(limit)), limit: limit)
            .replacingOccurrences(of: "\n", with: "␊").replacingOccurrences(of: "\t", with: "␉")
        return address.count > limit ? text + "…" : text
    }

    var body: some View {
        // Read here, so that only this is drawn again when it changes.
        if let target = links.target {
            Text(Self.shown(target))
                .font(.system(size: 11))
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(theme.chrome, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(theme.border, lineWidth: 1))
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .allowsHitTesting(false)
        }
    }
}

/// The lines `WrappedLinks` has under a path's pieces, over the terminal.
struct WrappedLinkLines: View {
    @Environment(\.theme) private var theme
    let links: WrappedLinks

    var body: some View {
        // Read here, so that only this is drawn again when they change.
        let lines = links.lines
        if !lines.isEmpty {
            // A color each, which is a layer with nothing to draw; a
            // `Canvas` is drawn into one as large as all of them together.
            ZStack(alignment: .topLeading) {
                ForEach(lines.indices, id: \.self) { index in
                    theme.foreground
                        .frame(width: lines[index].width, height: lines[index].height)
                        .offset(x: lines[index].minX, y: lines[index].minY)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }
}
