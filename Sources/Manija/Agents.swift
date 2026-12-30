import Darwin
import SwiftUI

/// What a coding agent in a terminal is doing. A terminal with no agent has
/// no status at all.
enum AgentStatus: String {
    /// Thinking, writing or running tools.
    case working
    /// Stopped on a question for the person: a permission, a choice, a trust prompt.
    case waiting
    /// Finished its turn while nobody was looking; turns idle once seen.
    case done
    /// At its prompt, with work it started still running: a monitor, or a
    /// command it sent to the background (`BackgroundTask`).
    case background
    /// At its prompt, nothing new.
    case idle
    /// Its last turn failed: an API error, a rate limit, a bad key.
    case error

    var label: String {
        switch self {
        case .working: "working"
        case .waiting: "waiting for you"
        case .done: "done"
        case .background: "in background"
        case .idle: "idle"
        case .error: "error"
        }
    }
}

/// A coding agent, recognized by the program running in the terminal.
///
/// What Manija knows of some agents and not of others is kept in one table
/// per feature, keyed by these: `AgentConfig.all`, `ModeSpec.all`,
/// `ResumeSpec.all`, `SubAgentSpec.all` and `UsageSpec.all`. Supporting
/// another agent in a feature is one more entry there, under one of the
/// constants below, and one more mark in docs/agent-support.md, which a test
/// holds to the tables.
struct Agent: Hashable {
    let name: String
    /// What its executable, or its script under a runtime, is called.
    let commands: Set<String>
    /// Variables it sets for the programs it runs. They say which session
    /// started a program, not how to start the agent (`isPassedDown`).
    var passedDown: Set<String> = []
    /// Families of those, by how their names start.
    var passedDownPrefixes: [String] = []

