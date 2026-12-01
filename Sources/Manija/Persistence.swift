import AppKit

/// What is written at quit and read back at launch: every window, its
/// workspaces and where each terminal was. A terminal comes back as a fresh
/// shell in the folder it was in; its screen and running program do not.
struct AppSnapshot: Codable {
    var windows: [WindowSnapshot]
    var activeWindow: Int?
}

struct WindowSnapshot: Codable {
    /// Screen coordinates, as `NSWindow.frame`.
    var frame: CGRect?
    var sidebarWidth: CGFloat?
    /// A `Palette.id`.
    var theme: String?
    var workspaces: [WorkspaceSnapshot]
    var activeWorkspace: Int?
}

struct WorkspaceSnapshot: Codable {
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
    var axis: SplitAxis?
    var panes: [PaneSnapshot]?
}

struct TerminalSnapshot: Codable {
    var cwd: String
}

extension AppSnapshot {
    static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Manija/state.json")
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
            theme: palette.id,
            workspaces: workspaces.map(\.snapshot),
            activeWorkspace: workspaces.firstIndex { $0.id == activeWorkspaceID }
        )
    }
}

extension Workspace {
    var snapshot: WorkspaceSnapshot {
        WorkspaceSnapshot(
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
        case let .leaf(terminal): PaneSnapshot(cwd: terminal.cwd)
        case let .split(axis, first, second): PaneSnapshot(axis: axis, panes: [first.snapshot, second.snapshot])
        }
    }
}

func isDirectory(_ path: String) -> Bool {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
}
