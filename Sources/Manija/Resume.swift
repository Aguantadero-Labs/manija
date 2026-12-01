import Darwin
import Foundation
import SQLite3

/// What it takes to bring an agent's conversation back in a new terminal:
/// the command that resumes it, and the parts of its environment that decide
/// which account and configuration it runs under.
///
/// It is read off the running agent's process when state is saved, so it
/// holds however the agent was started: an alias, a wrapper, an exported
/// variable, a different home. Herdr and cmux learn the session from hooks
/// or shims they install into each agent; neither records the environment,
/// which is what tells one account's session from another's.
struct AgentResume: Codable, Equatable {
    /// `Agent.name`.
    var agent: String
    /// The command and its arguments, ending in the session to resume.
    var command: [String]
    /// Variables to set for it, such as `CLAUDE_CONFIG_DIR` or `CODEX_HOME`.
    var environment: [String: String]
    /// Where the agent ran: sessions are filed by folder.
    var folder: String
    /// Credentials the agent had in its environment, by name only. Their
    /// values are never saved or typed, so the command waits at the prompt
    /// for the person rather than run under whatever account is the default.
    var secrets: [String]?
    /// Variables the agent ran without, to clear if the new shell has them.
    var unset: [String]?
}

// MARK: - Agents that can be resumed

/// A conversation an agent has on disk.
struct StoredSession {
    /// What its resume option takes: an id, or for some agents a path.
    let name: String
    let made: Date
    let touched: Date
}

/// How one agent keeps and resumes its conversations. Supporting another
/// agent is one more of these in `ResumeSpec.all`.
struct ResumeSpec {
    /// The variable that moves its whole configuration, and so its account.
    var accountVariable: String?
    /// Where that is otherwise, given the environment and the home folder.
    var root: (_ environment: [String: String], _ home: String) -> String
    /// Variables with these prefixes are its settings.
    var prefixes: [String]
    /// Options passed again on resume.
    var flags: [String: Flags.Takes]
    /// Options whose value is the session; never passed again as they were.
    var sessionFlags: Set<String>
    /// Other options that take a value and are dropped with it.
    var valued: Set<String> = []
    /// Options that mean it is not a conversation in the terminal.
    var batchFlags: Set<String> = ["-p", "--print"]
    /// Subcommands that are not a conversation either.
    var otherCommands: Set<String> = []
    /// Subcommands followed by the session to open.
    var sessionCommands: Set<String> = []
    /// The session a running process is in, when the agent says so itself:
    /// a file it keeps per process, or one it holds open.
    var running: (_ pid: pid_t, _ root: String, _ open: [String]) -> String? = { _, _, _ in nil }
    /// Failing that, the sessions it has for a folder touched since a time,
    /// to pick the likeliest from.
    var stored: (_ root: String, _ folder: String, _ since: Date, _ process: Flags, _ environment: [String: String]) -> [StoredSession] = { _, _, _, _, _ in [] }
    /// Whether a session is on disk to come back to. An agent can be in one
    /// it has written nothing of yet, and resuming that only fails.
    var saved: (_ root: String, _ session: String) -> Bool = { _, _ in true }
    /// The words that resume a session: some go before the kept options
    /// (`codex resume <id>`), some after (`claude --resume <id>`).
    var resume: (_ session: String) -> (lead: [String], trail: [String])

