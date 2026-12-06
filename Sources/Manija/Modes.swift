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

/// What a screen or a file says of an agent's mode.
enum ModeReading: Equatable {
    /// Nothing either way.
    case unknown
    /// That it is in none: it works the way it does by default.
    case none
    case mode(AgentMode)

    var mode: AgentMode? {
        if case let .mode(mode) = self { mode } else { nil }
    }
}

/// How one agent says which mode it is in. Supporting another agent is one
/// more of these in `ModeSpec.all`.
struct ModeSpec {
    /// What its screen shows while in a mode: a pattern over one line, in
    /// lower case, whose first group is the mode's name. Compiled once, as
    /// it is matched twice a second.
    let shown: NSRegularExpression
    /// A line its screen has whenever its own view is up, in a mode or not.
    /// Seen without a mode, it says the agent is in none.
    let footer: NSRegularExpression?
    /// Whether its screen names the mode all the time. If so, a screen
    /// without it has something drawn over it and the last one read stands;
    /// if not, it means the mode the agent was started in.
    var alwaysShown = true
    /// The options that start it in a mode: the mode's name by the option's
    /// value, or by "" for an option that takes none.
    var options: [String: [String: String]] = [:]
    /// What its names come to. One not listed is a mode of its own.
    var kinds: [String: AgentMode.Kind]
    /// The mode its session's file says it is in, for an agent that writes
    /// it there and does not show it. Believed over the command line, which
    /// a change made since leaves behind.
    var stored: ((_ file: String) -> ModeReading)?

    /// The patterns are the app's own; a test compiles every one.
    init(
        shown: String, footer: String? = nil, alwaysShown: Bool = true, options: [String: [String: String]] = [:],
        kinds: [String: AgentMode.Kind], stored: ((_ file: String) -> ModeReading)? = nil
    ) {
        self.shown = try! NSRegularExpression(pattern: shown)
        self.footer = footer.map { try! NSRegularExpression(pattern: $0) }
        self.alwaysShown = alwaysShown
        self.options = options
        self.kinds = kinds
        self.stored = stored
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
        // Its permissions are set when it starts, or by `/permissions`, and
        // written to its rollout as soon as they change.
        .codex: ModeSpec(
            shown: #"\b(\w+) mode \((?:shift\+|⇧ ?)tab to cycle\)"#,
            alwaysShown: false,
            options: [
                "--yolo": ["": "full access"],
                "--dangerously-bypass-approvals-and-sandbox": ["": "full access"],
                "--full-auto": ["": "full auto"],
                "--approve-for-me": ["": "approve for me"],
                "--ask-for-approval": Self.codexApprovals,
                "-a": Self.codexApprovals,
                "--sandbox": ["read-only": "read only"],
                "-s": ["read-only": "read only"],
            ],
            kinds: [
                "plan": .plan, "read only": .manual, "untrusted": .manual, "on failure": .auto, "never asks": .auto,
                "approve for me": .auto, "full auto": .auto, "no sandbox": .auto, "full access": .unrestricted,
            ],
            stored: CodexSettings.mode(inRollout:)
        ),
        // Under its prompt: "Build · <model>", or "Plan auto · <model>" when
        // it accepts permissions by itself. Agents can be added and renamed.
        .openCode: ModeSpec(
            shown: #"^┃ +(\S+(?: auto)?) · "#,
            kinds: ["plan": .plan, "plan auto": .plan, "build": .manual, "build auto": .auto]
        ),
        // It has no modes of its own. Its plan-mode extension adds `--plan`
        // and a "⏸ plan" in the footer, whose line of context use
        // ("12.5%/200k") is always there.
        .pi: ModeSpec(
            shown: #"⏸ (plan)\b"#,
            footer: #"\d%/\d"#,
            options: ["--plan": ["": "plan"]],
            kinds: ["plan": .plan]
        ),
    ]

    /// Asking on request is what it does by default.
    private static let codexApprovals = ["untrusted": "untrusted", "on-failure": "on failure", "never": "never asks"]

