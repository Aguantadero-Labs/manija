import Foundation

/// How free a hand an agent has: what it does without asking first.
struct AgentMode: Equatable {
    /// What a mode comes to, whatever its agent calls it.
    enum Kind {
        /// Looks and proposes; changes nothing.
        case plan
        /// Asks before it changes or runs anything.
        case manual
        /// Edits files unasked, and asks before the rest.
        case edits
        /// Goes ahead on its own, within what it is allowed.
        case auto
        /// Nothing is asked and nothing is fenced off.
        case unrestricted
        /// A mode of the agent's own.
        case other

        var summary: String {
            switch self {
            case .plan: "plans, and changes nothing"
            case .manual: "asks before it acts"
            case .edits: "edits files without asking"
            case .auto: "acts without asking"
            case .unrestricted: "acts without asking, with no limits"
            case .other: ""
            }
        }
    }

    let kind: Kind
    /// The agent's own word for it, in lower case: "plan", "accept edits".
    let label: String
}

/// How one agent says which mode it is in. Supporting another agent is one
/// more of these in `ModeSpec.all`.
struct ModeSpec {
    /// What its screen shows while in a mode: a pattern over one line, in
    /// lower case, whose first group is the mode's name. Compiled once, as
    /// it is matched twice a second.
    let shown: NSRegularExpression
    /// Whether its screen names the mode all the time. If so, a screen
    /// without it has something drawn over it and the last one read stands;
    /// if not, it means the mode the agent was started in.
    var alwaysShown = true
    /// The options that start it in a mode: the mode's name by the option's
    /// value, or by "" for an option that takes none.
    var options: [String: [String: String]] = [:]
    /// What its names come to. One not listed is a mode of its own.
    var kinds: [String: AgentMode.Kind]

    /// The patterns are the app's own; a test compiles every one.
    init(shown: String, alwaysShown: Bool = true, options: [String: [String: String]] = [:], kinds: [String: AgentMode.Kind]) {
        self.shown = try! NSRegularExpression(pattern: shown)
        self.alwaysShown = alwaysShown
        self.options = options
        self.kinds = kinds
    }

    static let all: [Agent: ModeSpec] = [
        // Its footer: "⏸ plan mode on (shift+tab to cycle)", "⏵⏵ accept edits on".
        .claudeCode: ModeSpec(
            shown: #"^[⏸⏵]+ *(.+?)(?: mode)? on\b"#,
            kinds: [
                "plan": .plan, "manual": .manual, "accept edits": .edits, "auto": .auto,
                "bypass permissions": .unrestricted,
            ]
        ),
        // Only plan mode is on its screen: "Plan mode (shift+tab to cycle)".
        // How it asks for approval is set when it starts, or by `/approvals`.
        .codex: ModeSpec(
            shown: #"\b(\w+) mode \((?:shift\+|⇧ ?)tab to cycle\)"#,
            alwaysShown: false,
            options: [
                "--yolo": ["": "yolo"],
                "--dangerously-bypass-approvals-and-sandbox": ["": "yolo"],
                "--full-auto": ["": "full auto"],
                "--ask-for-approval": Self.codexApprovals,
                "-a": Self.codexApprovals,
            ],
            kinds: [
                "plan": .plan, "untrusted": .manual, "on request": .auto, "on failure": .auto,
                "never asks": .auto, "full auto": .auto, "yolo": .unrestricted,
            ]
        ),
        // Under its prompt: "Build · <model>", or "Plan auto · <model>" when
        // it accepts permissions by itself. Agents can be added and renamed.
        .openCode: ModeSpec(
            shown: #"^┃ +(\S+(?: auto)?) · "#,
            kinds: ["plan": .plan, "plan auto": .plan, "build": .manual, "build auto": .auto]
        ),
        // It has no modes of its own. Its plan-mode extension adds `--plan`
        // and a "⏸ plan" in the footer.
        .pi: ModeSpec(
            shown: #"⏸ (plan)\b"#,
            alwaysShown: false,
            options: ["--plan": ["": "plan"]],
            kinds: ["plan": .plan]
        ),
    ]

    private static let codexApprovals = [
        "untrusted": "untrusted", "on-request": "on request", "on-failure": "on failure", "never": "never asks",
    ]

    /// The mode on screen, given its last lines in lower case. The lowest
    /// line that names one is the agent's own; any above it are transcript.
    func read(_ lines: [String]) -> AgentMode? {
        for line in lines.reversed() {
            let all = NSRange(line.startIndex..., in: line)
            guard let match = shown.firstMatch(in: line, range: all), match.numberOfRanges > 1,
                  let name = Range(match.range(at: 1), in: line) else { continue }
            return mode(named: String(line[name]))
        }
        return nil
    }

    /// The mode a command line starts it in: the last option to set one.
    func launched(_ arguments: [String]) -> AgentMode? {
        var found: AgentMode?
        for (index, argument) in arguments.enumerated().dropFirst() {
            // Past "--" there is only the prompt.
            if argument == "--" { break }
            let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
            guard let option = parts.first, let values = options[option] else { continue }
            let value = parts.count > 1 ? parts[1] : arguments.indices.contains(index + 1) ? arguments[index + 1] : ""
            if let name = values[""] ?? values[value] { found = mode(named: name) }
        }
        return found
    }

    private func mode(named name: String) -> AgentMode {
        AgentMode(kind: kinds[name] ?? .other, label: name)
    }
}
