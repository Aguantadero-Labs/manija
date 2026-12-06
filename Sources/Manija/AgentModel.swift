import Foundation
import os

/// The model an agent answers with, and how hard it is told to think.
struct AgentModel: Equatable {
    /// As the agent names it: "claude-opus-5-5", "gpt-6-luna", "qwen3:1.7b".
    var model: String?
    /// Its effort or thinking level, in its own word: "high", "xhigh".
    var effort: String?
    /// Claude Code's fast mode, or a fast service tier in Codex.
    var fast = false
    /// Claude Code's ultracode (`/effort ultracode on`): a workflow for
    /// every task. Nil when the file read says nothing of it either way.
    var ultracode: Bool?

    var isEmpty: Bool { model == nil && effort == nil && !fast && ultracode != true }

    /// What its badge says: "Opus 5.5 · high · ultracode".
    var label: String {
        var parts = [model.map(Self.display), effort].compactMap { $0 }
        if fast { parts.append("fast") }
        if ultracode == true { parts.append("ultracode") }
        return parts.joined(separator: " · ")
    }

    /// What its badge says on hover, with the model as the agent names it.
    var help: String {
        var parts = [model.map { "Model: \($0)" }, effort.map { "effort \($0)" }].compactMap { $0 }
        if fast { parts.append("fast mode on") }
        if ultracode == true { parts.append("ultracode on") }
        return parts.joined(separator: " · ")
    }

    /// A Claude model as people say it, "claude-opus-5-5" as "Opus 5.5";
    /// any other as the agent names it.
    static func display(_ id: String) -> String {
        guard let match = claudeID.firstMatch(in: id, range: NSRange(id.startIndex..., in: id)),
              let family = Range(match.range(at: 1), in: id), let major = Range(match.range(at: 2), in: id)
        else { return id }
        let minor = Range(match.range(at: 3), in: id).map { "." + id[$0] } ?? ""
        let wide = match.range(at: 4).location != NSNotFound ? " 1M" : ""
        return id[family].capitalized + " " + id[major] + minor + wide
    }

    /// "claude-opus-5-5", "claude-haiku-5-20261001", "claude-fable-5-2[1m]".
    private static let claudeID = try! NSRegularExpression(
        pattern: #"^claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?:-\d{8})?(\[1m\])?$"#
    )
}

/// How one agent says which model it is on. Supporting another agent is one
/// more of these in `ModelSpec.all`.
struct ModelSpec {
    /// What its screen shows of it: a pattern over one line, in lower case,
    /// whose first group is the model and second, if any, the effort.
    /// Compiled once, as it is matched twice a second.
    var shown: NSRegularExpression?
    /// Efforts the screen shows that mean none: Pi's "thinking off".
    var noEffort: Set<String> = []
    /// Where its command line sets it before it has said anything.
    var launched: (_ arguments: [String]) -> AgentModel? = { _ in nil }
    /// What its session's file says, as of its last answer. `started`: when
    /// its process started, for what lasts only as long as the process.
    var stored: ((_ file: String, _ started: Date?) -> AgentModel?)?

    /// The patterns are the app's own; a test compiles every one.
    init(
        shown: String? = nil, noEffort: Set<String> = [],
        launched: @escaping (_ arguments: [String]) -> AgentModel? = { _ in nil },
        stored: ((_ file: String, _ started: Date?) -> AgentModel?)? = nil
    ) {
        self.shown = shown.map { try! NSRegularExpression(pattern: $0) }
        self.noEffort = noEffort
        self.launched = launched
        self.stored = stored
    }

