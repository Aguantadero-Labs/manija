import AppKit
import Foundation
import os

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// Holds an object that must be let go of on the main thread, a view say,
/// for a keeper whose own last reference can be dropped anywhere: a
/// terminal's is sometimes dropped by a task reading files off it.
final class MainReleased<Value: AnyObject>: @unchecked Sendable {
    var value: Value?

    deinit {
        guard !Thread.isMainThread, let value else { return }
        nonisolated(unsafe) let held = value
        DispatchQueue.main.async { _ = held }
    }
}

/// What a double click on a window's title bar does: the person's choice in
/// System Settings (Desktop & Dock), which macOS keeps for every app.
enum TitleBarDoubleClick: Equatable {
    case zoom, minimize, nothing

    static var chosen: TitleBarDoubleClick {
        TitleBarDoubleClick(setting: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick"))
    }

    /// `setting`: Maximize, Fill, Minimize or None; nothing until it is
    /// changed, which zooms. Fill zooms too: there is no asking macOS to
    /// fill the screen with a window, and this app's windows zoom to all of it.
    init(setting: String?) {
        switch setting {
        case "Minimize": self = .minimize
        case "None": self = .nothing
        default: self = .zoom
        }
    }
}

/// Which scroll bars the app's lists and pages get. macOS has two kinds: one
/// that lies over the content, with nothing behind it, and shows while it
/// scrolls; and one in a track of its own beside the content, there all the
/// time. Which one is the person's choice in System Settings > Appearance
/// (Show scroll bars), and left on Automatic it is the track whenever a
/// mouse is connected. The track is a strip in the system's grey, square at
/// both ends, down the edge of a pane that is otherwise the theme's. So the
/// app asks for the first kind, unless the person chose Always.
enum ScrollBars {
    /// The setting, in the defaults macOS keeps for every app.
    static let key = "AppleShowScrollBars"

    /// What AppKit is told in place of `setting`, or nil to leave it.
    /// `setting`: Automatic, WhenScrolling or Always; nothing until it is
    /// changed, which is Automatic.
    static func choice(over setting: String?) -> String? {
        setting == "Always" ? nil : "WhenScrolling"
    }

    /// Run at launch, before any view is made: AppKit keeps what it first
    /// reads. The choice goes among the defaults of the launch arguments,
    /// which are read before the person's own and are never saved, so
    /// nothing is written to anyone's settings.
    static func choose(_ defaults: UserDefaults = .standard) {
        guard let choice = choice(over: defaults.string(forKey: key)) else { return }
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[key] = choice
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }
}

func isDirectory(_ path: String) -> Bool {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
}

/// The folder at `path`, or the nearest one above it that is there: a
/// file's own folder, and for a path that is gone the first folder up that
/// is left. Nil for a path that does not start at the root.
func nearestFolder(to path: String) -> String? {
    // As written: made standard, `/private/tmp` would come back as `/tmp`.
    var folder = path
    guard folder.hasPrefix("/") else { return nil }
    while folder != "/", !isDirectory(folder) { folder = (folder as NSString).deletingLastPathComponent }
    return folder
}

/// The home folder, read once: paths are shortened with it on every redraw.
let homeFolder = NSHomeDirectory()

/// A path with the home folder as "~".
func shortPath(_ path: String, home: String = homeFolder) -> String {
    path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

/// A file's size and dates.
struct FileDates: Equatable {
    let size: UInt64
    let made: Date
    let modified: Date
}

/// A file's size and dates from one `lstat`, for the files an agent's read
/// goes through: every sub-agent its conversation ever had, each time.
/// `FileManager.attributesOfItem` gives them too, with the names of the
/// file's owner and group and its extended attributes, each looked up
/// apart: 44 µs a file against 1.7 µs (`Benchmarks.look`). Like it, a link
/// is not followed. Nil when the file cannot be looked at.
func fileDates(_ path: String) -> FileDates? {
    var info = stat()
    guard lstat(path, &info) == 0 else { return nil }
    func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000)
    }
    return FileDates(size: UInt64(max(info.st_size, 0)), made: date(info.st_birthtimespec), modified: date(info.st_mtimespec))
}

