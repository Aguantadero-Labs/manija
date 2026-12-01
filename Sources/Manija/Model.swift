import AppKit
import Combine
import GhosttyKit
import GhosttyTerminal
import Observation

/// The terminal's view. libghostty binds keys of its own (⌘T, ⌘D, ⌘N…) and
/// would take them first; the app's menu gets the first look instead.
final class TerminalHostView: TerminalView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// One terminal: a libghostty surface running the user's shell.
@MainActor
@Observable
final class TerminalSession: Identifiable {
    let id = UUID()
    @ObservationIgnored let state: TerminalViewState

    /// The coding agent running in it, and what that agent is doing.
    private(set) var agent: Agent?
    private(set) var agentStatus: AgentStatus?
    /// What the screen said last time, kept until it says it twice.
    @ObservationIgnored private var pendingStatus: AgentStatus?
    /// Keeps its tab's focus in step with the keyboard; set by the workspace.
    @ObservationIgnored var focusObserver: AnyCancellable?

    /// Its AppKit view, once SwiftUI has made it.
    @ObservationIgnored private weak var hostView: TerminalHostView?
    /// Whether its tab is the one on screen.
    @ObservationIgnored private var shown = true

    init(folder: String, controller: TerminalController) {
        state = TerminalViewState(controller: controller)
        state.configuration = TerminalSurfaceOptions(
            backend: .exec,
            workingDirectory: folder
        )
        state.makePlatformView = { [weak self] in
            let view = TerminalHostView(frame: .zero)
            view.isHidden = self?.shown == false
            self?.hostView = view
            return view
        }
        // An unsafe paste and a program writing the clipboard ask first.
        state.onClipboardConfirmationRequest = { [weak self] request in
            confirmClipboard(request, on: self?.hostView?.window)
        }
    }

    /// Shows or hides it as its tab comes and goes. Every terminal stays
    /// mounted, stacked over the others; AppKit must not see the ones out of
    /// view, or the topmost takes the drops and pointer meant for the one
    /// showing. Its shell and screen are untouched. `focus`: it is the one
    /// that should have the keyboard once shown.
    func setShown(_ shown: Bool, focus: Bool) {
        self.shown = shown
        state.isSurfaceVisible = shown
        if let view = hostView {
            // Hiding the first responder has AppKit hand the keyboard to
            // whichever view is next; give it up first instead.
            if !shown, view.window?.firstResponder === view { view.window?.makeFirstResponder(nil) }
            view.isHidden = !shown
        }
        if shown, focus { state.requestFocus() }
    }

    /// libghostty's own handle. The Swift wrapper keeps it private and has
    /// no call for what is asked of it below, so it is read by reflection.
    private var rawSurface: ghostty_surface_t? {
        guard let surface = state.surface else { return nil }
        return Mirror(reflecting: surface).children.first { $0.label == "surface" }?.value as? ghostty_surface_t
    }

    /// The program running in it, if the shell is not just waiting at its
    /// prompt (which its shell integration reports); "" when it has no name.
    var runningProgram: String? {
        guard let raw = rawSurface, ghostty_surface_needs_confirm_quit(raw) else { return nil }
        var name = [CChar](repeating: 0, count: 256)
        let pid = Int32(truncatingIfNeeded: ghostty_surface_foreground_pid(raw))
        guard pid > 0, proc_name(pid, &name, UInt32(name.count)) > 0 else { return "" }
        return String(cString: name)
    }

    /// The visible screen, as text.
    private func screenText(_ raw: ghostty_surface_t) -> String {
        let corner = { (coord: ghostty_point_coord_e) in ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: coord, x: 0, y: 0) }
        let all = ghostty_selection_s(top_left: corner(GHOSTTY_POINT_COORD_TOP_LEFT), bottom_right: corner(GHOSTTY_POINT_COORD_BOTTOM_RIGHT), rectangle: false)
        var text = ghostty_text_s()
        guard ghostty_surface_read_text(raw, all, &text) else { return "" }
        defer { ghostty_surface_free_text(raw, &text) }
        guard let bytes = text.text else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: bytes, count: Int(text.text_len)), as: UTF8.self)
    }

    /// Looks at which program has the terminal and, if it is an agent, at
    /// its screen. Called on a timer. `seen`: the person has it in front of them.
    func refreshAgent(seen: Bool) {
        guard let raw = rawSurface else { return }
        let pid = pid_t(truncatingIfNeeded: ghostty_surface_foreground_pid(raw))
        let agent = pid > 0 ? Agent.identify(pid: pid) : nil
        if agent != self.agent { self.agent = agent }
        guard agent != nil else {
            pendingStatus = nil
            if agentStatus != nil { agentStatus = nil }
            return
        }

        var next = AgentScreen.status(title: state.title, screen: screenText(raw))
        // A redraw can blank the busy line for a frame: calming down has to
        // show twice in a row, while starting work or asking shows at once.
        if next == .idle || next == .error, next != pendingStatus, agentStatus == .working || agentStatus == .waiting {
            pendingStatus = next
            return
        }
        pendingStatus = next
        if next == .idle {
            // A turn that ended unwatched stays "done" until it is looked at.
            if agentStatus == .working, !seen { next = .done }
            if agentStatus == .done, !seen { next = .done }
        }
        if next != agentStatus { agentStatus = next }
    }

    /// Where the shell is now (it reports each `cd`), else where it started.
    var cwd: String {
        state.workingDirectory ?? state.configuration.workingDirectory ?? NSHomeDirectory()
    }
}