    static let all: [String: ResumeSpec] = [
        "Claude Code": ResumeSpec(
            accountVariable: "CLAUDE_CONFIG_DIR",
            root: { $0["CLAUDE_CONFIG_DIR"] ?? $1 + "/.claude" },
            prefixes: ["CLAUDE_", "ANTHROPIC_"],
            flags: Flags.claude,
            sessionFlags: ["--resume", "-r", "--session-id"],
            // `sessions/<pid>.json` names the conversation the process is in
            // now, which `/clear` and `/resume` change under it.
            running: { pid, root, _ in
                guard let data = FileManager.default.contents(atPath: "\(root)/sessions/\(pid).json"),
                      let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      (file["pid"] as? Int).map({ $0 == Int(pid) }) ?? true,
                      (file["kind"] as? String ?? "interactive") == "interactive"
                else { return nil }
                return (file["sessionId"] as? String).flatMap(AgentResume.sessionID)
            },
            // A transcript is `projects/<folder, dashed>/<id>.jsonl`, there
            // from the first thing said.
            saved: { root, session in
                ((try? FileManager.default.contentsOfDirectory(atPath: root + "/projects")) ?? []).contains {
                    FileManager.default.fileExists(atPath: "\(root)/projects/\($0)/\(session).jsonl")
                }
            },
            resume: { ([], ["--resume", $0]) }
        ),
        "Codex": ResumeSpec(
            accountVariable: "CODEX_HOME",
            root: { $0["CODEX_HOME"] ?? $1 + "/.codex" },
            prefixes: ["CODEX_", "OPENAI_"],
            flags: Flags.codex,
            sessionFlags: [],
            valued: ["--image", "-i"],
            batchFlags: [],
            otherCommands: [
                "exec", "e", "review", "login", "logout", "mcp", "mcp-server", "app-server", "app", "completion",
                "sandbox", "debug", "apply", "a", "cloud", "features", "help", "update", "plugin",
            ],
            sessionCommands: ["resume", "fork"],
            // It writes to `sessions/…/rollout-<time>-<id>.jsonl` and holds it open.
            running: { _, _, open in open.lazy.compactMap(Stores.codexSession(inRollout:)).first },
            stored: { root, folder, since, _, _ in Stores.codex(root: root, folder: folder, since: since) },
            resume: { (["resume", $0], []) }
        ),
        "Pi": ResumeSpec(
            accountVariable: "PI_CODING_AGENT_DIR",
            root: { $0["PI_CODING_AGENT_DIR"] ?? $1 + "/.pi/agent" },
            prefixes: ["PI_"],
            flags: Flags.pi,
            sessionFlags: ["--session", "--session-id"],
            valued: ["--api-key", "--fork", "--name", "-n", "--export", "--mode"],
            batchFlags: ["-p", "--print", "--mode", "--export", "--list-models", "--no-session"],
            otherCommands: ["install", "remove", "update", "list", "auth", "config"],
            running: { _, _, open in open.first { $0.contains("/sessions/") && $0.hasSuffix(".jsonl") && Stores.header(of: $0)?["type"] as? String == "session" } },
            stored: { root, folder, since, process, environment in
                let sessions = process.value("--session-dir") ?? environment["PI_CODING_AGENT_SESSION_DIR"] ?? root + "/sessions"
                return Stores.pi(sessions: sessions, folder: folder, since: since)
            },
            // By path: an id is only looked up in the folder it is run from.
            resume: { ([], ["--session", $0]) }
        ),
        "OpenCode": ResumeSpec(
            accountVariable: nil,
            root: { ($0["XDG_DATA_HOME"] ?? $1 + "/.local/share") + "/opencode" },
            prefixes: ["OPENCODE_"],
            flags: ["--standalone": .nothing, "--auto": .nothing, "--server": .one],
            sessionFlags: ["--session", "-s"],
            valued: ["--prompt", "--log-level", "--completions"],
            batchFlags: [],
            otherCommands: [
                "upgrade", "update", "uninstall", "acp", "api", "debug", "auth", "mcp", "plugin", "models", "stats",
                "mini", "run", "session", "service", "reload", "pair", "serve", "web", "attach", "export", "import",
            ],
            stored: { root, folder, since, _, _ in Stores.openCode(database: root + "/opencode.db", folder: folder, since: since) },
            resume: { ([], ["--session", $0]) }
        ),
        "Cursor Agent": ResumeSpec(
            accountVariable: nil,
            root: { _, home in home + "/.cursor" },
            prefixes: ["CURSOR_"],
            flags: ["--model": .one, "--sandbox": .one, "--workspace": .one, "-f": .nothing, "--force": .nothing,
                    "--approve-mcps": .nothing, "--browser": .nothing],
            sessionFlags: ["--resume"],
            valued: ["--api-key", "-H", "--header", "--output-format"],
            otherCommands: [
                "login", "logout", "status", "update", "upgrade", "mcp", "create-chat", "ls", "models", "about", "help",
                "install-shell-integration", "uninstall-shell-integration",
            ],
            // A chat is `chats/<workspace>/<id>/store.db`, open while in use.
            running: { _, _, open in open.lazy.compactMap(Stores.cursorChat(inStore:)).first },
            stored: { root, _, since, _, _ in Stores.cursor(chats: root + "/chats", since: since) },
            resume: { ([], ["--resume", $0]) }
        ),
    ]
}

// MARK: - Reading running agents

