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

/// A file on disk, open to be read; nil for what is not there and for
/// anything that is not a file. The name is someone else's: an agent's
/// session, a `.git` in a folder a terminal is in. It can lead to a pipe,
/// where opening waits for a writer, or to a device that never ends. So it
/// is opened without waiting, and what was opened is what is asked about.
func regularFile(_ path: String) -> FileHandle? {
    let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
    return handle
}

/// The start of such a file, `limit` bytes at most; nil when it is not one.
func fileStart(_ path: String, limit: Int) -> Data? {
    guard let handle = regularFile(path) else { return nil }
    defer { try? handle.close() }
    return (try? handle.read(upToCount: limit)) ?? Data()
}

/// What is in a folder, as full paths, the last name first: for folders
/// named by date, the newest first. None when it cannot be read.
func folderEntries(_ path: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted(by: >).map { "\(path)/\($0)" }
}

/// The last `bytes` of a file as JSON lines, the last line first, each one
/// whole: a line cut by the start of the window is left out.
func lastLines(of path: String, bytes: UInt64) -> [Substring] {
    guard let handle = regularFile(path) else { return [] }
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

    private let entries = OSAllocatedUnfairLock(initialState: LastUsed<String, Entry>(limit: 512))

    /// The value for the file as it is now: the kept one if the file has not
    /// changed, else `compute`'s. Nil when the file cannot be looked at.
    func value(for path: String, compute: (String) -> Value) -> Value? {
        guard let dates = fileDates(path) else { return nil }
        if let kept = entries.withLockUnchecked({ $0.use(path) }), kept.size == dates.size, kept.modified == dates.modified { return kept.value }
        let value = compute(path)
        entries.withLockUnchecked { $0.keep(Entry(size: dates.size, modified: dates.modified, value: value), for: path) }
        return value
    }
}

/// Values by key, the `limit` used last: past that, the ones used longest
/// ago are dropped, a quarter at a time so that it is not done for each one
/// more. For what is kept of a file being followed (how far it was read,
/// what was made of it): emptied whole at a limit instead, every file still
/// followed was read again from its start, and with more files followed than
/// the limit that happened at every look.
///
/// The limit has to hold everything that is gone through in turn: keys
/// used one after another, round and round, and more of them than the
/// limit, are each forgotten just before their turn comes, so none is ever
/// found. What is read as a set (a conversation's files) is kept as one
/// value under one key for that (`OutputLog`).
struct LastUsed<Key: Hashable, Value> {
    let limit: Int
    private var entries: [Key: (value: Value, used: UInt64)] = [:]
    private var clock: UInt64 = 0

    init(limit: Int) {
        self.limit = limit
    }

    var count: Int { entries.count }

    /// The value kept for `key`, which counts as a use of it.
    mutating func use(_ key: Key) -> Value? {
        guard let index = entries.index(forKey: key) else { return nil }
        clock += 1
        entries.values[index].used = clock
        return entries.values[index].value
    }

    mutating func keep(_ value: Value, for key: Key) {
        clock += 1
        entries[key] = (value, clock)
        forget()
    }

    /// Changes the value kept for `key` where it is, from `fresh` when
    /// there is none, which counts as a use of it: a value that holds many
    /// is not copied whole for one of them.
    mutating func change(_ key: Key, from fresh: @autoclosure () -> Value, _ change: (inout Value) -> Void) {
        clock += 1
        // Taken out first, so that it is held once while it is changed.
        var value = entries.removeValue(forKey: key)?.value ?? fresh()
        change(&value)
        entries[key] = (value, clock)
        forget()
    }

    private mutating func forget() {
        guard entries.count > limit else { return }
        let oldest = entries.map { (key: $0.key, used: $0.value.used) }.sorted { $0.used < $1.used }
        for entry in oldest.prefix(entries.count - limit + limit / 4) { entries[entry.key] = nil }
    }

