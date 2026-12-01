import GhosttyTerminal
import SwiftUI
import UniformTypeIdentifiers

/// Sets the window's colors for everything inside it.
struct RootView: View {
    let store: WindowState

    var body: some View {
        WindowContent(store: store)
            .environment(\.theme, ThemeColors(palette: store.palette))
            .preferredColorScheme(store.palette.isDark ? .dark : .light)
    }
}

struct WindowContent: View {
    @Environment(\.theme) private var theme
    let store: WindowState

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(store: store)
                .frame(width: store.sidebarWidth)
            theme.border.frame(width: 1)
                .overlay { SidebarResizer(store: store) }
                .zIndex(1)
            WorkArea(store: store)
        }
        .background(theme.canvas)
        .ignoresSafeArea()
        // Names the window in the Window menu and Mission Control.
        .navigationTitle(store.activeWorkspace.map { "\($0.name) — Manija" } ?? "Manija")
    }
}

// MARK: - Sidebar

/// The sidebar's right edge: a strip wider than the 1pt line, dragged to resize.
struct SidebarResizer: View {
    @Environment(\.theme) private var theme
    let store: WindowState
    /// The width when the drag began.
    @State private var origin: CGFloat?

    var body: some View {
        Color.clear
            .frame(width: 9)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = origin ?? store.sidebarWidth
                        origin = start
                        store.sidebarWidth = min(max(start + drag.translation.width, Theme.sidebarMinWidth), Theme.sidebarMaxWidth)
                    }
                    .onEnded { _ in origin = nil }
            )
    }
}

struct Sidebar: View {
    @Environment(\.theme) private var theme
    let store: WindowState
    /// The workspace being dragged to a new place in the list.
    @State private var dragging: Workspace.ID?

    var body: some View {
        VStack(spacing: 0) {
            // Brand row; the window buttons sit in its left 76pt.
            HStack(spacing: 8) {
                if let logo = Theme.logo {
                    Image(nsImage: logo)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 20, height: 20)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                Text("Manija")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.foreground)
                Spacer()
            }
            .padding(.leading, Theme.trafficLightsInset)
            .padding(.trailing, 10)
            .frame(height: Theme.brandHeight)

            HStack {
                Text("Workspaces")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.dim)
                Spacer()
                IconButton(systemName: "plus", help: "New Workspace (⌘N)") { store.newWorkspace() }
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .frame(height: 31)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(store.workspaces) { workspace in
                      // A workspace and its tree move as one; dragging its row
                      // over another workspace takes that one's place.
                      VStack(spacing: 0) {
                        WorkspaceRow(
                            workspace: workspace,
                            active: workspace.id == store.activeWorkspaceID,
                            select: { store.select(workspace.id) },
                            close: { store.askToCloseWorkspace(workspace.id) }
                        )
                        .onDrag {
                            let id = workspace.id
                            dragging = id
                            return WorkspaceDragItem(id) { if dragging == id { dragging = nil } }
                        }
                        // A row per tab; a split tab is its terminals, joined by tree lines.
                        ForEach(workspace.tabs) { tab in
                            let current = workspace.id == store.activeWorkspaceID && tab.id == workspace.activeTabID
                            let terminals = tab.terminals
                            ForEach(terminals) { terminal in
                                TreeRow(
                                    terminal: terminal,
                                    state: terminal.state,
                                    branch: terminals.count == 1 ? nil : terminal.id == terminals.last?.id ? .last : .middle,
                                    active: current && terminal.id == tab.focusedID,
                                    select: {
                                        workspace.select(terminal.id)
                                        store.select(workspace.id)
                                    },
                                    close: { workspace.askToClose(terminal.id) }
                                )
                            }
                        }
                      }
                      .opacity(dragging == workspace.id ? 0.5 : 1)
                      .onDrop(of: [WorkspaceDragItem.type], delegate: WorkspaceDrop(target: workspace.id, store: store, dragging: $dragging))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 14)
            }
        }
        .background(theme.chrome)
        // A drag let go anywhere but on a workspace tells nobody; the
        // pointer coming back with no button down means it is over.
        .onHover { _ in
            if dragging != nil, NSEvent.pressedMouseButtons == 0 { dragging = nil }
        }
    }
}

