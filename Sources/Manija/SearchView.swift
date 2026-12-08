import AppKit
import SwiftUI

/// The search (⌘P), over the window it was opened in and in that window's
/// theme: a field, and what it finds below it, this window's first. A
/// click outside it closes it.
struct SearchOverlay: View {
    @Environment(\.theme) private var theme
    @Bindable var model: SearchModel

    private static let rowHeight: CGFloat = 32
    private static let headerHeight: CGFloat = 26
    private static let listHeight: CGFloat = 360

    var body: some View {
        GeometryReader { window in
            ZStack(alignment: .top) {
                Color.black.opacity(theme.isDark ? 0.3 : 0.12)
                    .contentShape(Rectangle())
                    .onTapGesture { model.close() }
                panel
                    .frame(width: min(560, window.size.width - 40))
                    .padding(.top, min(88, window.size.height / 8))
            }
        }
        .ignoresSafeArea()
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.dim)
                SearchField(
                    text: $model.query,
                    placeholder: "Search windows, spaces, terminals, agents and themes",
                    color: NSColor(theme.foreground),
                    placeholderColor: NSColor(theme.dim),
                    move: model.move,
                    submit: { model.open() },
                    cancel: { model.close() }
                )
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            if model.isReady {
                theme.border.frame(height: 1)
                list
            }
        }
        // The shadow is the shape's alone: drawn from the content, it would
        // be worked out again each time a result changed.
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(theme.chrome)
                .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.16), radius: 20, y: 10)
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.border, lineWidth: 1))
    }

    /// The results in their sections, in order: places in this window, places
    /// in others, then actions. Each comes with its heading, or none: other
    /// windows always have theirs, the rest only beside another section.
    private static func sections(_ results: [SearchResult]) -> [(heading: String?, results: ArraySlice<SearchResult>)] {
        let actions = results.firstIndex { $0.kind == .action } ?? results.count
        let others = results[..<actions].firstIndex { !$0.window.isCurrent } ?? actions
        let all = [("This Window", results[..<others]), ("Other Windows", results[others ..< actions]), ("Actions", results[actions...])]
            .filter { !$0.1.isEmpty }
        return all.map { heading, slice in
            (all.count > 1 || heading == "Other Windows" ? heading : nil, slice)
        }
    }

    @ViewBuilder
    private var list: some View {
        let results = model.results
        let sections = Self.sections(results)
        let headings = sections.count { $0.heading != nil }
        if results.isEmpty {
            Text(model.query.isEmpty ? "Nothing to search" : "No matches")
                .font(.system(size: 12.5))
                .foregroundStyle(theme.dim)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(sections, id: \.results.startIndex) { section in
                            if let title = section.heading { heading(title) }
                            ForEach(section.results) { row($0) }
                        }
                    }
                    .padding(6)
                }
                .frame(height: min(Self.listHeight, CGFloat(results.count) * Self.rowHeight + CGFloat(headings) * Self.headerHeight + 12))
                // Only a pick moved with the keys is scrolled to.
                .onChange(of: model.scrollTarget) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(theme.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .frame(height: Self.headerHeight, alignment: .bottom)
            .padding(.bottom, 2)
    }

    private func row(_ result: SearchResult) -> some View {
        SearchRow(result: result, selected: result.id == model.selectedID) { model.open(result) }
            .frame(height: Self.rowHeight)
            .id(result.id)
    }
}

