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
        for keys in [AgentConfig.all.keys.map { $0 }, ModeSpec.all.keys.map { $0 }, ModelSpec.all.keys.map { $0 },
                     ResumeSpec.all.keys.map { $0 },
                     SubAgentSpec.all.keys.map { $0 }, BackgroundSpec.all.keys.map { $0 },
                     UsageSpec.all.keys.map { $0 }, OutputsSpec.all.keys.map { $0 }] {
            #expect(Set(keys).isSubset(of: known))
        }
    }

    /// Outputs are read from the session resuming finds.
    @Test func outputsHaveTheirSessionsFile() {
        for agent in OutputsSpec.all.keys { #expect(ResumeSpec.all[agent] != nil, "\(agent.name) has no ResumeSpec") }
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
            let code = [true, ModeSpec.all[agent] != nil, ModelSpec.all[agent] != nil, SubAgentSpec.all[agent] != nil,
                        BackgroundSpec.all[agent] != nil, ResumeSpec.all[agent] != nil, UsageSpec.all[agent] != nil, OutputsSpec.all[agent] != nil]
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
        #expect(listed("Model") == Set(ModelSpec.all.keys.map(\.name)))
        #expect(listed("Sub-agents") == Set(SubAgentSpec.all.keys.map(\.name)))
        #expect(listed("Background tasks") == Set(BackgroundSpec.all.keys.map(\.name)))
        #expect(listed("Resume") == Set(ResumeSpec.all.keys.map(\.name)))
        #expect(listed("Usage") == Set(UsageSpec.all.keys.map(\.name)))
        #expect(listed("Outputs") == Set(OutputsSpec.all.keys.map(\.name)))
    }
}

@Suite struct Status {
    private func status(_ screen: String, title: String = "") -> AgentStatus {
        AgentScreen.status(title: title, screen: screen)
    }

    /// The bottom of a screen as it was first read: the whole screen in
    /// lower case, split, trimmed, and its last fourteen lines kept.
    private func recentReadWhole(_ screen: String) -> [String] {
        let lines = screen.lowercased().split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Array(lines.suffix(14))
    }

