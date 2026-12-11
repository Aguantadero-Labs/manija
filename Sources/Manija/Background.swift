import Foundation
import os

/// Something an agent started that keeps running after its turn ends: a
/// command it sent to the background, or a monitor, a command whose every
/// line of output is passed to the agent as it comes (Claude Code's Monitor
/// tool). The agent is at its prompt but still has work going, and quitting
/// would cut that work off.
struct BackgroundTask: Identifiable, Equatable {
    enum Kind: Equatable {
        /// Its output goes to the agent line by line, as it comes.
        case monitor
        /// Its output is kept for the agent to read, and it is told when it ends.
        case command
    }

    /// Its process.
    let id: pid_t
    let kind: Kind
    /// What the agent called it, else its command.
    let title: String
    /// The command line it runs, as the agent wrote it.
    let command: String
    let started: Date
    /// Whether the agent's conversation records it as running in the
    /// background. One that is not recorded may be the command the current
    /// turn is waiting on, so it counts only while the agent is at its prompt.
    let known: Bool

    var kindLabel: String {
        switch kind {
        case .monitor: "monitor"
        case .command: "background command"
        }
    }

    /// Those of an agent's running commands that it left in the
    /// background. One its conversation records as sent there always is.
    /// Any other may be a command something still waits on: the agent's own
    /// turn, while its screen says it works or asks, or a sub-agent's. A
    /// sub-agent runs its commands under the agent as the agent does, also
    /// while the agent is back at its prompt, so with one at work only the
    /// recorded ones count. `screen`: what the agent's screen says.
    static func left(of running: [BackgroundTask], screen: AgentStatus, subAgents: Int) -> [BackgroundTask] {
        let waitedOn = screen == .working || screen == .waiting || subAgents > 0
        return running.filter { $0.known || !waitedOn }
    }

    /// The longest title, as a sub-agent's, and how much of a command a
    /// row says under the pointer.
    static let titleLength = 120
    static let tipLines = 8
    static let tipLength = 600

    /// The start of a text, for a row or for under the pointer: from its
    /// first character that is not a blank, `lines` lines and `length`
    /// characters at most, and "…" where more follows. A command can be a
    /// whole script written out in a heredoc, so no more of it is read.
    static func brief(_ text: String, lines: Int, length: Int) -> String {
        var index = text.startIndex
        while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
        var kept = ""
        var rows = 1
        var count = 0
        while index < text.endIndex, count < length {
            let character = text[index]
            if character.isNewline {
                if rows == lines { break }
                rows += 1
            }
            kept.append(character)
            count += 1
            index = text.index(after: index)
        }
        // Blanks at its end are not more of it; nor is a text of them alone.
        var blanks = 0
        while index < text.endIndex, text[index].isWhitespace, blanks < 256 {
            index = text.index(after: index)
            blanks += 1
        }
        while kept.last?.isWhitespace == true { kept.removeLast() }
        return index < text.endIndex ? kept + "…" : kept
    }

    /// A title: the first line of what the agent called it, or of its command.
    static func heading(_ text: String) -> String {
        brief(text, lines: 1, length: titleLength)
    }

    /// What its row says under the pointer: its title when that is a name
    /// the agent gave it, the start of its command, and what kind it is.
    var tip: String {
        let shown = Self.brief(command, lines: Self.tipLines, length: Self.tipLength)
        let named = title != Self.heading(command)
        return [named ? title : "", shown, "\(kindLabel) · click to show its agent's terminal"]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// "1 monitor", "2 background commands", "1 monitor and 2 background
    /// commands": what `tasks` are, counted by kind.
    static func summary(_ tasks: [Kind]) -> String {
        let monitors = tasks.filter { $0 == .monitor }.count
        let commands = tasks.count - monitors
        var parts: [String] = []
        if monitors > 0 { parts.append("\(monitors) monitor\(monitors == 1 ? "" : "s")") }
        if commands > 0 { parts.append("\(commands) background command\(commands == 1 ? "" : "s")") }
        return parts.joined(separator: " and ")
    }
}

/// Where one agent's background tasks can be found. Supporting another
/// agent is one more of these in `BackgroundSpec.all`.
struct BackgroundSpec {
    /// The ones still running under the agent running as `pid`, given a way
    /// to find the session it is in.
    var running: (_ pid: pid_t, _ session: () -> LiveSession?) -> [BackgroundTask]

