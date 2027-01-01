import AppKit

/// What is written at quit and read back at launch: every window, its
/// spaces and where each terminal was. A terminal comes back as a fresh
/// shell in the folder it was in; its screen and running program do not.
struct AppSnapshot: Codable {
    var windows: [WindowSnapshot]
    var activeWindow: Int?
}

struct WindowSnapshot: Codable {
    /// Screen coordinates, as `NSWindow.frame`.
    var frame: CGRect?
    /// The desktop it was on, by the name macOS keeps for it (`Desktops`).
    var desktop: String?
    /// The name the window was given by hand; nil while it goes by the app's.
    var title: String?
    var sidebarWidth: CGFloat?
    var sidebarShown: Bool?
    var panelShown: Bool?
    var panelWidth: CGFloat?
    /// A `PanelTab`.
    var panelTab: String?
    /// A `Palette.id`.
    var theme: String?
    var spaces: [SpaceSnapshot]
    var activeSpace: Int?
}

extension WindowSnapshot {
    /// The keys spaces were saved under while they were called workspaces.
    private enum EarlierKeys: String, CodingKey { case workspaces, activeWorkspace }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let earlier = try decoder.container(keyedBy: EarlierKeys.self)
        frame = try values.decodeIfPresent(CGRect.self, forKey: .frame)
        desktop = try values.decodeIfPresent(String.self, forKey: .desktop)
        title = try values.decodeIfPresent(String.self, forKey: .title)
        sidebarWidth = try values.decodeIfPresent(CGFloat.self, forKey: .sidebarWidth)
        sidebarShown = try values.decodeIfPresent(Bool.self, forKey: .sidebarShown)
        panelShown = try values.decodeIfPresent(Bool.self, forKey: .panelShown)
        panelWidth = try values.decodeIfPresent(CGFloat.self, forKey: .panelWidth)
        panelTab = try values.decodeIfPresent(String.self, forKey: .panelTab)
        theme = try values.decodeIfPresent(String.self, forKey: .theme)
        spaces = try values.decodeIfPresent([SpaceSnapshot].self, forKey: .spaces)
            ?? earlier.decode([SpaceSnapshot].self, forKey: .workspaces)
        activeSpace = try values.decodeIfPresent(Int.self, forKey: .activeSpace)
            ?? earlier.decodeIfPresent(Int.self, forKey: .activeWorkspace)
    }
}

struct SpaceSnapshot: Codable {
    var name: String
    var emoji: String?
    var tabs: [TabSnapshot]?
    var activeTab: Int?
    /// Written before tabs could split: one terminal per tab.
    var terminals: [TerminalSnapshot]?
    var activeTerminal: Int?

    var savedTabs: [TabSnapshot] {
        tabs ?? (terminals ?? []).map { TabSnapshot(layout: PaneSnapshot(cwd: $0.cwd)) }
    }
}

struct TabSnapshot: Codable {
    var layout: PaneSnapshot
    /// Which of its terminals had the keyboard, counting left to right, top to bottom.
    var focused: Int?
    /// Where its dividers were.
    var shares: SplitShares?
}

/// A terminal (`cwd`), a split (`axis` and its two `panes`), or a file in
/// the viewer (`file`).
struct PaneSnapshot: Codable {
    var cwd: String?
    /// The agent that was running in it, and how to resume it.
    var agent: AgentResume?
    /// The file a viewer shows, and which of its space's terminals it was
    /// opened from, counting tab by tab.
    var file: String?
    var origin: Int?
    var axis: SplitAxis?
    var panes: [PaneSnapshot]?
}

struct TerminalSnapshot: Codable {
    var cwd: String
}

/// Which of the two apps this is. Only the production app
/// (scripts/build-prod.sh) is Manija; anything else, the development app or
/// the bare binary from `swift run`, is Manija Dev. The name is what the
/// window, the menus and the state folder all use, so the two cannot be
/// mistaken for one another on screen.
enum AppIdentity {
    static let isProduction = Bundle.main.bundleIdentifier == "dev.manija.app"
    static let name = isProduction ? "Manija" : "Manija Dev"
}

extension AppSnapshot {
    /// Each app keeps its own state, so trying a change in the development
    /// app cannot disturb the windows of the app in /Applications.
    static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent(AppIdentity.name).appendingPathComponent("state.json")
    }

    static func load() -> AppSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        if let snapshot = try? JSONDecoder().decode(AppSnapshot.self, from: data) { return snapshot }
        // Damaged, or written by a newer version: the next save writes over
        // it, so a copy is kept beside it.
        write(data, to: fileURL.deletingLastPathComponent().appendingPathComponent("state.unreadable.json"))
        return nil
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        Self.write(data, to: Self.fileURL)
    }

    /// Writes the state for its owner alone to read, whole or not at all:
    /// it holds the folders worked in and the commands that start each
    /// agent again. Made beside it under another name, readable by no one
    /// else from the start, and then given its name.
    @discardableResult
    static func write(_ data: Data, to url: URL) -> Bool {
        let beside = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)").path
        let descriptor = open(beside, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard (try? handle.write(contentsOf: data)) != nil else {
            unlink(beside)
            return false
        }
        // On the disk before it takes the name: named first, a power cut
        // could leave the name on a file with nothing in it yet.
        try? handle.synchronize()
        guard (try? handle.close()) != nil, rename(beside, url.path) == 0 else {
            unlink(beside)
            return false
        }
        return true
    }
}

extension WindowState {
    func snapshot(frame: CGRect?, desktop: String?) -> WindowSnapshot {
        WindowSnapshot(
            frame: frame,
            desktop: desktop,
            title: title,
            sidebarWidth: sidebarWidth,
            sidebarShown: sidebarShown,
            panelShown: panelShown,
            panelWidth: panelWidth,
            panelTab: panelTab.rawValue,
            theme: palette.id,
            spaces: spaces.map(\.snapshot),
            activeSpace: spaces.firstIndex { $0.id == activeSpaceID }
        )
    }
}

extension Space {
    var snapshot: SpaceSnapshot {
        SpaceSnapshot(
            name: name,
            emoji: emoji,
            tabs: tabs.map { tab in
                // Which of its terminals and files has the keyboard: for a
                // tab of terminals alone, as it was saved before.
                TabSnapshot(layout: tab.root.snapshot(among: terminals),
                            focused: tab.panes.firstIndex { $0.id == tab.focusedID }, shares: tab.shares)
            },
            activeTab: tabs.firstIndex { $0.id == activeTabID }
        )
    }
}

extension PaneNode {
    /// `terminals`: its space's, among which a viewer's own is saved by number.
    @MainActor func snapshot(among terminals: [TerminalSession]) -> PaneSnapshot {
        switch self {
        case let .leaf(terminal):
            return PaneSnapshot(cwd: terminal.cwd, agent: terminal.resume)
        case let .split(axis, first, second):
            return PaneSnapshot(axis: axis, panes: [first.snapshot(among: terminals), second.snapshot(among: terminals)])
        case let .viewer(viewer):
            var saved = PaneSnapshot(cwd: viewer.folder, file: viewer.path)
            saved.origin = terminals.firstIndex { $0.id == viewer.origin }
            return saved
        }
    }
}