    /// Read from the end, the bottom of a screen is what it was read whole.
    @Test func theBottomOfAScreen() {
        let long = (1 ... 40).map { "  Line \($0) ✻ ÀÉÎ — Ünïcode  " }.joined(separator: "\n")
        let screens = [
            "", "\n", "\n\n\n", "one", "One\n", "\nOne", "  One  \n\n   \n Two\t\n", long, long + "\n\n  \n",
            "❯ 1. Yes\n  2. No\n", "İstanbul\nΣΟΦΟΣ\nǅ\n", (1 ... 14).map(String.init).joined(separator: "\n"),
            (1 ... 15).map(String.init).joined(separator: "\n\n"), "\u{3000}wide space\u{a0}\n",
        ]
        for screen in screens { #expect(AgentScreen.recent(screen) == recentReadWhole(screen)) }
        #expect(AgentScreen.recent(long).count == AgentScreen.depth)
        #expect(AgentScreen.recent(long).last == "line 40 ✻ àéî — ünïcode")
    }

    /// Looked for byte for byte, what is found is what `contains` finds.
    @Test func holds() {
        let text = "✻ thinking… (esc to interrupt)\n❯ 1. yes"
        for needle in ["esc to interrupt", "❯", "✻ thinking…", "(esc", "yes", "no", "esc to cancel", "❯ 2", text, text + "!"] {
            #expect(AgentScreen.holds(text, needle) == text.contains(needle))
        }
        #expect(!AgentScreen.holds("", "a"))
        #expect(!AgentScreen.holds("a", ""))
        // One AppKit made, not kept as UTF-8.
        #expect(AgentScreen.holds(NSString(string: "Wäiting for permission") as String, "for permission"))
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

    /// What the other agents draw, as Codex 0.172, OpenCode 2.3 and Pi 1.5 do.
    @Test func otherAgents() {
        #expect(status("• Working (4s • esc to interrupt)") == .working)
        #expect(status("", title: "[ ! ] Action Required | Fix it | demo") == .waiting)
        #expect(status("△ Permission required\n$ sleep 30\n Allow once   Always allow   Reject   ⇆ select  enter confirm") == .waiting)
        #expect(status("┃  Build · qwen3:1.7b · 14.8s\n  esc interrupt") == .working)
        #expect(status("──────── ⠹ Working ────────\n> \n0.0%/33k (auto)   qwen3:1.7b") == .working)
        #expect(status("0.0%/33k (auto)   qwen3:1.7b • medium", title: "π - demo") == .idle)
        #expect(status("the braille ⠹ in a sentence") == .idle)
    }

    @Test func anOldErrorIsNotTheLastWord() {
        let screen = (["API Error: 529 overloaded"] + (1 ... 9).map { "line \($0)" }).joined(separator: "\n")
        #expect(status(screen) == .idle)
    }
}

@Suite struct FilesPacing {
    /// The looks, of the first `count`, at which the files are read.
    private func reads(_ count: Int, changed: Int = 0, busy: Bool = false, turn: Int = 0) -> [Int] {
        (1 ... count).filter { FilesPace.isDue(look: $0, changed: changed, busy: busy, turn: turn) }
    }

    /// Every other look while anything goes on, however long the screen
    /// has stayed the same.
    @Test func everySecondWhileBusy() {
        #expect(reads(8, busy: true) == [2, 4, 6, 8])
        #expect(reads(100, busy: true).count == 50)
    }

    /// For ten seconds after its screen last changed, then every ten.
    @Test func everyTenSecondsOnceQuiet() {
        #expect(reads(60, turn: 7) == [2, 4, 6, 8, 10, 12, 14, 16, 18, 27, 47])
        #expect(reads(60, changed: 30, turn: 0) == Array(stride(from: 2, through: 48, by: 2)) + [60])
    }

    /// A screen that changes puts it back to every second from that look on.
    @Test func backAsSoonAsTheScreenChanges() {
        #expect(!FilesPace.isDue(look: 400, changed: 0, busy: false, turn: 3))
        #expect(FilesPace.isDue(look: 400, changed: 399, busy: false, turn: 3))
    }

    /// Whatever its turn, a quiet agent is read once in every ten seconds.
    @Test func everyTurnComesRound() {
        for turn in 0 ..< FilesPace.quietLooks {
            #expect(reads(100, changed: -FilesPace.quietLooks, turn: turn).count == 5)
        }
    }
}

@Suite struct Modes {
    private func read(_ agent: Agent, _ lines: [String]) -> AgentMode? {
        ModeSpec.all[agent]?.read(lines.map { $0.lowercased() }).mode
    }

    /// Pi's footer is always there: without "⏸ plan" in it, plan is off.
    @Test func aFooterSaysThereIsNone() {
        let pi = ModeSpec.all[.pi]!
        #expect(pi.read(["⏸ plan", "↑1.4k ↓1.3k 6.2%/33k (auto)   qwen3:1.7b • medium"]) == .mode(AgentMode(kind: .plan, label: "plan")))
        #expect(pi.read(["0.0%/33k (auto)   qwen3:1.7b • medium"]) == ModeReading.none)
        #expect(pi.read(["some dialog over it"]) == .unknown)
        #expect(ModeSpec.all[.codex]!.read(["gpt-6-luna default · ~/demo · main [default]"]) == .unknown, "Codex's has no mode")
    }

    /// Codex writes its permissions to the rollout; its presets come to these.
    @Test func codexSettings() {
        func mode(_ settings: [String: Any]) -> AgentMode? { CodexSettings.mode(settings).mode }
        let writes: [String: Any] = ["type": "managed", "file_system": ["entries": [["access": "read"], ["access": "write"]]]]
        let readOnly: [String: Any] = ["type": "managed", "file_system": ["entries": [["access": "read"]]]]
        #expect(CodexSettings.mode(["approval_policy": "on-request", "approvals_reviewer": "user", "permission_profile": writes])
            == ModeReading.none, "the default")
        #expect(mode(["approval_policy": "on-request", "approvals_reviewer": "user", "permission_profile": readOnly])
            == AgentMode(kind: .manual, label: "read only"))
        #expect(mode(["approval_policy": "on-request", "approvals_reviewer": "auto_review", "permission_profile": writes])?.kind == .auto)
        #expect(mode(["approval_policy": "never", "permission_profile": ["type": "disabled"]])
            == AgentMode(kind: .unrestricted, label: "full access"))
        #expect(mode(["approval_policy": "never", "sandbox_policy": ["type": "danger-full-access"]])?.kind == .unrestricted)
        #expect(mode(["approval_policy": "on-request", "sandbox_policy": ["type": "read-only"]])?.label == "read only")
        #expect(CodexSettings.mode(["model": "gpt"]) == .unknown, "a model is not a mode")
    }

    @Test func codexSettingsFromARollout() {
        Scratch.folder { root in
            let path = "\(root)/rollout.jsonl"
            let lines = [
                #"{"type":"session_meta","payload":{"id":"x"}}"#,
                #"{"type":"turn_context","payload":{"approval_policy":"on-request","sandbox_policy":{"type":"read-only"}}}"#,
                #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"approval_policy":"never","permission_profile":{"type":"disabled"}}}}"#,
                #"{"type":"event_msg","payload":{"type":"agent_message","message":"hi"}}"#,
            ]
            Scratch.write(lines.joined(separator: "\n") + "\n", to: path)
            #expect(CodexSettings.mode(inRollout: path).mode?.label == "full access", "the latest change")
            #expect(CodexSettings.mode(inRollout: "\(root)/none.jsonl") == .unknown)
        }
    }

    @Test func codexSettingsThroughALongTurn() throws {
        try Scratch.folder { root in
            let path = "\(root)/rollout.jsonl"
            let output = #"{"type":"response_item","payload":{"type":"function_call_output","output":"\#(String(repeating: "x", count: 4000))"}}"#
            let turn = #"{"type":"turn_context","payload":{"approval_policy":"on-request","model":"gpt-6-luna","effort":"high"}}"#
            // More of the turn after its settings than the last 256 KB holds.
            Scratch.write(([turn] + Array(repeating: output, count: 100)).joined(separator: "\n") + "\n", to: path)
            #expect(CodexSettings.model(inRollout: path)?.model == "gpt-6-luna", "found however far back")
            let handle = try #require(FileHandle(forWritingAtPath: path))
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((output + "\n" + output + "\n").utf8))
            #expect(CodexSettings.model(inRollout: path)?.model == "gpt-6-luna", "kept while the turn goes on")
            let changed = #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model":"gpt-6-sol","reasoning_effort":"low"}}}"#
            try handle.write(contentsOf: Data((changed + "\n").utf8))
            try handle.close()
            #expect(CodexSettings.model(inRollout: path) == AgentModel(model: "gpt-6-sol", effort: "low"), "a change as soon as it is written")
        }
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
        #expect(codex.launched(["codex", "--approve-for-me"])?.kind == .auto)
        #expect(codex.launched(["codex", "-s", "read-only"])?.kind == .manual)
        #expect(codex.launched(["codex", "-a", "on-request"]) == nil, "its default")
        #expect(ModeSpec.all[.pi]!.launched(["pi", "--plan"])?.kind == .plan)
    }
}