    mutating func removeAll() {
        entries.removeAll()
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
    private let progress: OSAllocatedUnfairLock<LastUsed<String, Progress>>

    /// `files`: how many files are followed at once before the one read
    /// longest ago is forgotten, and read from its end again if asked for.
    init(
        markers: [String], until: [String], initial: State, reach: UInt64 = 4 << 20, step: UInt64 = 256 << 10,
        files: Int = 512, fold: @escaping Fold
    ) {
        progress = OSAllocatedUnfairLock(initialState: LastUsed(limit: files))
        self.markers = markers.map { Data($0.utf8) }
        self.until = until.map { Data($0.utf8) }
        self.initial = initial
        self.reach = reach
        self.step = step
        self.fold = fold
    }

    /// What the file says as of now; nil when it cannot be read.
    func read(_ path: String, context: Date? = nil) -> State? {
        guard let handle = regularFile(path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        var known = progress.withLockUnchecked { $0.use(path) }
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
            // Begun inside a line, that part is not one: `whole` is where
            // the first whole line of what was read starts.
            var start = size
            var read = Data()
            var whole = 0
            let longest = until.map(\.count).max() ?? 0
            var found = false
            while start > 0, size - start < reach, !found {
                let from = start - min(step, start)
                try? handle.seek(toOffset: from)
                var chunk = (try? handle.read(upToCount: Int(start - from))) ?? Data()
                // Looked through before, from `whole` on: a line of `until`
                // new to this step starts before that.
                let seen = chunk.count + whole
                chunk.append(read)
                read = chunk
                start = from
                whole = start == 0 ? 0 : read.firstIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? read.count
                let fresh = read[whole ..< max(whole, min(read.count, seen + max(longest, 1) - 1))]
                found = until.contains { fresh.range(of: $0) != nil }
            }
            data = whole == 0 ? read : Data(read[whole...])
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
        // What parsing the lines leaves behind is freed here, not whenever
        // the thread that read them next lets go of it.
        if !lines.isEmpty { autoreleasepool { fold(&state.state, lines, context) } }
        progress.withLockUnchecked { $0.keep(state, for: path) }
        return state.state
    }

    /// Forgets every file, for the tests.
    func reset() { progress.withLockUnchecked { $0.removeAll() } }
}

/// Runs another program and waits for it, with a limit.
enum Subprocess {
    struct Result {
        /// What it ended with; 0 when `cut`, as it was stopped by then.
        let status: Int32
        let output: Data
        /// Whether it printed more than was asked for.
        let cut: Bool
    }

    /// Runs `executable` to its end and returns its exit status and what it
    /// printed. Nil if it could not be started, or was still running after
    /// `timeout` seconds and was stopped: a program that hangs (a network
    /// folder, a lock) must not hold up whoever asked, nor pile up behind
    /// the next one asked. Nothing is read from it but its output, and of
    /// that at most `limit` bytes: it is stopped once it has printed more,
    /// so that a file of any size diffed, or a folder of any size listed,
    /// is not all held here to show its first lines.
    ///
    /// It runs in a process group of its own, and stopping it stops the
    /// group: git hands work to programs of its own, which would go on
    /// after it, holding its output open.
    static func run(
        _ executable: String, _ arguments: [String], in folder: String? = nil,
        environment: [String: String]? = nil, timeout: TimeInterval, limit: Int = .max
    ) -> Result? {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { return nil }
        // Not for a program started meanwhile by anything else (a new
        // terminal's shell): one that took the writing end would hold it
        // open for its life, and this would wait out its time for an end
        // that had come. The program run here gets it as its output, which
        // is a copy and stays open.
        for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        let reading = ends[0]
        defer { close(reading) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, ends[1], 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        if let folder { posix_spawn_file_actions_addchdir_np(&actions, folder) }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // A group of its own, none of the app's open files but the three
        // above, and no signal held back or ignored because the app does.
        var every = sigset_t()
        var none = sigset_t()
        sigfillset(&every)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attributes, &every)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(
            &attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        )

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = (environment ?? ProcessInfo.processInfo.environment).map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let started = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        close(ends[1])
        guard started == 0 else { return nil }

        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(timeout, 0) * 1_000_000_000)
        var output = Data()
        var cut = false
        var late = false
        var buffer = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { late = true; break }
            var waiting = pollfd(fd: reading, events: Int16(POLLIN), revents: 0)
            let ready = poll(&waiting, 1, Int32(min((deadline - now) / 1_000_000 + 1, 60_000)))
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { break }
            let count = read(reading, &buffer, buffer.count)
            if count < 0, errno == EINTR || errno == EAGAIN { continue }
            guard count > 0 else { break }
            let room = limit - output.count
            output.append(buffer, count: min(count, room))
            if count > room { cut = true; break }
        }
        // Its output is closed, or it is being stopped: either way it is
        // waited for, briefly, and then made to go.
        if cut || late { killpg(pid, SIGTERM) }
        let patience = cut || late ? DispatchTime.now().uptimeNanoseconds + 2_000_000_000 : deadline
        var status: Int32 = 0
        var pause: UInt32 = 200
        while true {
            let ended = waitpid(pid, &status, WNOHANG)
            if ended == pid { break }
            if ended < 0, errno != EINTR { return nil }
            if DispatchTime.now().uptimeNanoseconds >= patience {
                late = late || !cut
                killpg(pid, SIGKILL)
                while waitpid(pid, &status, 0) < 0, errno == EINTR {}
                break
            }
            usleep(pause)
            pause = min(pause * 2, 20_000)
        }
        if cut { return Result(status: 0, output: output, cut: true) }
        // Stopped, here or by someone else, rather than ended.
        guard !late, status & 0x7F == 0 else { return nil }
        return Result(status: (status >> 8) & 0xFF, output: output, cut: false)
    }
}

/// Whether a window can be watched: some of it is in sight, on a display
/// that is awake, in a session that is the one at the screen. What looks
/// again every few seconds for a reader (the Git and Outputs tabs, a file
/// in the viewer, the usage card) waits while its window cannot be.
@MainActor
final class Sight {
    private(set) var watched = true
    private var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]

    /// Set by the app, as it hears of a change and on its timer.
    func set(_ next: Bool) {
        guard next != watched else { return }
        watched = next
        let all = waiting
        waiting = [:]
        for continuation in all.values { continuation.resume() }
    }

    /// Returns at the next change, or when the task asking is cancelled.
    func change() async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { return continuation.resume() }
                waiting[id] = continuation
            }
        } onCancel: {
            Task { @MainActor in self.waiting.removeValue(forKey: id)?.resume() }
        }
    }

    /// Whether this Mac's screens show anything to anyone: its displays
    /// are awake, and its session is the one at them (another person's is,
    /// after a fast switch of users).
    static var screensOn: Bool {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return false }
        // `kCGSessionOnConsoleKey`, which Swift is not given by name.
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              let onConsole = session["kCGSSessionOnConsoleKey"] as? Bool else { return true }
        return onConsole
    }
}

/// How the panels that look again every few seconds (the Git and Outputs
/// tabs, a file in the viewer) pace themselves. While their window can be
/// watched and the app is in front they look as often as they ask. With
/// another app in front, they wait until this one comes back to the front,
/// and at most `away` seconds: the window may be beside the other app's.
/// While the window cannot be watched at all (`Sight`), nobody is reading
/// them and they do not look: they wait for it, and then look at once.
enum Refresh {
    static let away: Double = 20

    @MainActor static func pause(_ seconds: Double, sight: Sight?) async {
        if let sight, !sight.watched {
            while !sight.watched, !Task.isCancelled { await sight.change() }
            return
        }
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