    static let all: [Agent: ModelSpec] = [
        // Each answer in its conversation names its model and effort.
        .claudeCode: ModelSpec(
            launched: { arguments in
                let values = options(arguments, ["--model", "--effort"])
                return model(values["--model"], effort: values["--effort"])
            },
            stored: ClaudeModels.read(_:since:)
        ),
        // Each turn in its rollout does, and a change as soon as it is made.
        .codex: ModelSpec(
            launched: { arguments in
                let values = options(arguments, ["--model", "-m", "--config", "-c"])
                var settings: [String: String] = [:]
                for setting in values.all(of: ["--config", "-c"]) {
                    let parts = setting.split(separator: "=", maxSplits: 1).map {
                        $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    }
                    if parts.count == 2 { settings[parts[0]] = parts[1] }
                }
                return model(
                    values["--model"] ?? values["-m"] ?? settings["model"],
                    effort: settings["model_reasoning_effort"]
                )
            },
            stored: { file, _ in CodexSettings.model(inRollout: file) }
        ),
        // At the right of its footer, after its use of the context:
        // "0.0%/33k (auto)   qwen3:1.7b • medium", with "(provider) " before
        // the model when there is room, and "• thinking off" for none.
        .pi: ModelSpec(
            shown: #"\d%/\S+(?: \(auto\))? {2,}(?:\([^)]*\) )?(\S+)(?: • (thinking off|\S+))?"#,
            noEffort: ["thinking off"]
        ),
        // Under its prompt: "Build · qwen3:1.7b", then how long the turn has
        // taken while it works.
        .openCode: ModelSpec(shown: #"^┃ +\S+(?: auto)? · (\S+)"#),
    ]

    /// The model on screen, given its last lines in lower case: the lowest
    /// line that names one.
    func read(_ lines: [String]) -> AgentModel? {
        guard let shown else { return nil }
        for line in lines.reversed() {
            guard let match = shown.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let name = Range(match.range(at: 1), in: line) else { continue }
            var effort = match.numberOfRanges > 2 ? Range(match.range(at: 2), in: line).map { String(line[$0]) } : nil
            if let level = effort, noEffort.contains(level) { effort = nil }
            return AgentModel(model: String(line[name]), effort: effort)
        }
        return nil
    }

    private static func model(_ model: String?, effort: String?) -> AgentModel? {
        model == nil && effort == nil ? nil : AgentModel(model: model, effort: effort)
    }

    /// The values a command line gives these options, the last one given
    /// winning, as `--model=x` or `--model x`. Past "--" is the prompt.
    static func options(_ arguments: [String], _ names: Set<String>) -> OptionValues {
        var found = OptionValues()
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" { break }
            let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
            if let name = parts.first, names.contains(name) {
                if parts.count > 1 {
                    found.given.append((name, parts[1]))
                } else if index + 1 < arguments.count {
                    found.given.append((name, arguments[index + 1]))
                    index += 1
                }
            }
            index += 1
        }
        return found
    }

    struct OptionValues {
        var given: [(name: String, value: String)] = []

        subscript(name: String) -> String? { given.last { $0.name == name }?.value }

        func all(of names: Set<String>) -> [String] { given.filter { names.contains($0.name) }.map(\.value) }
    }
}

/// Claude Code's conversation says which model and effort each answer had,
/// on its `assistant` lines, and whether it was in fast mode
/// (`usage.speed`). Ultracode has no field of its own: only what
/// `/effort ultracode on` prints is written down.
enum ClaudeModels {
    static let log = TailLog<AgentModel?>(
        markers: [assistant, ultracode], until: assistant, initial: nil, fold: fold
    )

    private static let assistant = #""type":"assistant""#
    private static let ultracode = "<local-command-stdout>Ultracode o"

    /// What the conversation in `file` says, as of its last answer.
    /// `since`: when the process started; ultracode lasts only as long as it.
    static func read(_ file: String, since started: Date?) -> AgentModel? {
        log.read(file, context: started) ?? nil
    }

    /// The lines holding a marker, oldest first: the newest answer of the
    /// main conversation says the rest, while every ultracode switch since
    /// the process started counts, the last one winning.
    private static func fold(_ found: inout AgentModel?, lines: [Data], started: Date?) {
        var answer: AgentModel?
        var switched: Bool?
        for line in lines.reversed() {
            guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if switched == nil, let on = ultracodeSwitch(entry, since: started) { switched = on }
            if answer == nil { answer = self.answer(entry) }
            if answer != nil, switched != nil { break }
        }
        guard answer != nil || switched != nil else { return }
        var next = answer ?? found ?? AgentModel()
        next.ultracode = switched ?? found?.ultracode
        found = next
    }