    /// An agent is its name, which is what a saved session keeps of it.
    static func == (a: Agent, b: Agent) -> Bool { a.name == b.name }
    func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

extension Agent {
    static let claudeCode = Agent(
        name: "Claude Code", commands: ["claude", "claude-code"],
        passedDown: ["CLAUDECODE", "CLAUDE_PID", "CLAUDE_EFFORT", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT", "CLAUDE_CODE_EXECPATH"],
        passedDownPrefixes: [
            "CLAUDE_CODE_SESSION_", "CLAUDE_CODE_CHILD_", "CLAUDE_CODE_PARENT_", "CLAUDE_CODE_BRIDGE_", "CLAUDE_CODE_MESSAGING_",
        ]
    )
    static let codex = Agent(
        name: "Codex", commands: ["codex"],
        passedDown: ["CODEX_THREAD_ID", "CODEX_INTERNAL_ORIGINATOR_OVERRIDE", "CODEX_MANAGED_BY_NPM", "CODEX_MANAGED_BY_BUN"],
        passedDownPrefixes: ["CODEX_SANDBOX"]
    )
    static let geminiCLI = Agent(name: "Gemini CLI", commands: ["gemini", "gemini-cli"])
    static let openCode = Agent(name: "OpenCode", commands: ["opencode"], passedDown: ["OPENCODE", "OPENCODE_PID"])
    static let amp = Agent(name: "Amp", commands: ["amp"])
    static let cursorAgent = Agent(name: "Cursor Agent", commands: ["cursor-agent"], passedDown: ["CURSOR_AGENT", "CURSOR_TRACE_ID"])
    static let copilotCLI = Agent(name: "Copilot CLI", commands: ["copilot"])
    static let aider = Agent(name: "Aider", commands: ["aider"])
    static let droid = Agent(name: "Droid", commands: ["droid"])
    static let qwenCode = Agent(name: "Qwen Code", commands: ["qwen", "qwen-code"])
    static let goose = Agent(name: "Goose", commands: ["goose"])
    static let crush = Agent(name: "Crush", commands: ["crush"])
    static let pi = Agent(name: "Pi", commands: ["pi"], passedDown: ["PI_CODING_AGENT", "PI_VERSION", "PI_PACKAGE_DIR"])

    /// Every agent recognized, in the order the docs list them.
    static let known: [Agent] = [
        claudeCode, codex, geminiCLI, openCode, amp, cursorAgent, copilotCLI, aider, droid, qwenCode, goose, crush, pi,
    ]

    /// The agent saved under this name (`AgentResume.agent`, `AgentAccount.agent`).
    static func named(_ name: String) -> Agent? { known.first { $0.name == name } }

    /// Set for the programs it runs by more than one agent.
    private static let passedDownByAny: Set<String> = ["AI_AGENT"]

    /// Whether a variable is one an agent sets for the programs it runs.
    static func isPassedDown(_ name: String) -> Bool {
        passedDownByAny.contains(name)
            || known.contains { $0.passedDown.contains(name) || $0.passedDownPrefixes.contains(where: name.hasPrefix) }
    }

    /// Programs that run an agent's script, told apart from the script by name.
    private static let runtimes: Set<String> = ["node", "bun", "deno", "python", "npx", "uv", "uvx"]

    /// Whether a program is one of those, with its version in its name or
    /// not ("python3.12", "node22").
    static func isRuntime(_ name: String) -> Bool {
        let bare = name.lowercased()
        return runtimes.contains(String(bare.prefix { !$0.isNumber && $0 != "." }))
            && bare.drop { !$0.isNumber && $0 != "." }.allSatisfy { $0.isNumber || $0 == "." }
    }

    /// A process's own name, as the kernel keeps it; "" when it is gone.
    static func processName(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        return proc_name(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    /// The agent `pid` is, going by its name, its executable's path and,
    /// under a runtime such as node, the script it was given.
    static func identify(pid: pid_t) -> Agent? {
        identify(name: processName(pid)) { processDetails(pid) }
    }

    /// The agent a process called `name` is. Its `details` are read only
    /// when the name does not say, since that takes far longer.
    static func identify(name: String, details: () -> ProcessDetails) -> Agent? {
        let name = name.lowercased()
        if let agent = known.first(where: { $0.commands.contains(name) }) { return agent }

        // A native build can run under its version's name (".../claude/versions/2.1.0"),
        // and a script under its runtime's: the paths tell.
        let process = details()
        var paths = [process.executable] + process.arguments.prefix(1)
        if isRuntime(name) { paths += process.arguments.dropFirst().prefix(2) }
        return paths.lazy.compactMap(agent(at:)).first
    }

    /// The agent a path names: by its last part ("/opt/homebrew/bin/claude",
    /// "aider.py"), as a version of one (".../claude/versions/2.1.0"), or as a
    /// file of its package (".../node_modules/@openai/codex/bin/codex.js").
    /// A folder that merely shares an agent's name ("~/work/codex/train.py",
    /// "/Users/claude") does not count.
    static func agent(at path: String) -> Agent? {
        let parts = path.lowercased().split(separator: "/").map(String.init)
        func named(_ part: String?) -> Agent? {
            guard let part else { return nil }
            let stem = part.split(separator: ".").first.map(String.init) ?? part
            return known.first { $0.commands.contains(stem) }
        }
        if let agent = named(parts.last) { return agent }
        if parts.count >= 3, parts[parts.count - 2] == "versions", parts[parts.count - 1].first?.isNumber == true,
           let agent = named(parts[parts.count - 3]) { return agent }
        if let modules = parts.lastIndex(of: "node_modules") {
            // The package, past its scope if it has one ("@openai/codex").
            let package = parts.dropFirst(modules + 1).first { !$0.hasPrefix("@") }
            if let agent = named(package) { return agent }
        }
        return nil
    }

    /// A process's executable path, argv and the environment it started
    /// with, from the kernel. Empty when it is gone or not this user's.
    static func processDetails(_ pid: pid_t) -> ProcessDetails {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return ProcessDetails() }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return ProcessDetails() }
        return ProcessDetails(procArgs: Array(bytes.prefix(size)))
    }
}

/// The processes of a terminal's foreground job, where its agent is looked for.
///
/// The terminal says which process group is in front, and so which job: one
/// program, a pipeline, or a launcher and what it starts (`ollama launch pi`,
/// `npx codex`, a script). The agent can be any process of that group, not
/// only its leader, or one in front on a terminal of its own that one of them
/// opened (`script`, `expect`). They are listed nearest the top first, so an
/// agent comes before the agents and tools it runs itself. A job in the
/// background, or a daemon on no terminal, is not part of it.
enum ForegroundJob {
    /// What the search needs to know of a process.
    struct Process: Equatable {
        var parent: pid_t
        /// Whether it is in the foreground of the terminal it is on.
        var inFront: Bool
    }

