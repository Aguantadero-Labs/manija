import Foundation
import GhosttyTerminal

/// A helper an agent started inside its own conversation, as its files or
/// processes show it.
struct SubAgent: Identifiable, Equatable {
    let id: String
    /// Which kind it is: "general-purpose", "Explore"…
    let kind: String
    /// What it was asked to do, in a few words.
    let title: String
    let started: Date
    /// What the agent calls it on screen, where that is not its title:
    /// Codex's "/root/count_lines".
    var handle: String? = nil
}

/// Where one agent's sub-agents can be read, and how one is put on screen.
/// Supporting another agent is one more of these in `SubAgentSpec.all`,
/// with an `AgentConfig` for it.
struct SubAgentSpec {
    /// How a person has the agent show one of them.
    enum Showing {
        /// Claude Code: the list under its prompt, walked with the arrows.
        case panel
        /// Codex: ⌥→ goes from one to the next, and back to the main one.
        case cycle
        /// OpenCode: the Subagents tab of its ctrl+x ↓ picker.
        case picker
        /// There is no way to: its terminal is shown, and that is all.
        case unavailable
    }

    /// The ones at work under the agent running as `pid`, given its
    /// configuration folder and a way to find the session it is in, which
    /// costs a little and is asked for only by those that need it.
    var running: (_ pid: pid_t, _ root: String, _ session: () -> LiveSession?) -> [SubAgent]
    var showing: Showing

    static let all: [Agent: SubAgentSpec] = [
        .claudeCode: SubAgentSpec(running: { pid, root, _ in SubAgents.claude(pid: pid, root: root) }, showing: .panel),
        .codex: SubAgentSpec(running: { pid, _, session in SubAgents.codex(pid: pid, session: session()) }, showing: .cycle),
        .openCode: SubAgentSpec(running: { _, _, session in SubAgents.openCode(session: session()) }, showing: .picker),
        .pi: SubAgentSpec(running: { pid, _, session in SubAgents.pi(pid: pid, session: session) }, showing: .unavailable),
    ]

    /// Whether a click on one of its sub-agents can put it on screen.
    static func canShow(_ agent: Agent) -> Bool {
        guard let showing = all[agent]?.showing else { return false }
        return showing != .unavailable
    }
}

/// What is read of a running agent's files every other second, off the
/// main thread: its sub-agents and background tasks, the folder it works
/// in, and the mode and model its session's file says it is in.
struct AgentFiles: Equatable {
    var subAgents: [SubAgent] = []
    var background: [BackgroundTask] = []
    var folder: String?
    var mode: ModeReading = .unknown
    var model: AgentModel?

    /// Files and processes only, so it can run off the main thread. The
    /// session is looked for once, and only if something needs it.
    static func read(agent: Agent, pid: pid_t, environment: [String: String]) -> AgentFiles {
        var looked = false
        var found: LiveSession?
        let session = { () -> LiveSession? in
            if !looked {
                looked = true
                found = AgentResume.current(agent: agent, pid: pid)
            }
            return found
        }
        var files = AgentFiles()
        files.subAgents = SubAgents.running(under: agent, pid: pid, environment: environment, session: session)
        files.background = BackgroundSpec.running(under: agent, pid: pid, session: session)
        files.folder = AgentResume.workingFolder(agent: agent, pid: pid, environment: environment)
        if let stored = ModeSpec.all[agent]?.stored, let file = session()?.file { files.mode = stored(file) }
        if let stored = ModelSpec.all[agent]?.stored, let file = session()?.file {
            files.model = stored(file, ProcessFiles.started(pid))
        }
        return files
    }
}

enum SubAgents {
    /// The sub-agents at work under the agent running as `pid`, oldest
    /// first. Files and processes only, so it can run off the main thread.
    static func running(
        under agent: Agent, pid: pid_t, environment: [String: String],
        session: () -> LiveSession? = { nil }
    ) -> [SubAgent] {
        guard let spec = SubAgentSpec.all[agent], let config = AgentConfig.all[agent] else { return [] }
        return spec.running(pid, config.root(in: environment), session).sorted { ($0.started, $0.id) < ($1.started, $1.id) }
    }