    static let all: [Agent: BackgroundSpec] = [
        .claudeCode: BackgroundSpec(running: { pid, session in ClaudeBackground.running(pid: pid, session: session) }),
        .codex: BackgroundSpec(running: { pid, session in CodexBackground.running(pid: pid, session: session()) }),
    ]

    /// Oldest first. Files and processes only, so it can run off the main thread.
    static func running(under agent: Agent, pid: pid_t, session: () -> LiveSession?) -> [BackgroundTask] {
        guard let spec = all[agent] else { return [] }
        return spec.running(pid, session).sorted { ($0.started, $0.id) < ($1.started, $1.id) }
    }
}

/// Claude Code runs each command a tool asks for, in the foreground or not,
/// in a shell of its own directly under its process: `zsh -c` with a script
/// that sources its shell snapshot (`shell-snapshots/snapshot-…`) and ends in
/// `eval '<command>'`. A command's output goes to `tasks/<id>.output` in its
/// temporary folder; a Monitor's goes to Claude Code itself, through a socket.
/// Its conversation records a Bash call made with `run_in_background` and
/// the `backgroundTaskId` it got, and every Monitor call with its command
/// and description.
enum ClaudeBackground {
    /// One of its shells, as read once from the process.
    struct Shell: Equatable {
        let command: String
        /// The task its output goes to; nil for a Monitor's.
        let taskID: String?
        let started: Date
    }

    /// What the conversation says was sent to the background.
    struct Launches: Equatable {
        struct Launch: Equatable {
            let command: String
            let description: String
        }

        /// Bash calls made with `run_in_background`, by tool call, until
        /// their result names their task. The newest of each kind are
        /// kept: nothing here says when a task has ended.
        var calls = Newest<String, Launch>(limit: 128)
        /// By the task id their result gave.
        var tasks = Newest<String, Launch>(limit: 128)
        /// Monitor calls, oldest first.
        var monitors: [Launch] = []
    }

    static func running(pid: pid_t, session: () -> LiveSession?) -> [BackgroundTask] {
        let shells = ProcessFiles.children(of: pid).compactMap { child in shell(child).map { (child, $0) } }
        guard !shells.isEmpty else { return [] }
        let launches = session()?.file.flatMap { log.read($0) } ?? Launches()
        return shells.map { task(pid: $0.0, shell: $0.1, launches: launches) }
    }

    /// What a shell is, by what the conversation says of it.
    static func task(pid: pid_t, shell: Shell, launches: Launches) -> BackgroundTask {
        let launch: Launches.Launch?
        let kind: BackgroundTask.Kind
        if let id = shell.taskID {
            kind = .command
            launch = launches.tasks[id]
        } else {
            kind = .monitor
            launch = launches.monitors.last { $0.command == shell.command }
        }
        let title = BackgroundTask.heading(launch?.description.isEmpty == false ? launch!.description : shell.command)
        return BackgroundTask(
            id: pid, kind: kind, title: title.isEmpty ? "command" : title, command: shell.command,
            started: shell.started, known: launch != nil
        )
    }

    /// The shells already read, by process and when it started; a process
    /// does not change its arguments or where its output goes.
    private static let shells = OSAllocatedUnfairLock(initialState: [pid_t: (started: Date, shell: Shell?)]())

    /// The shell `pid` is, if it is one of Claude Code's.
    private static func shell(_ pid: pid_t) -> Shell? {
        guard let started = ProcessFiles.started(pid) else { return nil }
        if let kept = shells.withLock({ $0[pid] }), kept.started == started { return kept.shell }
        let found: Shell? = if let name = ProcessFiles.family(of: pid)?.name, shellNames.contains(name),
            let script = Agent.processDetails(pid).arguments.first(where: { $0.contains("/shell-snapshots/snapshot-") }),
            let command = command(inScript: script)
        {
            Shell(command: command, taskID: ProcessFiles.open(by: pid).lazy.compactMap(taskID).first, started: started)
        } else {
            nil
        }
        shells.withLock { all in
            if all.count > 256 { all.removeAll() }
            all[pid] = (started, found)
        }
        return found
    }

