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
    var sidebarWidth: CGFloat?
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
        sidebarWidth = try values.decodeIfPresent(CGFloat.self, forKey: .sidebarWidth)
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
}

/// A terminal (`cwd`), or a split (`axis` and its two `panes`).
struct PaneSnapshot: Codable {
    var cwd: String?
    /// The agent that was running in it, and how to resume it.
    var agent: AgentResume?
    var axis: SplitAxis?
    var panes: [PaneSnapshot]?
}

struct TerminalSnapshot: Codable {
    var cwd: String
}

extension AppSnapshot {
    static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Only the production app (scripts/build-prod.sh) uses the production
        // state. Anything else, the development app or the bare binary from
        // `swift run`, keeps its own, so trying a change cannot disturb the
        // windows of the app in /Applications.
        guard Bundle.main.bundleIdentifier == "dev.manijarness.app" else {
            return support.appendingPathComponent("Manijarness Dev").appendingPathComponent("state.json")
        }
        let folder = support.appendingPathComponent("Manijarness")
        // State saved under the app's earlier name, Manija, moves over once.
        let earlier = support.appendingPathComponent("Manija")
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.moveItem(at: earlier, to: folder)
        }
        return folder.appendingPathComponent("state.json")
    }

    static func load() -> AppSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        if let snapshot = try? JSONDecoder().decode(AppSnapshot.self, from: data) { return snapshot }
        // Damaged, or written by a newer version: the next save writes over
        // it, so a copy is kept beside it.
        try? data.write(to: fileURL.deletingLastPathComponent().appendingPathComponent("state.unreadable.json"), options: .atomic)
        return nil
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.fileURL, options: .atomic)
    }
}

extension WindowState {
    func snapshot(frame: CGRect?) -> WindowSnapshot {
        WindowSnapshot(
            frame: frame,
            sidebarWidth: sidebarWidth,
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
                TabSnapshot(layout: tab.root.snapshot, focused: tab.terminals.firstIndex { $0.id == tab.focusedID })
            },
            activeTab: tabs.firstIndex { $0.id == activeTabID }
        )
    }
}

extension PaneNode {
    @MainActor var snapshot: PaneSnapshot {
        switch self {
        case let .leaf(terminal): PaneSnapshot(cwd: terminal.cwd, agent: terminal.resume)
        case let .split(axis, first, second): PaneSnapshot(axis: axis, panes: [first.snapshot, second.snapshot])
        }
    }
}

func isDirectory(_ path: String) -> Bool {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
}