@Suite struct Models {
    @Test func labels() {
        #expect(AgentModel.display("claude-opus-5-5") == "Opus 5.5")
        #expect(AgentModel.display("claude-haiku-5-20261001") == "Haiku 5")
        #expect(AgentModel.display("claude-fable-5-2[1m]") == "Fable 5.2 1M")
        #expect(AgentModel.display("gpt-6-luna") == "gpt-6-luna")
        #expect(AgentModel.display("qwen3:1.7b") == "qwen3:1.7b")
        #expect(AgentModel(model: "claude-opus-5-5", effort: "high", ultracode: true).label == "Opus 5.5 · high · ultracode")
        #expect(AgentModel(model: "claude-sonnet-5-5", fast: true, ultracode: false).label == "Sonnet 5.5 · fast")
        #expect(AgentModel(ultracode: false).isEmpty)
    }

    private func line(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func answer(_ model: String, effort: String? = "high", speed: String = "standard", sidechain: Bool = false) -> String {
        var entry: [String: Any] = [
            "type": "assistant", "isSidechain": sidechain,
            "message": ["model": model, "usage": ["speed": speed], "content": [["type": "text", "text": "hi"]]],
        ]
        entry["effort"] = effort
        return line(entry)
    }

    private func said(_ text: String, at time: String = "2026-12-06T10:00:00.000Z") -> String {
        line(["type": "user", "timestamp": time, "message": ["role": "user", "content": text]])
    }

    /// Claude Code's newest answer of the main conversation says it; a
    /// sub-agent's or a stand-in's does not.
    @Test func claudeFromItsConversation() {
        Scratch.folder { root in
            let path = "\(root)/session.jsonl"
            Scratch.write([
                answer("claude-sonnet-5-5", effort: "medium"),
                said("<local-command-stdout>Set model to Opus 5.5</local-command-stdout>"),
                answer("claude-opus-5-5", effort: "xhigh"),
                answer("claude-haiku-5", effort: nil, sidechain: true),
                answer("<synthetic>"),
            ].joined(separator: "\n") + "\n", to: path)
            #expect(ClaudeModels.read(path, since: nil) == AgentModel(model: "claude-opus-5-5", effort: "xhigh"))

            // What is added is read on its own, and a fast answer says so.
            let handle = FileHandle(forWritingAtPath: path)!
            handle.seekToEndOfFile()
            handle.write(Data((answer("claude-opus-5-5", speed: "fast") + "\n").utf8))
            try? handle.close()
            #expect(ClaudeModels.read(path, since: nil) == AgentModel(model: "claude-opus-5-5", effort: "high", fast: true))
            #expect(ClaudeModels.read("\(root)/none.jsonl", since: nil) == nil)
        }
    }

    /// Ultracode is written only as what `/effort` prints, and lasts as long
    /// as the process: one switched on before it started is not counted,
    /// nor a tool's output that quotes the words.
    @Test func claudeUltracode() {
        let started = ISO8601DateFormatter().date(from: "2026-12-06T09:00:00Z")!
        let on = "<local-command-stdout>Ultracode on (this session only): dynamic workflows on every task. Effort stays high.</local-command-stdout>"
        Scratch.folder { root in
            let path = "\(root)/a.jsonl"
            Scratch.write([said(on, at: "2026-12-06T09:30:00.000Z"), answer("claude-opus-5-5")].joined(separator: "\n") + "\n", to: path)
            #expect(ClaudeModels.read(path, since: started)?.ultracode == true)

            let before = "\(root)/b.jsonl"
            Scratch.write([said(on, at: "2026-12-06T08:00:00.000Z"), answer("claude-opus-5-5")].joined(separator: "\n") + "\n", to: before)
            #expect(ClaudeModels.read(before, since: started)?.ultracode == nil, "a process before this one")

            let off = "\(root)/c.jsonl"
            Scratch.write([
                said(on), said("<local-command-stdout>Ultracode off</local-command-stdout>"), answer("claude-opus-5-5"),
            ].joined(separator: "\n") + "\n", to: off)
            #expect(ClaudeModels.read(off, since: started)?.ultracode == false)

            let quoted = "\(root)/d.jsonl"
            let result = line(["type": "user", "timestamp": "2026-12-06T10:00:00.000Z",
                               "message": ["content": [["type": "tool_result", "content": on]]]])
            Scratch.write([result, answer("claude-opus-5-5")].joined(separator: "\n") + "\n", to: quoted)
            #expect(ClaudeModels.read(quoted, since: started)?.ultracode == nil)
        }
    }

    /// The first look goes back from the end only as far as the last answer.
    @Test func claudeReadsBackOnlyToTheLastAnswer() {
        Scratch.folder { root in
            let path = "\(root)/long.jsonl"
            let filler = line(["type": "user", "message": ["content": String(repeating: "x", count: 300 << 10)]])
            Scratch.write([answer("claude-sonnet-5-5"), filler, answer("claude-opus-5-5"), filler].joined(separator: "\n") + "\n", to: path)
            #expect(ClaudeModels.read(path, since: nil)?.model == "claude-opus-5-5")
        }
    }

    @Test func codexFromItsRollout() {
        #expect(CodexSettings.model(["model": "gpt-6-luna", "effort": "medium"]) == AgentModel(model: "gpt-6-luna", effort: "medium"))
        #expect(CodexSettings.model(["model": "gpt-6-luna", "reasoning_effort": "high", "service_tier": "default"])
            == AgentModel(model: "gpt-6-luna", effort: "high"))
        #expect(CodexSettings.model(["model": "gpt-6-luna", "collaboration_mode": ["settings": ["reasoning_effort": "low"]]])?.effort == "low")
        #expect(CodexSettings.model(["model": "gpt-6-luna", "service_tier": "fast"])?.fast == true)
        #expect(CodexSettings.model(["approval_policy": "never"]) == nil)
        Scratch.folder { root in
            let path = "\(root)/rollout.jsonl"
            Scratch.write([
                #"{"type":"turn_context","payload":{"model":"gpt-6-luna","effort":"medium","approval_policy":"on-request"}}"#,
                #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model":"gpt-6-sol","reasoning_effort":"xhigh","approval_policy":"never","permission_profile":{"type":"disabled"}}}}"#,
            ].joined(separator: "\n") + "\n", to: path)
            #expect(CodexSettings.model(inRollout: path) == AgentModel(model: "gpt-6-sol", effort: "xhigh"))
            #expect(CodexSettings.mode(inRollout: path).mode?.label == "full access", "the same look")
        }
    }

