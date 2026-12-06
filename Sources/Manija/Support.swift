import AppKit
import Foundation
import os

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

func isDirectory(_ path: String) -> Bool {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
}

/// The home folder, read once: paths are shortened with it on every redraw.
let homeFolder = NSHomeDirectory()

/// A path with the home folder as "~".
func shortPath(_ path: String, home: String = homeFolder) -> String {
    path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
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
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value,
              let modified = attributes[.modificationDate] as? Date else { return nil }
        if let kept = entries.withLockUnchecked({ $0[path] }), kept.size == size, kept.modified == modified { return kept.value }
        let value = compute(path)
        entries.withLockUnchecked { kept in
            if kept.count > 512 { kept.removeAll() }
            kept[path] = Entry(size: size, modified: modified, value: value)
        }
        return value
    }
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
