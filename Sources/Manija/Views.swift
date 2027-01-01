import GhosttyTerminal
import SwiftUI
import UniformTypeIdentifiers

/// Sets the window's colors for everything inside it, and the window as
/// where a folder's mark opens a terminal.
struct RootView: View {
    let store: WindowState

    var body: some View {
        WindowContent(store: store)
            .overlay {
                if let search = store.search { SearchOverlay(model: search) }
            }
            .environment(\.theme, ThemeColors(palette: store.palette))
            .environment(\.openTerminal, TerminalOpener(window: store))
            .environment(\.sight, store.sight)
            .preferredColorScheme(store.palette.isDark ? .dark : .light)
    }
}

private struct SightKey: EnvironmentKey {
    static let defaultValue: Sight? = nil
}

extension EnvironmentValues {
    /// Whether the window a view is in can be watched (`Sight`).
    var sight: Sight? {
        get { self[SightKey.self] }
        set { self[SightKey.self] = newValue }
    }
}

struct WindowContent: View {
    @Environment(\.theme) private var theme
    let store: WindowState

    var body: some View {
        HStack(spacing: 0) {
            if store.sidebarShown {
                Sidebar(store: store)
                    .frame(width: store.sidebarShownWidth)
                theme.border.frame(width: 1)
                    .overlay {
                        EdgeResizer(length: store.sidebarShownWidth, grows: 1,
                                    range: Theme.sidebarMinWidth ... store.sideLimit(least: Theme.sidebarMinWidth)) {
                            store.sidebarWidth = $0
                        }
                    }
                    .zIndex(1)
            }
            WorkArea(store: store)
            if store.panelShown {
                theme.border.frame(width: 1)
                    .overlay {
                        EdgeResizer(length: store.panelShownWidth, grows: -1,
                                    range: Theme.panelMinWidth ... store.sideLimit(least: Theme.panelMinWidth)) {
                            store.panelWidth = $0
                        }
                    }
                    .zIndex(1)
                RightPanel(store: store)
                    .frame(width: store.panelShownWidth)
            }
        }
        // What the sides' widths are a share of.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { store.windowWidth = $0 }
        .background(theme.canvas)
        .ignoresSafeArea()
        // Names the window in the Window menu and Mission Control.
        // A window named by hand goes by that name alone.
        .navigationTitle(store.listedTitle)
    }
}

extension View {
    /// For a bar at the top of the window, which stands in for its title
    /// bar, and for the bare room under the sidebar's list: a double click
    /// on a part of it that does nothing else zooms the window, as one on a
    /// title bar does (`MainWindow.barDoubleClicked`). A button or a tab in
    /// the bar takes its own clicks first, so this hears only of the ones
    /// on the bar itself.
    func zoomsWindow(_ store: WindowState) -> some View {
        contentShape(Rectangle()).onTapGesture(count: 2) { store.onBarDoubleClick?() }
    }
}

// MARK: - Sidebar

/// An edge dragged to move it: between a side panel and the work area, or
/// between the two sides of a split. A strip wider than the line it is on.
/// `length`: of the part it resizes, along `axis`. `grows`: 1 when dragging
/// right or down lengthens that part (the sidebar, a split's first side), -1
/// when dragging left does (the right panel).
struct EdgeResizer: View {
    var axis: Axis = .horizontal
    let length: CGFloat
    let grows: CGFloat
    let range: ClosedRange<CGFloat>
    let resize: (CGFloat) -> Void
    /// The length when the drag began.
    @State private var origin: CGFloat?

    var body: some View {
        Color.clear
            .frame(width: axis == .horizontal ? 9 : nil, height: axis == .vertical ? 9 : nil)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { (axis == .horizontal ? NSCursor.resizeLeftRight : .resizeUpDown).push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = origin ?? length
                        origin = start
                        let moved = axis == .horizontal ? drag.translation.width : drag.translation.height
                        resize(min(max(start + grows * moved, range.lowerBound), range.upperBound))
                    }
                    .onEnded { _ in origin = nil }
            )
    }
}

/// The window's title, alone on the sidebar's centre line. The title is the
/// app's name until the window is given one: by a double click on it, or
/// Rename Window in the Window menu.
struct BrandRow: View {
    @Environment(\.theme) private var theme
    let store: WindowState
    @State private var draft = ""
    @State private var hovered = false
    @FocusState private var titleFocused: Bool

    private static let font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    /// Clear of the window buttons, which end 6pt short of the inset.
    private static let side = Theme.trafficLightsInset + 12

    private func commit() {
        guard store.renamingTitle else { return }
        store.rename(draft)
        end()
    }

    private func end() {
        store.renamingTitle = false
        store.activeSpace?.activeTerminal?.state.requestFocus()
    }

    /// The centre line is the sidebar's, so the title needs as much room on
    /// its right as the window buttons take on its left. One too long for
    /// that starts after the buttons instead and runs to the edge.
    private var centered: Bool {
        let room = store.sidebarShownWidth - 2 * Self.side
        if store.renamingTitle { return room >= 96 }
        let width = (store.displayTitle as NSString).size(withAttributes: [.font: Self.font]).width
        return width + 16 <= room
    }

    var body: some View {
        Group {
            if store.renamingTitle {
                // Emptied, the window goes back to the app's name.
                TextField(AppIdentity.name, text: $draft)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(centered ? .center : .leading)
                    .font(Font(Self.font))
                    .foregroundStyle(theme.foreground)
                    .focused($titleFocused)
                    .onSubmit(commit)
                    .onExitCommand(perform: end)
                    .onChange(of: titleFocused) { _, focused in if !focused { commit() } }
                    .onAppear {
                        draft = store.title ?? ""
                        // The field takes the keyboard only once it is in the window.
                        DispatchQueue.main.async { titleFocused = true }
                    }
            } else {
                Text(store.displayTitle)
                    .font(Font(Self.font))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        // Nothing around it until the pointer is over it or it is being typed.
        .background(store.renamingTitle ? theme.raised : hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(store.renamingTitle ? theme.accent : .clear, lineWidth: 1))
        .background(GeometryReader { title in
            Color.clear.onChange(of: title.frame(in: .global), initial: true) { _, frame in store.titleFrame = frame }
        })
        .onHover { hovered = $0 }
        .help("Double-click to rename the window")
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        .padding(.leading, Self.side - 8)
        // A title too long to centre stops short of the search and the palette.
        .padding(.trailing, centered ? Self.side - 8 : 10 + 2 * ThemeButton.width + 2 + 4)
        .frame(height: Theme.brandHeight)
        .zoomsWindow(store)
        .contextMenu {
            Button("Rename Window…") { store.renamingTitle = true }
            if store.title != nil {
                Button("Use the App’s Name") { store.title = nil }
            }
        }
        // Over the Spaces row's +, and level with the icons of the tab bar and
        // the right panel, which are centred in a bar 4pt shorter than this row.
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 2) {
                SearchButton(store: store)
                ThemeButton()
            }
            .frame(height: Theme.tabBarHeight)
            .padding(.trailing, 10)
        }
    }
}

