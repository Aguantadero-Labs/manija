import Darwin
import Foundation
import os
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

/// The conversation a running agent is in.
struct LiveSession: Equatable {
    /// As its resume option takes it: an id, or for Pi a path.
    let id: String
    /// The agent's configuration folder, where the rest is kept.
    let root: String
    /// The file it is written to, for the agents that keep one per session.
    let file: String?
}

/// A conversation an agent has on disk.
struct StoredSession {
    /// What its resume option takes: an id, or for some agents a path.
    let name: String
    let made: Date
    let touched: Date
}

/// How one agent keeps and resumes its conversations. Supporting another
/// agent is one more of these in `ResumeSpec.all`, with an `AgentConfig`
/// that says where its configuration, and so its account, is.
struct ResumeSpec {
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
    /// `open`: the files the process holds open, listed only when asked for.
    var running: (_ pid: pid_t, _ root: String, _ open: () -> [String]) -> String? = { _, _, _ in nil }
    /// Failing that, the sessions it has for a folder touched since a time,
    /// to pick the likeliest from.
    var stored: (_ root: String, _ folder: String, _ since: Date, _ process: Flags, _ environment: [String: String]) -> [StoredSession] = { _, _, _, _, _ in [] }
    /// Whether a session is on disk to come back to. An agent can be in one
    /// it has written nothing of yet, and resuming that only fails. `folder`:
    /// where the agent ran.
    var saved: (_ root: String, _ session: String, _ folder: String) -> Bool = { _, _, _ in true }
    /// Where a running process says it is working, when it says so: an agent
    /// that moves into a git worktree leaves its process's folder behind.
    var folder: (_ pid: pid_t, _ root: String) -> String? = { _, _ in nil }
    /// The file a session is kept in, for the agents that keep one per
    /// session: where its mode, its sub-agents and its outputs are read.
    var file: (_ root: String, _ session: String) -> String? = { _, _ in nil }
    /// A session goes by its file's path, not by an id.
    var byPath = false
    /// The words that resume a session: some go before the kept options
    /// (`codex resume <id>`), some after (`claude --resume <id>`).
    var resume: (_ session: String) -> (lead: [String], trail: [String])