extension AgentResume {
    /// The records for the agents running as these processes, by the key
    /// each was given. One with no conversation to resume has none.
    ///
    /// Agents that say which session a process is in are read first. The
    /// rest are matched to the sessions on disk for their folder: the first
    /// one made since the process started, else the one touched last. The
    /// latest process chooses first and no session is given out twice, so
    /// two of the same agent in one folder each get their own.
    static func captureAll<Key: Hashable>(_ processes: [(key: Key, agent: Agent, pid: pid_t)]) -> [Key: AgentResume] {
        var records: [Key: AgentResume] = [:]
        var claimed: Set<String> = []
        var guessing: [(key: Key, reading: Reading, started: Date)] = []

        for process in processes {
            guard let reading = Reading(agent: process.agent, pid: process.pid) else { continue }
            if let session = reading.known {
                guard reading.spec.saved(reading.root, session) else { continue }
                claimed.insert(reading.claim(session))
                records[process.key] = reading.record(session)
            } else if let started = ProcessFiles.started(process.pid) {
                guessing.append((process.key, reading, started))
            }
        }
        for (key, reading, started) in guessing.sorted(by: { $0.started > $1.started }) {
            let since = started.addingTimeInterval(-2)
            let stored = reading.spec.stored(reading.root, reading.folder, since, reading.flags, reading.environment)
                .filter { !claimed.contains(reading.claim($0.name)) }
            let made = stored.filter { $0.made >= since }.min { $0.made < $1.made }
            let touched = stored.filter { $0.touched >= since }.max { $0.touched < $1.touched }
            guard let session = (made ?? touched)?.name, sessionName(session) != nil else { continue }
            claimed.insert(reading.claim(session))
            records[key] = reading.record(session)
        }
        return records
    }

    /// Where a running agent is working now, which is not always where its
    /// shell is: an agent that moves into a git worktree leaves the shell
    /// behind. Claude Code names its folder in its session file; for the
    /// rest it is the process's own.
    static func workingFolder(agent: Agent, pid: pid_t) -> String? {
        if agent.name == "Claude Code", let spec = ResumeSpec.all[agent.name] {
            let environment = Agent.processDetails(pid).environment
            let root = spec.root(environment, environment["HOME"] ?? NSHomeDirectory())
            if let data = FileManager.default.contents(atPath: "\(root)/sessions/\(pid).json"),
               let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let folder = file["cwd"] as? String, isDirectory(folder) { return folder }
        }
        return ProcessFiles.folder(of: pid)
    }

    /// The account a running agent is using, for the agents whose usage can
    /// be read. Nil when it runs on something other than its stored plan
    /// login (an API key, a token of its own, a cloud provider): the plan's
    /// limits then say nothing of it.
    static func account(agent: Agent, pid: pid_t) -> AgentAccount? {
        guard UsageSpec.all[agent.name] != nil, let spec = ResumeSpec.all[agent.name] else { return nil }
        let environment = Agent.processDetails(pid).environment
        let elsewhere = [
            "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK",
            "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY", "OPENAI_API_KEY", "CODEX_API_KEY",
        ]
        guard !elsewhere.contains(where: { name in
            spec.prefixes.contains(where: name.hasPrefix) && !(environment[name] ?? "").isEmpty
        }) else { return nil }
        let home = environment["HOME"] ?? NSHomeDirectory()
        return AgentAccount(
            agent: agent.name, root: spec.root(environment, home),
            configured: spec.accountVariable.flatMap { environment[$0] }, home: home
        )
    }

    /// The record for one process on its own.
    static func capture(agent: Agent, pid: pid_t) -> AgentResume? {
        captureAll([(key: 0, agent: agent, pid: pid)])[0]
    }