    /// The model, effort and speed of one answer of the main conversation.
    static func answer(_ entry: [String: Any]) -> AgentModel? {
        guard entry["type"] as? String == "assistant", entry["isSidechain"] as? Bool != true,
              let message = entry["message"] as? [String: Any],
              let model = message["model"] as? String, !model.hasPrefix("<") else { return nil }
        let usage = message["usage"] as? [String: Any]
        return AgentModel(model: model, effort: entry["effort"] as? String, fast: usage?["speed"] as? String == "fast")
    }

    /// Whether a line is the person turning ultracode on or off, written
    /// since the process started.
    static func ultracodeSwitch(_ entry: [String: Any], since started: Date?) -> Bool? {
        guard entry["type"] as? String == "user",
              let text = (entry["message"] as? [String: Any])?["content"] as? String,
              text.hasPrefix(ultracode) else { return nil }
        if let started, let written = (entry["timestamp"] as? String).flatMap(dates.date(from:)), written < started {
            return nil
        }
        return text.hasPrefix(ultracode + "n")
    }

    private static let dates: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()
}

/// A file of JSON lines read from its end: the first time back from the
/// end, a step at a time, until a line holds `until` (at most `reach`), and
/// after that only what was added. The lines that hold one of `markers` are
/// handed to `fold`, oldest first, with what it made of those before. So a
/// setting written with every answer is had at once, however long the
/// conversation, and following it costs only what is added.
final class TailLog<State>: @unchecked Sendable {
    typealias Fold = (_ state: inout State, _ lines: [Data], _ context: Date?) -> Void

    private struct Progress {
        var offset: UInt64
        /// A line not yet ended when the file was last read.
        var carry = Data()
        var state: State
    }

    private let markers: [Data]
    private let until: Data
    private let initial: State
    private let reach: UInt64
    private let step: UInt64
    private let fold: Fold
    private let progress = OSAllocatedUnfairLock(initialState: [String: Progress]())

    init(markers: [String], until: String, initial: State, reach: UInt64 = 4 << 20, step: UInt64 = 256 << 10, fold: @escaping Fold) {
        self.markers = markers.map { Data($0.utf8) }
        self.until = Data(until.utf8)
        self.initial = initial
        self.reach = reach
        self.step = step
        self.fold = fold
    }

    /// What the file says as of now; nil when it cannot be read.
    func read(_ path: String, context: Date? = nil) -> State? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        var known = progress.withLockUnchecked { $0[path] }
        // Smaller than where it stopped: written again from the start.
        if let kept = known, size < kept.offset { known = nil }
        var data: Data
        var state: Progress
        if var kept = known {
            guard size > kept.offset else { return kept.state }
            try? handle.seek(toOffset: kept.offset)
            data = kept.carry
            data.append((try? handle.read(upToCount: Int(size - kept.offset))) ?? Data())
            kept.offset = size
            state = kept
        } else {
            // Begun inside a line, that part is not one.
            var start = size
            var read = Data()
            data = Data()
            while start > 0, size - start < reach, data.range(of: until) == nil {
                let from = start - min(step, start)
                try? handle.seek(toOffset: from)
                var chunk = (try? handle.read(upToCount: Int(start - from))) ?? Data()
                chunk.append(read)
                read = chunk
                start = from
                data = start == 0 ? read : read.firstIndex(of: UInt8(ascii: "\n")).map { Data(read[($0 + 1)...]) } ?? Data()
            }
            state = Progress(offset: size, state: initial)
        }
        var lines: [Data] = []
        var start = data.startIndex
        while let end = data[start...].firstIndex(of: UInt8(ascii: "\n")) {
            let line = data[start ..< end]
            start = end + 1
            if markers.contains(where: { line.range(of: $0) != nil }) { lines.append(Data(line)) }
        }
        state.carry = Data(data[start...])
        if !lines.isEmpty { fold(&state.state, lines, context) }
        progress.withLockUnchecked { all in
            if all.count > 64 { all.removeAll() }
            all[path] = state
        }
        return state.state
    }

    /// Forgets every file, for the tests.
    func reset() { progress.withLockUnchecked { $0.removeAll() } }
}
