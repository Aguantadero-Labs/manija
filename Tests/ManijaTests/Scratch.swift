import Foundation

/// Files and processes the tests make and clean up after themselves.
enum Scratch {
    /// A new empty folder, removed when `body` returns.
    static func folder<T>(_ body: (String) throws -> T) rethrows -> T {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("manija-tests-\(UUID().uuidString)").path
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: path) }
        // The real path: /var is a link to /private/var, and git says the latter.
        return try body((path as NSString).resolvingSymlinksInPath)
    }

    static func write(_ text: String, to path: String) {
        try? FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: path, contents: Data(text.utf8))
    }

    /// Runs a program and returns what it printed, or nil if it failed.
    @discardableResult
    static func run(_ executable: String, _ arguments: [String], in folder: String? = nil) -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let folder { process.currentDirectoryURL = URL(fileURLWithPath: folder) }
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    /// Where a program is installed, if it is.
    static func find(_ name: String) -> String? {
        ["/bin", "/usr/bin", "/opt/homebrew/bin", "/usr/local/bin"].map { "\($0)/\(name)" }
            .first(where: FileManager.default.isExecutableFile)
    }
}