/// The palette at the end of the title row: the Theme menu, for this window.
private struct ThemeButton: View {
    static let width: CGFloat = 26
    /// Where the button is in the window, to open the menu under it.
    @State private var frame: CGRect = .zero

    var body: some View {
        IconButton(systemName: "paintpalette", size: 13, help: "Theme", action: open)
            .background(GeometryReader { button in
                Color.clear.onChange(of: button.frame(in: .global), initial: true) { _, frame in self.frame = frame }
            })
    }

    /// The menu hangs from the button's bottom-left corner. Its items act on
    /// the key window, which a click on the button has made this one.
    private func open() {
        guard let window = NSApp.currentEvent?.window ?? NSApp.keyWindow, let view = window.contentView else { return }
        // The frame is measured from the window's top; AppKit's from its bottom.
        let corner = view.convert(NSPoint(x: frame.minX, y: window.frame.height - frame.maxY - 4), from: nil)
        Palette.menu().popUp(positioning: nil, at: corner, in: view)
    }
}

struct Sidebar: View {
    @Environment(\.theme) private var theme
    let store: WindowState
    /// The terminal being dragged to another space, and the space it is over.
    @State private var draggingTerminal: TerminalSession.ID?
    @State private var terminalTarget: Space.ID?
    /// Where a space dragged in from another window would land if let go.
    @State private var arriving: SpaceSpot?
    /// How tall the list is drawn: under that, the sidebar is bare.
    @State private var listHeight: CGFloat = 0

    /// The space being dragged, to a new place in the list or to another
    /// window's. The app keeps it: the drag can end in any window.
    private var dragging: Binding<Space.ID?> {
        Binding(get: { store.app?.draggingSpace }, set: { next in
            if store.app?.draggingSpace != next { store.app?.draggingSpace = next }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            // Brand row; the window buttons sit in its left 76pt.
            BrandRow(store: store)

            HStack {
                Text("Spaces")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.dim)
                Spacer()
                IconButton(systemName: "plus", help: "New Space (⌘N)") { store.newSpace() }
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .frame(height: 31)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(store.spaces) { space in
                      // A space and its tree move as one; dragging its row
                      // over another space takes that one's place.
                      VStack(spacing: 0) {
                        SpaceRow(
                            space: space,
                            window: store,
                            // ⌘1 to ⌘9 go to the first nine.
                            number: store.spaces.firstIndex { $0.id == space.id }.flatMap { $0 < 9 ? $0 + 1 : nil },
                            active: space.id == store.activeSpaceID,
                            select: { store.select(space.id) },
                            close: { store.askToCloseSpace(space.id) }
                        )
                        .onDrag {
                            let id = space.id
                            dragging.wrappedValue = id
                            return DragItem(id, as: DragItem.space) {
                                if dragging.wrappedValue == id { dragging.wrappedValue = nil }
                            }
                        }
                        // A row per tab; a split tab is its terminals and files, joined by tree lines.
                        ForEach(space.tabs) { tab in
                            let current = space.id == store.activeSpaceID && tab.id == space.activeTabID
                            let panes = tab.panes
                            ForEach(panes) { pane in
                                let row = TreeRow(
                                    pane: pane,
                                    space: space,
                                    window: store,
                                    place: panes.count == 1 ? .alone : pane.id == panes.first?.id ? .first : pane.id == panes.last?.id ? .last : .middle,
                                    active: current && pane.id == tab.focusedID
                                )
                                .equatable()
                                .onDrop(of: [DragItem.terminal], delegate: SpaceDrop(
                                    target: space.id, store: store, dragging: dragging, arriving: $arriving,
                                    terminal: $draggingTerminal, terminalTarget: $terminalTarget, row: tab.id
                                ))
                                if pane.terminal != nil {
                                    row
                                        .opacity(draggingTerminal == pane.id ? 0.5 : 1)
                                        // Dragged onto another space, it moves there.
                                        .onDrag {
                                            let id = pane.id
                                            draggingTerminal = id
                                            return DragItem(id, as: DragItem.terminal) {
                                                if draggingTerminal == id { (draggingTerminal, terminalTarget) = (nil, nil) }
                                            }
                                        }
                                } else {
                                    row
                                }
                            }
                        }
                      }
                      .opacity(dragging.wrappedValue == space.id ? 0.5 : 1)
                      .overlay {
                          // Where a terminal let go here would land.
                          if terminalTarget == space.id {
                              RoundedRectangle(cornerRadius: 8).strokeBorder(theme.accent, lineWidth: 1.5)
                          }
                      }
                      // Where a space from another window would: above this one.
                      .overlay(alignment: .top) {
                          if arriving == .before(space.id) { ArrivalLine().offset(y: -1) }
                      }
                      .onDrop(of: [DragItem.space, DragItem.terminal], delegate: SpaceDrop(
                          target: space.id, store: store, dragging: dragging, arriving: $arriving,
                          terminal: $draggingTerminal, terminalTarget: $terminalTarget
                      ))
                    }
                }
                // Or after the last one.
                .overlay(alignment: .bottom) {
                    if arriving == .last { ArrivalLine().offset(y: 1) }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 14)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            // The room under the list is as bare as the bars at the top, and
            // a double click there zooms the window as one on them does.
            // Under the list only: beside a row, a click that misses it by a
            // little must not resize the window.
            .overlay {
                Color.clear.zoomsWindow(store).padding(.top, listHeight)
            }
            // The room under the list takes a space too: it goes last.
            .onDrop(of: [DragItem.space], delegate: SpaceListDrop(store: store, dragging: dragging, arriving: $arriving))
        }
        .background(theme.chrome)
        // A drag let go anywhere but on a space tells nobody; the
        // pointer coming back with no button down means it is over.
        .onHover { _ in
            guard NSEvent.pressedMouseButtons == 0 else { return }
            if dragging.wrappedValue != nil { dragging.wrappedValue = nil }
            if draggingTerminal != nil { (draggingTerminal, terminalTarget) = (nil, nil) }
            if arriving != nil { arriving = nil }
        }
    }
}

/// Where in a window's list a space dragged in from another window would
/// land: before one of its spaces, or after them all.
enum SpaceSpot: Equatable {
    case before(Space.ID)
    case last
}

/// The line that shows where such a space would land.
private struct ArrivalLine: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Capsule().fill(theme.accent).frame(height: 2)
    }
}