    /// A session id as the agents write them: a UUID, or at least nothing
    /// that could be read as anything else.
    static func sessionID(_ value: String) -> String? {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9_-]{7,127}$"#, options: .regularExpression) != nil ? value : nil
    }

    /// An id, or the path of a session file that exists.
    static func sessionName(_ value: String) -> String? {
        if value.hasPrefix("/") { return FileManager.default.fileExists(atPath: value) ? value : nil }
        return sessionID(value)
    }

    /// One running agent, read from its process.
    private struct Reading {
        let agent: Agent
        let spec: ResumeSpec
        let launcher: [String]
        let flags: Flags
        let environment: [String: String]
        let folder: String
        let root: String
        /// Its session, when the agent or its command line says which.
        let known: String?

        init?(agent: Agent, pid: pid_t) {
            let process = Agent.processDetails(pid)
            guard let spec = ResumeSpec.all[agent.name], let first = process.arguments.first,
                  let folder = ProcessFiles.folder(of: pid) else { return nil }

            // The launcher: the command itself, or a runtime and the script it runs.
            var launcher = [first]
            let scriptAt = process.arguments.dropFirst().prefix(3).firstIndex { Agent.agent(at: $0) == agent }
            if Agent.agent(at: first) != agent, Agent.agent(at: process.executable) != agent, let scriptAt {
                launcher = Array(process.arguments[...scriptAt])
            }
            let flags = Flags.parse(
                Array(process.arguments.dropFirst(launcher.count)),
                keeping: spec.flags, valued: spec.sessionFlags.union(spec.valued)
            )
            // A versioned binary can be gone after an update; the name on PATH is not.
            if launcher.count == 1, first.contains("/"), !FileManager.default.isExecutableFile(atPath: first) {
                launcher = [agent.commands.sorted()[0]]
            }
            if spec.batchFlags.contains(where: { flags.has($0) }) { return nil }
            let command = flags.positionals.first
            if let command, spec.otherCommands.contains(command) { return nil }

            self.agent = agent
            self.spec = spec
            self.launcher = launcher
            self.flags = flags
            self.folder = folder
            environment = process.environment
            root = spec.root(process.environment, process.environment["HOME"] ?? NSHomeDirectory())
            let named = command.map(spec.sessionCommands.contains) == true
                ? flags.positionals[safe: 1]
                : spec.sessionFlags.lazy.compactMap { flags.value($0) }.first
            known = (spec.running(pid, root, ProcessFiles.open(by: pid)) ?? named).flatMap(AgentResume.sessionName)
        }

        /// What tells this session from every other: two accounts can hold
        /// sessions of the same name.
        func claim(_ session: String) -> String { "\(agent.name)\n\(root)\n\(session)" }

        func record(_ session: String) -> AgentResume {
            let words = spec.resume(session)
            let (environment, secrets, unset) = AgentResume.accountEnvironment(environment, for: spec)
            return AgentResume(
                agent: agent.name, command: launcher + words.lead + flags.kept + words.trail,
                environment: environment, folder: folder,
                secrets: secrets.isEmpty ? nil : secrets, unset: unset.isEmpty ? nil : unset
            )
        }
    }

    /// What an agent sets for the programs it runs: it says which session
    /// started this one, not how to start it.
    static func isPassedDown(_ name: String) -> Bool {
        let names: Set<String> = [
            "CLAUDECODE", "CLAUDE_PID", "CLAUDE_EFFORT", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT", "CLAUDE_CODE_EXECPATH",
            "CODEX_THREAD_ID", "CODEX_INTERNAL_ORIGINATOR_OVERRIDE", "CODEX_MANAGED_BY_NPM", "CODEX_MANAGED_BY_BUN",
            "PI_VERSION", "PI_PACKAGE_DIR", "OPENCODE", "OPENCODE_PID", "CURSOR_AGENT", "CURSOR_TRACE_ID", "AI_AGENT",
        ]
        let families = [
            "CLAUDE_CODE_SESSION_", "CLAUDE_CODE_CHILD_", "CLAUDE_CODE_PARENT_", "CLAUDE_CODE_BRIDGE_",
            "CLAUDE_CODE_MESSAGING_", "CODEX_SANDBOX",
        ]
        return names.contains(name) || families.contains(where: name.hasPrefix)
    }

    /// Clears those from this app's own environment. Started from inside an
    /// agent's terminal, the app inherits them and so would every shell it
    /// opens: an agent started there takes itself for a child of that one
    /// (Claude Code then saves no transcript, leaving nothing to resume).
    static func forgetLaunchingAgent() {
        for name in ProcessInfo.processInfo.environment.keys where isPassedDown(name) { unsetenv(name) }
    }

    /// The variables that pick the agent's account and configuration, the
    /// names of the credentials among them, and those to clear.
    ///
    /// A variable this app has too reaches every shell it starts, so it is
    /// left out, except the ones that name the account: the app may be
    /// started some other way next time, and those must not depend on it.
    private static func accountEnvironment(_ all: [String: String], for spec: ResumeSpec) -> (kept: [String: String], secrets: [String], unset: [String]) {
        let own = ProcessInfo.processInfo.environment
        let account = spec.accountVariable
        let prefixes = spec.prefixes
        let exact: Set<String> = ["XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "AWS_PROFILE", "AWS_REGION", "CLOUD_ML_REGION"]
        var kept: [String: String] = [:]
        var secrets: [String] = []
        for (name, value) in all where !isPassedDown(name) {
            guard exact.contains(name) || prefixes.contains(where: name.hasPrefix) else { continue }
            if ["KEY", "TOKEN", "SECRET", "PASSWORD", "CREDENTIAL"].contains(where: name.contains) {
                if own[name] != value { secrets.append(name) }
            } else if name == account || own[name] != value {
                kept[name] = value
            }
        }
        // A home of its own is an account of its own.
        if let home = all["HOME"], home != NSHomeDirectory() { kept["HOME"] = home }
        // Running under the default account while this app has another set.
        let unset = account.map { all[$0] == nil && own[$0] != nil ? [$0] : [] } ?? []
        return (kept, secrets.sorted(), unset)
    }
}