    static let all: [Agent: ResumeSpec] = [
        .claudeCode: ResumeSpec(
            flags: Flags.claude,
            sessionFlags: ["--resume", "-r", "--session-id"],
            running: { pid, root, _ in Stores.claudeSession(pid: pid, root: root)?.id },
            saved: { root, session, folder in Stores.claudeProject(of: session, root: root, near: [folder], fresh: true) != nil },
            folder: { pid, root in Stores.claudeSession(pid: pid, root: root)?.folder },
            file: { root, session in Stores.claudeProject(of: session, root: root).map { "\($0)/\(session).jsonl" } },
            resume: { ([], ["--resume", $0]) }
        ),
        .codex: ResumeSpec(
            flags: Flags.codex,
            sessionFlags: [],
            valued: ["--image", "-i", "--remote", "--remote-auth-token-env"],
            batchFlags: [],
            otherCommands: [
                "exec", "e", "review", "login", "logout", "mcp", "mcp-server", "app-server", "app", "completion",
                "sandbox", "debug", "apply", "a", "cloud", "features", "help", "update", "plugin", "agents",
                "remote-control", "doctor", "queue", "archive", "delete", "unarchive", "migrate-rollouts",
                "migrate-nfs-db", "exec-server",
            ],
            sessionCommands: ["resume", "fork"],
            // It writes to `sessions/…/rollout-<time>-<id>.jsonl`. Run with
            // `--no-daemon` it holds that open itself; by default its
            // background server does, and the session is matched instead.
            running: { _, _, open in open().lazy.compactMap(Stores.codexSession(inRollout:)).first },
            stored: { root, folder, since, _, _ in Stores.codex(root: root, folder: folder, since: since) },
            file: Stores.codexRollout(root:id:),
            resume: { (["resume", $0], []) }
        ),
        .pi: ResumeSpec(
            flags: Flags.pi,
            sessionFlags: ["--session", "--session-id"],
            valued: ["--api-key", "--fork", "--name", "-n", "--export", "--mode"],
            batchFlags: ["-p", "--print", "--mode", "--export", "--list-models", "--no-session"],
            otherCommands: ["install", "remove", "update", "list", "auth", "config"],
            running: { _, _, open in open().first { $0.contains("/sessions/") && $0.hasSuffix(".jsonl") && Stores.header(of: $0)?["type"] as? String == "session" } },
            stored: { root, folder, since, process, environment in
                let sessions = process.value("--session-dir") ?? environment["PI_CODING_AGENT_SESSION_DIR"] ?? root + "/sessions"
                return Stores.pi(sessions: sessions, folder: folder, since: since)
            },
            file: { _, session in session.hasPrefix("/") ? session : nil },
            // By path: an id is only looked up in the folder it is run from.
            byPath: true,
            resume: { ([], ["--session", $0]) }
        ),
        .openCode: ResumeSpec(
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
        .cursorAgent: ResumeSpec(
            flags: ["--model": .one, "--sandbox": .one, "--workspace": .one, "-f": .nothing, "--force": .nothing,
                    "--approve-mcps": .nothing, "--browser": .nothing],
            sessionFlags: ["--resume"],
            valued: ["--api-key", "-H", "--header", "--output-format"],
            otherCommands: [
                "login", "logout", "status", "update", "upgrade", "mcp", "create-chat", "ls", "models", "about", "help",
                "install-shell-integration", "uninstall-shell-integration",
            ],
            // A chat is `chats/<workspace>/<id>/store.db`, open while in use.
            running: { _, _, open in open().lazy.compactMap(Stores.cursorChat(inStore:)).first },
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
    ///
    /// It reads processes and files only, and can run off the main thread.
    static func captureAll<Key: Hashable>(_ processes: [(key: Key, agent: Agent, pid: pid_t)]) -> [Key: AgentResume] {
        sessions(of: processes).mapValues { $0.reading.record($0.session) }
    }

    /// The session each of these processes is in, matched as `captureAll` says.
    private static func sessions<Key: Hashable>(
        of processes: [(key: Key, agent: Agent, pid: pid_t)]
    ) -> [Key: (reading: Reading, session: String)] {
        var found: [Key: (reading: Reading, session: String)] = [:]
        var claimed: Set<String> = []
        var guessing: [(key: Key, reading: Reading, started: Date)] = []

        for process in processes {
            guard let reading = Reading(agent: process.agent, pid: process.pid) else { continue }
            if let session = reading.known {
                guard reading.spec.saved(reading.root, session, reading.folder) else { continue }
                claimed.insert(reading.claim(session))
                found[process.key] = (reading, session)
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
            found[key] = (reading, session)
        }
        return found
    }

    /// The session a running agent is in now, as far as can be told. Matched
    /// on its own, so two of the same agent in one folder, started before
    /// either wrote anything, can be given the same one.
    static func current(agent: Agent, pid: pid_t) -> LiveSession? {
        guard let (reading, session) = sessions(of: [(key: 0, agent: agent, pid: pid)])[0] else { return nil }
        return LiveSession(id: session, root: reading.root, file: reading.spec.file(reading.root, session))
    }

    /// Where a running agent is working now, which is not always where its
    /// shell is: an agent that moves into a git worktree leaves the shell
    /// behind. An agent that says so itself is believed (`ResumeSpec.folder`);
    /// for the rest it is the process's own folder.
    static func workingFolder(agent: Agent, pid: pid_t, environment: [String: String]) -> String? {
        if let spec = ResumeSpec.all[agent], let config = AgentConfig.all[agent],
           let folder = spec.folder(pid, config.root(in: environment)) { return folder }
        return ProcessFiles.folder(of: pid)
    }

    /// The record for one process on its own.
    static func capture(agent: Agent, pid: pid_t) -> AgentResume? {
        captureAll([(key: 0, agent: agent, pid: pid)])[0]
    }

    /// A session id as the agents write them: a UUID, or at least nothing
    /// that could be read as anything else.
    static func sessionID(_ value: String) -> String? {
        matches(sessionShape, value) ? value : nil
    }

    /// Made once: an id is checked for every agent at every read of its files.
    private static let sessionShape = try! NSRegularExpression(pattern: #"^[A-Za-z0-9][A-Za-z0-9_-]{7,127}$"#)
    private static let variableName = try! NSRegularExpression(pattern: #"^[A-Za-z_][A-Za-z0-9_]*$"#)
    private static let bareWord = try! NSRegularExpression(pattern: #"^[A-Za-z0-9_@%+:,./-][A-Za-z0-9_@%+=:,./-]*$"#)

    private static func matches(_ shape: NSRegularExpression, _ text: String) -> Bool {
        shape.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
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
        let config: AgentConfig
        let launcher: [String]
        let flags: Flags
        let environment: [String: String]
        let folder: String
        let root: String
        /// Its session, when the agent or its command line says which.
        let known: String?

        init?(agent: Agent, pid: pid_t) {
            let process = Agent.processDetails(pid)
            guard let spec = ResumeSpec.all[agent], let config = AgentConfig.all[agent], let first = process.arguments.first,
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
            self.config = config
            self.launcher = launcher
            self.flags = flags
            self.folder = folder
            environment = process.environment
            root = config.root(in: process.environment)
            let named = command.map(spec.sessionCommands.contains) == true
                ? flags.positionals[safe: 1]
                : spec.sessionFlags.lazy.compactMap { flags.value($0) }.first
            known = (spec.running(pid, root) { ProcessFiles.open(by: pid) } ?? named).flatMap(AgentResume.sessionName)
        }

        /// What tells this session from every other: two accounts can hold
        /// sessions of the same name.
        func claim(_ session: String) -> String { "\(agent.name)\n\(root)\n\(session)" }

        func record(_ session: String) -> AgentResume {
            let words = spec.resume(session)
            var (environment, secrets, unset) = AgentResume.accountEnvironment(environment, for: config)
            // An option whose value holds a login is left out as a
            // credential in the environment is: named, never saved or typed.
            let (kept, withheld) = AgentResume.withoutSecrets(flags.groups)
            secrets += withheld
            return AgentResume(
                agent: agent.name, command: launcher + words.lead + kept + words.trail,
                environment: environment, folder: folder,
                secrets: secrets.isEmpty ? nil : secrets, unset: unset.isEmpty ? nil : unset
            )
        }
    }

    /// Clears the variables agents set for the programs they run
    /// (`Agent.isPassedDown`) from this app's own environment. Started from
    /// inside an agent's terminal, the app inherits them and so would every
    /// shell it opens: an agent started there takes itself for a child of
    /// that one (Claude Code then saves no transcript, leaving nothing to
    /// resume).
    static func forgetLaunchingAgent() {
        for name in ProcessInfo.processInfo.environment.keys where Agent.isPassedDown(name) { unsetenv(name) }
    }

    /// The variables that pick the agent's account and configuration, the
    /// names of the credentials among them, and those to clear.
    ///
    /// A variable this app has too reaches every shell it starts, so it is
    /// left out, except the ones that name the account: the app may be
    /// started some other way next time, and those must not depend on it.
    static func accountEnvironment(
        _ all: [String: String], for config: AgentConfig,
        own: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()
    ) -> (kept: [String: String], secrets: [String], unset: [String]) {
        let account = config.accountVariable
        var kept: [String: String] = [:]
        var secrets: [String] = []
        for (name, value) in all where name != "HOME" && !Agent.isPassedDown(name) && config.isSetting(name) {
            if AgentConfig.isCredential(name) {
                if own[name] != value { secrets.append(name) }
            } else if name == account || own[name] != value {
                kept[name] = value
            }
        }
        // A home of its own is an account of its own.
        if let other = all["HOME"], other != home { kept["HOME"] = other }
        // Running under the default account while this app has another set.
        let unset = account.map { all[$0] == nil && own[$0] != nil ? [$0] : [] } ?? []
        return (kept, secrets.sorted(), unset)
    }
}

// MARK: - Starting it again

extension AgentResume {
    /// Whether it is what this app would have written, so that the state
    /// file cannot be a way to have anything else typed: a known agent's
    /// command, setting none but that agent's own settings.
    ///
    /// The command is the agent itself, or an interpreter running the
    /// agent's script with nothing before the script but options that load
    /// no code of their own, or a package runner (`node …/npx
    /// @openai/codex`). `sh -c …`, `node evil.js claude`, `node -e …` and a
    /// `NODE_OPTIONS` of their own are not.
    ///
    /// What follows it is what a record is made of (`Reading.record`) and
    /// nothing else: the words that resume a session, and options from the
    /// agent's own list of those passed again, each with its values. A
    /// prompt, an option not on the list or a second command is not: the
    /// agent would act on it the moment it is typed.
    var isSound: Bool {
        guard let known = Agent.named(agent), let config = AgentConfig.all[known], let spec = ResumeSpec.all[known],
              let first = command.first else { return false }
        guard environment.keys.allSatisfy({ config.isSetting($0) && !AgentConfig.isCredential($0) }),
              (unset ?? []).allSatisfy({ $0 == config.accountVariable }) else { return false }
        // By name, for the shell to find, or by its whole path: one
        // relative to the folder is whatever that folder holds. And `env`,
        // which sets the variables, takes a first word with `=` in it for
        // one more of them, and the word after it for the command.
        guard !first.contains("/") || first.hasPrefix("/"), !first.contains("=") else { return false }
        var launcher = 1
        if Agent.agent(at: first) != known {
            // An interpreter, with or without its version in its name ("node22").
            guard Self.interpreters.contains(String(Self.stem(first).prefix { !$0.isNumber })),
                  let script = command.indices.dropFirst().prefix(3).first(where: { Agent.agent(at: command[$0]) == known }),
                  command[1 ..< script].allSatisfy({ word in
                      Self.packageRunners.contains(Self.stem(word))
                          || word.hasPrefix("--") && !Self.loadsCode(String(word.prefix { $0 != "=" }))
                  })
            else { return false }
            // What the interpreter runs, the runner or the script, by its
            // whole path: a name alone is a file of the folder to it.
            guard command[1 ... script].first(where: { !$0.hasPrefix("--") })?.hasPrefix("/") == true else { return false }
            launcher = script + 1
        }
        return Self.isResume(Array(command[launcher...]), of: spec)
    }

    /// Whether `words` are what follows the launcher in a record: the
    /// words that resume a session before or after, and between them
    /// options the agent has passed again, whole.
    private static func isResume(_ words: [String], of spec: ResumeSpec) -> Bool {
        // Where the session goes, from the words made for a stand-in.
        let mark = "\u{0}"
        let shape = spec.resume(mark)
        guard words.count >= shape.lead.count + shape.trail.count else { return false }
        let lead = Array(words.prefix(shape.lead.count)), trail = Array(words.suffix(shape.trail.count))
        for (said, wanted) in zip(lead + trail, shape.lead + shape.trail) {
            guard wanted == mark ? sessionID(said) != nil || spec.byPath && isSessionFile(said) : said == wanted else { return false }
        }
        let options = Array(words[shape.lead.count ..< words.count - shape.trail.count])
        let read = Flags.parse(options, keeping: spec.flags)
        // Each with its value: one left without would take the word after
        // it for one, and what was the session would be read as a prompt.
        let whole = read.groups.allSatisfy { group in group.first.map { spec.flags[$0] != .one } ?? true || group.count == 2 }
        return read.kept == options && read.positionals.isEmpty && whole
    }

    /// Whether it reads as a session's file, for an agent that goes by its
    /// path: a whole path with nothing in it to step out of a folder.
    private static func isSessionFile(_ path: String) -> Bool {
        path.hasPrefix("/") && path.hasSuffix(".jsonl") && !path.contains("/../") && !path.unicodeScalars.contains { $0.value < 32 }
    }

    /// The options passed again without those whose value holds a login,
    /// and the names of those left out.
    static func withoutSecrets(_ groups: [[String]]) -> (kept: [String], withheld: [String]) {
        var kept: [String] = []
        var withheld: [String] = []
        for group in groups {
            guard let option = group.first else { continue }
            let name = String(option.prefix { $0 != "=" })
            let values = option.count > name.count ? [String(option.dropFirst(name.count + 1))] + group.dropFirst() : Array(group.dropFirst())
            if values.contains(where: holdsSecret) {
                if !withheld.contains(name) { withheld.append(name) }
            } else {
                kept += group
            }
        }
        return (kept, withheld)
    }

    /// Whether an option's value reads as holding a login: a key or token
    /// by its shape, an address with a password in it, a setting written
    /// in place whose name says so (`--settings '{"env": …}'`, `-c
    /// model_providers.x.api_key=…`), or headers given in place
    /// (`--mcp-config '{… "headers": …}'`). A guess, on the side of leaving
    /// out: the option is then typed again by hand. A file named by its
    /// path is never read, whatever it holds.
    static func holdsSecret(_ value: String) -> Bool {
        if secretShapes.contains(where: { matches($0, value) }) { return true }
        // Written in place: JSON, or `name=value`.
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return secretNames.contains { matches($0, value) } }
        if let equals = value.firstIndex(of: "="), !value.hasPrefix("/") {
            let name = value[..<equals].replacingOccurrences(of: ".", with: "_").replacingOccurrences(of: "-", with: "_")
            return AgentConfig.isCredential(name)
        }
        return false
    }

    /// Keys and tokens as the services that give them write them, a
    /// `Bearer` or `Basic` login, a signed token, and an address that
    /// carries a password. Each is looked for in one pass over the value,
    /// however long: a signed token only from the start of its word, and
    /// an address from the end of its scheme, since a shape that can start
    /// anywhere in a long word and runs to its end is gone over once for
    /// every place in it (a hundred kilobytes of hex took minutes).
    private static let secretShapes = [
        #"\bsk-[A-Za-z0-9_-]{16,}"#, #"\bgh[pousr]_[A-Za-z0-9]{20,}"#, #"\bgithub_pat_[A-Za-z0-9_]{20,}"#,
        #"\bxox[abposr]-[A-Za-z0-9-]{10,}"#, #"\bAKIA[0-9A-Z]{16}\b"#, #"\bAIza[0-9A-Za-z_-]{30,}"#,
        #"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]{12,}"#, #"(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#,
        #"[a-z0-9+.-]://[^/\s:@]+:[^/\s@]+@"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    /// A name in JSON given in place that ends in a word a login goes by,
    /// written `api_key`, `API-KEY` or `apiKey`. A prompt that speaks of
    /// tokens is not one, nor is `max_tokens`.
    private static let secretNames = [
        #"(?i)"([a-z0-9]+[_-])*(key|apikey|token|secret|password|passwd|credentials?|authorization|headers?)"\s*:"#,
        #""[a-z][A-Za-z0-9]*(Key|Token|Secret|Password|Credentials?|Headers?)"\s*:"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    /// What runs a resumable agent's script, by name. All of them are
    /// JavaScript; an agent in Python would add its interpreter here, and
    /// with it the short options (`-c`, `-m`) that options are checked for.
    private static let interpreters: Set<String> = ["node", "bun", "deno"]
    /// What runs a package's own command, between the interpreter and the package.
    private static let packageRunners: Set<String> = ["npx", "npx-cli", "bunx", "pnpx"]

    /// A path's last part, without its extension or a version in its name.
    private static func stem(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent.lowercased()
        return String(name.prefix { $0 != "." })
    }

    /// Interpreter options that run code other than the script, or open it to
    /// another program.
    private static func loadsCode(_ option: String) -> Bool {
        let named: Set<String> = [
            "--eval", "--print", "--require", "--import", "--loader", "--experimental-loader", "--preload",
            "--env-file", "--env-file-if-exists", "--experimental-policy", "--snapshot-blob", "--build-snapshot",
        ]
        return named.contains(option) || option.hasPrefix("--inspect") || option.hasPrefix("--debug")
    }

    /// Whether its session is still on disk, under the account it names.
    var isSaved: Bool {
        // Only Claude Code checks, and its session is its last word.
        guard let known = Agent.named(agent), let spec = ResumeSpec.all[known], let config = AgentConfig.all[known],
              let session = command.last else { return false }
        var all = ProcessInfo.processInfo.environment
        for name in unset ?? [] { all[name] = nil }
        all.merge(environment) { $1 }
        return spec.saved(config.root(in: all), session, folder)
    }

    /// The line to type at a shell sitting in `shellFolder`, or nil if any
    /// part of it could not be typed safely. `env` sets the variables for
    /// this one command, in any shell, leaving the shell's own as they are.
    func commandLine(from shellFolder: String) -> String? {
        let cleared = unset ?? []
        let words = [folder] + command + environment.values
        guard isSound, !words.contains(where: { $0.unicodeScalars.contains(where: \.properties.generalCategory.isControl) }),
              (environment.keys + cleared).allSatisfy({ Self.matches(Self.variableName, $0) })
        else { return nil }
        var line = ""
        if folder != shellFolder { line += "cd \(Self.quoted(folder)) && " }
        if !environment.isEmpty || !cleared.isEmpty {
            let settings = cleared.sorted().map { "-u \($0)" } + environment.sorted { $0.key < $1.key }.map { "\($0.key)=\(Self.quoted($0.value))" }
            line += "env " + settings.joined(separator: " ") + " "
        }
        return line + command.map(Self.quoted).joined(separator: " ")
    }

    /// A word as zsh, bash, sh, dash, ksh, tcsh and fish all read it back
    /// unchanged. Inside single quotes fish still takes `\\` and `\'` as
    /// escapes, so a backslash ending a quoted part would swallow the closing
    /// quote and what follows would run as commands; and tcsh still expands
    /// `!` as history there, so `!!` would become the last command. Quotes,
    /// backslashes and `!` are therefore written outside the quotes, as `\'`,
    /// `\\` and `\!`, which every one of those shells reads as the character
    /// itself.
    static func quoted(_ word: String) -> String {
        if matches(bareWord, word) { return word }
        var out = "'"
        for character in word {
            switch character {
            case "'": out += #"'\''"#
            case "\\": out += #"'\\'"#
            case "!": out += #"'\!'"#
            default: out.append(character)
            }
        }
        return out + "'"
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

    /// The options passed again, each with its values, in the order given.
    var groups: [[String]] = []
    /// Those, as the words of a command.
    var kept: [String] { groups.flatMap { $0 } }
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
                if keeping[name] != nil { flags.groups.append([word]) }
                continue
            }
            // An option's value, when it has one, is the next word.
            let next = index < arguments.count && !arguments[index].hasPrefix("-") ? arguments[index] : nil
            guard let takes = keeping[word] else {
                flags.seen[word] = next
                if valued.contains(word), next != nil { index += 1 }
                continue
            }
            var group = [word]
            flags.seen[word] = next
            switch takes {
            case .nothing: break
            case .one:
                if index < arguments.count { group.append(arguments[index]); index += 1 }
            case .many:
                while index < arguments.count, !arguments[index].hasPrefix("-") { group.append(arguments[index]); index += 1 }
            }
            flags.groups.append(group)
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

    /// `--worktree` makes a new worktree each time, so it is not passed again.
    static let codex: [String: Takes] = [
        "--full-auto": .nothing, "--dangerously-bypass-approvals-and-sandbox": .nothing, "--yolo": .nothing,
        "--approve-for-me": .nothing, "--search": .nothing, "--oss": .nothing, "--no-alt-screen": .nothing,
        "--no-daemon": .nothing, "--strict-config": .nothing,
        "--model": .one, "-m": .one, "--profile": .one, "-p": .one, "--sandbox": .one, "-s": .one,
        "--ask-for-approval": .one, "-a": .one, "--config": .one, "-c": .one, "--cd": .one, "-C": .one,
        "--add-dir": .one, "--local-provider": .one, "--enable": .one, "--disable": .one,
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
/// could be in. Files only, so any of it can run off the main thread.
enum Stores {
    private static let files = FileManager.default

    private static func dates(_ path: String) -> (made: Date, touched: Date)? {
        fileDates(path).map { ($0.made, $0.modified) }
    }

    /// The first line of a JSON-lines file, when it is an object and short
    /// enough to be a header.
    static func header(of path: String) -> [String: Any]? {
        guard let handle = regularFile(path) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 1 << 20)) ?? Data()
        let line = head.prefix { $0 != UInt8(ascii: "\n") }
        return try? JSONSerialization.jsonObject(with: line) as? [String: Any]
    }

    /// Claude Code: `sessions/<pid>.json`, kept per process. It names the
    /// conversation the process is in now, which `/clear` and `/resume`
    /// change under it (nil for a run that is not a conversation in the
    /// terminal), and the folder it is working in.
    static func claudeSession(pid: pid_t, root: String) -> (id: String?, folder: String?)? {
        guard let data = fileStart("\(root)/sessions/\(pid).json", limit: 1 << 20),
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // Left by one that ended without removing it, for a process that
        // got its number since: not this one's, whatever it says.
        if let said = (file["procStart"] as? String).flatMap(processStart), let started = ProcessFiles.started(pid),
           abs(said.timeIntervalSince(started)) > 2 { return nil }
        let interactive = ((file["pid"] as? Int).map { $0 == Int(pid) } ?? true)
            && (file["kind"] as? String ?? "interactive") == "interactive"
        let id = interactive ? (file["sessionId"] as? String).flatMap(AgentResume.sessionID) : nil
        let folder = (file["cwd"] as? String).flatMap { isDirectory($0) ? $0 : nil }
        return (id, folder)
    }

    /// When a process started, as Claude Code writes it in `procStart`: as
    /// `ps -o lstart` gives it, in UTC, `Fri Dec  4 23:08:59 2026`.
    static func processStart(_ text: String) -> Date? {
        if let known = processStarts.withLock({ $0[text] }) { return known }
        let date = processStartFormat.date(from: text.split(separator: " ").joined(separator: " "))
        processStarts.withLock { cache in
            if cache.count > 256 { cache.removeAll() }
            cache[text] = .some(date)
        }
        return date
    }

    /// What each was read as. A process's start never changes, and the
    /// file that says it is read three times for each read of an agent's
    /// files: the date took 60 µs to read each time, 0.1 µs kept
    /// (`Benchmarks.look`).
    private static let processStarts = OSAllocatedUnfairLock(initialState: [String: Date?]())

    /// Made once: it is read for every Claude Code agent every second or
    /// two, and a formatter costs far more to make than to use. Formatters
    /// are safe to share between threads.
    private static let processStartFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return format
    }()

    /// The name Claude Code gives the project folder for a working folder:
    /// every character but a letter or digit made a dash. A very long one
    /// is shortened some other way, which `claudeProject` finds by looking.
    static func claudeProjectName(_ folder: String) -> String {
        String(folder.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// Where each conversation's project folder was found, so that it is
    /// looked for once: finding it means trying every project there is.
    private static let claudeProjects = OSAllocatedUnfairLock(initialState: [String: (path: String?, looked: Date)]())

    /// Claude Code: the project folder a conversation is filed in,
    /// `projects/<folder, dashed>`, which holds `<id>.jsonl` from the first
    /// thing said and `<id>/subagents`. Nil while there is none.
    ///
    /// The folders in `near` are tried first; then every project, once, and
    /// where it was is kept. One not found is looked for again after ten
    /// seconds, or at once when `fresh`.
    static func claudeProject(of session: String, root: String, near: [String] = [], fresh: Bool = false) -> String? {
        let key = "\(root)\n\(session)"
        let projects = root + "/projects"
        func holds(_ project: String) -> Bool { files.fileExists(atPath: "\(project)/\(session).jsonl") }

        if let known = claudeProjects.withLock({ $0[key] }) {
            if let path = known.path, holds(path) { return path }
            if known.path == nil, !fresh, known.looked.timeIntervalSinceNow > -10 { return nil }
        }
        let guesses = near.map { "\(projects)/\(claudeProjectName($0))" }
        let found = guesses.first(where: holds)
            ?? ((try? files.contentsOfDirectory(atPath: projects)) ?? []).lazy.map { "\(projects)/\($0)" }.first(where: holds)
        claudeProjects.withLock { cache in
            if cache.count > 1024 { cache.removeAll() }
            cache[key] = (found, Date())
        }
        return found
    }

    /// The id in a rollout's name, for a conversation of its own: a
    /// sub-agent's rollout is open in the same process as its parent's.
    static func codexSession(inRollout path: String) -> String? {
        // One just made may have no header yet: only a sub-agent's is left out.
        guard let id = codexID(ofRollout: path), codexHeader(path)?.isSubAgent != true else { return nil }
        return id
    }

    static func codexID(ofRollout path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        guard path.contains("/sessions/"), name.hasPrefix("rollout-"), name.hasSuffix(".jsonl"), name.count > 50 else { return nil }
        return AgentResume.sessionID(String(name.dropLast(6).suffix(36)))
    }

    /// What the first line of a Codex rollout says of it.
    struct CodexHeader {
        let id: String
        /// The conversation it is part of: its own id, or for a sub-agent the
        /// id of the conversation that started it.
        let session: String
        let folder: String?
        let isSubAgent: Bool
        /// A sub-agent's place in the team, as Codex shows it: "/root/count_lines".
        let agentPath: String?
        let role: String?
    }

    /// A header never changes once written, so each is read once.
    private static let codexHeaders = OSAllocatedUnfairLock(initialState: [String: CodexHeader]())

    static func codexHeader(_ rollout: String) -> CodexHeader? {
        if let known = codexHeaders.withLock({ $0[rollout] }) { return known }
        guard let payload = header(of: rollout)?["payload"] as? [String: Any], let id = payload["id"] as? String else { return nil }
        let spawn = ((payload["source"] as? [String: Any])?["subagent"] as? [String: Any])?["thread_spawn"] as? [String: Any]
        let session = payload["session_id"] as? String ?? id
        let found = CodexHeader(
            id: id, session: session, folder: payload["cwd"] as? String,
            isSubAgent: spawn != nil || payload["thread_source"] as? String == "subagent" || session != id,
            agentPath: payload["agent_path"] as? String ?? spawn?["agent_path"] as? String,
            role: payload["agent_role"] as? String ?? spawn?["agent_role"] as? String
        )
        codexHeaders.withLock { cache in
            if cache.count > 4096 { cache.removeAll() }
            cache[rollout] = found
        }
        return found
    }

    /// The rollouts of the last few days, the newest day first.
    static func codexRollouts(root: String, days: Int = 4) -> [String] {
        folderEntries("\(root)/sessions").prefix(2).flatMap(folderEntries).prefix(3).flatMap(folderEntries).prefix(days)
            .flatMap(folderEntries).filter { codexID(ofRollout: $0) != nil }
    }

    /// Codex: `sessions/<year>/<month>/<day>/rollout-…-<id>.jsonl`, whose
    /// header line names the folder. Only the last few days are looked at,
    /// and only conversations of their own, not their sub-agents'.
    ///
    /// Codex's app server holds `thread-writer-locks/<id>.lock` for each
    /// conversation it has open and removes it when that one is closed, as
    /// `/new` does. Where that folder exists, a conversation without its lock
    /// is left out: otherwise a Codex that moved to a new conversation would
    /// be matched to the first one it had since it started.
    static func codex(root: String, folder: String, since: Date) -> [StoredSession] {
        let locks = "\(root)/thread-writer-locks"
        let checkLocks = files.fileExists(atPath: locks)
        return codexRollouts(root: root).compactMap { rollout in
            guard let dates = dates(rollout), dates.touched >= since, let header = codexHeader(rollout),
                  !header.isSubAgent, header.folder == folder,
                  !checkLocks || files.fileExists(atPath: "\(locks)/\(header.id).lock") else { return nil }
            return StoredSession(name: header.id, made: dates.made, touched: dates.touched)
        }
    }

    /// Where each session's rollout was found, so an old one is looked for
    /// once, and one not found is not looked for again for a while.
    private static let codexFiles = OSAllocatedUnfairLock(initialState: [String: (path: String?, looked: Date)]())

    /// The rollout a Codex session is written to: among the last few days,
    /// else in any day there is, as a session resumed from long ago is. None
    /// until its first turn.
    static func codexRollout(root: String, id: String) -> String? {
        let key = "\(root)\n\(id)"
        let suffix = "-\(id).jsonl"
        if let known = codexFiles.withLock({ $0[key] }) {
            if let path = known.path, files.fileExists(atPath: path) { return path }
            if known.path == nil, known.looked.timeIntervalSinceNow > -10 { return nil }
        }
        let found = codexRollouts(root: root).first { $0.hasSuffix(suffix) }
            ?? folderEntries("\(root)/sessions").lazy.flatMap(folderEntries).flatMap(folderEntries).flatMap(folderEntries)
            .first { $0.hasSuffix(suffix) }
        codexFiles.withLock { cache in
            if cache.count > 1024 { cache.removeAll() }
            cache[key] = (found, Date())
        }
        return found
    }

    /// Pi: `sessions/<folder, dashed>/<time>_<id>.jsonl`, whose header line
    /// names the folder. Resumed by path.
    static func pi(sessions: String, folder: String, since: Date) -> [StoredSession] {
        let dashed = "--" + folder.dropFirst().map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" ? String($0) : "-" }.joined() + "--"
        let own = "\(sessions)/\(dashed)"
        let folders = isDirectory(own) ? [own] : [sessions] + folderEntries(sessions).filter(isDirectory)
        return folders.flatMap(folderEntries).compactMap { file in
            guard file.hasSuffix(".jsonl"), let dates = dates(file), dates.touched >= since,
                  let header = header(of: file), header["type"] as? String == "session", header["cwd"] as? String == folder
            else { return nil }
            return StoredSession(name: file, made: dates.made, touched: dates.touched)
        }
    }

    /// OpenCode: its database's sessions for a folder, times in milliseconds.
    /// Version 2 keeps them in `session_v2`; before, in `session`.
    static func openCode(database: String, folder: String, since: Date) -> [StoredSession] {
        var sessions: [StoredSession] = []
        SQLite.read(database) { connection in
            let table = SQLite.has(connection, table: "session_v2") ? "session_v2" : "session"
            let text = "select id, time_created, time_updated from \(table) where directory = ?1 and parent_id is null and time_archived is null and time_updated >= ?2"
            SQLite.rows(connection, text, [.text(folder), .integer(Int64(since.timeIntervalSince1970 * 1000))]) { row in
                guard let id = row.text(0) else { return }
                sessions.append(StoredSession(name: id, made: row.date(1), touched: row.date(2)))
            }
        }
        return sessions
    }

    /// OpenCode 2: the sessions a session has started as sub-agents that
    /// are at work now: busy since they were last idle. Version 1 kept no
    /// such times, and gives none.
    static func openCodeChildren(database: String, of session: String) -> [SubAgent] {
        var found: [SubAgent] = []
        SQLite.read(database) { connection in
            guard SQLite.has(connection, table: "session_v2") else { return }
            let text = """
            select id, agent, title, time_created from session_v2 where parent_id = ?1 and time_archived is null
            and time_busy is not null and (time_idle is null or time_idle < time_busy)
            """
            SQLite.rows(connection, text, [.text(session)]) { row in
                guard let id = row.text(0) else { return }
                let kind = row.text(1) ?? "subagent"
                let title = row.text(2)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                found.append(SubAgent(id: id, kind: kind, title: title.isEmpty ? kind : title, started: row.date(3)))
            }
        }
        return found
    }

    static func cursorChat(inStore path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 4, parts.last?.hasPrefix("store.db") == true, parts[parts.count - 4] == "chats" else { return nil }
        return AgentResume.sessionID(parts[parts.count - 2])
    }

    /// Cursor Agent: `chats/<workspace>/<id>/store.db`. Which folder a
    /// workspace is cannot be read from outside, so every chat counts.
    static func cursor(chats: String, since: Date) -> [StoredSession] {
        folderEntries(chats).flatMap(folderEntries).compactMap { chat in
            let store = chat + "/store.db"
            guard let id = cursorChat(inStore: store), let made = dates(chat)?.made,
                  let touched = [store, store + "-wal"].compactMap({ dates($0)?.touched }).max(), touched >= since else { return nil }
            return StoredSession(name: id, made: made, touched: touched)
        }
    }
}

// MARK: - Databases

/// Reading an agent's SQLite database, read-only and briefly: the agent is
/// writing to it, and a lock it holds is waited on for a moment, no longer.
enum SQLite {
    enum Value {
        case text(String)
        case integer(Int64)
    }

    struct Row {
        fileprivate let statement: OpaquePointer

        func text(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }

        /// A time kept in milliseconds.
        func date(_ column: Int32) -> Date {
            Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, column)) / 1000)
        }
    }

    static func read(_ path: String, _ body: (OpaquePointer) -> Void) {
        guard FileManager.default.fileExists(atPath: path) else { return }
        var connection: OpaquePointer?
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            return
        }
        defer { sqlite3_close(connection) }
        sqlite3_busy_timeout(connection, 200)
        body(connection)
    }

    static func has(_ connection: OpaquePointer, table: String) -> Bool {
        var found = false
        rows(connection, "select 1 from sqlite_master where type = 'table' and name = ?1", [.text(table)]) { _ in found = true }
        return found
    }

    static func rows(_ connection: OpaquePointer, _ text: String, _ values: [Value], _ each: (Row) -> Void) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, text, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            switch value {
            case let .text(text): sqlite3_bind_text(statement, Int32(index + 1), text, -1, transient)
            case let .integer(number): sqlite3_bind_int64(statement, Int32(index + 1), number)
            }
        }
        while sqlite3_step(statement) == SQLITE_ROW { each(Row(statement: statement)) }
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

    /// The processes it started that are still running.
    static func children(of pid: pid_t) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 256)
        let filled = proc_listchildpids(pid, &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard filled > 0 else { return [] }
        // The count of pids, though the size of the buffer is given in bytes.
        return pids.prefix(Int(filled)).filter { $0 > 0 }
    }

    /// Every process on this Mac.
    static func all() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        // A count of pids again, as above.
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard filled > 0 else { return [] }
        return pids.prefix(Int(filled)).filter { $0 > 0 }
    }

    /// Its parent, the process group it is in, and its name, read the way
    /// `ps` reads them: `proc_pidinfo` and `proc_name` refuse another user's
    /// process, and `login`, a terminal shell's parent, runs as root.
    static func family(of pid: pid_t) -> (parent: pid_t, group: pid_t, name: String)? {
        guard var info = kernelInfo(of: pid) else { return nil }
        let name = withUnsafeBytes(of: &info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return (info.kp_eproc.e_ppid, info.kp_eproc.e_pgid, name)
    }

    /// What `ps` reads of a process, any user's.
    static func kernelInfo(of pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        // A process that is gone gives no error, and nothing.
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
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