/// What a space or a terminal dragged in the sidebar carries: a type of the
/// app's own, so the drag lands only on the sidebar and not as text in a
/// terminal or another app.
final class DragItem: NSItemProvider {
    static let space = UTType(exportedAs: "dev.manija.space")
    static let terminal = UTType(exportedAs: "dev.manija.terminal")

    private var onEnd: (() -> Void)?

    /// `onEnd` runs when the drag is over, wherever it ended.
    convenience init(_ id: UUID, as type: UTType, onEnd: @escaping () -> Void) {
        self.init()
        self.onEnd = onEnd
        registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { completion in
            completion(Data(id.uuidString.utf8), nil)
            return nil
        }
    }

    /// The drag holds the item until it ends, so its release is the one
    /// sign that a drag dropped outside the sidebar is over. Released any
    /// earlier, the button is still down and nothing is done.
    deinit {
        guard let onEnd else { return }
        DispatchQueue.main.async {
            if NSEvent.pressedMouseButtons == 0 { onEnd() }
        }
    }
}

/// What a space does with a drag over it. A dragged space is reordered as
/// it passes over each other one, so the list shows where the drop will
/// land. One dragged in from another window moves only when let go, its
/// terminals with it, and until then a line shows where. A dragged terminal
/// marks the space it is over and moves into it when let go; over its own
/// space it does nothing.
struct SpaceDrop: DropDelegate {
    let target: Space.ID
    let store: WindowState
    @Binding var dragging: Space.ID?
    @Binding var arriving: SpaceSpot?
    @Binding var terminal: TerminalSession.ID?
    @Binding var terminalTarget: Space.ID?
    /// The tab whose row this is, when it is a terminal's row and not the
    /// space as a whole: a terminal of the same space dragged over it takes
    /// that tab's place.
    var row: Tab.ID?

    /// The space this drag carries. What the app holds alone is not enough:
    /// it can be left over from a drag whose end was never heard.
    private func space(in info: DropInfo) -> Space.ID? {
        info.hasItemsConforming(to: [DragItem.space]) ? dragging : nil
    }

    /// Whether the terminal being dragged is one of another space.
    private var takesTerminal: Bool {
        guard let terminal, let space = store.spaces.first(where: { $0.id == target }) else { return false }
        return !space.terminals.contains { $0.id == terminal }
    }

    func dropEntered(info: DropInfo) {
        if takesTerminal { terminalTarget = target }
        if let terminal, let row, let space = store.spaces.first(where: { $0.id == target }),
           let own = space.tabs.first(where: { $0.terminals.contains { $0.id == terminal } }), own.id != row
        {
            withAnimation(.easeInOut(duration: 0.15)) { space.moveTab(own.id, onto: row) }
        }
        guard let dragging = space(in: info), dragging != target else { return }
        if store.holds(dragging) {
            withAnimation(.easeInOut(duration: 0.15)) { store.moveSpace(dragging, onto: target) }
        } else {
            arriving = .before(target)
        }
    }

    func dropExited(info _: DropInfo) {
        if terminalTarget == target { terminalTarget = nil }
        if arriving == .before(target) { arriving = nil }
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        DropProposal(operation: terminal != nil && !takesTerminal && row == nil ? .cancel : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        if let terminal, takesTerminal {
            withAnimation(.easeInOut(duration: 0.15)) { store.moveTerminal(terminal, to: target) }
        }
        if let dragging = space(in: info) { store.takeDropped(dragging, before: target) }
        (dragging, arriving, terminal, terminalTarget) = (nil, nil, nil, nil)
        return true
    }
}

/// What the room under a window's spaces does with a space dragged over
/// it: one of its own goes last, and one from another window lands last
/// when let go.
struct SpaceListDrop: DropDelegate {
    let store: WindowState
    @Binding var dragging: Space.ID?
    @Binding var arriving: SpaceSpot?

    func dropEntered(info _: DropInfo) {
        guard let dragging else { return }
        guard store.holds(dragging) else { return arriving = .last }
        if let last = store.spaces.last, last.id != dragging {
            withAnimation(.easeInOut(duration: 0.15)) { store.moveSpace(dragging, onto: last.id) }
        }
    }

    func dropExited(info _: DropInfo) {
        if arriving == .last { arriving = nil }
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info _: DropInfo) -> Bool {
        if let dragging { store.takeDropped(dragging, before: nil) }
        (dragging, arriving) = (nil, nil)
        return true
    }
}

private extension WindowState {
    /// Whether a space is one of this window's.
    func holds(_ space: Space.ID) -> Bool {
        spaces.contains { $0.id == space }
    }

    /// Takes in a space of another window let go over this one's list. Once
    /// the drag is over: the move takes the row it is dragged by out of its
    /// window, and brings this one to the front.
    func takeDropped(_ space: Space.ID, before: Space.ID?) {
        guard !holds(space), let app else { return }
        let id = id
        DispatchQueue.main.async { app.moveSpace(space, to: id, before: before) }
    }
}

struct SpaceRow: View {
    @Environment(\.theme) private var theme
    @Bindable var space: Space
    /// The window it is in.
    let window: WindowState
    /// The number that selects it with Command, if it is one of the first nine.
    let number: Int?
    let active: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovered = false
    @State private var renaming = false
    @State private var draft = ""
    @FocusState private var nameFocused: Bool
    @State private var pickingEmoji = false

    private func rename() {
        draft = space.name
        renaming = true
        nameFocused = true
    }

    private func commit() {
        guard renaming else { return }
        renaming = false
        let name = draft.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { space.name = name }
        space.activeTerminal?.state.requestFocus()
    }