    /// The most processes looked at: a build can run hundreds.
    static let limit = 64

    /// The job of process group `group`, whose processes are `members`,
    /// breadth first from its top: the leader, then the rest of the group's
    /// tops (a pipeline's other programs) in the order they started.
    static func processes(
        group: pid_t, members: [pid_t], read: (pid_t) -> Process?, children: (pid_t) -> [pid_t]
    ) -> [pid_t] {
        var known: [pid_t: Process?] = [:]
        func process(_ pid: pid_t) -> Process? {
            if let process = known[pid] { return process }
            let process = read(pid)
            known[pid] = process
            return process
        }
        let inGroup = Set(members)
        let tops = members
            .filter { process($0).map { !inGroup.contains($0.parent) } ?? false }
            .sorted { ($0 != group ? 1 : 0, $0) < ($1 != group ? 1 : 0, $1) }
        var order: [pid_t] = []
        var queued = Set(tops)
        var queue = tops[...]
        while let pid = queue.popFirst(), order.count < limit {
            order.append(pid)
            for child in children(pid).sorted() where !queued.contains(child) {
                guard inGroup.contains(child) || process(child)?.inFront == true else { continue }
                queued.insert(child)
                queue.append(child)
            }
        }
        return order
    }

    /// The job in front of a terminal, given its process group.
    static func processes(group: pid_t) -> [pid_t] {
        let members = members(of: group)
        return processes(group: group, members: members.isEmpty ? [group] : members, read: read, children: ProcessFiles.children)
    }

    /// The processes of a group.
    static func members(of group: pid_t) -> [pid_t] {
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: 256)
        let filled = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), &pids, Int32(pids.count * stride))
        guard filled > 0 else { return [] }
        // A size in bytes, unlike `proc_listchildpids`'s count.
        return pids.prefix(Int(filled) / stride).filter { $0 > 0 }
    }

    /// Its parent, and whether it is in front of a terminal; nil when it is
    /// gone. Read as `ps` reads it, so that `login`, which runs as root and
    /// leads the group in front once a shell `exec`s an agent, is read too.
    static func read(_ pid: pid_t) -> Process? {
        guard let info = ProcessFiles.kernelInfo(of: pid) else { return nil }
        let process = info.kp_eproc
        let onTerminal = process.e_tdev != -1 && process.e_tpgid > 0
        return Process(parent: process.e_ppid, inFront: onTerminal && process.e_pgid == process.e_tpgid)
    }
}

/// How a process was started: what the kernel keeps of it.
struct ProcessDetails: Equatable {
    var executable = ""
    var arguments: [String] = []
    var environment: [String: String] = [:]

    /// Nothing could be read: the process is gone, or is not this user's.
    var isEmpty: Bool { executable.isEmpty && arguments.isEmpty }
}

extension ProcessDetails {
    /// Reads the kernel's `KERN_PROCARGS2` layout: the argument count, the
    /// executable's path, padding, the arguments, then the environment as
    /// NAME=value up to an empty string, each ending in a zero byte.
    ///
    /// A program that renames itself as node does (`process.title`, which Pi
    /// sets to "pi") writes its new name over its arguments and fills the
    /// rest of them with zero bytes. Its arguments are lost then, and only the
    /// new name is kept; its environment is after the zeros, and is read.
    init(procArgs bytes: [UInt8]) {
        guard bytes.count > 4 else { return }
        let count = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var index = 4
        func next() -> String {
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            defer { index += 1 }
            return String(decoding: bytes[start ..< index], as: UTF8.self)
        }
        executable = next()
        while index < bytes.count, bytes[index] == 0 { index += 1 }
        while arguments.count < count, index < bytes.count { arguments.append(next()) }
        // Empty arguments and still zeros past them: they were written over.
        // (One zero alone is an empty environment's end, and stops the
        // reading below.)
        if arguments.count > 1, arguments.last == "", index + 1 < bytes.count, bytes[index] == 0, bytes[index + 1] == 0 {
            while index < bytes.count, bytes[index] == 0 { index += 1 }
            while arguments.count > 1, arguments.last == "" { arguments.removeLast() }
        }
        while index < bytes.count {
            let entry = next()
            guard let equals = entry.firstIndex(of: "=") else { break }
            environment[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
        }
    }
}

/// Where an agent keeps its configuration, and so the account it runs under.
/// Resume, usage and sub-agents all start from there, so it is said once per
/// agent here, in `AgentConfig.all`, and not by each of them.
struct AgentConfig {
    /// The variable that moves its whole configuration, and so its account.
    var accountVariable: String?
    /// Where its configuration is, given the environment and the home folder.
    var locate: (_ environment: [String: String], _ home: String) -> String
    /// Variables with these prefixes are its settings.
    var prefixes: [String]