    private func shown(_ agent: Agent, _ lines: [String]) -> AgentModel? {
        ModelSpec.all[agent]?.read(lines.map { $0.lowercased() })
    }

    /// Pi 1.7's footer and OpenCode 2.3's line under the prompt.
    @Test func fromScreens() {
        #expect(shown(.pi, ["0.0%/33k (auto)   qwen3:1.7b • medium"]) == AgentModel(model: "qwen3:1.7b", effort: "medium"))
        #expect(shown(.pi, ["↑1.4k ↓1.3k 6.2%/33k (auto)   (ollama) qwen3:1.7b • thinking off"]) == AgentModel(model: "qwen3:1.7b"))
        #expect(shown(.pi, ["12.5%/200k      tinyllama:latest"]) == AgentModel(model: "tinyllama:latest"))
        #expect(shown(.pi, ["some dialog over it"]) == nil)
        #expect(shown(.openCode, ["┃  Build · qwen3:1.7b · 14.8s"]) == AgentModel(model: "qwen3:1.7b"))
        #expect(shown(.openCode, ["┃  Build auto · claude-sonnet-5-5"])?.model == "claude-sonnet-5-5")
        #expect(shown(.claudeCode, ["anything"]) == nil)
    }

    @Test func fromCommandLines() {
        let claude = ModelSpec.all[.claudeCode]!
        #expect(claude.launched(["claude", "--model", "opus", "--effort=high"]) == AgentModel(model: "opus", effort: "high"))
        #expect(claude.launched(["claude", "--", "--model", "opus"]) == nil, "past -- is the prompt")
        let codex = ModelSpec.all[.codex]!
        #expect(codex.launched(["codex", "-m", "gpt-6-luna", "-c", "model_reasoning_effort=\"high\""])
            == AgentModel(model: "gpt-6-luna", effort: "high"))
        #expect(codex.launched(["codex", "--config", "model=gpt-6-sol"])?.model == "gpt-6-sol")
        #expect(codex.launched(["codex"]) == nil)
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
        #expect(panel.candidates(for: all[1], among: all) == [2, 1])
        #expect(panel.candidates(for: all[0], among: all) == [1, 2])
        #expect(panel.step(to: 2) == .press(.enter))
        #expect(panel.step(to: 1) == .press(.arrowUp))
        #expect(panel.step(to: 0) == .arrived)
    }

    /// Claude Code 2.1.334 at work: each row shows what its sub-agent is
    /// doing, not its description, and the main conversation is on screen.
    @Test func rowsThatShowNoTitle() throws {
        let screen = """
        ✻ Waiting for 2 background agents to finish
        ─────────────────────────────────────────────────
        ❯
        ─────────────────────────────────────────────────
          ⏵⏵ auto mode on (shift+tab to cycle) · ↓ to manage
          ⏺ main
          ◯ general-purpose  Pinging localhost 200 times   1m 44s · ↓ 24.8k tokens
          ◯ general-purpose  Pinging localhost 200 times   1m 44s · ↓ 24.8k tokens
          ◯ general-purpose  waiting on 1 shell · Wait one · since 4:26 PM

        """
        let panel = try #require(SubAgentPanel(screen: screen))
        #expect(panel.label == nil, "an empty border on the main conversation")
        let all = [subAgent("Alpha probe"), subAgent("Beta probe"), subAgent("Wait one")]
        // Its own place first, then the others that name no one.
        #expect(panel.candidates(for: all[1], among: all) == [2, 1, 3])
        #expect(panel.candidates(for: all[0], among: all) == [1, 2, 3])
        #expect(panel.candidates(for: all[2], among: all) == [3, 1, 2])
        #expect(panel.step(to: 2) == .enter, "the arrows are not in the list yet")
    }

    /// The description over the prompt names the one open, cut short in a
    /// narrow terminal.
    @Test func labelNamesTheOneOpen() throws {
        let wide = """
          ⎿  Tip: Double-tap esc to rewind the code and/or conversation
        ─────────────────── Beta probe with a much longer description than usual ─
        ❯ Message @general-purpose…
        ─────────────────────────────────────────────────────────────────────────
          ↑/↓ to select · ctrl+x ctrl+k to stop all agents
          ◯ main
          ◯ general-purpose  Pinging localhost 200 times   1m 50s · ↓ 24.8k tokens
        ❯ ⏺ general-purpose  Pinging localhost 200 times   1m 50s · ↓ 24.8k tokens

        """
        let panel = try #require(SubAgentPanel(screen: wide))
        #expect(panel.viewed == 2)
        #expect(panel.label == "Beta probe with a much longer description than usual")
        #expect(SubAgentPanel.label(panel.label!, names: "Beta probe with a much longer description than usual") == true)
        #expect(SubAgentPanel.label(panel.label!, names: "Beta probe") == false)

        let narrow = """
         Beta probe with a much longer descri… ─
        ❯ Message @general-purpose…
        ────────────────────────────────────────
          ↑/↓ to select
          ◯ main
          ◯ general-purpose 2m 7s · ↓ 33.1k tok…
        ❯ ⏺ general-purpose 2m 7s · ↓ 33.2k tok…

        """
        let cut = try #require(SubAgentPanel(screen: narrow).flatMap(\.label))
        #expect(cut == "Beta probe with a much longer descri…")
        #expect(SubAgentPanel.label(cut, names: "Beta probe with a much longer description than usual") == true)
        #expect(SubAgentPanel.label(cut, names: "Alpha probe") == false)
        #expect(SubAgentPanel.label("Beta…", names: "Beta probe") == nil, "too short to tell")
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

    /// Codex's rollouts, as 0.172 writes them: one per thread, a sub-agent's
    /// naming the conversation that started it.
    @Test func readFromCodexRollouts() {
        Scratch.folder { root in
            let main = "01a236ad-35c5-7702-8f53-998ffddf61a1"
            let day = "\(root)/sessions/2026/12/02"
            func rollout(_ id: String, _ meta: String, _ events: [String]) {
                let lines = [#"{"type":"session_meta","payload":{"id":"\#(id)",\#(meta)"cwd":"/work"}}"#]
                    + events.map { #"{"type":"event_msg","payload":{"type":"\#($0)"}}"# }
                Scratch.write(lines.joined(separator: "\n") + "\n", to: "\(day)/rollout-2026-12-02T09-14-10-\(id).jsonl")
            }
            func child(_ name: String) -> String {
                #""session_id":"\#(main)","thread_source":"subagent","agent_path":"/root/\#(name)","agent_role":null,"#
                    + #""source":{"subagent":{"thread_spawn":{"parent_thread_id":"\#(main)","depth":1}}},"#
            }
            rollout(main, #""session_id":"\#(main)","thread_source":"user","#, ["task_started"])
            rollout("01a236ad-cfe6-7233-bffe-e147ead8ec7e", child("count_math_lines"), ["task_started", "agent_message"])
            rollout("01a236ad-d734-7110-b9d6-7e6ce3a62065", child("read_notes"), ["task_started", "task_complete"])
            rollout("01a236ae-0000-7000-8000-000000000001", #""session_id":"01a236ae-0000-7000-8000-000000000009","thread_source":"subagent","#, ["task_started"])

            let found = SubAgents.codex(pid: getpid(), session: LiveSession(id: main, root: root, file: nil))
            #expect(found.map(\.title) == ["count math lines"], "only this conversation's, and only those at work")
            #expect(found.first?.handle == "/root/count_math_lines")
            #expect(found.first?.kind == "default")

            // Resume matches a folder's conversations, never a sub-agent's.
            #expect(Stores.codex(root: root, folder: "/work", since: .distantPast).map(\.name) == [main])
            #expect(Stores.codexSession(inRollout: "\(day)/rollout-2026-12-02T09-14-10-01a236ad-cfe6-7233-bffe-e147ead8ec7e.jsonl") == nil)
            #expect(Stores.codexRollout(root: root, id: main) == "\(day)/rollout-2026-12-02T09-14-10-\(main).jsonl")

            // Once its app server keeps locks, a conversation it has closed
            // (as `/new` does) is not matched.
            let newer = "01a236af-0000-7000-8000-000000000002"
            rollout(newer, #""session_id":"\#(newer)","thread_source":"user","#, ["task_started"])
            Scratch.write("", to: "\(root)/thread-writer-locks/\(newer).lock")
            #expect(Stores.codex(root: root, folder: "/work", since: .distantPast).map(\.name) == [newer])
        }
    }

    /// OpenCode 2's database: a sub-agent is a session under its parent's,
    /// busy since it was last idle.
    @Test func readFromOpenCodesDatabase() throws {
        try Scratch.folder { root in
            let sqlite = try #require(Scratch.find("sqlite3"))
            let sql = """
            create table session_v2 (id text primary key, parent_id text, directory text, title text, agent text,
              time_created integer, time_updated integer, time_archived integer, time_idle integer, time_busy integer);
            insert into session_v2 values ('ses_main', null, '/work', 'Folder files', 'build', 1000, 9000, null, 8000, 7000);
            insert into session_v2 values ('ses_a', 'ses_main', '/work', 'count the files', 'explore', 2000, 3000, null, null, 2500);
            insert into session_v2 values ('ses_b', 'ses_main', '/work', 'read math.py', 'explore', 2100, 3000, null, 2200, 2600);
            insert into session_v2 values ('ses_c', 'ses_main', '/work', 'done already', 'explore', 2200, 3000, null, 2900, 2600);
            insert into session_v2 values ('ses_d', 'ses_other', '/work', 'another one', 'explore', 2300, 3000, null, null, 2500);
            """
            try #require(Scratch.run(sqlite, ["\(root)/opencode.db", sql]) != nil)
            let found = SubAgents.openCode(session: LiveSession(id: "ses_main", root: root, file: nil))
            #expect(found.map(\.id) == ["ses_a", "ses_b"])
            #expect(found.first?.kind == "explore")
            #expect(found.first?.title == "count the files")

            #expect(Stores.openCode(database: "\(root)/opencode.db", folder: "/work", since: Date(timeIntervalSince1970: 1)).map(\.name) == ["ses_main"])
            try #require(Scratch.run(sqlite, ["\(root)/old.db", """
            create table session (id text, parent_id text, directory text, time_created integer, time_updated integer, time_archived integer);
            insert into session values ('ses_old', null, '/work', 1000, 9000, null);
            """]) != nil)
            #expect(Stores.openCode(database: "\(root)/old.db", folder: "/work", since: Date(timeIntervalSince1970: 1)).map(\.name) == ["ses_old"],
                    "OpenCode 1's table")
            #expect(Stores.openCodeChildren(database: "\(root)/old.db", of: "ses_old").isEmpty)
        }
    }

    /// Pi's example `subagent` extension: a tool call holds the tasks until
    /// its result is written.
    @Test func piTasksFromItsSession() {
        Scratch.folder { root in
            // One message of the agent's, with the calls it makes at once.
            func calls(_ made: [(id: String, arguments: String)]) -> String {
                let parts = made.map { #"{"type":"toolCall","id":"\#($0.id)","name":"subagent","arguments":\#($0.arguments)}"# }
                return #"{"type":"message","message":{"role":"assistant","content":[\#(parts.joined(separator: ","))]}}"#
            }
            let lines = [
                #"{"type":"session","version":3,"id":"x","cwd":"/work"}"#,
                calls([("c1", #"{"agent":"counter","task":"count lines"}"#)]),
                #"{"type":"message","message":{"role":"toolResult","toolCallId":"c1","toolName":"subagent"}}"#,
                calls([
                    ("c2", #"{"agent":"counter","tasks":[{"agent":"scout","task":"sleep 30"},{"agent":"counter","task":"wc -l math.py"}]}"#),
                    ("c3", #"{"chain":[{"agent":"scout","task":"look"},{"agent":"counter","task":"count {previous}"}]}"#),
                ]),
            ]
            let path = "\(root)/session.jsonl"
            Scratch.write(lines.joined(separator: "\n") + "\n", to: path)
            let tasks = SubAgents.pendingPiTasks(path)
            #expect(tasks.map(\.agent) == ["scout", "counter"], "parallel tasks over the single agent; a chain gives none")
            #expect(tasks.map(\.task) == ["sleep 30", "wc -l math.py"])
            #expect(SubAgents.pi(pid: getpid(), session: { nil }).isEmpty, "no pi processes under this one")
        }
    }

    /// The end of Codex's status line says which thread is on screen.
    @Test func codexThreadOnScreen() {
        let main = "  › Ask Codex\n\n  GPT-6-Luna default · ~/demo · Count lines · Main [default]\n"
        #expect(CodexThreads.viewed(screen: main) == "main")
        let sub = "  Viewing sub-agent — direct input is disabled\n  GPT-6-Luna default · ~/demo · Count lines · `/root/count_math_lines`\n"
        #expect(CodexThreads.viewed(screen: sub) == "/root/count_math_lines")
        #expect(CodexThreads.viewed(screen: "nothing · here") == nil)
        let wrapped = "  GPT-6-Luna medium · /private/tmp/a/long/folder/\n  `/root/count_math_lines`\n  ← for agents · ? for shortcuts\n"
        #expect(CodexThreads.viewed(screen: wrapped) == "/root/count_math_lines")
        #expect(CodexThreads.viewed(screen: "• Started `/root/count_math_lines`\n") == nil, "a line of the conversation")
    }

    /// OpenCode 2.3's picker, as it draws it.
    @Test func openCodePicker() throws {
        let running = """
          ┃  Build · qwen3:1.7b Ollama
          ┃
          ┃  Subagents  Shell  Terminals                                                  esc
          ┃
          ┃  Explore: sleep 30 then read math.py                                     Running
          ┃  Explore: sleep 30 then count files                                      Running
          ┃
          ┃  interrupt ctrl+d  show inactive ctrl+a  tabs ←/→
          ┃
        """
        let picker = try #require(OpenCodePicker(screen: running))
        #expect(picker.tab == .subAgents(active: true))
        #expect(picker.rows == ["Explore: sleep 30 then read math.py", "Explore: sleep 30 then count files"])
        let all = [subAgent("sleep 30 then read math.py"), subAgent("sleep 30 then count files")]
        #expect(picker.index(of: all[1], among: all) == 1)
        #expect(picker.index(of: subAgent("something else"), among: all) == nil)

        let done = "┃  Subagents  Shell  Terminals    esc\n┃\n┃  Explore: count the files\n┃\n┃  show active ctrl+a  tabs ←/→\n"
        #expect(OpenCodePicker(screen: done)?.tab == .subAgents(active: false))
        let none = "┃  Subagents  Shell  Terminals    esc\n┃\n┃   No active subagents\n┃\n┃  show inactive ctrl+a  tabs ←/→\n"
        #expect(OpenCodePicker(screen: none)?.rows == [])
        let terminals = "┃  Subagents  Shell  Terminals    esc\n┃\n┃  + New terminal\n┃\n┃  tabs ←/→\n"
        #expect(OpenCodePicker(screen: terminals)?.tab == .other)
        #expect(OpenCodePicker(screen: "┃  Build · qwen3:1.7b Ollama\n") == nil)
    }
}

@Suite struct Logos {
    /// Every mark is read to its end, and fills its square without
    /// spilling out of it.
    @Test func everyMarkFits() throws {
        for (agent, logo) in AgentLogo.all {
            for data in logo.paths {
                #expect(SVGPath.read(data).complete, "\(agent.name)'s mark was not read to its end")
            }
            let box = try #require(logo.unitPath(), "\(agent.name)").boundingBoxOfPath
            #expect(box.minX >= -0.001 && box.minY >= -0.001 && box.maxX <= 1.001 && box.maxY <= 1.001, "\(agent.name): \(box)")
            #expect(abs(max(box.width, box.height) - logo.scale) < 0.01, "\(agent.name): \(box)")
            #expect(AgentLogo.mark(for: agent) != nil)
        }
    }

    /// Those with no mark are the ones meant to have none: they get the
    /// symbol.
    @Test func whichHaveNone() {
        #expect(Agent.known.filter { AgentLogo.mark(for: $0) == nil } == [.crush])
    }

    @Test func pathCommands() {
        func box(_ data: String) -> CGRect {
            let read = SVGPath.read(data)
            #expect(read.complete, "\(data)")
            return read.path.boundingBoxOfPath
        }
        // Relative moves, lines, and H and V, with an implicit line after a move.
        #expect(box("m1 1 2 0v3h-2z") == CGRect(x: 1, y: 1, width: 2, height: 3))
        #expect(box("M1 1H3V4H1Z") == CGRect(x: 1, y: 1, width: 2, height: 3))
        // Numbers run together: ".5.5" is two, a sign starts a new one, and an exponent.
        #expect(box("M.5.5l1-0 0 1e0z") == CGRect(x: 0.5, y: 0.5, width: 1, height: 1))
        // An arc's flags run into what follows: a half circle of radius 1 from
        // (0,0) to (2,0), through (1,-1) one way and (1,1) the other.
        let up = box("M0 0a1 1 0 012 0")
        #expect(abs(up.minY + 1) < 0.01 && abs(up.maxY) < 0.01 && abs(up.width - 2) < 0.01)
        let down = box("M0 0A1 1 0 0 0 2 0")
        #expect(abs(down.maxY - 1) < 0.01 && abs(down.minY) < 0.01)
        // Too small a radius is made big enough to reach the end.
        let stretched = box("M0 0a0.1 0.1 0 0 1 4 0")
        #expect(abs(stretched.width - 4) < 0.01 && abs(stretched.height - 2) < 0.01)
        // A curve's mirrored control point, and a quadratic's.
        #expect(SVGPath.read("M0 0c1 1 2 1 3 0s2-1 3 0").complete)
        #expect(SVGPath.read("M0 0q1 1 2 0t2 0").complete)
        // Anything else stops the reading, and says so.
        #expect(!SVGPath.read("M0 0L1").complete)
        #expect(!SVGPath.read("M0 0 L1 1 ?").complete)
    }
}

/// Which processes of a terminal's foreground job its agent is looked for in.
@Suite struct ForegroundJobs {
    /// A made-up process table: each process's parent and whether it is in
    /// front of a terminal; `group` is what group 10 holds.
    private func job(_ table: [pid_t: (pid_t, Bool)], group: [pid_t]) -> [pid_t] {
        ForegroundJob.processes(
            group: 10, members: group,
            read: { pid in table[pid].map { ForegroundJob.Process(parent: $0.0, inFront: $0.1) } },
            children: { pid in table.filter { $0.value.0 == pid }.map(\.key) }
        )
    }

    @Test func aLauncherAndWhatItStarts() {
        // `ollama launch pi`: ollama leads the group, pi is its child in it.
        let table: [pid_t: (pid_t, Bool)] = [1: (0, false), 10: (1, true), 11: (10, true), 12: (11, true)]
        #expect(job(table, group: [12, 11, 10]) == [10, 11, 12])
    }

    @Test func aPipeline() {
        // `cat notes | claude -p`: both started by the shell, the leader first.
        let table: [pid_t: (pid_t, Bool)] = [1: (0, false), 9: (1, false), 10: (9, true), 8: (9, true)]
        #expect(job(table, group: [8, 10]) == [10, 8])
    }

    @Test func nearestTheTopFirst() {
        // A launcher's two children come before what either of them runs.
        let table: [pid_t: (pid_t, Bool)] = [10: (1, true), 13: (10, true), 11: (10, true), 12: (11, true), 14: (13, true)]
        #expect(job(table, group: [10, 11, 12, 13, 14]) == [10, 11, 13, 12, 14])
    }

    @Test func notTheBackgroundNorDaemons() {
        // 20 is a background job of the shell in front, 21 a daemon on no
        // terminal, 24 in front of another terminal under the background job;
        // 22 is in front of a terminal of its own that the leader opened
        // (`script`), and 23 is in its job.
        let table: [pid_t: (pid_t, Bool)] = [
            10: (1, true), 20: (10, false), 21: (10, false), 22: (10, true), 23: (22, true), 24: (20, true),
        ]
        #expect(job(table, group: [10]) == [10, 22, 23])
    }

    @Test func goneProcessesAndLimits() {
        #expect(job([:], group: [10]) == [])
        var table: [pid_t: (pid_t, Bool)] = [10: (1, true)]
        for pid in pid_t(11) ... 300 { table[pid] = (10, true) }
        #expect(job(table, group: Array(10 ... 300)).count == ForegroundJob.limit)
    }

    /// A real group: a shell leading it, and the program it runs.
    @Test func aRealGroup() throws {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)
        var shell: pid_t = 0
        let words = ["/bin/sh", "-c", "/bin/sleep 30; :"]
        let arguments: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
        defer { arguments.forEach { free($0) } }
        try #require(posix_spawn(&shell, "/bin/sh", nil, &attributes, arguments, environ) == 0)
        defer {
            kill(-shell, SIGKILL)
            waitpid(shell, nil, 0)
        }

        var job: [pid_t] = []
        for _ in 0 ..< 100 where job.count < 2 {
            usleep(20000)
            job = ForegroundJob.processes(group: shell)
        }
        #expect(job.first == shell)
        #expect(job.count == 2)
        #expect(job.dropFirst().allSatisfy { Agent.processName($0) == "sleep" })
        #expect(ForegroundJob.members(of: shell).sorted() == job.sorted())
    }
}