    var body: some View {
        HStack(spacing: 9) {
            Text(space.emoji)
                .font(.system(size: 14))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
                .onTapGesture { pickingEmoji = true }
                .popover(isPresented: $pickingEmoji, arrowEdge: .bottom) {
                    EmojiGrid(current: space.emoji) {
                        space.emoji = $0
                        pickingEmoji = false
                        space.activeTerminal?.state.requestFocus()
                    }
                }
                .help("Change Emoji")
            if renaming {
                TextField("Name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.foreground)
                    .focused($nameFocused)
                    .onSubmit(commit)
                    .onExitCommand { renaming = false }
                    .onChange(of: nameFocused) { _, focused in if !focused { commit() } }
            } else {
                Text(space.name)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            // Shown while Command is held. Read here and not by the list:
            // the key going down then draws these rows, not every row of
            // every space with them.
            if let shortcut = window.shortcutHints ? number : nil {
                Text("⌘\(shortcut)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 5)
                    .frame(height: 18)
                    .background(theme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
            } else if hovered {
                Button(action: { space.newTab(); select() }) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.dim)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("New Terminal in \(space.name)")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(active ? theme.selected : hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .simultaneousGesture(TapGesture(count: 2).onEnded(rename))
        .onHover { hovered = $0 }
        .contextMenu {
            Button("Rename…", action: rename)
            MoveSpaceMenu(space: space.id, window: window)
            Button("Close Space", action: close)
        }
    }
}

/// Move to, in a space's menu: a new window, or any other one open. A view
/// of its own, so that a window renamed or showing another space draws
/// this again and not every row of every sidebar.
private struct MoveSpaceMenu: View {
    let space: Space.ID
    let window: WindowState

    var body: some View {
        if let app = window.app {
            Menu("Move to") {
                // The only space of its window has a window of its own.
                Button("New Window") { app.moveSpaceToNewWindow(space) }
                    .disabled(window.spaces.count < 2)
                let others = app.windows.filter { $0.id != window.id }
                if !others.isEmpty { Divider() }
                ForEach(others) { other in
                    Button(other.listedTitle) { app.moveSpace(space, to: other.id) }
                }
            }
        }
    }
}

/// A terminal under its space. A tab's only terminal is a plain row. A split
/// tab's first terminal carries the split icon, and the rest hang from it by
/// a tree line.
///
/// It is given what it acts on, not what to do: two rows of the same pane in
/// the same place are then the same row, and the list drawn again (a tab
/// chosen, a space added) leaves it alone. A row holding closures is never
/// the same as the one before it.
struct TreeRow: View, Equatable {
    @Environment(\.theme) private var theme
    enum Place { case alone, first, middle, last }

    /// A terminal, or a file in the viewer.
    let pane: Pane
    /// The space it is in, and that space's window.
    let space: Space
    let window: WindowState
    /// Its place among its tab's terminals and files.
    let place: Place
    let active: Bool
    @State private var hovered = false

    nonisolated static func == (a: TreeRow, b: TreeRow) -> Bool {
        a.pane.terminal === b.pane.terminal && a.pane.viewer === b.pane.viewer && a.space === b.space
            && a.window === b.window && a.place == b.place && a.active == b.active
    }

    private func select() {
        space.select(pane.id)
        window.select(space.id)
    }

    private func close() { space.askToClose(pane.id) }

    var body: some View {
        HStack(spacing: 9) {
            switch place {
            case .alone:
                Image(systemName: pane.viewer == nil ? "terminal" : "doc.text")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.dim)
                    .frame(width: 13)
            case .first:
                // The split icon, with the tree line starting under it.
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.dim)
                    .frame(width: 13)
                    .frame(maxHeight: .infinity)
                    .overlay {
                        Canvas { context, size in
                            var path = Path()
                            path.move(to: CGPoint(x: 6.5, y: size.height / 2 + 8))
                            path.addLine(to: CGPoint(x: 6.5, y: size.height))
                            context.stroke(path, with: .color(theme.dim.opacity(0.6)), lineWidth: 1)
                        }
                    }
            case .middle, .last:
                // ├ or └: the line runs on to the next row unless this is the last.
                Canvas { context, size in
                    var path = Path()
                    path.move(to: CGPoint(x: 6.5, y: 0))
                    path.addLine(to: CGPoint(x: 6.5, y: place == .last ? size.height / 2 : size.height))
                    path.move(to: CGPoint(x: 6.5, y: size.height / 2))
                    path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                    context.stroke(path, with: .color(theme.dim.opacity(0.6)), lineWidth: 1)
                }
                .frame(width: 13)
            }
            Text(pane.terminal?.tabTitle ?? pane.viewer?.name ?? "")
                .font(.system(size: 13))
                .foregroundStyle(active ? theme.foreground : theme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let terminal = pane.terminal, let agent = terminal.agent, let status = terminal.agentStatus {
                AgentStatusIcon(agent: agent, status: status)
            }
        }
        .padding(.leading, 30)
        .padding(.trailing, 8)
        .frame(height: 28)
        .background(active || hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovered = $0 }
        .help(pane.viewer.map { shortPath($0.path) } ?? "")
        .contextMenu {
            Button(pane.viewer == nil ? "Close Terminal" : "Close File", action: close)
        }
    }
}

// MARK: - Work area

struct WorkArea: View {
    @Environment(\.theme) private var theme
    let store: WindowState
    /// The room for the panes once it has stopped changing: what the ones
    /// out of view are laid out in.
    @State private var settled: CGSize?

    /// How long the room is the same before the panes out of view take its
    /// size, in milliseconds.
    static let settling = 200

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                IconButton(systemName: "sidebar.left", size: 13, help: store.sidebarShown ? "Hide Sidebar (⌃⌘S)" : "Show Sidebar (⌃⌘S)") {
                    store.sidebarShown.toggle()
                }
                // Without the sidebar, the window buttons are over this bar.
                .padding(.leading, store.sidebarShown ? 8 : Theme.trafficLightsInset)
                if let space = store.activeSpace {
                    TabBar(store: store, space: space)
                } else {
                    theme.chrome.frame(height: Theme.tabBarHeight)
                }
                IconButton(systemName: "sidebar.right", size: 13, help: store.panelShown ? "Hide Right Panel (⌥⌘B)" : "Show Right Panel (⌥⌘B)") {
                    store.panelShown.toggle()
                }
                .padding(.trailing, 8)
            }
            .background(theme.chrome)
            .zoomsWindow(store)
            theme.border.frame(height: 1)

            // Every terminal of every space stays mounted, so switching
            // keeps its grid and scrollback; only the active one renders.
            // Each is placed by its tab's layout rather than nested in it, so
            // a split moves a terminal without rebuilding its view.
            GeometryReader { geometry in
                let area = CGRect(origin: .zero, size: geometry.size)
                // A window dragged by its edge changes size at every frame,
                // and a terminal given a new size lays its whole scrollback
                // out again. The tab in front has to; the rest, which
                // nobody sees, wait for the size the drag ends at.
                let rest = CGRect(origin: .zero, size: settled ?? geometry.size)
                ZStack(alignment: .topLeading) {
                    // One list of every terminal and file open in the
                    // viewer, by its own id alone: one moved to another
                    // space is still the same view.
                    let placed = store.spaces.flatMap { space in
                        space.tabs.flatMap { tab in
                            let shown = space.id == store.activeSpaceID && tab.id == space.activeTabID
                            return tab.root.frames(in: shown ? area : rest, gap: Theme.workPadding, shares: tab.shares)
                                .map { (space: space, tab: tab, spot: $0) }
                        }
                    }
                    ForEach(placed, id: \.spot.id) { space, tab, spot in
                        let shown = space.id == store.activeSpaceID && tab.id == space.activeTabID
                        let shared = tab.panes.count > 1
                        let active = spot.id == tab.focusedID
                        Group {
                            switch spot.pane {
                            case let .terminal(terminal):
                                TerminalPane(
                                    terminal: terminal,
                                    space: space,
                                    shown: shown,
                                    focused: shared && active,
                                    active: active
                                )
                                .equatable()
                            case let .viewer(viewer):
                                ViewerPane(
                                    viewer: viewer,
                                    shown: shown,
                                    focused: shared && active,
                                    active: shown && active,
                                    open: { space.openFile($0) },
                                    focus: { space.focus(viewer.id) },
                                    close: shared ? { space.close(viewer.id) } : nil
                                )
                            }
                        }
                        .frame(width: max(spot.rect.width, 1), height: max(spot.rect.height, 1))
                        .offset(x: spot.rect.minX, y: spot.rect.minY)
                        .opacity(shown ? 1 : 0)
                        .allowsHitTesting(shown)
                    }
                    if let tab = store.activeSpace?.activeTab {
                        SplitDividers(tab: tab, area: area)
                    }
                    if store.activeSpace?.activeTabID == nil {
                        EmptyState(store: store)
                    }
                }
                .task(id: geometry.size) {
                    guard settled != geometry.size else { return }
                    guard (try? await Task.sleep(for: .milliseconds(Self.settling))) != nil else { return }
                    settled = geometry.size
                }
            }
            .padding(Theme.workPadding)
        }
    }
}

/// How long something has been running. It counts the seconds for its
/// first two minutes, where they say that it has just started and is
/// moving; from then on it says the minutes and is drawn once a minute. A
/// row counting seconds has its window drawn every second for as long as
/// the work runs, which for an agent's is hours.
struct RunningTime: View {
    let since: Date

    /// How long the seconds are counted, in seconds.
    static let counted: TimeInterval = 120

    var body: some View {
        TimelineView(.periodic(from: since, by: 60)) { time in
            if time.date.timeIntervalSince(since) < Self.counted - 0.5 {
                Text(since, style: .timer)
            } else {
                Text(Self.minutes(from: since, to: time.date))
            }
        }
    }

    /// "12m", "1h 05m": the whole minutes between two times.
    static func minutes(from start: Date, to now: Date) -> String {
        // Half a second on: a time said to be a whole minute after the
        // start can come out a hair under it.
        let minutes = max(0, Int((now.timeIntervalSince(start) + 0.5) / 60))
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m"
    }
}

/// The gaps between a tab's terminals, dragged to move its dividers. Either
/// line across a stacked column moves the tab's one divider that way, so the
/// line across the other column follows.
struct SplitDividers: View {
    let tab: Tab
    let area: CGRect

    var body: some View {
        let dividers = tab.root.dividers(in: area, gap: Theme.workPadding, shares: tab.shares).filter { $0.room > 0 }
        ForEach(dividers.indices, id: \.self) { index in
            let divider = dividers[index]
            let least = min(Theme.paneMinLength, divider.room / 2)
            EdgeResizer(axis: divider.axis == .horizontal ? .horizontal : .vertical, length: divider.first, grows: 1, range: least ... divider.room - least) {
                tab.shares[divider.axis] = $0 / divider.room
            }
            .frame(width: divider.rect.width, height: divider.rect.height)
            .offset(x: divider.rect.minX, y: divider.rect.minY)
        }
    }
}

/// The tabs of the space showing. A tab is dragged along the bar to a new
/// place; the window does the dragging (`MainWindow.sendEvent`), going by
/// where each tab says it is drawn.
///
/// More tabs than fit scroll along the bar. While some are out of view, an
/// arrow shows over that end of the strip, the tabs fading under it, and a
/// press on it brings the next of them in. The tab in front is brought into
/// view when it changes.
struct TabBar: View {
    @Environment(\.theme) private var theme
    let store: WindowState
    let space: Space
    /// Which way tabs are out of view. Set only as an end is reached or
    /// left, not as the strip scrolls.
    @State private var more = TabOverflow()

    /// The tab in front, and of which space.
    private struct Front: Equatable {
        let space: Space.ID
        let tab: Tab.ID?
    }

    var body: some View {
        HStack(spacing: 3) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(space.tabs) { tab in
                            if tab.focusedPane != nil {
                                // Titled after the terminal or the file that has
                                // its keyboard.
                                TabItem(
                                    terminal: tab.focused,
                                    viewer: tab.focusedViewer,
                                    space: space,
                                    tab: tab.id,
                                    active: tab.id == space.activeTabID
                                )
                                .equatable()
                                .opacity(store.draggingTab == tab.id ? 0.6 : 1)
                                .onHover { store.onTabHover?($0) }
                                .background(GeometryReader { item in
                                    Color.clear
                                        .onChange(of: item.frame(in: .global), initial: true) { old, frame in
                                            store.tabFrames[tab.id] = frame
                                            // The tab in front grew or shrank with its title
                                            // (a new terminal's comes a moment after it): it
                                            // is kept in view. Its place alone changing is
                                            // the strip being scrolled, and it is left there.
                                            guard tab.id == space.activeTabID, old.width != frame.width, store.tabIsInStrip(old) else { return }
                                            DispatchQueue.main.async { scroll(to: store.tabScroll(showing: tab.id), in: reader, gliding: false) }
                                        }
                                        .onDisappear { store.tabFrames[tab.id] = nil }
                                })
                                .id(tab.id)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .onGeometryChange(for: TabOverflow.self) { tabs in
                        let seen = tabs.bounds(of: .scrollView)?.width ?? 0
                        let frame = tabs.frame(in: .scrollView)
                        return TabOverflow(leading: frame.minX < -1, trailing: frame.maxX > seen + 1)
                    } action: { more = $0 }
                }
                // The bar is in the title bar, which macOS counts as unsafe: a
                // scroll view there makes its content taller by the part of the bar
                // above it, and a trackpad scrolls the tabs up into that. As tall
                // as the bar and with no safe area, it has nothing to scroll.
                .ignoresSafeArea()
                .background(GeometryReader { strip in
                    Color.clear.onChange(of: strip.frame(in: .global), initial: true) { _, frame in store.tabStrip = frame }
                })
                .overlay(alignment: .leading) {
                    if more.leading { TabArrow(forward: false) { scroll(to: store.tabScroll(forward: false), in: reader) } }
                }
                .overlay(alignment: .trailing) {
                    if more.trailing { TabArrow(forward: true) { scroll(to: store.tabScroll(forward: true), in: reader) } }
                }
                .onChange(of: more, initial: true) { _, more in store.tabArrows = more }
                .onDisappear { store.tabArrows = TabOverflow() }
                .onChange(of: Front(space: space.id, tab: space.activeTabID), initial: true) { old, front in
                    guard let tab = front.tab else { return }
                    // A tab just made is not drawn yet, and neither glides in
                    // nor does another space's: a glide to a new tab is lost
                    // when its title comes and the bar is laid out again.
                    let glides = old.space == front.space && store.tabFrames[tab] != nil
                    DispatchQueue.main.async { show(tab, in: reader, gliding: glides) }
                }
            }
            IconButton(systemName: "plus", help: "New Tab (⌘T)") { space.newTab() }
        }
        .padding(.horizontal, 10)
        .frame(height: Theme.tabBarHeight)
        .background(theme.chrome)
    }

    /// Brings a tab into view once the bar is laid out with it, and keeps
    /// at it: SwiftUI drops a scroll to a tab it was only just given, about
    /// one time in two a turn of the run loop after the tab is made. So it
    /// looks again a moment later, twice at most, and only while the tab is
    /// still the one in front and still cut off.
    private func show(_ tab: Tab.ID, in reader: ScrollViewProxy, gliding: Bool, again: Int = 2) {
        guard store.activeSpaceID == space.id, space.activeTabID == tab, let place = store.tabScroll(showing: tab) else { return }
        scroll(to: place, in: reader, gliding: gliding)
        guard again > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { show(tab, in: reader, gliding: false, again: again - 1) }
    }

    private func scroll(to place: TabScroll?, in reader: ScrollViewProxy, gliding: Bool = true) {
        guard let place else { return }
        withAnimation(gliding ? .easeInOut(duration: 0.2) : nil) {
            reader.scrollTo(place.tab, anchor: place.anchor.map { UnitPoint(x: $0, y: 0.5) })
        }
    }
}

/// An arrow over an end of the tab bar's strip, there while tabs are out of
/// view that way. The tabs fade out under the stretch beside it.
struct TabArrow: View {
    @Environment(\.theme) private var theme
    let forward: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 0) {
            if forward { fade }
            Button(action: action) {
                Image(systemName: forward ? "chevron.right" : "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovered ? theme.foreground : theme.muted)
                    .frame(width: Theme.tabArrowWidth, height: 26)
                    .background(hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .frame(maxHeight: .infinity)
                    .background(theme.chrome)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help(forward ? "More Tabs to the Right" : "More Tabs to the Left")
            if !forward { fade }
        }
    }

    /// From the bar's color beside the arrow to nothing: a tab under it is
    /// still pressed and dragged.
    private var fade: some View {
        LinearGradient(
            colors: [theme.chrome.opacity(0), theme.chrome],
            startPoint: forward ? .leading : .trailing, endPoint: forward ? .trailing : .leading
        )
        .frame(width: Theme.tabArrowFade)
        .allowsHitTesting(false)
    }
}

/// One tab of the bar. Given its space and its tab, not what to do with
/// them, so that the same tab is the same view (`TreeRow`).
struct TabItem: View, Equatable {
    @Environment(\.theme) private var theme
    let terminal: TerminalSession?
    /// The file that has its tab's keyboard, when no terminal has.
    var viewer: FileViewer?
    let space: Space
    let tab: Tab.ID
    let active: Bool
    @State private var hovered = false

    nonisolated static func == (a: TabItem, b: TabItem) -> Bool {
        a.terminal === b.terminal && a.viewer === b.viewer && a.space === b.space && a.tab == b.tab && a.active == b.active
    }

    private func select() { space.selectTab(tab) }
    private func close() { space.askToCloseTab(tab) }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: viewer == nil ? "terminal" : "doc.text")
                .font(.system(size: 11))
                .foregroundStyle(theme.muted)
            Text(terminal?.tabTitle ?? viewer?.name ?? "")
                .font(.system(size: 12.8))
                .foregroundStyle(active ? theme.foreground : theme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 170)
                .fixedSize()
            if active {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(theme.dim)
                        .frame(width: 12, height: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Tab")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 29)
        .background(active ? theme.raised : hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(active ? theme.border : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovered = $0 }
        .help(viewer.map { shortPath($0.path) } ?? "")
    }
}

/// A terminal framed as Herdr frames a pane: a rounded card with a header.
///
/// Every terminal of the window is one of these, drawn or not, and the list
/// of them is made again at every tab chosen and every split moved. Given
/// its space and not what to do in it, one that has not changed is the same
/// view, and neither it nor the terminal under it is looked at again.
struct TerminalPane: View, Equatable {
    @Environment(\.theme) private var theme
    let terminal: TerminalSession
    /// The space it is in.
    let space: Space
    let shown: Bool
    /// One of several in its tab, and the one with the keyboard.
    let focused: Bool
    /// The one its tab gives the keyboard to.
    let active: Bool

    nonisolated static func == (a: TerminalPane, b: TerminalPane) -> Bool {
        a.terminal === b.terminal && a.space === b.space && a.shown == b.shown && a.focused == b.focused && a.active == b.active
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(terminal: terminal, close: { space.askToClose(terminal.id) })
            theme.border.frame(height: 1)
            TerminalSurfaceView(context: terminal.state)
                .overlay { WrappedLinkLines(links: terminal.links) }
                .overlay { LinkTarget(links: terminal.links) }
                .overlay(alignment: .topTrailing) {
                    if terminal.find.shown { FindBar(find: terminal.find).padding(8) }
                }
        }
        .background(theme.background)
        .clipShape(RoundedRectangle(cornerRadius: Theme.paneRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.paneRadius).strokeBorder(focused ? theme.accent : theme.border, lineWidth: 1))
        .onChange(of: shown, initial: true) { _, shown in
            terminal.setShown(shown, focus: active)
        }
    }
}

struct PaneHeader: View {
    @Environment(\.theme) private var theme
    let terminal: TerminalSession
    let close: () -> Void
    @State private var hovered = false

    private var folder: String {
        terminal.headerFolder.map { shortPath($0) } ?? ""
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.system(size: 11))
                .foregroundStyle(theme.dim)
            Text("shell")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.foreground)
            Text(folder)
                .font(.system(size: 12))
                .foregroundStyle(theme.dim)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
            if hovered {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.dim)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Theme.paneHeaderHeight)
        .background(theme.background)
        .onHover { hovered = $0 }
    }
}

