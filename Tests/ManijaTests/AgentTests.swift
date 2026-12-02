import Foundation
import GhosttyTerminal
@testable import Manija
import Testing

@Suite struct Recognizing {
    @Test func byPath() {
        #expect(Agent.agent(at: "/opt/homebrew/bin/claude") == .claudeCode)
        #expect(Agent.agent(at: "/Users/x/.local/share/claude/versions/2.1.0") == .claudeCode)
        #expect(Agent.agent(at: "/usr/local/lib/node_modules/@openai/codex/bin/codex.js") == .codex)
        #expect(Agent.agent(at: "/x/node_modules/@anthropic-ai/claude-code/cli.js") == .claudeCode)
        #expect(Agent.agent(at: "aider.py") == .aider)
        #expect(Agent.agent(at: "/Users/claude") == .claudeCode, "a last part named like an agent is taken for it")
        #expect(Agent.agent(at: "/Users/x/work/codex/train.py") == nil)
        #expect(Agent.agent(at: "/Users/claude/notes.txt") == nil)
    }

    @Test func byNameThenArguments() {
        var read = 0
        let details = { () -> ProcessDetails in
            read += 1
            return ProcessDetails(executable: "/usr/bin/python3.12", arguments: ["python3.12", "-m", "aider"])
        }
        #expect(Agent.identify(name: "claude", details: details) == .claudeCode)
        #expect(read == 0, "the name was enough")
        #expect(Agent.identify(name: "python3.12", details: details) == .aider)
        #expect(Agent.identify(name: "zsh") { ProcessDetails(executable: "/bin/zsh", arguments: ["-zsh"]) } == nil)
    }

    @Test func runtimes() {
        #expect(Agent.isRuntime("node"))
        #expect(Agent.isRuntime("python3.12"))
        #expect(Agent.isRuntime("Python3"))
        #expect(!Agent.isRuntime("nodemon"))
        #expect(!Agent.isRuntime("zsh"))
    }

