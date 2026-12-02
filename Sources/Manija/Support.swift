import Foundation

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

func isDirectory(_ path: String) -> Bool {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
}

/// A path with the home folder as "~".
func shortPath(_ path: String, home: String = NSHomeDirectory()) -> String {
    path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

/// What is in a folder, as full paths, the last name first: for folders
/// named by date, the newest first. None when it cannot be read.
func folderEntries(_ path: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted(by: >).map { "\(path)/\($0)" }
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