struct EmptyState: View {
    @Environment(\.theme) private var theme
    let store: WindowState

    var body: some View {
        VStack(spacing: 12) {
            Text(store.activeSpace == nil ? "No space open" : "No terminals open")
                .font(.system(size: 13))
                .foregroundStyle(theme.muted)
            Button(store.activeSpace == nil ? "New Space  ⌘N" : "New Tab  ⌘T") {
                if let space = store.activeSpace { space.newTab() } else { store.newSpace() }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(theme.foreground)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(theme.raised, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Right panel

/// The panel on the right of a window, shown and hidden from the tab bar.
/// Its tabs are views over the window: its agents, and its other programs.
struct RightPanel: View {
    @Environment(\.theme) private var theme
    let store: WindowState
    @AppStorage(Settings.usageShownKey) private var usageShown = true
    @AppStorage(Settings.usageInEveryTabKey) private var usageInEveryTab = false

    var body: some View {
        let terminals = store.spaces.flatMap(\.terminals)
        // Counted once: the bar is laid out five times to see which fits.
        let agents = terminals.filter { $0.agent != nil }.count
        let processes = terminals.filter { $0.process != nil }.count
        VStack(spacing: 0) {
            // Every tab with its name when they fit; narrower, the tabs give
            // up their names from the right (Git first), down to icons alone.
            let tabs = PanelTab.allCases
            ViewThatFits(in: .horizontal) {
                ForEach(0 ... tabs.count, id: \.self) { iconsOnly in
                    HStack(spacing: 3) {
                        ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                            PanelTabItem(
                                tab: tab,
                                count: tab == .agents ? agents : tab == .processes ? processes : 0,
                                active: tab == store.panelTab,
                                compact: index >= tabs.count - iconsOnly,
                                select: { store.panelTab = tab }
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .frame(height: Theme.tabBarHeight)
            .clipped()
            .zoomsWindow(store)
            theme.border.frame(height: 1)
            switch store.panelTab {
            case .agents: AgentList(store: store)
            case .processes: ProcessList(store: store)
            case .outputs: OutputsPanel(store: store)
            case .git: GitPanel(store: store)
            }
            // Under the tab, not in it: it stays put when the tab changes.
            // Off in Settings, the card is not there and nothing is read.
            let accounts = terminals.filter { $0.agent != nil }.compactMap(\.agentAccount).reduce(into: [AgentAccount]()) {
                if !$0.contains($1) { $0.append($1) }
            }
            if usageShown, usageInEveryTab || store.panelTab == .agents, !accounts.isEmpty {
                UsageCard(window: store.id, accounts: accounts)
            }
        }
        .background(theme.chrome)
    }
}

struct PanelTabItem: View {
    @Environment(\.theme) private var theme
    let tab: PanelTab
    let count: Int
    let active: Bool
    /// The icon, and the count, without the name: when the panel is too
    /// narrow for every tab's name.
    var compact = false
    let select: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: tab.symbol)
                .font(.system(size: 11))
                .foregroundStyle(compact && active ? theme.foreground : theme.muted)
            if !compact {
                Text(tab.title)
                    .font(.system(size: 12.8))
                    .foregroundStyle(active ? theme.foreground : theme.muted)
                    .lineLimit(1)
            }
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(theme.dim)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 29)
        .background(active ? theme.raised : hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(active ? theme.border : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovered = $0 }
        .help(compact ? tab.title : "")
    }
}

/// What a panel tab shows when it has nothing to list.
struct PanelEmpty: View {
    @Environment(\.theme) private var theme
    let symbol: String
    let title: String
    let hint: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(theme.dim)
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.muted)
            Text(hint)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.dim)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Every program running in the window's terminals that is not an agent
/// and not a shell waiting at its prompt, space by space.
struct ProcessList: View {
    let store: WindowState

    var body: some View {
        let entries = store.spaces.flatMap { space in
            space.terminals.compactMap { terminal in terminal.process.map { (space: space, terminal: terminal, process: $0) } }
        }
        if entries.isEmpty {
            PanelEmpty(symbol: "gearshape", title: "Nothing running",
                       hint: "A command running in a terminal of this window shows up here until it ends.")
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(entries, id: \.terminal.id) { entry in
                        ProcessRow(
                            space: entry.space,
                            process: entry.process,
                            terminal: entry.terminal,
                            active: entry.space.id == store.activeSpaceID && entry.terminal.id == entry.space.panelTerminal?.id,
                            select: {
                                entry.space.select(entry.terminal.id)
                                store.select(entry.space.id)
                            }
                        )
                    }
                }
                .padding(8)
            }
        }
    }
}

/// One running program: its name and how long it has run, its command
/// line, where it runs, and the space it is in. A click goes to its terminal.
struct ProcessRow: View {
    @Environment(\.theme) private var theme
    let space: Space
    let process: RunningProcess
    let terminal: TerminalSession
    let active: Bool
    let select: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "gearshape")
                .font(.system(size: 11))
                .foregroundStyle(theme.dim)
                .frame(width: 13, height: 13)
                .padding(.top, 2)
            // Spaced as an agent's row is.
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Text(process.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let started = process.started {
                        RunningTime(since: started)
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(theme.dim)
                            .lineLimit(1)
                    }
                }
                Text(process.command)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                // Selectable to be copied, as an agent's path is.
                SelectableLabel(text: shortPath(terminal.cwd), color: theme.muted, click: select)
                Text("\(space.emoji) \(space.name)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.dim)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(active ? theme.selected : hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovered = $0 }
        .help("\(process.fullCommand)\npid \(process.pid)")
    }
}

/// Every terminal in the window that is running an agent, the ones that
/// need the person first, each with its sub-agents under it.
struct AgentList: View {
    let store: WindowState
    /// The order on show. It follows the agents' statuses, but not while the
    /// pointer is over the list: a row must not move from under a click.
    @State private var order: [TerminalSession.ID] = []
    @State private var hovered = false

    var body: some View {
        let entries = store.spaces.flatMap { space in
            space.terminals.filter { $0.agent != nil }.map { (space: space, terminal: $0) }
        }
        // By what each needs, and within that the one whose status changed
        // last first: an agent moves when something happened to it, and the
        // ones nothing happened to keep their places.
        let ranked = entries.enumerated()
            .sorted {
                let (a, b) = ($0.element.terminal, $1.element.terminal)
                return (a.agentStatus.rank, b.statusSince, $0.offset) < (b.agentStatus.rank, a.statusSince, $1.offset)
            }
            .map(\.element.terminal.id)
        // One that has just started goes last until the list is sorted again.
        let places = Dictionary(order.enumerated().map { ($0.element, $0.offset) }) { first, _ in first }
        let place = { (id: TerminalSession.ID) in places[id] ?? Int.max }
        let shown = entries.enumerated()
            .sorted { (place($0.element.terminal.id), $0.offset) < (place($1.element.terminal.id), $1.offset) }
            .map(\.element)
        list(entries: entries, shown: shown, ranked: ranked)
    }

    @ViewBuilder
    private func list(
        entries: [(space: Space, terminal: TerminalSession)], shown: [(space: Space, terminal: TerminalSession)],
        ranked: [TerminalSession.ID]
    ) -> some View {
        Group {
            if entries.isEmpty {
                PanelEmpty(symbol: "sparkles", title: "No agents running",
                           hint: "Start one in a terminal of this window and it shows up here.")
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(shown, id: \.terminal.id) { entry in
                            let go = {
                                entry.space.select(entry.terminal.id)
                                store.select(entry.space.id)
                            }
                            VStack(spacing: 2) {
                                AgentRow(
                                    space: entry.space,
                                    terminal: entry.terminal,
                                    active: entry.space.id == store.activeSpaceID && entry.terminal.id == entry.space.panelTerminal?.id,
                                    select: {
                                        go()
                                        entry.terminal.show(nil)
                                    }
                                )
                                ForEach(entry.terminal.subAgents) { subAgent in
                                    SubAgentRow(subAgent: subAgent, canShow: entry.terminal.agent.map(SubAgentSpec.canShow) == true) {
                                        go()
                                        entry.terminal.show(subAgent)
                                    }
                                }
                                ForEach(entry.terminal.backgroundTasks) { task in
                                    BackgroundRow(task: task) {
                                        go()
                                        entry.terminal.show(nil)
                                    }
                                }
                            }
                        }
                    }
                    .padding(8)
                }
            }
        }
        .onHover { over in
            hovered = over
            if !over { sort(ranked) }
        }
        .onChange(of: ranked, initial: true) { if !hovered { sort(ranked) } }
    }

    private func sort(_ ranked: [TerminalSession.ID]) {
        guard ranked != order else { return }
        withAnimation(.snappy(duration: 0.25)) { order = ranked }
    }
}

private extension Optional where Wrapped == AgentStatus {
    /// How soon the person is wanted: a failure, a question, a finished
    /// turn to read, and only then the ones that need nothing.
    var rank: Int {
        switch self {
        case .error: 0
        case .waiting: 1
        case .done: 2
        case .working: 3
        case .background: 4
        case .idle, nil: 5
        }
    }
}

/// One line of text that can be selected to be copied, cut at its head when
/// it does not fit, and that a plain click goes through. SwiftUI's own
/// `.textSelection` keeps every click it gets, so a click on an agent's path
/// stopped picking its row. A text view tracks a press to its end inside
/// `mouseDown`: one that selected nothing was a click, which gives keyboard
/// focus back to whatever had it and calls `click`. A drag, a double click
/// (a word) or a triple click (all of it) selects, for ⌘C, until focus moves on.
struct SelectableLabel: NSViewRepresentable {
    let text: String
    var size: CGFloat = 11.5
    let color: Color
    let click: () -> Void

