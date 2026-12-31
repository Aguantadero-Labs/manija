import AppKit
import SwiftUI

/// The main window: content under a transparent title bar, with the window
/// buttons moved to where Herdr keeps them.
final class MainWindow: NSWindow {
    init(store: WindowState) {
        state = store
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        title = AppIdentity.name
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        minSize = NSSize(width: 640, height: 400)
        applyTheme()
        contentView = NSHostingView(rootView: RootView(store: store))
        store.onPalette = { [weak self] in self?.applyTheme() }
        store.onTabHover = { [weak self] over in
            guard let self, self.tabPress == nil else { return }
            self.isMovable = !over
        }
        store.onBarDoubleClick = { [weak self] in self?.barDoubleClicked() }
    }

    let state: WindowState

    /// The window's own share of the theme: what shows behind and around the content.
    func applyTheme() {
        backgroundColor = NSColor(Color(hex: state.palette.canvas))
        appearance = NSAppearance(named: state.palette.isDark ? .darkAqua : .aqua)
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        placeTrafficLights()
    }

    /// AppKit lays the buttons out itself on every resize, so this runs after
    /// each layout. The title bar's view grows to hold them where Herdr has them.
    func placeTrafficLights() {
        guard !styleMask.contains(.fullScreen),
              let close = standardWindowButton(.closeButton),
              let mini = standardWindowButton(.miniaturizeButton),
              let zoom = standardWindowButton(.zoomButton),
              let bar = close.superview,
              let container = bar.superview
        else { return }
        let height = max(Theme.brandHeight, Theme.tabBarHeight)
        let place = NSRect(x: 0, y: frame.height - height, width: frame.width, height: height)
        if container.frame != place { container.frame = place }
        // Centred on the brand row, whatever size this macOS draws the buttons at.
        let y = height - (Theme.brandHeight + close.frame.height) / 2
        for (index, button) in [close, mini, zoom].enumerated() {
            // This runs after every layout of the window: a button already in
            // place is left alone, so as not to have AppKit lay it out again.
            let origin = NSPoint(x: Theme.trafficLights.x + CGFloat(index) * 20, y: y)
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }

    // MARK: Shortcut hints

    private var hintsDue: DispatchWorkItem?

    /// Holding Command alone for a moment shows each space's number; a
    /// quick ⌘T or ⌘C comes and goes before they appear.
    private func commandChanged(_ flags: NSEvent.ModifierFlags) {
        func alone(_ flags: NSEvent.ModifierFlags) -> Bool {
            flags.intersection([.command, .shift, .option, .control]) == .command
        }
        hintsDue?.cancel()
        hintsDue = nil
        guard alone(flags) else {
            if state.shortcutHints { state.shortcutHints = false }
            return
        }
        let due = DispatchWorkItem { [weak self] in
            guard let self, self.isKeyWindow, alone(NSEvent.modifierFlags) else { return }
            self.state.shortcutHints = true
        }
        hintsDue = due
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: due)
    }

    /// Command let go while another window or app had the keyboard is never
    /// reported here, so losing the keyboard ends the hints too.
    override func resignKey() {
        super.resignKey()
        hintsDue?.cancel()
        if state.shortcutHints { state.shortcutHints = false }
    }

    // MARK: Dragging by the top bars

    /// A press in the brand row or the tab bar that has not moved yet.
    private var barPress: NSEvent?

    /// A press on a tab: which tab, where, and whether it has moved far
    /// enough to be dragging the tab along the bar.
    private var tabPress: (tab: Tab.ID, at: NSPoint, moving: Bool)?