/// How a split divides its space.
enum SplitAxis: String, Codable {
    /// Side by side: the new terminal goes to the right.
    case horizontal
    /// Stacked: the new terminal goes below.
    case vertical
}

/// A tab's layout: one terminal, or two layouts sharing the space equally.
indirect enum PaneNode {
    case leaf(TerminalSession)
    case split(SplitAxis, PaneNode, PaneNode)

    /// Its terminals, left to right and top to bottom.
    var terminals: [TerminalSession] {
        switch self {
        case let .leaf(terminal): [terminal]
        case let .split(_, first, second): first.terminals + second.terminals
        }
    }

    /// The axes of the splits around a terminal, outermost first; nil if it is not here.
    func axes(around id: TerminalSession.ID) -> [SplitAxis]? {
        switch self {
        case let .leaf(terminal):
            return terminal.id == id ? [] : nil
        case let .split(axis, first, second):
            return (first.axes(around: id) ?? second.axes(around: id)).map { [axis] + $0 }
        }
    }

    /// This layout with `id`'s terminal sharing its place with `new`.
    func splitting(_ id: TerminalSession.ID, _ axis: SplitAxis, adding new: TerminalSession) -> PaneNode {
        switch self {
        case let .leaf(terminal):
            terminal.id == id ? .split(axis, self, .leaf(new)) : self
        case let .split(own, first, second):
            .split(own, first.splitting(id, axis, adding: new), second.splitting(id, axis, adding: new))
        }
    }

    /// This layout without `id`'s terminal, its neighbor taking the room; nil if nothing is left.
    func removing(_ id: TerminalSession.ID) -> PaneNode? {
        switch self {
        case let .leaf(terminal):
            return terminal.id == id ? nil : self
        case let .split(axis, first, second):
            guard let first = first.removing(id) else { return second }
            guard let second = second.removing(id) else { return first }
            return .split(axis, first, second)
        }
    }

    /// Where each terminal goes in `rect`, with `gap` between neighbors.
    func frames(in rect: CGRect, gap: CGFloat) -> [PaneFrame] {
        switch self {
        case let .leaf(terminal):
            return [PaneFrame(terminal: terminal, rect: rect)]
        case let .split(axis, first, second):
            var a = rect, b = rect
            if axis == .horizontal {
                a.size.width = ((rect.width - gap) / 2).rounded()
                b.origin.x = a.maxX + gap
                b.size.width = rect.maxX - b.minX
            } else {
                a.size.height = ((rect.height - gap) / 2).rounded()
                b.origin.y = a.maxY + gap
                b.size.height = rect.maxY - b.minY
            }
            return first.frames(in: a, gap: gap) + second.frames(in: b, gap: gap)
        }
    }
}

struct PaneFrame: Identifiable {
    let terminal: TerminalSession
    let rect: CGRect
    var id: TerminalSession.ID { terminal.id }
}

/// A tab: one terminal, or up to four split two across and two down.
@MainActor
@Observable
final class Tab: Identifiable {
    let id = UUID()
    fileprivate(set) var root: PaneNode
    /// The terminal that has the keyboard while this tab shows.
    fileprivate(set) var focusedID: TerminalSession.ID

    init(root: PaneNode, focused: TerminalSession.ID? = nil) {
        self.root = root
        focusedID = focused ?? root.terminals[0].id
    }

    var terminals: [TerminalSession] { root.terminals }
    var focused: TerminalSession? { terminals.first { $0.id == focusedID } }

    /// A place splits once each way, so no more than two across or two down.
    func canSplit(_ axis: SplitAxis) -> Bool {
        !(root.axes(around: focusedID) ?? [axis]).contains(axis)
    }
}

/// A named group of terminals, in tabs. It is not tied to a folder: each
/// terminal is wherever its shell is.
@MainActor
@Observable
final class Workspace: Identifiable {
    let id = UUID()
    var name: String
    /// Its picture in the sidebar, picked at random when it is made.
    var emoji: String
    private(set) var tabs: [Tab] = []
    private(set) var activeTabID: Tab.ID?
    /// Called when its last terminal closes: the window closes it then.
    @ObservationIgnored var onEmpty: (() -> Void)?
    /// Its window's libghostty app: what its terminals take their colors from.
    @ObservationIgnored private let controller: TerminalController

