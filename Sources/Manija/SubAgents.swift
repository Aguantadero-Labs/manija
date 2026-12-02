import Foundation
import GhosttyTerminal

/// A helper an agent started inside its own conversation. Only Claude Code
/// keeps a record of them that another program can read.
struct SubAgent: Identifiable, Equatable {
    let id: String
    /// Which kind it is: "general-purpose", "Explore"…
    let kind: String
    /// What it was asked to do, in a few words.
    let title: String
    let started: Date
}

/// Where one agent's sub-agents can be read. Supporting another agent is
/// one more of these in `SubAgentSpec.all`, with an `AgentConfig` for it.
struct SubAgentSpec {
    /// The ones at work under the process `pid`, given its configuration folder.
    var running: (_ pid: pid_t, _ root: String) -> [SubAgent]

    static let all: [Agent: SubAgentSpec] = [
        .claudeCode: SubAgentSpec(running: SubAgents.claude),
    ]
}

enum SubAgents {
    /// The sub-agents at work under the agent running as `pid`, oldest
    /// first. Files only, so it can run off the main thread.
    static func running(under agent: Agent, pid: pid_t, environment: [String: String]) -> [SubAgent] {
        guard let spec = SubAgentSpec.all[agent], let config = AgentConfig.all[agent] else { return [] }
        return spec.running(pid, config.root(in: environment)).sorted { ($0.started, $0.id) < ($1.started, $1.id) }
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
struct SubAgentPanel {
    struct Row {
        let text: String
        let selected: Bool
        let viewed: Bool
    }

    /// The main conversation first.
    let rows: [Row]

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
    }

    private static func row(_ line: String) -> Row? {
        var text = Substring(line)
        let selected = text.hasPrefix("❯")
        if selected { text = text.dropFirst().drop { $0 == " " } }
        guard let mark = text.first, mark == "⏺" || mark == "◯", text.dropFirst().first == " " else { return nil }
        return Row(text: text.dropFirst(2).trimmingCharacters(in: .whitespaces), selected: selected, viewed: mark == "⏺")
    }

    /// The row a sub-agent has, going by its title; nil for the main
    /// conversation is row 0. Two with one title are told apart by their order.
    func index(of subAgent: SubAgent?, among all: [SubAgent]) -> Int? {
        guard let subAgent else { return 0 }
        let matching = rows.indices.dropFirst().filter { Self.names(rows[$0].text, subAgent.title) }
        let twins = all.filter { $0.title == subAgent.title }
        let place = twins.count == matching.count ? twins.firstIndex(of: subAgent) ?? 0 : 0
        return matching[safe: place]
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
}