    private var font: NSFont { .systemFont(ofSize: size) }

    func makeNSView(context: Context) -> Label {
        // TextKit 1, whose text container cuts a line at its head.
        let label = Label(usingTextLayoutManager: false)
        label.isEditable = false
        label.isSelectable = true
        label.isRichText = false
        label.drawsBackground = false
        label.textContainerInset = .zero
        label.isHorizontallyResizable = false
        label.isVerticallyResizable = false
        if let container = label.textContainer {
            container.lineFragmentPadding = 0
            container.maximumNumberOfLines = 1
            container.lineBreakMode = .byTruncatingHead
            container.widthTracksTextView = true
        }
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    func updateNSView(_ label: Label, context: Context) {
        if label.string != text { label.string = text }
        if label.font != font { label.font = font }
        let color = NSColor(color)
        if label.textColor != color { label.textColor = color }
        label.click = click
    }

    /// As wide as its text, or as the room it is offered when that is less.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView label: Label, context: Context) -> CGSize? {
        let size = Self.measure(text, size: size)
        return CGSize(width: min(proposal.width ?? size.width, size.width), height: size.height)
    }

    private struct Measured: Hashable {
        let text: String
        let size: CGFloat
    }

    /// What each text measured: SwiftUI asks again on every layout of the
    /// panel, which an agent's title changing brings about many times a
    /// second, and the same few paths come back each time.
    @MainActor private static var measured: [Measured: CGSize] = [:]

