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
    /// At its prompt, nothing new.
    case idle
    /// Its last turn failed: an API error, a rate limit, a bad key.
    case error

    var label: String {
        switch self {
        case .working: "working"
        case .waiting: "waiting for you"
        case .done: "done"
        case .idle: "idle"
        case .error: "error"
        }
    }
}

/// A coding agent, recognized by the program running in the terminal.
struct Agent: Equatable {
    let name: String
    /// What its executable, or its script under a runtime, is called.
    let commands: Set<String>

    static let known: [Agent] = [
        Agent(name: "Claude Code", commands: ["claude", "claude-code"]),
        Agent(name: "Codex", commands: ["codex"]),
        Agent(name: "Gemini CLI", commands: ["gemini", "gemini-cli"]),
        Agent(name: "OpenCode", commands: ["opencode"]),
        Agent(name: "Amp", commands: ["amp"]),
        Agent(name: "Cursor Agent", commands: ["cursor-agent"]),
        Agent(name: "Copilot CLI", commands: ["copilot"]),
        Agent(name: "Aider", commands: ["aider"]),
        Agent(name: "Droid", commands: ["droid"]),
        Agent(name: "Qwen Code", commands: ["qwen", "qwen-code"]),
        Agent(name: "Goose", commands: ["goose"]),
        Agent(name: "Crush", commands: ["crush"]),
        Agent(name: "Pi", commands: ["pi"]),
    ]

    private static let runtimes: Set<String> = ["node", "bun", "deno", "python", "python3", "npx", "uv", "uvx"]

    /// The agent `pid` is, going by its name, its executable's path and,
    /// under a runtime such as node, the script it was given.
    static func identify(pid: pid_t) -> Agent? {
        var buffer = [CChar](repeating: 0, count: 256)
        let name = proc_name(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer).lowercased() : ""
        if let agent = known.first(where: { $0.commands.contains(name) }) { return agent }

        // A native build can run under its version's name (".../claude/versions/2.1.0"),
        // and a script under its runtime's: the paths tell.
        let (executable, arguments) = processArguments(pid)
        var paths = [executable] + arguments.prefix(1)
        if runtimes.contains(name) { paths += arguments.dropFirst().prefix(2) }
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

    private static func processArguments(_ pid: pid_t) -> (executable: String, arguments: [String]) {
        let process = processDetails(pid)
        return (process.executable, process.arguments)
    }

    /// A process's executable path, argv and the environment it started
    /// with, from the kernel.
    static func processDetails(_ pid: pid_t) -> (executable: String, arguments: [String], environment: [String: String]) {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return ("", [], [:]) }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return ("", [], [:]) }
        let count = Int(bytes.withUnsafeBytes { $0.load(as: Int32.self) })

        var index = 4
        func next() -> String {
            let start = index
            while index < size, bytes[index] != 0 { index += 1 }
            defer { index += 1 }
            return String(decoding: bytes[start ..< index], as: UTF8.self)
        }
        let executable = next()
        while index < size, bytes[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < count, index < size { arguments.append(next()) }
        // The environment follows, as NAME=value, up to an empty string.
        var environment: [String: String] = [:]
        while index < size {
            let entry = next()
            guard let equals = entry.firstIndex(of: "=") else { break }
            environment[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
        }
        return (executable, arguments, environment)
    }
}

/// Reads an agent's state off what it shows: its window title and the bottom
/// of its screen. The same signals Herdr matches on, as one set of rules for
/// every agent rather than a manifest each.
enum AgentScreen {
    /// The bottom of a screen: its last lines with anything on them, in lower case.
    static func recent(_ screen: String) -> [String] {
        let lines = screen.lowercased().split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Array(lines.suffix(14))
    }

    static func status(title: String, screen: String) -> AgentStatus {
        let title = title.lowercased()
        let recent = recent(screen)[...]
        let text = recent.joined(separator: "\n")
        func has(_ needles: String...) -> Bool { needles.allSatisfy(text.contains) }

        // Titles are the agent's own word on its state: they win.
        if title.contains("action required") { return .waiting }
        if title.unicodeScalars.contains(where: isSpinner) { return .working }

        if has("esc to cancel", "enter to confirm") || has("esc to cancel", "enter to select")
            || has("do you want to proceed?") || has("waiting for permission")
            || has("do you trust") || has("trust this folder")
            || has("do you want to", "❯") || has("would you like to", "❯")
            || has("allow command?") || has("apply this change?")
            || recent.suffix(3).contains(where: { $0.contains("(y/n)") || $0.contains("[y/n]") })
        { return .waiting }

        if has("esc to interrupt") || has("esc interrupt") || has("ctrl+c to interrupt")
            || text.range(of: #"esc to cancel, \d"#, options: .regularExpression) != nil
        { return .working }

        // A failure is the last thing said, not something further up the transcript.
        let last = recent.suffix(8)
        if last.contains(where: { line in
            line.range(of: #"^\W{0,4}api error\b"#, options: .regularExpression) != nil
                || line.hasPrefix("■ ")
                || line.contains("credit balance is too low")
                || line.contains("invalid api key")
                || line.contains("rate limit reached")
                || line.contains("usage limit reached")
        }) { return .error }

        return .idle
    }

    /// Braille patterns and half circles: the frames agents animate in their title while busy.
    private static func isSpinner(_ scalar: Unicode.Scalar) -> Bool {
        (0x2801 ... 0x28FF).contains(scalar.value) || (0x25D0 ... 0x25D3).contains(scalar.value)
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
        case .idle: dim
        }
    }
}

/// One thing about an agent, as a small capsule in the theme's own muted
/// tone: an icon and a word. The word says what it is, and colour is left to
/// the status. The icon is the emoji when there is one, else the symbol.
struct AgentBadge: View {
    @Environment(\.theme) private var theme
    var emoji = ""
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 3) {
            if emoji.isEmpty {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(theme.dim)
            } else {
                Text(emoji).font(.system(size: 10))
            }
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(theme.muted.opacity(0.14), in: Capsule())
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
        case .idle: "circle.dotted"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        Group {
            if status == .working {
                Spinner(color: theme.color(for: status))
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

/// The turning arc of an agent at work. The turn is its own state, so each
/// time an agent goes back to work it starts from rest: kept by the icon, it
/// would already be set the second time and nothing would move.
private struct Spinner: View {
    let color: Color
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0.1, to: 0.8)
            .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .frame(width: 10, height: 10)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
    }
}