/// What is in a folder, as full paths, the last name first: for folders
/// named by date, the newest first. None when it cannot be read.
func folderEntries(_ path: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted(by: >).map { "\(path)/\($0)" }
}

/// The last `bytes` of a file as JSON lines, the last line first, each one
/// whole: a line cut by the start of the window is left out.
func lastLines(of path: String, bytes: UInt64) -> [Substring] {
    guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
    defer { try? handle.close() }
    let size = (try? handle.seekToEnd()) ?? 0
    let start = size > bytes ? size - bytes : 0
    try? handle.seek(toOffset: start)
    let text = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    var lines = text.split(separator: "\n")
    if start > 0, !lines.isEmpty { lines.removeFirst() }
    return lines.reversed()
}

/// Something worked out from a file, kept until the file changes. What an
/// agent keeps on disk is looked at once a second, and is mostly the same as
/// a second ago.
final class FileMemo<Value> {
    private struct Entry {
        let size: UInt64
        let modified: Date
        let value: Value
    }

    private let entries = OSAllocatedUnfairLock(initialState: [String: Entry]())

    /// The value for the file as it is now: the kept one if the file has not
    /// changed, else `compute`'s. Nil when the file cannot be looked at.
    func value(for path: String, compute: (String) -> Value) -> Value? {
        guard let dates = fileDates(path) else { return nil }
        if let kept = entries.withLockUnchecked({ $0[path] }), kept.size == dates.size, kept.modified == dates.modified { return kept.value }
        let value = compute(path)
        entries.withLockUnchecked { kept in
            if kept.count > 512 { kept.removeAll() }
            kept[path] = Entry(size: dates.size, modified: dates.modified, value: value)
        }
        return value
    }
}

/// Values by key, the newest `limit` of them: one more put in drops the one
/// put in longest ago. For what the fold of a conversation keeps, which
/// only grows: emptied at a limit instead, it lost the entry just made
/// with the old ones.
struct Newest<Key: Hashable, Value: Equatable>: Equatable {
    let limit: Int
    private(set) var values: [Key: Value] = [:]
    /// The keys, the one put in longest ago first.
    private var order: [Key] = []

    init(limit: Int) {
        self.limit = limit
    }

    var isEmpty: Bool { values.isEmpty }
    var count: Int { values.count }

    /// Setting one that is there keeps its place; nil takes it out.
    subscript(key: Key) -> Value? {
        get { values[key] }
        set {
            guard let newValue else { return _ = removeValue(forKey: key) }
            if values.updateValue(newValue, forKey: key) == nil { order.append(key) }
            while order.count > limit { values[order.removeFirst()] = nil }
        }
    }

    @discardableResult
    mutating func removeValue(forKey key: Key) -> Value? {
        guard let value = values.removeValue(forKey: key) else { return nil }
        if let index = order.firstIndex(of: key) { order.remove(at: index) }
        return value
    }
}

/// A file of JSON lines read from its end: the first time back from the
/// end, a step at a time, until a line holds one of `until` (at most
/// `reach`), and after that only what was added. The lines that hold one of `markers` are
/// handed to `fold`, oldest first, with what it made of those before. So a
/// setting written with every answer is had at once, however long the
/// conversation, and following it costs only what is added.
final class TailLog<State>: @unchecked Sendable {
    typealias Fold = (_ state: inout State, _ lines: [Data], _ context: Date?) -> Void

    private struct Progress {
        var offset: UInt64
        /// A line not yet ended when the file was last read.
        var carry = Data()
        var state: State
    }

    private let markers: [Data]
    private let until: [Data]
    private let initial: State
    private let reach: UInt64
    private let step: UInt64
    private let fold: Fold
    private let progress = OSAllocatedUnfairLock(initialState: [String: Progress]())