/// One result, on one line: its icon, the title with the matched letters
/// marked, and for one in another window, that window (unless it is one).
struct SearchRow: View {
    @Environment(\.theme) private var theme
    let result: SearchResult
    let selected: Bool
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 18)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(theme.foreground)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if let shortcut = result.shortcut {
                Text(shortcut)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.dim)
            }
            if !result.window.isCurrent, !result.isWindow {
                // A window in that window's accent, as a window's own result
                // is drawn, so two windows tell apart at a glance.
                Image(systemName: "macwindow")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: result.window.accent))
                    .help(result.window.title)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(selected ? theme.selected : hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hovered = $0 }
    }

    /// A window in its accent, a space's emoji, a terminal's symbol, an
    /// agent's mark in the color of its status, or a theme's swatch.
    @ViewBuilder
    private var icon: some View {
        switch result.icon {
        case .none:
            Color.clear
        case let .window(accent):
            Image(systemName: "macwindow")
                .font(.system(size: 12))
                .foregroundStyle(Color(hex: accent))
        case let .swatch(fill, dot):
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(hex: fill))
                .strokeBorder(Color.gray.opacity(0.5), lineWidth: 1)
                .overlay(Circle().fill(Color(hex: dot)).padding(4.5))
                .frame(width: 16, height: 16)
        case let .emoji(emoji):
            Text(emoji).font(.system(size: 14))
        case let .symbol(name):
            Image(systemName: name)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.dim)
        case let .agent(agent, status):
            AgentIcon(agent: agent, size: 12)
                .foregroundStyle(status.map(theme.color(for:)) ?? theme.muted)
                .help(status.map { "\(agent.name): \($0.label)" } ?? agent.name)
        }
    }

    /// The title, its matched letters in the accent: one run per stretch.
    /// Where the accent is the text's color (the black and white and the
    /// grey themes), the letters not matched are quieter instead.
    private var title: AttributedString {
        let positions = result.match.positions
        guard !positions.isEmpty else { return AttributedString(result.title) }
        var text = AttributedString(result.title)
        let plain = theme.accentIsText
        if plain { text.foregroundColor = theme.muted }
        let characters = text.characters
        for position in positions where position < characters.count {
            let start = characters.index(characters.startIndex, offsetBy: position)
            let range = start ..< characters.index(after: start)
            text[range].foregroundColor = plain ? theme.foreground : theme.accent
            text[range].font = .system(size: 13, weight: .semibold)
        }
        return text
    }
}

/// The search's text field. An AppKit field, so that it takes the keyboard
/// as soon as it is in the window, and so that the arrows, Return and
/// Escape (and ⌃N, ⌃P) reach the search rather than moving the cursor.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let color: NSColor
    let placeholderColor: NSColor
    let move: (Int) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    private static let font = NSFont.systemFont(ofSize: 16)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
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

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if field.textColor != color { field.textColor = color }
        if field.placeholderAttributedString?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor != placeholderColor {
            field.placeholderAttributedString = NSAttributedString(
                string: placeholder, attributes: [.foregroundColor: placeholderColor, .font: Self.font]
            )
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField

        init(_ parent: SearchField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        /// Return can also end the editing outright, without coming by as a
        /// command (a typed line break does): it opens the pick all the same.
        func controlTextDidEndEditing(_ note: Notification) {
            switch note.userInfo?["NSTextMovement"] as? Int {
            case NSTextMovement.return.rawValue: parent.submit()
            case NSTextMovement.cancel.rawValue: parent.cancel()
            default: break
            }
        }

        func control(_: NSControl, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): parent.move(-8)
            case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): parent.move(8)
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default: return false
            }
            return true
        }
    }

    final class Field: NSTextField {

        /// Takes the keyboard once it is in a window, from the terminal that had it.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }

        /// The caret in the theme's text color, which the system's may not read on.
        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            if became, let editor = currentEditor() as? NSTextView, let textColor { editor.insertionPointColor = textColor }
            return became
        }
    }
}

/// The search's button, left of the palette in the title row. While Command
/// is held it shows the shortcut, as the spaces show theirs.
struct SearchButton: View {
    @Environment(\.theme) private var theme
    let store: WindowState

    var body: some View {
        IconButton(systemName: "magnifyingglass", size: 13, help: "Search Windows, Spaces, Terminals, Agents and Themes (⌘P)") {
            NSApp.sendAction(#selector(AppDelegate.toggleSearch), to: nil, from: nil)
        }
        .overlay {
            if store.shortcutHints {
                Text("⌘P")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 4)
                    .frame(height: 18)
                    .background(theme.chrome, in: RoundedRectangle(cornerRadius: 5))
                    .background(theme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                    .fixedSize()
                    .allowsHitTesting(false)
            }
        }
    }
}