    private static let shellNames: Set<String> = ["zsh", "bash", "sh", "dash", "ksh", "fish"]

    /// `b8vp92q7e` from `…/tasks/b8vp92q7e.output`.
    static func taskID(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        guard (path as NSString).deletingLastPathComponent.hasSuffix("/tasks"), name.hasSuffix(".output") else { return nil }
        let id = String(name.dropLast(7))
        return id.isEmpty ? nil : id
    }

    /// The command a wrapper script hands to `eval`, unquoted: the script
    /// ends in `&& eval '<command>' < /dev/null && pwd -P >| <file>`.
    static func command(inScript script: String) -> String? {
        guard let eval = script.range(of: "&& eval ") else { return nil }
        return firstWord(script[eval.upperBound...])
    }

    /// The first word of a shell command line, with its quotes taken off as
    /// the shell would: single quotes keep everything, double quotes let a
    /// backslash escape `"`, `\`, `$` and a backquote.
    static func firstWord(_ text: Substring) -> String? {
        var word = ""
        var index = text.startIndex
        var any = false
        func step() { index = text.index(after: index) }
        scan: while index < text.endIndex {
            let character = text[index]
            switch character {
            case " ", "\t", "\n", ";", "&", "|", "<", ">":
                break scan
            case "'":
                step()
                guard let end = text[index...].firstIndex(of: "'") else { return nil }
                word += text[index ..< end]
                index = text.index(after: end)
            case "\"":
                step()
                while index < text.endIndex, text[index] != "\"" {
                    if text[index] == "\\", text.index(after: index) < text.endIndex,
                       "\"\\$`".contains(text[text.index(after: index)]) { step() }
                    word.append(text[index])
                    step()
                }
                guard index < text.endIndex else { return nil }
                step()
            case "\\":
                step()
                if index < text.endIndex {
                    word.append(text[index])
                    step()
                }
            default:
                word.append(character)
                step()
            }
            any = true
        }
        return any ? word : nil
    }