    /// Follows a press on a tab. Once it moves, the tab goes with it to a
    /// new place in the bar and the window stays put; let go without moving,
    /// it was a click and the tab bar hears it as one. True when the event
    /// was the tab's and is not to be passed on.
    private func dragsTab(_ event: NSEvent) -> Bool {
        let point = event.locationInWindow
        switch event.type {
        case .leftMouseDown:
            guard event.clickCount == 1, attachedSheet == nil, state.search == nil,
                  let tab = state.tab(at: CGPoint(x: point.x, y: frame.height - point.y))
            else { return false }
            tabPress = (tab, point, false)
            // The top of a tab is inside the title bar, which would drag the window.
            isMovable = false
            return false
        case .leftMouseDragged:
            guard var press = tabPress else { return false }
            if !press.moving, abs(point.x - press.at.x) > 3 {
                press.moving = true
                tabPress = press
                state.draggingTab = press.tab
            }
            if press.moving {
                withAnimation(.easeInOut(duration: 0.15)) { state.dragTab(press.tab, to: point.x) }
            }
            return true
        case .leftMouseUp:
            guard tabPress != nil else { return false }
            tabPress = nil
            // Movable again, unless the pointer is still on a tab.
            isMovable = state.tab(at: CGPoint(x: point.x, y: frame.height - point.y)) == nil
            if state.draggingTab != nil { state.draggingTab = nil }
            return false
        default:
            return false
        }
    }