    init(name: String, emoji: String, controller: TerminalController) {
        self.name = name
        self.emoji = emoji
        self.controller = controller
    }

    /// A saved workspace: its tabs and splits, with a new shell per terminal
    /// in the folder the old one was in.
    convenience init(restoring saved: WorkspaceSnapshot, controller: TerminalController) {
        self.init(name: saved.name, emoji: saved.emoji ?? Emoji.random(), controller: controller)
        for tab in saved.savedTabs {
            let root = node(restoring: tab.layout)
            tabs.append(Tab(root: root, focused: root.terminals[safe: tab.focused ?? 0]?.id))
        }
        if tabs.isEmpty { newTab() }
        selectTab((tabs[safe: saved.activeTab ?? saved.activeTerminal ?? -1] ?? tabs[0]).id)
    }

    private func node(restoring saved: PaneSnapshot) -> PaneNode {
        if let axis = saved.axis, let panes = saved.panes, panes.count == 2 {
            return .split(axis, node(restoring: panes[0]), node(restoring: panes[1]))
        }
        return .leaf(makeTerminal(in: saved.cwd.flatMap { isDirectory($0) ? $0 : nil }))
    }

    var activeTab: Tab? { tabs.first { $0.id == activeTabID } }
    var activeTerminal: TerminalSession? { activeTab?.focused }
    var activeTerminalID: TerminalSession.ID? { activeTerminal?.id }
    /// Every terminal, tab by tab.
    var terminals: [TerminalSession] { tabs.flatMap(\.terminals) }

    /// A new shell in `folder`, else where the active terminal is, else home.
    private func makeTerminal(in folder: String? = nil) -> TerminalSession {
        let terminal = TerminalSession(folder: folder ?? activeTerminal?.cwd ?? NSHomeDirectory(), controller: controller)
        // The shell exiting (ctrl-d, `exit`) closes its terminal.
        terminal.state.onClose = { [weak self, weak terminal] _ in
            guard let self, let terminal else { return }
            self.close(terminal.id)
        }
        // A click on a terminal gives it the keyboard: its tab follows.
        terminal.focusObserver = terminal.state.$isFocused.sink { [weak self, weak terminal] focused in
            guard focused, let self, let terminal else { return }
            let tab = self.tabs.first { $0.terminals.contains { $0.id == terminal.id } }
            if let tab, tab.focusedID != terminal.id { tab.focusedID = terminal.id }
        }
        return terminal
    }

    func newTab() {
        let tab = Tab(root: .leaf(makeTerminal()))
        tabs.append(tab)
        selectTab(tab.id)
    }

    /// Splits the focused terminal; false when its place is already split that way.
    @discardableResult
    func split(_ axis: SplitAxis) -> Bool {
        guard let tab = activeTab, tab.canSplit(axis) else { return false }
        let terminal = makeTerminal()
        tab.root = tab.root.splitting(tab.focusedID, axis, adding: terminal)
        select(terminal.id)
        return true
    }

    func selectTab(_ id: Tab.ID) {
        activeTabID = id
        activeTerminal?.state.requestFocus()
    }

    /// Shows a terminal's tab and gives it the keyboard.
    func select(_ id: TerminalSession.ID) {
        guard let tab = tabs.first(where: { $0.terminals.contains { $0.id == id } }) else { return }
        tab.focusedID = id
        selectTab(tab.id)
    }

    // Closing by hand asks first when a program would be ended; a shell
    // that exits on its own closes without asking.

    func askToClose(_ id: TerminalSession.ID) {
        confirmClosing(terminals.filter { $0.id == id }, what: "terminal") { self.close(id) }
    }

    func askToCloseTab(_ id: Tab.ID) {
        confirmClosing(tabs.first { $0.id == id }?.terminals ?? [], what: "tab") { self.closeTab(id) }
    }

    /// Closes a terminal; its split neighbor takes the room, or its tab closes.
    func close(_ id: TerminalSession.ID) {
        guard let tab = tabs.first(where: { $0.terminals.contains { $0.id == id } }) else { return }
        let index = tab.terminals.firstIndex { $0.id == id } ?? 0
        guard let rest = tab.root.removing(id) else { return closeTab(tab.id) }
        tab.root = rest
        if tab.focusedID == id {
            tab.focusedID = (tab.terminals[safe: index] ?? tab.terminals[tab.terminals.count - 1]).id
        }
        if tab.id == activeTabID { activeTerminal?.state.requestFocus() }
    }

    func closeTab(_ id: Tab.ID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty { return onEmpty?() ?? () }
        if activeTabID == id { selectTab((tabs[safe: index] ?? tabs[tabs.count - 1]).id) }
    }