    /// The conversation, read back up to 4 MB the first time and then only
    /// what is added. A task started further back is still found by its
    /// process, but counts only while the agent is at its prompt, and goes
    /// by its command.
    static let log = TailLog<Launches>(
        markers: [#""run_in_background":true"#, #""backgroundTaskId""#, #""name":"Monitor""#],
        until: [], initial: Launches()
    ) { launches, lines, _ in
        for line in lines { fold(&launches, line) }
    }

    static func fold(_ launches: inout Launches, _ line: Data) {
        guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let message = entry["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]] else { return }
        // A result: the task its call got.
        if let result = entry["toolUseResult"] as? [String: Any], let task = result["backgroundTaskId"] as? String {
            let call = content.first { $0["type"] as? String == "tool_result" }?["tool_use_id"] as? String
            launches.tasks[task] = call.flatMap { launches.calls.removeValue(forKey: $0) } ?? .init(command: "", description: "")
            return
        }
        for part in content where part["type"] as? String == "tool_use" {
            guard let id = part["id"] as? String, let input = part["input"] as? [String: Any],
                  let command = input["command"] as? String else { continue }
            let launch = Launches.Launch(command: command, description: input["description"] as? String ?? "")
            switch part["name"] as? String {
            case "Monitor":
                launches.monitors.append(launch)
                if launches.monitors.count > 64 { launches.monitors.removeFirst(launches.monitors.count - 64) }
            case "Bash" where input["run_in_background"] as? Bool == true:
                launches.calls[id] = launch
            default: break
            }
        }
    }
}

/// Codex runs each command an `exec_command` call asks for as a session, and
/// one still running when the call returns stays open: a "background
/// terminal", as its `/ps` lists them. Its rollout records each call's `cmd`
/// and the `session_id` its output gave, and a `world_state` whenever what
/// the model is told changes, whose `command_sessions` say which are
/// `Running` and which `Exited`. A whole one (`full`) is all there is, so
/// with no `command_sessions` in it there are none; any other is a merge
/// patch on the one before (RFC 7386), where null takes away: one session,
/// or all of them. Codex lists 16 sessions at most. Read in Codex
/// 0.174.0's source (`WorldStateItem`, `CommandSessionsState`).
/// Nothing is written while it is at its prompt, so one that ends then is
/// still recorded as running; its process says whether it is. That runs
/// under Codex's app server, a process of its own that every Codex shares
/// (the first one started runs it), or under Codex itself with `--no-daemon`.
/// Its arguments are the command, or a shell's `-c` and the command.
enum CodexBackground {
    struct Sessions: Equatable {
        /// The command each session runs, by its id.
        var commands: [Int: String] = [:]
        /// The commands of each call whose output has not been read yet.
        /// One that ends within its call has an output that names no
        /// session, which is not read, so it stays here: the newest are
        /// kept, the call still to be answered among them.
        var calls = Newest<String, [String]>(limit: 64)
        /// What was last recorded of each: "Running", "Exited".
        var status: [Int: String] = [:]

        /// The sessions last recorded as running whose command is known.
        var running: [(id: Int, command: String)] {
            status.filter { $0.value.lowercased() == "running" }.keys.sorted()
                .compactMap { id in commands[id].map { (id, $0) } }
        }
    }

    static func running(pid: pid_t, session: LiveSession?) -> [BackgroundTask] {
        guard let file = session?.file, let sessions = log.read(file) else { return [] }
        let wanted = sessions.running
        guard !wanted.isEmpty else { return [] }
        // Only now, as the processes cost more to look through than the rollout.
        let processes = ([pid] + appServers()).flatMap(ProcessFiles.children(of:))
            .map { (pid: $0, arguments: Agent.processDetails($0).arguments) }
        var claimed = Set<pid_t>()
        return wanted.compactMap { session in
            guard let process = processes.first(where: { !claimed.contains($0.pid) && runs($0.arguments, session.command) })
            else { return nil }
            claimed.insert(process.pid)
            return BackgroundTask(
                id: process.pid, kind: .command, title: BackgroundTask.heading(session.command), command: session.command,
                started: ProcessFiles.started(process.pid) ?? Date(), known: true
            )
        }
    }

    /// Whether a process with these arguments runs `command`: as a shell's
    /// last argument (`zsh -c <command>`), or as the command itself, which a
    /// shell runs in its place when it is a single one (`sleep 900`).
    static func runs(_ arguments: [String], _ command: String) -> Bool {
        guard let last = arguments.last else { return false }
        if arguments.count >= 2, last == command { return true }
        let squeeze = { (text: String) in
            text.filter { $0 != "'" && $0 != "\"" }.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return squeeze(arguments.joined(separator: " ")) == squeeze(command)
    }

    /// The app servers running, looked for again after ten seconds or once
    /// one has gone.
    private static let servers = OSAllocatedUnfairLock(initialState: (looked: Date.distantPast, pids: [pid_t]()))

    static func appServers() -> [pid_t] {
        let kept = servers.withLock { $0 }
        if Date().timeIntervalSince(kept.looked) < 10, kept.pids.allSatisfy({ ProcessFiles.started($0) != nil }) {
            return kept.pids
        }
        let found = ProcessFiles.all().filter { pid in
            guard ProcessFiles.family(of: pid)?.name == "codex" else { return false }
            let arguments = Agent.processDetails(pid).arguments
            return arguments.dropFirst().first == "app-server" && arguments.contains("--listen")
        }
        servers.withLock { $0 = (Date(), found) }
        return found
    }

    /// The rollout, read back 4 MB the first time and then only what is
    /// added. Only the lines of `exec_command` calls, of outputs that name
    /// a session, and of session states are parsed (`tells`).
    static let log = TailLog<Sessions>(
        markers: [#""type":"custom_tool_call""#, #""type":"function_call""#, #"session_id\":"#, "session ID", #""type":"world_state""#],
        until: [], initial: Sessions()
    ) { sessions, lines, _ in
        for line in lines { fold(&sessions, line) }
    }

    private static let execCall = Data("exec_command".utf8)
    private static let stateEntry = Data(#""type":"world_state""#.utf8)
    private static let wholeState = Data(#""full":true"#.utf8)
    private static let sessionsKey = Data(#""command_sessions""#.utf8)
    private static let callTypes = [#""type":"custom_tool_call""#, #""type":"function_call""#].map { Data($0.utf8) }
    private static let outputTypes = [#""type":"custom_tool_call_output""#, #""type":"function_call_output""#].map { Data($0.utf8) }

    /// Whether a line can say anything here, told from its bytes: a state
    /// that is whole or has sessions, an output, or a call that names
    /// `exec_command`. The markers let more
    /// through, and all of it was parsed to be dropped: any line with the
    /// words "session ID" in it, as the list of tools Codex writes into a
    /// conversation has, 36 KB a line, and every call of another tool, a
    /// patch among them. A quote inside a text is written `\"`, so no text
    /// passes for a kind of line.
    static func tells(_ line: Data) -> Bool {
        func has(_ mark: Data) -> Bool { line.range(of: mark) != nil }
        if has(stateEntry) { return has(wholeState) || has(sessionsKey) }
        if outputTypes.contains(where: has) { return true }
        return has(execCall) && callTypes.contains(where: has)
    }

    static func fold(_ sessions: inout Sessions, _ line: Data) {
        guard tells(line), let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = entry["payload"] as? [String: Any] else { return }
        if entry["type"] as? String == "world_state" {
            guard let state = payload["state"] as? [String: Any] else { return }
            // A whole state is all there is; a part patches what was known,
            // and what it does not name stays as it was.
            if payload["full"] as? Bool == true { sessions.status = [:] }
            guard let section = state["command_sessions"] else { return }
            // Null in a patch: the sessions are gone, all of them or one.
            guard let section = section as? [String: Any] else { return sessions.status = [:] }
            guard let listed = section["sessions"] else { return }
            guard let listed = listed as? [String: Any] else { return sessions.status = [:] }
            for (key, value) in listed {
                guard let id = Int(key) else { continue }
                if let status = (value as? [String: Any])?["status"] as? String {
                    sessions.status[id] = status
                } else if value is NSNull {
                    sessions.status[id] = nil
                }
            }
            return
        }
        guard let kind = payload["type"] as? String, let call = payload["call_id"] as? String else { return }
        switch kind {
        case "custom_tool_call":
            // Its JavaScript, when it calls `exec_command`.
            guard let input = payload["input"] as? String else { return }
            let commands = commandLiterals(in: input)
            if !commands.isEmpty { sessions.calls[call] = commands }
        case "function_call" where payload["name"] as? String == "exec_command":
            guard let text = payload["arguments"] as? String,
                  let arguments = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let command = arguments["cmd"] as? String else { return }
            sessions.calls[call] = [command]
        case "custom_tool_call_output", "function_call_output":
            guard let commands = sessions.calls.removeValue(forKey: call) else { return }
            let ids = sessionIDs(in: text(of: payload["output"]))
            for (index, id) in ids.enumerated() {
                // Several commands in one call are told apart by their order.
                if commands.count == ids.count {
                    sessions.commands[id] = commands[index]
                } else if commands.count == 1 {
                    sessions.commands[id] = commands[0]
                }
            }
        default: break
        }
        if sessions.commands.count > 256 {
            sessions.commands = sessions.commands.filter { sessions.status[$0.key]?.lowercased() == "running" }
        }
    }

    /// The text of an output: a string, or a list of parts with text.
    private static func text(of output: Any?) -> String {
        if let text = output as? String { return text }
        return ((output as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    private static let sessionID = try! NSRegularExpression(pattern: #""session_id"\s*:\s*(\d+)|session ID (\d+)"#)
    private static let commandLiteral = try! NSRegularExpression(
        pattern: #"exec_command\s*\(\s*\{\s*"?cmd"?\s*:\s*("(?:[^"\\]|\\.)*")"#
    )

    /// The sessions an output names, in order.
    static func sessionIDs(in text: String) -> [Int] {
        sessionID.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            [1, 2].lazy.compactMap { Range(match.range(at: $0), in: text) }.first.flatMap { Int(text[$0]) }
        }
    }

    /// The `cmd` of each `exec_command({cmd: "…"})` in a call's JavaScript,
    /// in order. A string in double quotes reads as JSON does.
    static func commandLiterals(in script: String) -> [String] {
        commandLiteral.matches(in: script, range: NSRange(script.startIndex..., in: script)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: script) else { return nil }
            return try? JSONSerialization.jsonObject(with: Data(script[range].utf8), options: .fragmentsAllowed) as? String
        }
    }
}