    /// Codex files each sub-agent's conversation as a rollout of its own,
    /// whose header names the conversation that started it and its place
    /// in the team; one is at work from its turn's start to its end.
    static func codex(pid: pid_t, session: LiveSession?) -> [SubAgent] {
        guard let session, let since = ProcessFiles.started(pid)?.addingTimeInterval(-2) else { return [] }
        return Stores.codexRollouts(root: session.root, days: 2).compactMap { rollout in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: rollout),
                  let written = attributes[.modificationDate] as? Date, written >= since,
                  let header = Stores.codexHeader(rollout), header.isSubAgent, header.session == session.id,
                  codexTurns.value(for: rollout, compute: codexAtWork) == true
            else { return nil }
            let name = header.agentPath.map { ($0 as NSString).lastPathComponent } ?? ""
            let title = name.replacingOccurrences(of: "_", with: " ")
            return SubAgent(
                id: header.id, kind: header.role ?? "default", title: title.isEmpty ? "sub-agent" : title,
                started: attributes[.creationDate] as? Date ?? written, handle: header.agentPath
            )
        }
    }

    private static let codexTurns = FileMemo<Bool>()

    /// Whether the last turn a rollout tells of has not ended. A turn whose
    /// start is out of the window read is taken as still going while the
    /// file is being written.
    static func codexAtWork(_ rollout: String) -> Bool {
        for line in lastLines(of: rollout, bytes: 256 << 10) {
            guard line.contains(#""type":"event_msg""#) else { continue }
            if line.contains(#""type":"task_started""#) { return true }
            if line.contains(#""type":"task_complete""#) || line.contains(#""type":"turn_aborted""#) { return false }
        }
        let written = (try? FileManager.default.attributesOfItem(atPath: rollout))?[.modificationDate] as? Date
        return (written?.timeIntervalSinceNow ?? -.infinity) > -120
    }

    /// OpenCode keeps each sub-agent as a session of its own under the one
    /// that started it, marked busy while it works.
    static func openCode(session: LiveSession?) -> [SubAgent] {
        guard let session else { return [] }
        return Stores.openCodeChildren(database: session.root + "/opencode.db", of: session.id)
    }

    /// Pi has no sub-agents of its own. Extensions add them, as its example
    /// `subagent` does: each one another `pi` process under this one, asked
    /// for by a "subagent" tool call the session file holds until it ends.
    /// What each was asked is told only when the calls and the processes
    /// add up.
    static func pi(pid: pid_t, session: () -> LiveSession?) -> [SubAgent] {
        let children = ProcessFiles.children(of: pid).filter { Agent.identify(pid: $0) == .pi }
        guard !children.isEmpty else { return [] }
        let tasks = session()?.file.flatMap { piTasks.value(for: $0, compute: pendingPiTasks) } ?? []
        let started = Dictionary(uniqueKeysWithValues: children.map { ($0, ProcessFiles.started($0) ?? Date()) })
        let ordered = children.sorted { (started[$0]!, $0) < (started[$1]!, $1) }
        return ordered.enumerated().map { index, child in
            let task = tasks.count == ordered.count ? tasks[index] : nil
            return SubAgent(
                id: "pi-\(child)", kind: task?.agent ?? "subagent",
                title: task.map { String($0.task.prefix(120)) } ?? "sub-agent", started: started[child]!
            )
        }
    }

    private static let piTasks = FileMemo<[(agent: String, task: String)]>()

    /// The tasks of the "subagent" tool calls in a Pi session that have no
    /// result yet, in the order they were asked for. The extension takes a
    /// chain first, then parallel tasks, then a single one.
    static func pendingPiTasks(_ file: String) -> [(agent: String, task: String)] {
        var calls: [(id: String, tasks: [(agent: String, task: String)])] = []
        var answered: Set<String> = []
        for line in lastLines(of: file, bytes: 512 << 10).reversed() where line.contains("subagent") {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let message = entry["message"] as? [String: Any] else { continue }
            if message["role"] as? String == "toolResult", let id = message["toolCallId"] as? String {
                answered.insert(id)
                continue
            }
            guard message["role"] as? String == "assistant", let content = message["content"] as? [[String: Any]] else { continue }
            for part in content where part["type"] as? String == "toolCall" && part["name"] as? String == "subagent" {
                guard let id = part["id"] as? String, let arguments = part["arguments"] as? [String: Any] else { continue }
                func pairs(_ key: String) -> [(agent: String, task: String)] {
                    ((arguments[key] as? [[String: Any]]) ?? []).compactMap { item in
                        guard let agent = item["agent"] as? String, let task = item["task"] as? String else { return nil }
                        return (agent, task)
                    }
                }
                // A chain runs one step at a time, and which one is not
                // written: it gives no tasks, and so no titles.
                var tasks: [(agent: String, task: String)] = []
                if pairs("chain").isEmpty {
                    tasks = pairs("tasks")
                    if tasks.isEmpty, let agent = arguments["agent"] as? String, let task = arguments["task"] as? String {
                        tasks = [(agent, task)]
                    }
                }
                calls.append((id, tasks))
            }
        }
        return calls.filter { !answered.contains($0.id) }.flatMap(\.tasks)
    }

    /// Claude Code files each one under its conversation, as
    /// `projects/<folder>/<session>/subagents/agent-<id>.meta.json`, and
    /// marks it `finished` when its turn ends. One left unfinished by a
    /// process that has since quit is told apart by its date.
    static func claude(pid: pid_t, root: String) -> [SubAgent] {
        guard let session = Stores.claudeSession(pid: pid, root: root), let id = session.id,
              let since = ProcessFiles.started(pid),
              let project = Stores.claudeProject(of: id, root: root, near: [session.folder, ProcessFiles.folder(of: pid)].compactMap { $0 })
        else { return [] }

        let files = FileManager.default
        let folder = "\(project)/\(id)/subagents"
        var found: [SubAgent] = []
        for name in (try? files.contentsOfDirectory(atPath: folder)) ?? [] {
            guard name.hasPrefix("agent-"), name.hasSuffix(".meta.json") else { continue }
            let path = folder + "/" + name
            guard let attributes = try? files.attributesOfItem(atPath: path),
                  let written = attributes[.modificationDate] as? Date, written >= since.addingTimeInterval(-2),
                  let data = files.contents(atPath: path),
                  let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  meta["finished"] as? Bool != true
            else { continue }
            let kind = meta["agentType"] as? String ?? "agent"
            let title = (meta["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            found.append(SubAgent(
                id: String(name.dropFirst(6).dropLast(10)),
                kind: kind,
                title: title.isEmpty ? kind : title,
                started: attributes[.creationDate] as? Date ?? written
            ))
        }
        return found
    }
}

/// The list Claude Code draws under its prompt while it has sub-agents: its
/// main conversation, then one row each. `⏺` marks the one on screen and `❯`
/// the one the arrow keys are on. There is no command that opens a
/// sub-agent, so this list is read and walked with the keys a person would use.
///
/// A row shows a sub-agent's description only until it starts on a tool;
/// from then on it shows what that tool is doing ("Pinging localhost 200
/// times"), which two of them can share. Which one is open is told by the
/// prompt's top border instead, which carries its description:
/// `──── Wait one ─`.
struct SubAgentPanel {
    struct Row {
        let text: String
        let selected: Bool
        let viewed: Bool
    }

    /// The main conversation first.
    let rows: [Row]
    /// The description on the prompt's top border, while a sub-agent is on
    /// screen; nil when the border has none, or is not where it should be.
    let label: String?

    init?(screen: String) {
        let lines = screen.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let top = lines.lastIndex(where: { Self.row($0)?.text == "main" }) else { return nil }
        var rows: [Row] = []
        var rest = lines[top...]
        while let line = rest.first, let row = Self.row(line) {
            rows.append(row)
            rest = rest.dropFirst()
        }
        // The list is the last thing on the screen; anything after it means
        // this was a line of the conversation that only looked like one.
        guard rest.allSatisfy(\.isEmpty) else { return nil }
        self.rows = rows
        label = Self.label(above: lines[..<top])
    }

    /// Up from the list: its hints, the prompt's bottom border (a rule and
    /// nothing else), the prompt, then its top border.
    private static func label(above lines: ArraySlice<String>) -> String? {
        guard let bottom = lines.lastIndex(where: { !$0.isEmpty && $0.allSatisfy { $0 == "─" } }),
              let border = lines[..<bottom].lastIndex(where: { $0.hasSuffix("─") })
        else { return nil }
        let text = lines[border].trimmingCharacters(in: CharacterSet(charactersIn: "─ "))
        return text.isEmpty ? nil : text
    }

    /// The row on screen, if the list marks one.
    var viewed: Int? { rows.firstIndex(where: \.viewed) }

    /// Whether the border's label is `title`'s: true or false, or nil when it
    /// was cut too short to tell.
    static func label(_ label: String, names title: String) -> Bool? {
        let squeeze = { (text: String) in text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let (label, title) = (squeeze(label), squeeze(title))
        guard label.hasSuffix("…") else { return label == title }
        let shown = label.dropLast().trimmingCharacters(in: .whitespaces)
        guard shown.count >= 6 else { return nil }
        return title.hasPrefix(shown)
    }

    private static func row(_ line: String) -> Row? {
        var text = Substring(line)
        let selected = text.hasPrefix("❯")
        if selected { text = text.dropFirst().drop { $0 == " " } }
        guard let mark = text.first, mark == "⏺" || mark == "◯", text.dropFirst().first == " " else { return nil }
        return Row(text: text.dropFirst(2).trimmingCharacters(in: .whitespaces), selected: selected, viewed: mark == "⏺")
    }

    /// The rows that may be a sub-agent's, the likeliest first: those that
    /// show its title (two with one title told apart by their order), then
    /// those that show no one's, starting at its place in `all`, then the
    /// rest. Only opening one tells for sure.
    func candidates(for subAgent: SubAgent, among all: [SubAgent]) -> [Int] {
        let subRows = rows.indices.dropFirst()
        let matching = subRows.filter { Self.names(rows[$0].text, subAgent.title) }
        let twins = all.filter { $0.title == subAgent.title }
        let place = twins.count == matching.count ? twins.firstIndex(of: subAgent) ?? 0 : 0
        let others = all.filter { $0.title != subAgent.title }
        let unnamed = subRows.filter { row in !matching.contains(row) && !others.contains { Self.names(rows[row].text, $0.title) } }
        let start = all.firstIndex(of: subAgent).map { $0 + 1 } ?? 1
        var order = matching[safe: place].map { [$0] } ?? []
        order += matching
        order += unnamed.filter { $0 >= start } + unnamed.filter { $0 < start }
        order += subRows
        var seen = Set<Int>()
        return order.filter { seen.insert($0).inserted }
    }

    /// Whether a row is the one for `title`: it holds it, or the start of it
    /// when the terminal was too narrow for the rest.
    private static func names(_ row: String, _ title: String) -> Bool {
        if row.contains(title) { return true }
        guard let cut = row.range(of: "…") else { return false }
        let shown = row[..<cut.lowerBound].components(separatedBy: " · ").last?
            .components(separatedBy: "  ").last?.trimmingCharacters(in: .whitespaces) ?? ""
        return shown.count >= 6 && title.hasPrefix(shown)
    }

    enum Step: Equatable {
        /// It is on screen: nothing left to do.
        case arrived
        case press(TerminalKey)
        /// The arrow keys are not in the list yet: down gets there.
        case enter
    }

    /// The next key on the way to having row `target` on screen.
    func step(to target: Int) -> Step {
        guard rows.indices.contains(target) else { return .arrived }
        if rows[target].viewed { return .arrived }
        if rows[target].selected { return .press(.enter) }
        guard let selected = rows.firstIndex(where: \.selected) else { return .enter }
        return .press(selected < target ? .arrowDown : .arrowUp)
    }

    /// Whether a row is the one for `title`, going by what it shows.
    static func shows(_ row: String, _ title: String) -> Bool { names(row, title) }
}

/// Which of its threads Codex has on screen, as the end of its status line
/// says: "… · Main [default]", or a sub-agent's place in the team,
/// "… · /root/count_lines". ⌥→ goes to the next one, and from the last
/// back to the main one.
enum CodexThreads {
    /// "main", or a sub-agent's handle; nil when no status line is seen. A
    /// long status line wraps, which can leave its last part on a line alone.
    static func viewed(screen: String) -> String? {
        let lines = screen.split(separator: "\n").suffix(6).reversed()
        for line in lines {
            let last = line.components(separatedBy: " · ").last?
                .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "`"))) ?? ""
            let lower = last.lowercased()
            if lower == "main" || lower.hasPrefix("main [") { return "main" }
            if let path = last.range(of: #"^/root(/[^\s`\[\]]+)+"#, options: .regularExpression) { return String(last[path]) }
        }
        return nil
    }
}

/// The Subagents tab of OpenCode's picker, which ctrl+x ↓ opens over its
/// prompt and which stays open while a sub-agent's session is on screen:
/// one row each, "Explore: <title>", with "Running" at the end of those at
/// work. The row the arrows are on is marked only by its colour; on opening
/// from the main session it is the first. Enter opens it; closing the picker
/// from a sub-agent goes back to the session that started it.
struct OpenCodePicker {
    enum Tab: Equatable {
        /// Its other tabs, Shell and Terminals.
        case other
        /// Listing the sub-agents at work (`active`), or those done.
        case subAgents(active: Bool)
    }

    let tab: Tab
    /// The rows of the Subagents tab, as "Explore: <title>".
    let rows: [String]

    init?(screen: String) {
        let lines = screen.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "┃│ ")) }
        guard let top = lines.lastIndex(where: { $0.hasPrefix("Subagents") && $0.contains("Shell") && $0.contains("Terminals") })
        else { return nil }
        let below = lines[(top + 1)...]
        guard let hints = below.firstIndex(where: { $0.contains("tabs ←/→") }) else { return nil }
        let hint = lines[hints]
        if hint.contains("show inactive") { tab = .subAgents(active: true) }
        else if hint.contains("show active") { tab = .subAgents(active: false) }
        else { tab = .other }
        rows = tab == .other ? [] : lines[(top + 1) ..< hints].compactMap { line in
            var text = line
            if text.hasSuffix("Running") { text = String(text.dropLast(7)) }
            text = text.trimmingCharacters(in: .whitespaces)
            // Nested ones are drawn as a tree.
            text = String(text.drop { !$0.isLetter && !$0.isNumber })
            return text.isEmpty || text.hasPrefix("No ") && text.hasSuffix("subagents") ? nil : text
        }
    }

    /// The row a sub-agent has, by its title. Two with one title are told
    /// apart by their order.
    func index(of subAgent: SubAgent, among all: [SubAgent]) -> Int? {
        let matching = rows.indices.filter { index in
            let row = rows[index]
            guard let colon = row.range(of: ": ") else { return false }
            return SubAgentPanel.shows(String(row[colon.upperBound...]), subAgent.title)
        }
        let twins = all.filter { $0.title == subAgent.title }
        let place = twins.count == matching.count ? twins.firstIndex(of: subAgent) ?? 0 : 0
        return matching[safe: place]
    }
}