    func selectNeighborTab(_ offset: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == activeTabID }), tabs.count > 1 else { return }
        selectTab(tabs[(index + offset + tabs.count) % tabs.count].id)
    }

    /// Moves the keyboard to the next or previous terminal of the tab.
    func focusNeighborPane(_ offset: Int) {
        guard let tab = activeTab, let index = tab.terminals.firstIndex(where: { $0.id == tab.focusedID }), tab.terminals.count > 1 else { return }
        select(tab.terminals[(index + offset + tab.terminals.count) % tab.terminals.count].id)
    }
}

/// One window: its workspaces and which of them it shows.
@MainActor
@Observable
final class WindowState: Identifiable {
    let id = UUID()
    private(set) var workspaces: [Workspace] = []
    var activeWorkspaceID: Workspace.ID?
    /// Set by dragging the sidebar's edge.
    var sidebarWidth = Theme.sidebarWidth
    /// The window's theme, for its chrome and its terminals alike.
    var palette: Palette {
        didSet { _ = ConfigFiles.noting { controller.setTheme(palette.terminalTheme) } }
    }

    @ObservationIgnored private let controller: TerminalController

    var activeWorkspace: Workspace? {
        workspaces.first { $0.id == activeWorkspaceID }
    }

    /// A new window with one workspace, or a saved one with its workspaces.
    /// `palette`: a new window's theme; a saved window brings its own.
    init(restoring saved: WindowSnapshot? = nil, palette: Palette = .dark) {
        let palette = Palette.named(saved?.theme) ?? palette
        self.palette = palette
        controller = palette.makeTerminalController()
        for workspace in saved?.workspaces ?? [] { add(Workspace(restoring: workspace, controller: controller)) }
        if let width = saved?.sidebarWidth {
            sidebarWidth = min(max(width, Theme.sidebarMinWidth), Theme.sidebarMaxWidth)
        }
        if let active = workspaces[safe: saved?.activeWorkspace ?? -1] ?? workspaces.first {
            select(active.id)
        } else {
            newWorkspace()
        }
    }

    /// Opens a workspace with its first terminal, named "Workspace N".
    func newWorkspace() {
        let taken = Set(workspaces.map(\.name))
        let name = (1...).lazy.map { "Workspace \($0)" }.first { !taken.contains($0) }!
        let workspace = Workspace(name: name, emoji: Emoji.random(avoiding: Set(workspaces.map(\.emoji))), controller: controller)
        workspace.newTab()
        add(workspace)
        select(workspace.id)
    }

    /// A workspace lives as long as it has a terminal.
    private func add(_ workspace: Workspace) {
        workspace.onEmpty = { [weak self, weak workspace] in
            guard let self, let workspace else { return }
            self.closeWorkspace(workspace.id)
        }
        workspaces.append(workspace)
    }

    func select(_ id: Workspace.ID) {
        activeWorkspaceID = id
        activeWorkspace?.activeTerminal?.state.requestFocus()
    }

    /// Moves a workspace to where another one is; that one and those between shift over.
    func moveWorkspace(_ id: Workspace.ID, onto target: Workspace.ID) {
        guard let from = workspaces.firstIndex(where: { $0.id == id }),
              let to = workspaces.firstIndex(where: { $0.id == target }), from != to
        else { return }
        workspaces.insert(workspaces.remove(at: from), at: to)
    }

    func askToCloseWorkspace(_ id: Workspace.ID) {
        confirmClosing(workspaces.first { $0.id == id }?.terminals ?? [], what: "workspace") { self.closeWorkspace(id) }
    }

    func closeWorkspace(_ id: Workspace.ID) {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces.remove(at: index)
        guard activeWorkspaceID == id else { return }
        activeWorkspaceID = nil
        if let next = workspaces[safe: index] ?? workspaces.last { select(next.id) }
    }

    func selectWorkspace(at index: Int) {
        if let workspace = workspaces[safe: index] { select(workspace.id) }
    }
}

/// The app: every open window. Windows hold workspaces, workspaces hold terminals.
@MainActor
@Observable
final class AppStore {
    private(set) var windows: [WindowState] = []
    /// The window that has the keyboard, or had it last.
    var activeWindowID: WindowState.ID?

    var activeWindow: WindowState? {
        windows.first { $0.id == activeWindowID } ?? windows.last
    }

    @discardableResult
    func newWindow(restoring saved: WindowSnapshot? = nil) -> WindowState {
        // A new window starts in the theme of the one it was opened from.
        let window = WindowState(restoring: saved, palette: activeWindow?.palette ?? .dark)
        windows.append(window)
        activeWindowID = window.id
        return window
    }

    func closeWindow(_ id: WindowState.ID) {
        windows.removeAll { $0.id == id }
        if activeWindowID == id { activeWindowID = windows.last?.id }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