    init(markers: [String], until: [String], initial: State, reach: UInt64 = 4 << 20, step: UInt64 = 256 << 10, fold: @escaping Fold) {
        self.markers = markers.map { Data($0.utf8) }
        self.until = until.map { Data($0.utf8) }
        self.initial = initial
        self.reach = reach
        self.step = step
        self.fold = fold
    }

    /// What the file says as of now; nil when it cannot be read.
    func read(_ path: String, context: Date? = nil) -> State? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        var known = progress.withLockUnchecked { $0[path] }
        // Smaller than where it stopped: written again from the start.
        if let kept = known, size < kept.offset { known = nil }
        var data: Data
        var state: Progress
        if var kept = known {
            guard size > kept.offset else { return kept.state }
            try? handle.seek(toOffset: kept.offset)
            data = kept.carry
            data.append((try? handle.read(upToCount: Int(size - kept.offset))) ?? Data())
            kept.offset = size
            state = kept
        } else {
            // Begun inside a line, that part is not one.
            var start = size
            var read = Data()
            data = Data()
            while start > 0, size - start < reach, !until.contains(where: { data.range(of: $0) != nil }) {
                let from = start - min(step, start)
                try? handle.seek(toOffset: from)
                var chunk = (try? handle.read(upToCount: Int(start - from))) ?? Data()
                chunk.append(read)
                read = chunk
                start = from
                data = start == 0 ? read : read.firstIndex(of: UInt8(ascii: "\n")).map { Data(read[($0 + 1)...]) } ?? Data()
            }
            state = Progress(offset: size, state: initial)
        }
        var lines: [Data] = []
        var start = data.startIndex
        while let end = data[start...].firstIndex(of: UInt8(ascii: "\n")) {
            let line = data[start ..< end]
            start = end + 1
            if markers.contains(where: { line.range(of: $0) != nil }) { lines.append(Data(line)) }
        }
        state.carry = Data(data[start...])
        if !lines.isEmpty { fold(&state.state, lines, context) }
        progress.withLockUnchecked { all in
            if all.count > 64 { all.removeAll() }
            all[path] = state
        }
        return state.state
    }

    /// Forgets every file, for the tests.
    func reset() { progress.withLockUnchecked { $0.removeAll() } }
}

/// Runs another program and waits for it, with a limit.
enum Subprocess {
    struct Result {
        let status: Int32
        let output: Data
    }

    /// Runs `executable` to its end and returns its exit status and what it
    /// printed. Nil if it could not be started, or was still running after
    /// `timeout` seconds and was stopped: a program that hangs (a network
    /// folder, a lock) must not hold up whoever asked, nor pile up behind
    /// the next one asked. Nothing is read from it but its output.
    static func run(
        _ executable: String, _ arguments: [String], in folder: String? = nil,
        environment: [String: String]? = nil, timeout: TimeInterval
    ) -> Result? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let folder { process.currentDirectoryURL = URL(fileURLWithPath: folder) }
        if let environment { process.environment = environment }
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        guard process.terminationReason == .exit else { return nil }
        return Result(status: process.terminationStatus, output: data)
    }
}

/// How the panels that look again every few seconds (the Git and Outputs
/// tabs) pace themselves. While the app is in front they look as often as
/// they ask; while it is not, nobody is reading them, so they wait until it
/// comes back to the front, and at most `away` seconds. Coming back, they
/// look at once.
enum Refresh {
    static let away: Double = 20

    @MainActor static func pause(_ seconds: Double) async {
        guard let app = NSApp as NSApplication?, !app.isActive else {
            try? await Task.sleep(for: .seconds(seconds))
            return
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { try? await Task.sleep(for: .seconds(max(seconds, away))) }
            group.addTask {
                for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) { break }
            }
            await group.next()
            group.cancelAll()
        }
    }
}