    static let all: [Agent: AgentConfig] = [
        .claudeCode: AgentConfig(
            accountVariable: "CLAUDE_CONFIG_DIR",
            locate: { $0["CLAUDE_CONFIG_DIR"] ?? $1 + "/.claude" },
            prefixes: ["CLAUDE_", "ANTHROPIC_"]
        ),
        .codex: AgentConfig(
            accountVariable: "CODEX_HOME",
            locate: { $0["CODEX_HOME"] ?? $1 + "/.codex" },
            prefixes: ["CODEX_", "OPENAI_"]
        ),
        .pi: AgentConfig(
            accountVariable: "PI_CODING_AGENT_DIR",
            locate: { $0["PI_CODING_AGENT_DIR"] ?? $1 + "/.pi/agent" },
            prefixes: ["PI_"]
        ),
        .openCode: AgentConfig(
            accountVariable: nil,
            locate: { ($0["XDG_DATA_HOME"] ?? $1 + "/.local/share") + "/opencode" },
            prefixes: ["OPENCODE_"]
        ),
        .cursorAgent: AgentConfig(
            accountVariable: nil,
            locate: { _, home in home + "/.cursor" },
            prefixes: ["CURSOR_"]
        ),
    ]

    /// The configuration folder of a process with this environment.
    func root(in environment: [String: String]) -> String {
        locate(environment, environment["HOME"] ?? NSHomeDirectory())
    }

    /// Variables outside every agent's prefixes that still move where an
    /// agent keeps things, or which cloud account it bills.
    static let sharedSettings: Set<String> = [
        "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "AWS_PROFILE", "AWS_REGION", "CLOUD_ML_REGION",
    ]

    /// Whether a variable is one that decides how this agent runs: what a
    /// resume keeps, and the only thing it may set.
    func isSetting(_ name: String) -> Bool {
        name == "HOME" || Self.sharedSettings.contains(name) || prefixes.contains(where: name.hasPrefix)
    }

    /// Whether a variable holds a credential, going by the words its name is
    /// made of: `ANTHROPIC_API_KEY` and `ANTHROPIC_CUSTOM_HEADERS` (which
    /// carry a gateway's login) do, `CLAUDE_CODE_MAX_OUTPUT_TOKENS`, a count,
    /// does not. Their values are never saved or typed.
    static func isCredential(_ name: String) -> Bool {
        let secret: Set<Substring> = [
            "KEY", "APIKEY", "TOKEN", "SECRET", "PASSWORD", "PASSWD", "CREDENTIAL", "CREDENTIALS", "HEADER", "HEADERS",
        ]
        return name.uppercased().split(separator: "_").contains { secret.contains($0) }
    }
}

extension Dictionary where Key == Agent {
    /// The entry for the agent saved under this name.
    subscript(named name: String) -> Value? {
        Agent.named(name).flatMap { self[$0] }
    }
}

/// Reads an agent's state off what it shows: its window title and the bottom
/// of its screen. The same signals Herdr matches on, as one set of rules for
/// every agent rather than a manifest each.
enum AgentScreen {
    /// How many of a screen's last lines are read.
    static let depth = 14

    /// The bottom of a screen: its last lines with anything on them, in
    /// lower case. Read from the end, and only as far up as the lines kept:
    /// the rest of the screen is not gone through, nor put in lower case.
    static func recent(_ screen: String) -> [String] {
        var lines: [String] = []
        var rest = screen.utf8[...]
        while lines.count < depth, !rest.isEmpty {
            let row: Substring.UTF8View
            if let end = rest.lastIndex(of: UInt8(ascii: "\n")) {
                row = rest[rest.index(after: end)...]
                rest = rest[..<end]
            } else {
                row = rest
                rest = rest[rest.endIndex...]
            }
            let line = Substring(row).trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { lines.append(line.lowercased()) }
        }
        return lines.reversed()
    }