    @MainActor private static func measure(_ text: String, size: CGFloat) -> CGSize {
        let key = Measured(text: text, size: size)
        if let known = measured[key] { return known }
        let font = NSFont.systemFont(ofSize: size)
        let measuredSize = CGSize(
            width: ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1,
            height: ceil(NSLayoutManager().defaultLineHeight(for: font))
        )
        if measured.count > 512 { measured.removeAll() }
        measured[key] = measuredSize
        return measuredSize
    }

    final class Label: NSTextView {
        var click: () -> Void = {}

        override func mouseDown(with event: NSEvent) {
            let before = window?.firstResponder
            // Back once the button is up, with whatever the press selected.
            super.mouseDown(with: event)
            guard selectedRange().length == 0 else { return }
            if let before, before !== self { window?.makeFirstResponder(before) }
            click()
        }

        /// A selection left behind would stay drawn after focus has gone.
        override func resignFirstResponder() -> Bool {
            setSelectedRange(NSRange(location: 0, length: 0))
            return super.resignFirstResponder()
        }
    }
}

/// One sub-agent, under the agent that started it: what it was asked to
/// do, its kind and how long it has run. A click has that agent show it, or
/// for an agent that cannot, shows that agent's terminal.
struct SubAgentRow: View {
    @Environment(\.theme) private var theme
    let subAgent: SubAgent
    let canShow: Bool
    let select: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(theme.dim)
                .frame(width: 13, height: 13)
            VStack(alignment: .leading, spacing: 2) {
                Text(subAgent.title)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                Text(subAgent.kind)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            RunningTime(since: subAgent.started)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(theme.dim)
                .lineLimit(1)
        }
        .padding(.leading, 31)
        .padding(.trailing, 9)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovered = $0 }
        .help("\(subAgent.title)\n\(subAgent.kind) sub-agent · click to show \(canShow ? "it in the terminal" : "its agent's terminal")")
    }
}

/// Something an agent left running, under it in the Agents tab: what it
/// called it, else its command; whether it is a monitor or a background
/// command; and how long it has run. A click goes to the agent's terminal.
struct BackgroundRow: View {
    @Environment(\.theme) private var theme
    let task: BackgroundTask
    let select: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: task.kind == .monitor ? "dot.radiowaves.left.and.right" : "terminal")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(theme.dim)
                .frame(width: 13, height: 13)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                Text(task.kindLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            RunningTime(since: task.started)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(theme.dim)
                .lineLimit(1)
        }
        .padding(.leading, 31)
        .padding(.trailing, 9)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovered = $0 }
        .help(task.tip)
    }
}