    @Test func names() {
        for agent in Agent.known { #expect(Agent.named(agent.name) == agent) }
        #expect(Agent.named("Nobody") == nil)
        let commands = Agent.known.flatMap(\.commands)
        #expect(Set(commands).count == commands.count, "a command names one agent")
    }

    @Test func passedDown() {
        #expect(Agent.isPassedDown("CLAUDECODE"))
        #expect(Agent.isPassedDown("CLAUDE_CODE_SESSION_ID"))
        #expect(Agent.isPassedDown("CODEX_SANDBOX_NETWORK_DISABLED"))
        #expect(Agent.isPassedDown("AI_AGENT"))
        #expect(!Agent.isPassedDown("CLAUDE_CONFIG_DIR"))
    }
}

@Suite struct Tables {
    /// Resume, usage and sub-agents all start from where the agent keeps its configuration.
    @Test func everyFeatureHasItsAgentsConfiguration() {
        let needing = Set(ResumeSpec.all.keys).union(UsageSpec.all.keys).union(SubAgentSpec.all.keys)
        for agent in needing { #expect(AgentConfig.all[agent] != nil, "\(agent.name) has no AgentConfig") }
        let known = Set(Agent.known)
        for keys in [AgentConfig.all.keys.map { $0 }, ModeSpec.all.keys.map { $0 }, ResumeSpec.all.keys.map { $0 },
                     SubAgentSpec.all.keys.map { $0 }, UsageSpec.all.keys.map { $0 }] {
            #expect(Set(keys).isSubset(of: known))
        }
    }

    /// The table in docs/agent-support.md says what the code does.
    @Test func docsAgree() throws {
        let docs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/agent-support.md")
        let rows = try String(contentsOf: docs, encoding: .utf8).split(separator: "\n")
            .drop { !$0.hasPrefix("| Agent | Recognized") }.dropFirst(2).prefix { $0.hasPrefix("|") }
        var listed: [String: [Bool]] = [:]
        for row in rows {
            let cells = row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            listed[cells[0]] = cells.dropFirst().map { $0.hasPrefix("yes") }
        }
        #expect(Set(listed.keys) == Set(Agent.known.map(\.name)))
        for agent in Agent.known {
            let code = [true, ModeSpec.all[agent] != nil, SubAgentSpec.all[agent] != nil,
                        ResumeSpec.all[agent] != nil, UsageSpec.all[agent] != nil]
            #expect(listed[agent.name] == code, "docs/agent-support.md disagrees about \(agent.name)")
        }
    }

    /// And so does the README's short version of it.
    @Test func readmeAgrees() throws {
        let readme = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../README.md")
        let lines = try String(contentsOf: readme, encoding: .utf8).split(separator: "\n")
        func listed(_ column: String) -> Set<String> {
            guard let row = lines.first(where: { $0.hasPrefix("| \(column) |") }) else { return [] }
            return Set(row.split(separator: "|")[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        }
        #expect(listed("Mode") == Set(ModeSpec.all.keys.map(\.name)))
        #expect(listed("Sub-agents") == Set(SubAgentSpec.all.keys.map(\.name)))
        #expect(listed("Resume") == Set(ResumeSpec.all.keys.map(\.name)))
        #expect(listed("Usage") == Set(UsageSpec.all.keys.map(\.name)))
    }
}

@Suite struct Status {
    private func status(_ screen: String, title: String = "") -> AgentStatus {
        AgentScreen.status(title: title, screen: screen)
    }

    @Test func titleWins() {
        #expect(status("esc to interrupt", title: "Action Required") == .waiting)
        #expect(status("", title: "⠋ Fixing the build") == .working)
    }

    @Test func screen() {
        #expect(status("✻ Thinking… (esc to interrupt)") == .working)
        #expect(status("Working (12s • esc to cancel, 3 queued)") == .working)
        #expect(status("Do you want to proceed?\n❯ 1. Yes\n  2. No") == .waiting)
        #expect(status("Overwrite file? (y/n)") == .waiting)
        #expect(status("  ⎿  API Error: 500 Internal Server Error") == .error)
        #expect(status("Credit balance is too low") == .error)
        #expect(status("> \n? for shortcuts") == .idle)
        #expect(status("") == .idle)
    }

    @Test func anOldErrorIsNotTheLastWord() {
        let screen = (["API Error: 529 overloaded"] + (1 ... 9).map { "line \($0)" }).joined(separator: "\n")
        #expect(status(screen) == .idle)
    }
}

@Suite struct Modes {
    private func read(_ agent: Agent, _ lines: [String]) -> AgentMode? {
        ModeSpec.all[agent]?.read(lines.map { $0.lowercased() })
    }

    @Test func fromScreens() {
        #expect(read(.claudeCode, ["⏸ plan mode on (shift+tab to cycle)"]) == AgentMode(kind: .plan, label: "plan"))
        #expect(read(.claudeCode, ["⏵⏵ accept edits on (shift+tab to cycle)"]) == AgentMode(kind: .edits, label: "accept edits"))
        #expect(read(.claudeCode, ["⏵⏵ something new on"])?.kind == .other)
        #expect(read(.claudeCode, ["⏸ plan mode on", "⏵⏵ bypass permissions on"])?.kind == .unrestricted, "the lowest line is the agent's")
        #expect(read(.openCode, ["┃  Build auto · claude-sonnet-5-5"]) == AgentMode(kind: .auto, label: "build auto"))
        #expect(read(.codex, ["Plan mode (shift+tab to cycle)"])?.kind == .plan)
        #expect(read(.claudeCode, ["nothing here"]) == nil)
    }

    @Test func fromCommandLines() {
        let codex = ModeSpec.all[.codex]!
        #expect(codex.launched(["codex", "--yolo"])?.kind == .unrestricted)
        #expect(codex.launched(["codex", "-a", "never"]) == AgentMode(kind: .auto, label: "never asks"))
        #expect(codex.launched(["codex", "--ask-for-approval=untrusted"])?.kind == .manual)
        #expect(codex.launched(["codex", "--", "--yolo"]) == nil, "past -- is the prompt")
        #expect(ModeSpec.all[.pi]!.launched(["pi", "--plan"])?.kind == .plan)
    }
}

@Suite struct SubAgentList {
    private let screen = """
    ⏺ Done with the first part.

      ⏺ main
      ◯ Explore the code · 12s
    ❯ ◯ Write the tests · 3s

    """

    private func subAgent(_ title: String) -> SubAgent {
        SubAgent(id: title, kind: "general-purpose", title: title, started: Date())
    }

    @Test func walksToARow() throws {
        let panel = try #require(SubAgentPanel(screen: screen))
        #expect(panel.rows.map(\.text) == ["main", "Explore the code · 12s", "Write the tests · 3s"])
        let all = [subAgent("Explore the code"), subAgent("Write the tests")]
        #expect(panel.index(of: nil, among: all) == 0)
        #expect(panel.index(of: all[1], among: all) == 2)
        #expect(panel.step(to: 2) == .press(.enter))
        #expect(panel.step(to: 1) == .press(.arrowUp))
        #expect(panel.step(to: 0) == .arrived)
    }

    @Test func onlyWhenItIsTheLastThingOnScreen() {
        #expect(SubAgentPanel(screen: screen + "> next prompt\n") == nil)
        #expect(SubAgentPanel(screen: "nothing of the sort") == nil)
    }

    /// Claude Code's own files, laid out as it keeps them.
    @Test func readFromClaudeFiles() {
        Scratch.folder { root in
            let session = "0b7c3c5e-1f6f-4a51-9d6e-0d6c3f1f2a3b"
            let pid = getpid()
            Scratch.write(#"{"pid": \#(pid), "sessionId": "\#(session)", "cwd": "\#(root)"}"#, to: "\(root)/sessions/\(pid).json")
            let project = "\(root)/projects/somewhere"
            Scratch.write("{}\n", to: "\(project)/\(session).jsonl")
            Scratch.write(#"{"agentType": "Explore", "description": " Look around "}"#, to: "\(project)/\(session)/subagents/agent-a1.meta.json")
            Scratch.write(#"{"agentType": "Plan", "finished": true}"#, to: "\(project)/\(session)/subagents/agent-a2.meta.json")
            Scratch.write("not json", to: "\(project)/\(session)/subagents/agent-a3.meta.json")

            let found = SubAgents.running(under: .claudeCode, pid: pid, environment: ["CLAUDE_CONFIG_DIR": root])
            #expect(found.map(\.id) == ["a1"])
            #expect(found.first?.title == "Look around")
            #expect(found.first?.kind == "Explore")
            #expect(SubAgents.running(under: .codex, pid: pid, environment: ["CODEX_HOME": root]).isEmpty)
            #expect(AgentResume.workingFolder(agent: .claudeCode, pid: pid, environment: ["CLAUDE_CONFIG_DIR": root]) == root)
        }
    }
}