    static func status(title: String, screen: String) -> AgentStatus {
        status(title: title, recent: recent(screen))
    }

    /// `lines`: the bottom of its screen (`recent`), which a look reads once
    /// for this and for its mode and model.
    static func status(title: String, recent lines: [String]) -> AgentStatus {
        let title = title.lowercased()
        let recent = lines[...]
        let text = recent.joined(separator: "\n")
        func has(_ needles: String...) -> Bool { needles.allSatisfy { holds(text, $0) } }

        // Titles are the agent's own word on its state: they win.
        if holds(title, "action required") { return .waiting }
        if title.unicodeScalars.contains(where: isSpinner) { return .working }

        if has("esc to cancel", "enter to confirm") || has("esc to cancel", "enter to select")
            || has("do you want to proceed?") || has("waiting for permission")
            || has("do you trust") || has("trust this folder")
            || has("do you want to", "❯") || has("would you like to", "❯")
            || has("allow command?") || has("apply this change?")
            || has("permission required", "allow once")
            || recent.suffix(3).contains(where: { holds($0, "(y/n)") || holds($0, "[y/n]") })
        { return .waiting }

        // A pattern is tried only on text that has what it starts from.
        if has("esc to interrupt") || has("esc interrupt") || has("ctrl+c to interrupt")
            || has("esc to cancel, ") && matches(cancelCount, text)
            || recent.contains(where: { $0.unicodeScalars.contains(where: isBraille) && matches(spinnerLine, $0) })
        { return .working }

        // A failure is the last thing said, not something further up the transcript.
        let last = recent.suffix(8)
        if last.contains(where: { line in
            holds(line, "api error") && matches(apiError, line)
                || line.hasPrefix("■ ")
                || holds(line, "credit balance is too low")
                || holds(line, "invalid api key")
                || holds(line, "rate limit reached")
                || holds(line, "usage limit reached")
        }) { return .error }

        return .idle
    }

    /// Whether `text` has `needle` in it, byte for byte. `String.contains`
    /// goes through both a character at a time, working out where each one
    /// ends: some twenty of those over the bottom of a screen were close to
    /// half of the 1 ms a look at an agent took (`Benchmarks.look`).
    static func holds(_ text: String, _ needle: String) -> Bool {
        let found = text.utf8.withContiguousStorageIfAvailable { text in
            needle.utf8.withContiguousStorageIfAvailable { needle -> Bool in
                guard !needle.isEmpty, needle.count <= text.count else { return false }
                return memmem(text.baseAddress, text.count, needle.baseAddress, needle.count) != nil
            }
        }
        // A string that is not kept as UTF-8, one bridged from AppKit say.
        return (found ?? nil) ?? text.contains(needle)
    }