    /// The mode on screen, given its last lines in lower case. The lowest
    /// line that names one is the agent's own; any above it are transcript.
    func read(_ lines: [String]) -> ModeReading {
        func matches(_ pattern: NSRegularExpression, _ line: String) -> NSTextCheckingResult? {
            pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
        }
        for line in lines.reversed() {
            guard let match = matches(shown, line), match.numberOfRanges > 1,
                  let name = Range(match.range(at: 1), in: line) else { continue }
            return .mode(mode(named: String(line[name])))
        }
        if let footer, lines.contains(where: { matches(footer, $0) != nil }) { return .none }
        return .unknown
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

    func mode(named name: String) -> AgentMode {
        AgentMode(kind: kinds[name] ?? .other, label: name)
    }
}

/// The settings Codex writes to a rollout: with each turn
/// (`turn_context`), and as soon as `/permissions` or `/model` changes them
/// (`thread_settings_applied`). Its permissions and its model are read from
/// the same line, in one look.
enum CodexSettings {
    private static let applied = #""type":"thread_settings_applied""#
    private static let turn = #""type":"turn_context""#

    /// Read from the end back to the last settings, then only what is added:
    /// a long turn writes far more after its settings than a window from the
    /// end would hold, and the rollout grows with every look while it works.
    private static let log = TailLog<(mode: ModeReading, model: AgentModel?)>(
        markers: [applied, turn], until: [applied, turn], initial: (.unknown, nil)
    ) { found, lines, _ in
        for line in lines.reversed() {
            guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let payload = entry["payload"] as? [String: Any] else { continue }
            let settings = line.range(of: Data(applied.utf8)) != nil ? payload["thread_settings"] as? [String: Any] ?? [:] : payload
            found = (CodexSettings.mode(settings), CodexSettings.model(settings))
            return
        }
    }

    static func mode(inRollout path: String) -> ModeReading {
        log.read(path)?.mode ?? .unknown
    }

    static func model(inRollout path: String) -> AgentModel? {
        log.read(path)?.model
    }

    /// Its model and reasoning effort, under the names a turn gives them
    /// (`effort`) or a change does (`reasoning_effort`). A turn with no
    /// effort of its own has its collaboration mode's, or the model's
    /// default, which is not written down. A service tier other than the
    /// default is taken for fast mode only when it says "fast" or "priority".
    static func model(_ settings: [String: Any]) -> AgentModel? {
        guard let model = settings["model"] as? String else { return nil }
        let collaboration = (settings["collaboration_mode"] as? [String: Any])?["settings"] as? [String: Any]
        let effort = settings["effort"] as? String ?? settings["reasoning_effort"] as? String
            ?? collaboration?["reasoning_effort"] as? String
        let tier = settings["service_tier"] as? String
        return AgentModel(model: model, effort: effort, fast: tier == "fast" || tier == "priority")
    }

    /// What its presets come to: Read Only, the default (ask, writing in
    /// the workspace), Approve for me (a reviewer answers instead), and Full
    /// Access (no sandbox, nothing asked).
    static func mode(_ settings: [String: Any]) -> ModeReading {
        let approval = settings["approval_policy"] as? String
        let reviewer = settings["approvals_reviewer"] as? String
        let profile = settings["permission_profile"] as? [String: Any]
        let sandbox = (settings["sandbox_policy"] as? [String: Any])?["type"] as? String
        guard approval != nil || profile != nil || sandbox != nil else { return .unknown }
        let entries = (profile?["file_system"] as? [String: Any])?["entries"] as? [[String: Any]]
        let writes = entries.map { $0.contains { $0["access"] as? String == "write" } }

        let name: String
        if profile?["type"] as? String == "disabled" || sandbox == "danger-full-access" {
            name = approval == "never" ? "full access" : "no sandbox"
        } else if reviewer == "auto_review" {
            name = "approve for me"
        } else if approval == "never" {
            name = "never asks"
        } else if approval == "untrusted" {
            name = "untrusted"
        } else if approval == "on-failure" {
            name = "on failure"
        } else if sandbox == "read-only" || writes == false {
            name = "read only"
        } else {
            return .none
        }
        return .mode(ModeSpec.all[.codex]!.mode(named: name))
    }
}