/// What a dragged workspace carries: a type of the app's own, so the drag
/// lands only on the sidebar and not as text in a terminal or another app.
final class WorkspaceDragItem: NSItemProvider {
    static let type = UTType(exportedAs: "dev.manija.workspace")

    private var onEnd: (() -> Void)?

    /// `onEnd` runs when the drag is over, wherever it ended.
    convenience init(_ id: Workspace.ID, onEnd: @escaping () -> Void) {
        self.init()
        self.onEnd = onEnd
        registerDataRepresentation(forTypeIdentifier: Self.type.identifier, visibility: .ownProcess) { completion in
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

/// Reorders as the drag passes over each workspace, so the list shows where
/// the drop will land.
struct WorkspaceDrop: DropDelegate {
    let target: Workspace.ID
    let store: WindowState
    @Binding var dragging: Workspace.ID?

    func dropEntered(info _: DropInfo) {
        guard let dragging, dragging != target else { return }
        withAnimation(.easeInOut(duration: 0.15)) { store.moveWorkspace(dragging, onto: target) }
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info _: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

struct WorkspaceRow: View {
    @Environment(\.theme) private var theme
    @Bindable var workspace: Workspace
    let active: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovered = false
    @State private var renaming = false
    @State private var draft = ""
    @FocusState private var nameFocused: Bool
    @State private var pickingEmoji = false

    private func rename() {
        draft = workspace.name
        renaming = true
        nameFocused = true
    }

    private func commit() {
        guard renaming else { return }
        renaming = false
        let name = draft.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { workspace.name = name }
        workspace.activeTerminal?.state.requestFocus()
    }

    var body: some View {
        HStack(spacing: 9) {
            Text(workspace.emoji)
                .font(.system(size: 14))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
                .onTapGesture { pickingEmoji = true }
                .popover(isPresented: $pickingEmoji, arrowEdge: .bottom) {
                    EmojiGrid(current: workspace.emoji) {
                        workspace.emoji = $0
                        pickingEmoji = false
                        workspace.activeTerminal?.state.requestFocus()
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
                Text(workspace.name)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if hovered {
                Button(action: { workspace.newTab(); select() }) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.dim)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("New Terminal in \(workspace.name)")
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
            Button("Close Workspace", action: close)
        }
    }
}

/// A terminal under its workspace. A tab's only terminal is a plain row;
/// the terminals of a split tab are joined by a tree line down their left.
struct TreeRow: View {
    @Environment(\.theme) private var theme
    enum Branch { case middle, last }

    let terminal: TerminalSession
    @ObservedObject var state: TerminalViewState
    /// Its place among a split tab's terminals; nil for a tab's only one.
    let branch: Branch?
    let active: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 9) {
            if let branch {
                // ├ or └: the line runs on to the next row unless this is the last.
                Canvas { context, size in
                    var path = Path()
                    path.move(to: CGPoint(x: 6.5, y: 0))
                    path.addLine(to: CGPoint(x: 6.5, y: branch == .last ? size.height / 2 : size.height))
                    path.move(to: CGPoint(x: 6.5, y: size.height / 2))
                    path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                    context.stroke(path, with: .color(theme.dim.opacity(0.6)), lineWidth: 1)
                }
                .frame(width: 13)
            } else {
                Image(systemName: "terminal")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.dim)
                    .frame(width: 13)
            }
            Text(state.title.isEmpty ? "Terminal" : state.title)
                .font(.system(size: 13))
                .foregroundStyle(active ? theme.foreground : theme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let agent = terminal.agent, let status = terminal.agentStatus {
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
        .contextMenu {
            Button("Close Terminal", action: close)
        }
    }
}

// MARK: - Work area

struct WorkArea: View {
    @Environment(\.theme) private var theme
    let store: WindowState

    var body: some View {
        VStack(spacing: 0) {
            if let workspace = store.activeWorkspace {
                TabBar(workspace: workspace)
            } else {
                theme.chrome.frame(height: Theme.tabBarHeight)
            }
            theme.border.frame(height: 1)

            // Every terminal of every workspace stays mounted, so switching
            // keeps its grid and scrollback; only the active one renders.
            // Each is placed by its tab's layout rather than nested in it, so
            // a split moves a terminal without rebuilding its view.
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    ForEach(store.workspaces) { workspace in
                        ForEach(workspace.tabs) { tab in
                            let shown = workspace.id == store.activeWorkspaceID && tab.id == workspace.activeTabID
                            let split = tab.terminals.count > 1
                            ForEach(tab.root.frames(in: CGRect(origin: .zero, size: geometry.size), gap: Theme.workPadding)) { pane in
                                TerminalPane(
                                    terminal: pane.terminal,
                                    shown: shown,
                                    focused: split && pane.id == tab.focusedID,
                                    active: pane.id == tab.focusedID,
                                    close: { workspace.askToClose(pane.id) }
                                )
                                .frame(width: max(pane.rect.width, 1), height: max(pane.rect.height, 1))
                                .offset(x: pane.rect.minX, y: pane.rect.minY)
                                .opacity(shown ? 1 : 0)
                                .allowsHitTesting(shown)
                            }
                        }
                    }
                    if store.activeWorkspace?.activeTerminal == nil {
                        EmptyState(store: store)
                    }
                }
            }
            .padding(Theme.workPadding)
        }
    }
}

struct TabBar: View {
    @Environment(\.theme) private var theme
    let workspace: Workspace

    var body: some View {
        HStack(spacing: 3) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(workspace.tabs) { tab in
                        if let terminal = tab.focused {
                            // Titled after the terminal that has its keyboard.
                            TabItem(
                                state: terminal.state,
                                active: tab.id == workspace.activeTabID,
                                select: { workspace.selectTab(tab.id) },
                                close: { workspace.askToCloseTab(tab.id) }
                            )
                        }
                    }
                }
            }
            IconButton(systemName: "plus", help: "New Tab (⌘T)") { workspace.newTab() }
        }
        .padding(.horizontal, 10)
        .frame(height: Theme.tabBarHeight)
        .background(theme.chrome)
    }
}

struct TabItem: View {
    @Environment(\.theme) private var theme
    @ObservedObject var state: TerminalViewState
    let active: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "terminal")
                .font(.system(size: 11))
                .foregroundStyle(theme.muted)
            Text(state.title.isEmpty ? "Terminal" : state.title)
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
    }
}

/// A terminal framed as Herdr frames a pane: a rounded card with a header.
struct TerminalPane: View {
    @Environment(\.theme) private var theme
    let terminal: TerminalSession
    let shown: Bool
    /// One of several in its tab, and the one with the keyboard.
    let focused: Bool
    /// The one its tab gives the keyboard to.
    let active: Bool
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(state: terminal.state, close: close)
            theme.border.frame(height: 1)
            TerminalSurfaceView(context: terminal.state)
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
    @ObservedObject var state: TerminalViewState
    let close: () -> Void
    @State private var hovered = false

    private var folder: String {
        guard let cwd = state.workingDirectory ?? state.configuration.workingDirectory else { return "" }
        let home = NSHomeDirectory()
        return cwd == home ? "~" : cwd.hasPrefix(home + "/") ? "~" + cwd.dropFirst(home.count) : cwd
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
            Text(store.activeWorkspace == nil ? "No workspace open" : "No terminals open")
                .font(.system(size: 13))
                .foregroundStyle(theme.muted)
            Button(store.activeWorkspace == nil ? "New Workspace  ⌘N" : "New Tab  ⌘T") {
                if let workspace = store.activeWorkspace { workspace.newTab() } else { store.newWorkspace() }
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