    // Compiled once: the status of every agent is read twice a second.
    private static let cancelCount = try! NSRegularExpression(pattern: #"esc to cancel, \d"#)
    private static let apiError = try! NSRegularExpression(pattern: #"^\W{0,4}api error\b"#)
    /// A spinner frame leading a line, as in Pi's "── ⠹ Working ──": it
    /// draws it on screen, not in the title.
    private static let spinnerLine = try! NSRegularExpression(pattern: #"^[─━\s]*[\x{2801}-\x{28FF}] +\p{L}"#)

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Braille patterns: the frames of a spinner.
    private static func isBraille(_ scalar: Unicode.Scalar) -> Bool {
        (0x2801 ... 0x28FF).contains(scalar.value)
    }

    /// Braille patterns and half circles: the frames agents animate in their title while busy.
    private static func isSpinner(_ scalar: Unicode.Scalar) -> Bool {
        isBraille(scalar) || (0x25D0 ... 0x25D3).contains(scalar.value)
    }
}

// MARK: - Icon

extension ThemeColors {
    /// Each status keeps its own hue in every theme; only how light it is
    /// follows the window, so it stands out on dark and on pale chrome alike.
    func color(for status: AgentStatus) -> Color {
        switch status {
        case .working: Color(hex: isDark ? 0x5AA9FF : 0x1668DC)
        case .waiting: Color(hex: isDark ? 0xFFB020 : 0xB45F00)
        case .done: Color(hex: isDark ? 0x4ADE80 : 0x12813A)
        case .error: Color(hex: isDark ? 0xFF6B6B : 0xD0302F)
        case .background: Color(hex: isDark ? 0xC084FC : 0x8B3FD9)
        case .idle: dim
        }
    }
}

/// One thing about an agent, in the theme's own muted tone: an icon and a
/// word, with no box around them, as a process row shows its space. The
/// word says what it is, and colour is left to the status. The icon is the emoji when there is one, else the agent's
/// mark when it has one (`AgentLogo`), else the symbol.
struct AgentBadge: View {
    @Environment(\.theme) private var theme
    var emoji = ""
    var agent: Agent?
    let symbol: String
    /// Empty for the icon alone.
    let text: String
    /// A tone down, for what is read after the rest.
    var quiet = false

    var body: some View {
        HStack(spacing: 4) {
            if !emoji.isEmpty {
                Text(emoji).font(.system(size: 11))
            } else if let agent, AgentLogo.mark(for: agent) != nil {
                AgentIcon(agent: agent, size: 11)
                    .foregroundStyle(quiet ? theme.dim : theme.muted)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(theme.dim)
            }
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(quiet ? theme.dim : theme.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }
}

extension AgentMode.Kind {
    /// The symbol for a mode's badge: what the mode comes to, at a glance.
    var symbol: String {
        switch self {
        case .plan: "list.bullet.clipboard"
        case .manual: "questionmark.circle"
        case .edits: "pencil"
        case .auto: "bolt"
        case .unrestricted: "lock.open"
        case .other: "slider.horizontal.3"
        }
    }
}

/// An agent's status, as a 13pt icon: a spinner while working, a symbol otherwise.
struct AgentStatusIcon: View {
    @Environment(\.theme) private var theme
    let agent: Agent
    let status: AgentStatus

    private var symbol: String {
        switch status {
        case .working: "circle"
        case .waiting: "hand.raised.fill"
        case .done: "checkmark.circle.fill"
        case .background: "clock.fill"
        case .idle: "circle.dotted"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        Group {
            if status == .working {
                Spinner(color: theme.color(for: status))
                    .frame(width: 10, height: 10)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.color(for: status))
            }
        }
        .frame(width: 13, height: 13)
        .help("\(agent.name): \(status.label)")
    }
}

/// The turning arc of an agent at work. It turns in Core Animation, which
/// runs the animation outside the app: a SwiftUI animation that repeats
/// forever has the app work out every frame on the main thread, for every
/// agent at work in the sidebar and in the Agents tab, at the display's rate,
/// and that is time the terminals wait for. Each time an agent goes back to
/// work its view is made anew, so it starts from rest.
private struct Spinner: NSViewRepresentable {
    let color: Color

    func makeNSView(context _: Context) -> SpinnerView { SpinnerView() }

    func updateNSView(_ view: SpinnerView, context _: Context) {
        view.color = NSColor(color)
    }

    final class SpinnerView: NSView {
        private let arc = CAShapeLayer()

        var color: NSColor = .labelColor {
            didSet { if color != oldValue { paint() } }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            arc.fillColor = nil
            arc.lineWidth = 1.6
            arc.lineCap = .round
            arc.strokeStart = 0.1
            arc.strokeEnd = 0.8
            layer?.addSublayer(arc)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        override var intrinsicContentSize: NSSize { NSSize(width: 10, height: 10) }

        /// Only drawn: a click on it is its row's, as it was on the shape it replaces.
        override func hitTest(_: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            arc.frame = bounds
            // As SwiftUI strokes a circle: the line inside its frame.
            let side = min(bounds.width, bounds.height)
            let rect = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side).insetBy(dx: 0.8, dy: 0.8)
            arc.path = CGPath(ellipseIn: rect, transform: nil)
            CATransaction.commit()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            paint()
        }

        /// The animation is the layer's, and a layer taken out of a window
        /// loses it: it is added again whenever the view is back in one.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            paint()
            guard window != nil, arc.animation(forKey: "turn") == nil else { return }
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            // Clockwise on screen: the layer's y axis points up.
            turn.toValue = -2 * Double.pi
            turn.duration = 0.9
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            arc.add(turn, forKey: "turn")
        }

        private func paint() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            var stroke = color.cgColor
            effectiveAppearance.performAsCurrentDrawingAppearance { stroke = color.cgColor }
            arc.strokeColor = stroke
            CATransaction.commit()
        }
    }
}