// MARK: - Starting it again

extension AgentResume {
    /// Whether it is what this app would have written: a known agent's
    /// command. The state file must not be a way to have anything typed.
    var isSound: Bool {
        guard let known = Agent.known.first(where: { $0.name == agent }), !command.isEmpty else { return false }
        return command.prefix(4).contains { Agent.agent(at: $0) == known }
    }

    /// Whether its session is still on disk, under the account it names.
    var isSaved: Bool {
        // Only Claude Code checks, and its session is its last word.
        guard let spec = ResumeSpec.all[agent], let session = command.last else { return false }
        var all = ProcessInfo.processInfo.environment
        for name in unset ?? [] { all[name] = nil }
        all.merge(environment) { $1 }
        return spec.saved(spec.root(all, all["HOME"] ?? NSHomeDirectory()), session)
    }

    /// The line to type at a shell sitting in `shellFolder`, or nil if any
    /// part of it could not be typed safely. `env` sets the variables for
    /// this one command, in any shell, leaving the shell's own as they are.
    func commandLine(from shellFolder: String) -> String? {
        let cleared = unset ?? []
        let words = [folder] + command + environment.values
        guard isSound, !words.contains(where: { $0.unicodeScalars.contains(where: \.properties.generalCategory.isControl) }),
              (environment.keys + cleared).allSatisfy({ $0.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil })
        else { return nil }
        func quoted(_ word: String) -> String {
            if word.range(of: #"^[A-Za-z0-9_@%+=:,./-]+$"#, options: .regularExpression) != nil { return word }
            return "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        }
        var line = " " // kept out of the shell's history, where the shell allows
        if folder != shellFolder { line += "cd \(quoted(folder)) && " }
        if !environment.isEmpty || !cleared.isEmpty {
            let settings = cleared.sorted().map { "-u \($0)" } + environment.sorted { $0.key < $1.key }.map { "\($0.key)=\(quoted($0.value))" }
            line += "env " + settings.joined(separator: " ") + " "
        }
        return line + command.map(quoted).joined(separator: " ")
    }

    static let enabledKey = "resumeAgents"
    /// Whether restored terminals start their agents again; on unless turned off.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
}

private extension Unicode.GeneralCategory {
    var isControl: Bool { self == .control || self == .lineSeparator || self == .paragraphSeparator }
}

// MARK: - Command lines

/// An agent's arguments, sorted into the options worth passing again and
/// everything else. A prompt given on the command line, and any option not
/// listed, is dropped: resuming must not say the first thing twice.
struct Flags {
    enum Takes { case nothing, one, many }

    var kept: [String] = []
    var positionals: [String] = []
    private var seen: [String: String?] = [:]

    func has(_ names: String...) -> Bool { names.contains { seen[$0] != nil } }
    func value(_ names: String...) -> String? { names.lazy.compactMap { seen[$0] ?? nil }.first }

    static func parse(_ arguments: [String], keeping: [String: Takes], valued: Set<String> = []) -> Flags {
        var flags = Flags()
        var index = 0
        while index < arguments.count {
            let word = arguments[index]
            index += 1
            if word == "--" { break }
            guard word.hasPrefix("-"), word.count > 1 else {
                flags.positionals.append(word)
                continue
            }
            if let equals = word.firstIndex(of: "="), word.hasPrefix("--") {
                let name = String(word[..<equals])
                flags.seen[name] = String(word[word.index(after: equals)...])
                if keeping[name] != nil { flags.kept.append(word) }
                continue
            }
            // An option's value, when it has one, is the next word.
            let next = index < arguments.count && !arguments[index].hasPrefix("-") ? arguments[index] : nil
            guard let takes = keeping[word] else {
                flags.seen[word] = next
                if valued.contains(word), next != nil { index += 1 }
                continue
            }
            flags.kept.append(word)
            flags.seen[word] = next
            switch takes {
            case .nothing: break
            case .one:
                if index < arguments.count { flags.kept.append(arguments[index]); index += 1 }
            case .many:
                while index < arguments.count, !arguments[index].hasPrefix("-") { flags.kept.append(arguments[index]); index += 1 }
            }
        }
        return flags
    }

    static let claude: [String: Takes] = [
        "--dangerously-skip-permissions": .nothing, "--allow-dangerously-skip-permissions": .nothing,
        "--strict-mcp-config": .nothing, "--ide": .nothing, "--chrome": .nothing, "--no-chrome": .nothing,
        "--verbose": .nothing, "--bare": .nothing, "--safe-mode": .nothing, "--restricted": .nothing,
        "--disable-slash-commands": .nothing, "--brief": .nothing,
        "--model": .one, "--permission-mode": .one, "--settings": .one, "--setting-sources": .one,
        "--append-system-prompt": .one, "--append-system-prompt-file": .one,
        "--system-prompt": .one, "--system-prompt-file": .one,
        "--agent": .one, "--agents": .one, "--effort": .one, "--fallback-model": .one,
        "--plugin-dir": .one, "--autocompact": .one, "--name": .one, "-n": .one,
        "--add-dir": .many, "--mcp-config": .many, "--tools": .many, "--betas": .many,
        "--allowedTools": .many, "--allowed-tools": .many, "--disallowedTools": .many, "--disallowed-tools": .many,
    ]

    static let codex: [String: Takes] = [
        "--full-auto": .nothing, "--dangerously-bypass-approvals-and-sandbox": .nothing, "--yolo": .nothing,
        "--search": .nothing, "--oss": .nothing, "--no-alt-screen": .nothing,
        "--model": .one, "-m": .one, "--profile": .one, "-p": .one, "--sandbox": .one, "-s": .one,
        "--ask-for-approval": .one, "-a": .one, "--config": .one, "-c": .one, "--cd": .one, "-C": .one,
        "--add-dir": .one, "--local-provider": .one,
    ]

    static let pi: [String: Takes] = [
        "--no-tools": .nothing, "-nt": .nothing, "--no-builtin-tools": .nothing, "-nbt": .nothing,
        "--no-extensions": .nothing, "-ne": .nothing, "--no-mcp": .nothing, "--no-skills": .nothing, "-ns": .nothing,
        "--offline": .nothing,
        "--provider": .one, "--model": .one, "--models": .one, "--thinking": .one, "--system-prompt": .one,
        "--append-system-prompt": .one, "--tools": .one, "-t": .one, "--exclude-tools": .one, "-xt": .one,
        "--extension": .one, "-e": .one, "--skill": .one, "--session-dir": .one, "--tui-mode": .one,
    ]
}

// MARK: - Session stores

/// Where each agent keeps its conversations, read for the ones a process
/// could be in.
enum Stores {
    private static let files = FileManager.default

    private static func dates(_ path: String) -> (made: Date, touched: Date)? {
        guard let attributes = try? files.attributesOfItem(atPath: path),
              let made = attributes[.creationDate] as? Date, let touched = attributes[.modificationDate] as? Date else { return nil }
        return (made, touched)
    }

    private static func children(_ path: String) -> [String] {
        ((try? files.contentsOfDirectory(atPath: path)) ?? []).sorted(by: >).map { "\(path)/\($0)" }
    }

    /// The first line of a JSON-lines file, when it is an object and short
    /// enough to be a header.
    static func header(of path: String) -> [String: Any]? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 1 << 20)) ?? Data()
        let line = head.prefix { $0 != UInt8(ascii: "\n") }
        return try? JSONSerialization.jsonObject(with: line) as? [String: Any]
    }

    static func codexSession(inRollout path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        guard path.contains("/sessions/"), name.hasPrefix("rollout-"), name.hasSuffix(".jsonl"), name.count > 50 else { return nil }
        return AgentResume.sessionID(String(name.dropLast(6).suffix(36)))
    }

    /// Codex: `sessions/<year>/<month>/<day>/rollout-…-<id>.jsonl`, whose
    /// header line names the folder. Only the last few days are looked at.
    static func codex(root: String, folder: String, since: Date) -> [StoredSession] {
        let days = children("\(root)/sessions").prefix(2).flatMap(children).prefix(3).flatMap(children).prefix(4)
        return days.flatMap(children).compactMap { rollout in
            guard let id = codexSession(inRollout: rollout), let dates = dates(rollout), dates.touched >= since,
                  (header(of: rollout)?["payload"] as? [String: Any])?["cwd"] as? String == folder else { return nil }
            return StoredSession(name: id, made: dates.made, touched: dates.touched)
        }
    }

    /// Pi: `sessions/<folder, dashed>/<time>_<id>.jsonl`, whose header line
    /// names the folder. Resumed by path.
    static func pi(sessions: String, folder: String, since: Date) -> [StoredSession] {
        let dashed = "--" + folder.dropFirst().map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" ? String($0) : "-" }.joined() + "--"
        let own = "\(sessions)/\(dashed)"
        let folders = isDirectory(own) ? [own] : [sessions] + children(sessions).filter(isDirectory)
        return folders.flatMap(children).compactMap { file in
            guard file.hasSuffix(".jsonl"), let dates = dates(file), dates.touched >= since,
                  let header = header(of: file), header["type"] as? String == "session", header["cwd"] as? String == folder
            else { return nil }
            return StoredSession(name: file, made: dates.made, touched: dates.touched)
        }
    }

    /// OpenCode: the `session` table of its database, times in milliseconds.
    static func openCode(database: String, folder: String, since: Date) -> [StoredSession] {
        var connection: OpaquePointer?
        guard sqlite3_open_v2(database, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(connection)
            return []
        }
        defer { sqlite3_close(connection) }
        sqlite3_busy_timeout(connection, 200)
        var query: OpaquePointer?
        let text = "select id, time_created, time_updated from session where directory = ?1 and parent_id is null and time_archived is null and time_updated >= ?2"
        guard sqlite3_prepare_v2(connection, text, -1, &query, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(query) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(query, 1, folder, -1, transient)
        sqlite3_bind_int64(query, 2, Int64(since.timeIntervalSince1970 * 1000))
        var sessions: [StoredSession] = []
        while sqlite3_step(query) == SQLITE_ROW {
            guard let id = sqlite3_column_text(query, 0).map({ String(cString: $0) }) else { continue }
            func time(_ column: Int32) -> Date { Date(timeIntervalSince1970: Double(sqlite3_column_int64(query, column)) / 1000) }
            sessions.append(StoredSession(name: id, made: time(1), touched: time(2)))
        }
        return sessions
    }

    static func cursorChat(inStore path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 4, parts.last?.hasPrefix("store.db") == true, parts[parts.count - 4] == "chats" else { return nil }
        return AgentResume.sessionID(parts[parts.count - 2])
    }

    /// Cursor Agent: `chats/<workspace>/<id>/store.db`. Which folder a
    /// workspace is cannot be read from outside, so every chat counts.
    static func cursor(chats: String, since: Date) -> [StoredSession] {
        children(chats).flatMap(children).compactMap { chat in
            let store = chat + "/store.db"
            guard let id = cursorChat(inStore: store), let made = dates(chat)?.made,
                  let touched = [store, store + "-wal"].compactMap({ dates($0)?.touched }).max(), touched >= since else { return nil }
            return StoredSession(name: id, made: made, touched: touched)
        }
    }
}

// MARK: - Processes

/// What the kernel says of a process beyond its arguments.
enum ProcessFiles {
    private static func path<T>(_ value: inout T) -> String {
        withUnsafeBytes(of: &value) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Its working folder.
    static func folder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let folder = path(&info.pvi_cdir.vip_path)
        return folder.isEmpty ? nil : folder
    }

    /// When it started.
    static func started(_ pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }

    /// The files it has open.
    static func open(by pid: pid_t) -> [String] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard filled > 0 else { return [] }
        return descriptors.prefix(Int(filled) / stride).compactMap { descriptor in
            guard descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
            let file = path(&info.pvip.vip_path)
            return file.isEmpty ? nil : file
        }
    }
}