    /// AppKit only drags a window by its own 28pt title bar, which stops
    /// short of the bottom of the brand row and the tab bar (a toolbar would
    /// make it taller, but takes the clicks meant for the tabs). So a press
    /// anywhere in those bars that then moves drags the window, unless it is
    /// on a tab, which it moves along the bar; one that does not move stays a
    /// click on whatever is there.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { commandChanged(event.modifierFlags) }
        // The title sits inside the title bar, where AppKit answers a double
        // click by zooming the window before any view hears of it. On the
        // title it renames instead; anywhere else in the bar that does
        // nothing of its own, the bar zooms the window (`barDoubleClicked`).
        if event.type == .leftMouseDown, event.clickCount == 2, isOnTitle(event.locationInWindow) {
            barPress = nil
            titlePress = true
            state.renamingTitle = true
            return
        }
        if event.type == .leftMouseUp, titlePress {
            titlePress = false
            return
        }
        if dragsTab(event) { return }
        switch event.type {
        case .leftMouseDown:
            barPress = tabPress == nil && isInTopBars(event.locationInWindow) ? event : nil
        case .leftMouseDragged:
            if let press = barPress,
               hypot(event.locationInWindow.x - press.locationInWindow.x, event.locationInWindow.y - press.locationInWindow.y) > 3
            {
                barPress = nil
                performDrag(with: event)
                return
            }
        case .leftMouseUp:
            barPress = nil
        default:
            break
        }
        super.sendEvent(event)
    }

    /// A double click on the title is under way: its release is not passed on.
    private var titlePress = false

    /// The brand row, the tab bar and the row of the right panel's tabs are
    /// this window's title bar, so a double click on a part of them that
    /// does nothing else does what one on a title bar does: zooms the
    /// window, or brings it back to the size it had, unless System Settings
    /// says to minimize it or to do nothing. The bars tell which part it
    /// was on (`zoomsWindow` in `Views.swift`), and so does the sidebar, of
    /// the room under its list.
    private func barDoubleClicked() {
        guard !styleMask.contains(.fullScreen), attachedSheet == nil else { return }
        switch TitleBarDoubleClick.chosen {
        case .zoom: zoom(nil)
        case .minimize: miniaturize(nil)
        case .nothing: break
        }
    }

    private func isOnTitle(_ point: NSPoint) -> Bool {
        guard state.sidebarShown, !state.renamingTitle, attachedSheet == nil, state.search == nil else { return false }
        return state.titleFrame.contains(CGPoint(x: point.x, y: frame.height - point.y))
    }

    private func isInTopBars(_ point: NSPoint) -> Bool {
        // Under the search, a press is the search's: it closes it.
        guard !styleMask.contains(.fullScreen), attachedSheet == nil, state.search == nil else { return false }
        // The sidebar's edge is dragged to resize it, all the way up.
        if state.sidebarShown, abs(point.x - state.sidebarShownWidth) <= 5 { return false }
        if state.panelShown, abs(point.x - (frame.width - state.panelShownWidth)) <= 5 { return false }
        let fromTop = frame.height - point.y
        // While the title is being typed, a drag there selects its text.
        if state.renamingTitle, point.x < state.sidebarEdge { return false }
        return fromTop <= (point.x < state.sidebarEdge ? Theme.brandHeight : Theme.tabBarHeight)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let app = AppStore()
    /// The AppKit window showing each `WindowState`, by its id.
    private var windows: [WindowState.ID: MainWindow] = [:]

    /// The key window's state: what the menu commands act on.
    private var store: WindowState? { app.activeWindow }

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.mainMenu = makeMenu()
        app.onReveal = { [weak self] id in self?.reveal(id) }
        // A space moved to a window of its own, and the window a move emptied.
        app.onOpen = { [weak self] state, opener in self?.show(state, from: self?.windows[opener]) }
        app.onEmptied = { [weak self] id in self?.windows[id]?.close() }
        ConfigFiles.removeStale()
        restore()
        NSApp.activate(ignoringOtherApps: true)
        agentTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAgents() }
        }
        // Leeway to fire with the system's other wakeups rather than on its own.
        agentTimer?.tolerance = 0.1
        followOption()
    }

    // MARK: The Option key

    /// Follows Option going down and up, in whichever of the app's windows
    /// has the keyboard: a folder's mark under the pointer is a terminal's
    /// meanwhile (`OptionKey`). Heard only when a modifier key changes.
    private func followOption() {
        optionMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            OptionKey.shared.follow(event.modifierFlags)
            return event
        }
    }

    private var optionMonitor: Any?

    /// Option may have gone down, or up, while another app had the keyboard.
    func applicationDidBecomeActive(_: Notification) { OptionKey.shared.follow(NSEvent.modifierFlags) }

    // MARK: Agents

    private var agentTimer: Timer?

    /// Updates every terminal's agent status. A terminal counts as seen while
    /// it has the keyboard in the key window of the frontmost app.
    private func refreshAgents() {
        // Asked of the system at each look, not kept from what it announces:
        // a display's waking unheard would leave every panel waiting for it.
        let screensOn = Sight.screensOn
        for window in app.windows {
            let front = NSApp.isActive && windows[window.id]?.isKeyWindow == true
            // Kept in step here too, in case a change of sight went unheard.
            let seen = windows[window.id].map(Self.canBeSeen) ?? true
            window.sight.set(seen && screensOn)
            for space in window.spaces {
                let shown = front && space.id == window.activeSpaceID
                for terminal in space.terminals {
                    terminal.setWindowSeen(seen)
                    terminal.refreshAgent(seen: shown && terminal.id == space.activeTerminalID)
                }
            }
        }
    }

    /// Whether any of a window can be seen: AppKit counts a window minimized,
    /// hidden with the app, on another desktop or wholly covered as occluded.
    private static func canBeSeen(_ window: NSWindow) -> Bool {
        window.occlusionState.contains(.visible)
    }

    /// A window out of sight draws none of its terminals; back in sight, the
    /// one showing draws again at once.
    func windowDidChangeOcclusionState(_ note: Notification) {
        guard let window = note.object as? MainWindow else { return }
        let seen = Self.canBeSeen(window)
        window.state.sight.set(seen && Sight.screensOn)
        for terminal in window.state.spaces.flatMap(\.terminals) { terminal.setWindowSeen(seen) }
    }

    // MARK: Saved state

    /// Reopens what was open at the last quit, or one new window.
    private func restore() {
        let saved = AppSnapshot.load()
        for window in saved?.windows ?? [] { openWindow(restoring: window) }
        if windows.isEmpty { return newWindow() }
        if let active = app.windows[safe: saved?.activeWindow ?? -1] {
            windows[active.id]?.makeKeyAndOrderFront(nil)
        }
    }

    /// Where saves run, one at a time. Saving reads every agent's process
    /// and files (a database among them, which can make it wait) and writes
    /// the state file; switching to another app must not wait for that.
    private let saving = DispatchQueue(label: "dev.manija.save", qos: .utility)

    /// Saves what is open. `waiting`: the app is about to end, so this
    /// returns only once the file is written; otherwise it returns at once
    /// and the agents are read, and the file written, off the main thread.
    private func save(waiting: Bool) {
        guard !app.windows.isEmpty else { return }
        let processes = app.windows.flatMap { $0.spaces.flatMap(\.terminals) }.compactMap { terminal in
            terminal.agentProcess.map { (key: terminal.id, agent: $0.agent, pid: $0.pid) }
        }
        guard !waiting else {
            // One under way finishes first, so it cannot land on top of this.
            saving.sync {}
            snapshot(with: AgentResume.captureAll(processes)).save()
            return
        }
        saving.async {
            let records = AgentResume.captureAll(processes)
            Task { @MainActor in
                // Quitting saved meanwhile, and that save is the last word.
                guard !self.terminating, !self.app.windows.isEmpty else { return }
                let snapshot = self.snapshot(with: records)
                self.saving.async { snapshot.save() }
            }
        }
    }

    /// Every window as it is now, with the agents' records as they were read.
    private func snapshot(with records: [TerminalSession.ID: AgentResume]) -> AppSnapshot {
        for terminal in app.windows.flatMap({ $0.spaces.flatMap(\.terminals) }) { terminal.captured = records[terminal.id] }
        return AppSnapshot(
            windows: app.windows.map { state in
                let window = windows[state.id]
                return state.snapshot(frame: window?.frame, desktop: window.flatMap(Desktops.name(of:)))
            },
            activeWindow: app.windows.firstIndex { $0.id == app.activeWindowID }
        )
    }

    /// Quitting ends every program in every window, so it asks when any runs.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        confirmQuitting(app.windows.flatMap { $0.spaces.flatMap(\.terminals) }) ? .terminateNow : .terminateCancel
    }

    /// Quitting closes every window after this; those closes must not save over it.
    private var terminating = false

    func applicationWillTerminate(_: Notification) {
        save(waiting: true)
        terminating = true
        ConfigFiles.removeOwn()
    }
    /// Also when the app goes to the background, so a crash loses little.
    /// Option let go from then on is not heard of here.
    func applicationDidResignActive(_: Notification) {
        save(waiting: false)
        OptionKey.shared.follow([])
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }

    func windowDidResize(_ note: Notification) { (note.object as? MainWindow)?.placeTrafficLights() }
    func windowDidExitFullScreen(_ note: Notification) { (note.object as? MainWindow)?.placeTrafficLights() }

    func windowDidBecomeKey(_ note: Notification) {
        guard let window = note.object as? MainWindow else { return }
        app.activeWindowID = window.state.id
        // With the search open, its field keeps the keyboard, and so does
        // the find bar's while it is being typed in.
        guard window.state.search == nil else { return }
        guard let terminal = window.state.activeSpace?.activeTerminal, !terminal.find.hasKeyboard else { return }
        terminal.state.requestFocus()
    }

    /// Closing a window ends every shell in it, so it always asks first.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let window = sender as? MainWindow, !window.state.spaces.isEmpty else { return true }
        guard window.attachedSheet == nil else { return false }
        let spaces = window.state.spaces
        let terminals = spaces.reduce(0) { $0 + $1.terminals.count }
        let files = spaces.reduce(0) { $0 + $1.tabs.reduce(0) { $0 + $1.viewers.count } }
        // A space can hold files alone, its terminals closed.
        let counted = [(spaces.count, "space"), (terminals, "terminal"), (files, "file")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
        let listed = counted.count > 1 ? counted.dropLast().joined(separator: ", ") + " and " + counted[counted.count - 1] : counted.joined()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Close this window?"
        alert.informativeText = "Its \(listed) will be closed" + (terminals > 0 ? ", and anything running in them will end." : ".")
        alert.addButton(withTitle: "Close Window")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { window.close() }
        }
        return false
    }

    /// Closing a window drops its spaces, and with them their terminals.
    func windowWillClose(_ note: Notification) {
        guard let window = note.object as? MainWindow else { return }
        // The last window closing quits the app: it is what comes back. A
        // window closed while others stay open is closed for good.
        if windows.count == 1, !terminating { save(waiting: true) }
        windows[window.state.id] = nil
        app.closeWindow(window.state.id)
    }

    // MARK: Actions

    @objc func newWindow() { openWindow(restoring: nil) }

    private func openWindow(restoring saved: WindowSnapshot?) {
        let key = NSApp.keyWindow
        show(app.newWindow(restoring: saved), restoring: saved, from: key)
    }

    /// Puts a window's state on screen. `opener`: the window a new one is
    /// opened from, the key window or the one a space was moved out of.
    private func show(_ state: WindowState, restoring saved: WindowSnapshot? = nil, from opener: NSWindow?) {
        let window = MainWindow(store: state)
        window.delegate = self
        windows[state.id] = window
        if let frame = saved?.frame, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {
            // A saved window comes back where it was, unless that screen is gone.
            window.setFrame(frame, display: false)
        } else if let opener {
            // A new one steps down from the window it was opened from.
            window.setFrame(opener.frame, display: false)
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: opener.cascadeTopLeft(from: .zero)))
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        // Back on the desktop it was on, if that one is still there; it has
        // to be on screen first, so it opens here and then goes.
        if let desktop = saved?.desktop { Desktops.move(window, to: desktop) }
    }

    @objc func newSpace() {
        if let store { store.newSpace() } else { newWindow() }
    }

    @objc func newTab() {
        guard let store else { return newWindow() }
        if let space = store.activeSpace { space.newTab() } else { store.newSpace() }
    }

    /// With nothing left to close in the window, ⌘W closes the window itself.
    @objc func closeTerminal() {
        // In front of the terminals, the settings window is what ⌘W closes.
        if SettingsWindow.isKey() { return NSApp.keyWindow?.performClose(nil) ?? () }
        guard let space = store?.activeSpace, let tab = space.activeTab else {
            NSApp.keyWindow?.performClose(nil)
            return
        }
        // The terminal or file with the keyboard; a file has no program to end.
        space.askToClose(tab.focusedID)
    }

    @objc func nextTab() { store?.activeSpace?.selectNeighborTab(1) }
    @objc func previousTab() { store?.activeSpace?.selectNeighborTab(-1) }
    @objc func nextPane() { store?.activeSpace?.focusNeighborPane(1) }
    @objc func previousPane() { store?.activeSpace?.focusNeighborPane(-1) }

    @objc func toggleSidebar() { store?.sidebarShown.toggle() }
    @objc func toggleRightPanel() { store?.panelShown.toggle() }

    @objc func renameWindow() { store?.renamingTitle = true }

    /// Window > Move Space to: the space showing in the key window goes to
    /// a new window, or to another one open, as from its own menu in the
    /// sidebar. That menu cannot be reached while the sidebar is hidden.
    @objc func moveSpaceToNewWindow() {
        guard let space = store?.activeSpace else { return }
        app.moveSpaceToNewWindow(space.id)
    }

    @objc func moveSpaceToWindow(_ sender: NSMenuItem) {
        guard let space = store?.activeSpace, let target = sender.representedObject as? WindowState.ID else { return }
        app.moveSpace(space.id, to: target)
    }

    /// Opens the search over the key window, or closes it there.
    @objc func toggleSearch() {
        guard let store else { return }
        if let search = store.search { return search.close() }
        store.renamingTitle = false
        let search = SearchModel(context: SearchContext(app: app, window: store.id))
        search.onClose = { [weak store] in store?.search = nil }
        store.search = search
    }

    // MARK: Find

    /// What Find acts on: the terminal or the file with the keyboard in the
    /// key window, unless the search or the settings window is in front of it.
    private enum FindTarget {
        case terminal(TerminalSession)
        case page(PageFind)

        @MainActor var find: any FindModel {
            switch self {
            case let .terminal(terminal): terminal.find
            case let .page(find): find
            }
        }
    }

    private var findTarget: FindTarget? {
        guard !SettingsWindow.isKey(), let store, store.search == nil, let space = store.activeSpace else { return nil }
        return space.activeTerminal.map(FindTarget.terminal) ?? space.activeViewer.map { .page($0.find) }
    }

    /// Shows its find bar, or gives it the keyboard again.
    @objc func showFind() {
        switch findTarget {
        case let .terminal(terminal): terminal.find.open()
        case let .page(find): find.open()
        case nil: break
        }
    }

    @objc func findNext() { findTarget?.find.move(.next) }
    @objc func findPrevious() { findTarget?.find.move(.previous) }

    /// Finds what is selected there. libghostty reads a terminal's
    /// selection and asks for the bar with it (`TerminalSession.init`).
    @objc func findSelection() {
        let found = switch findTarget {
        case let .terminal(terminal): terminal.state.performBindingAction("search_selection")
        case let .page(find): find.openWithSelection()
        case nil: false
        }
        if !found { NSSound.beep() }
    }

    /// A result in another window brings that window to the front.
    private func reveal(_ id: WindowState.ID) {
        guard let window = windows[id] else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showSettings() { SettingsWindow.show() }

    @objc func toggleResumeAgents() { AgentResume.isEnabled.toggle() }

    @objc func selectTheme(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        guard let store, let palette = Palette.named(id) else { return }
        store.palette = palette
    }

    @objc func splitRight() { split(.horizontal) }
    @objc func splitDown() { split(.vertical) }

    /// A place splits once each way; past that the split is refused with a beep.
    private func split(_ axis: SplitAxis) {
        if store?.activeSpace?.split(axis) != true { NSSound.beep() }
    }
    @objc func selectSpace(_ sender: NSMenuItem) { store?.selectSpace(at: sender.tag) }

    // MARK: Menu

    /// Greys out what cannot be done now: a split where the place is already
    /// split that way, and terminal commands with no terminal.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let tab = store?.activeSpace?.activeTab
        switch item.action {
        case #selector(splitRight): return tab?.canSplit(.horizontal) ?? false
        case #selector(splitDown): return tab?.canSplit(.vertical) ?? false
        case #selector(closeTerminal):
            item.title = tab?.focusedViewer != nil ? "Close File" : tab != nil ? "Close Terminal" : "Close Window"
            return tab != nil || NSApp.keyWindow != nil
        case #selector(toggleSidebar):
            item.title = store?.sidebarShown == false ? "Show Sidebar" : "Hide Sidebar"
            return store != nil
        case #selector(toggleRightPanel):
            item.title = store?.panelShown == true ? "Hide Right Panel" : "Show Right Panel"
            return store != nil
        case #selector(renameWindow): return store != nil
        // The only space of its window has a window of its own.
        case #selector(moveSpaceToNewWindow): return (store?.spaces.count ?? 0) > 1 && store?.activeSpace != nil
        case #selector(moveSpaceToWindow(_:)): return store?.activeSpace != nil
        case #selector(toggleSearch): return store != nil
        case #selector(showFind), #selector(findSelection): return findTarget != nil
        case #selector(findNext), #selector(findPrevious): return findTarget?.find.canMove == true
        case #selector(toggleResumeAgents):
            item.state = AgentResume.isEnabled ? .on : .off
            return true
        case #selector(selectTheme(_:)):
            item.state = item.representedObject as? String == store?.palette.id ? .on : .off
            return store != nil
        case #selector(nextPane), #selector(previousPane): return (tab?.panes.count ?? 0) > 1
        case #selector(nextTab), #selector(previousTab): return (store?.activeSpace?.tabs.count ?? 0) > 1
        default: return true
        }
    }

    private func makeMenu() -> NSMenu {
        let main = NSMenu()
        func menu(_ title: String, _ build: (NSMenu) -> Void) {
            let item = NSMenuItem()
            let submenu = NSMenu(title: title)
            build(submenu)
            item.submenu = submenu
            main.addItem(item)
        }
        // A shifted shortcut is spelled with its shifted character ("D", "}"):
        // that is what the key event carries, and AppKit shows it as ⇧⌘.
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.tag = tag
        }

        menu(AppIdentity.name) { m in
            add(m, "About \(AppIdentity.name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "")
            // Only in an app that updates itself; see Updates.
            if let item = Updates.menuItem() { m.addItem(item) }
            m.addItem(.separator())
            add(m, "Settings…", #selector(showSettings), ",")
            m.addItem(.separator())
            add(m, "Hide \(AppIdentity.name)", #selector(NSApplication.hide(_:)), "h")
            add(m, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
            m.addItem(.separator())
            add(m, "Quit \(AppIdentity.name)", #selector(NSApplication.terminate(_:)), "q")
        }
        menu("File") { m in
            add(m, "New Window", #selector(newWindow), "N")
            add(m, "New Space", #selector(newSpace), "n")
            add(m, "New Tab", #selector(newTab), "t")
            add(m, "Split Right", #selector(splitRight), "d")
            add(m, "Split Down", #selector(splitDown), "D")
            m.addItem(.separator())
            add(m, "Resume Agents on Launch", #selector(toggleResumeAgents), "")
            m.addItem(.separator())
            add(m, "Close Terminal", #selector(closeTerminal), "w")
            add(m, "Close Window", #selector(NSWindow.performClose(_:)), "W")
        }
        menu("Edit") { m in
            // Sent down the responder chain; the terminal view answers them.
            add(m, "Copy", #selector(NSText.copy(_:)), "c")
            add(m, "Paste", #selector(NSText.paste(_:)), "v")
            add(m, "Select All", #selector(NSText.selectAll(_:)), "a")
            m.addItem(.separator())
            // In the terminal with the keyboard. libghostty binds these keys
            // too, to the same search; the menu gets them first.
            add(m, "Find…", #selector(showFind), "f")
            add(m, "Find Next", #selector(findNext), "g")
            add(m, "Find Previous", #selector(findPrevious), "G")
            add(m, "Use Selection for Find", #selector(findSelection), "e")
        }
        menu("View") { m in
            // ⌘P, as quick open is elsewhere; ⌘⇧P, the command palette's
            // shortcut, opens it too, from an item the menu does not show.
            add(m, "Search…", #selector(toggleSearch), "p")
            add(m, "Search…", #selector(toggleSearch), "P")
            m.items.last?.isHidden = true
            m.items.last?.allowsKeyEquivalentWhenHidden = true
            m.addItem(.separator())
            m.addItem(withTitle: "Theme", action: nil, keyEquivalent: "").submenu = Palette.menu()
            add(m, "Hide Sidebar", #selector(toggleSidebar), "s", [.command, .control])
            add(m, "Show Right Panel", #selector(toggleRightPanel), "b", [.command, .option])
            m.addItem(.separator())
            add(m, "Next Tab", #selector(nextTab), "}")
            add(m, "Previous Tab", #selector(previousTab), "{")
            add(m, "Next Split", #selector(nextPane), "]")
            add(m, "Previous Split", #selector(previousPane), "[")
            m.addItem(.separator())
            for index in 0 ..< 9 {
                add(m, "Space \(index + 1)", #selector(selectSpace(_:)), "\(index + 1)", tag: index)
            }
        }
        menu("Window") { m in
            add(m, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
            add(m, "Zoom", #selector(NSWindow.performZoom(_:)), "")
            add(m, "Toggle Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
            m.addItem(.separator())
            add(m, "Rename Window…", #selector(renameWindow), "")
            m.addItem(withTitle: "Move Space to", action: nil, keyEquivalent: "").submenu = MoveSpaceBarMenu(app: app)
            NSApp.windowsMenu = m
        }
        return main
    }
}

/// Move Space to, in the Window menu: New Window, and every window open but
/// the one in front, named as the Window menu names them. Its items go up
/// the responder chain to the app delegate, which moves the space showing
/// in the key window and greys out what cannot be done. Filled as it
/// opens, since windows come, go and are renamed.
@MainActor
final class MoveSpaceBarMenu: NSMenu, NSMenuDelegate {
    private let app: AppStore

    init(app: AppStore) {
        self.app = app
        super.init(title: "Move Space to")
        delegate = self
        fill()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self else { return }
        fill()
    }

    func fill() {
        removeAllItems()
        addItem(withTitle: "New Window", action: #selector(AppDelegate.moveSpaceToNewWindow), keyEquivalent: "")
        let front = app.activeWindow?.id
        let others = app.windows.filter { $0.id != front }
        if !others.isEmpty { addItem(.separator()) }
        for other in others {
            let item = addItem(withTitle: other.listedTitle, action: #selector(AppDelegate.moveSpaceToWindow(_:)), keyEquivalent: "")
            item.representedObject = other.id
        }
    }
}

MainActor.assumeIsolated {
    AgentResume.forgetLaunchingAgent()
    // Before AppKit reads which scroll bars to draw.
    ScrollBars.choose()
    let app = NSApplication.shared
    // Before anything reads a setting.
    Settings.migrate()
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
