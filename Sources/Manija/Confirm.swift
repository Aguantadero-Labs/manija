import AppKit
import GhosttyTerminal

/// Answers a clipboard request the terminal will not decide alone, on a sheet
/// over `window` that shows the text. A paste that could run commands (line
/// breaks into a program that did not ask for pastes to be marked, or the
/// mark itself) asks, with Cancel as the default. A program writing the
/// clipboard asks the same way if the person set it to (`Settings.warnOnCopy`)
/// and is otherwise let through; a program reading the clipboard is refused.
@MainActor
func confirmClipboard(_ request: TerminalClipboardConfirmationRequest, on window: NSWindow?) {
    let alert = NSAlert()
    alert.alertStyle = .warning
    let action: String
    switch request.kind {
    case .paste:
        alert.messageText = "Paste this text?"
        alert.informativeText = "It has line breaks or control characters, so pasting it could run commands."
        action = "Paste"
    case .osc52Write:
        guard Settings.warnOnCopy else { return request.respond(allow: true) }
        alert.messageText = "Let a program copy to the clipboard?"
        alert.informativeText = "A program in this terminal wants to replace the clipboard with this text."
        action = "Allow"
    case .osc52Read:
        return request.respond(allow: false)
    }
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: action)
    alert.accessoryView = clipboardPreview(request.contents)

    // With nowhere to ask, or a question already up, the answer is no.
    guard let window, window.attachedSheet == nil else { return request.respond(allow: false) }
    alert.beginSheetModal(for: window) { response in
        request.respond(allow: response == .alertSecondButtonReturn)
    }
}

/// `text` as it is shown before it is pasted or copied: control characters
/// drawn as their pictures (␛, ␍) and invisible ones by their code (⟨U+202E⟩)
/// so none hides. Of a long text, its start and its end, with how much was
/// left out between them: the end is what runs last, and after a screenful
/// of harmless lines it is where a command would be put to go unread.
func visibleClipboardText(_ text: String, limit: Int = 4000) -> String {
    let scalars = text.unicodeScalars
    let count = scalars.count
    guard count > limit else { return visible(scalars) }
    let start = limit / 2
    return visible(scalars.prefix(start)) + "\n… \(count - limit) more characters …\n" + visible(scalars.suffix(limit - start))
}

private func visible<Scalars: Sequence>(_ scalars: Scalars) -> String where Scalars.Element == Unicode.Scalar {
    var shown = String.UnicodeScalarView()
    for scalar in scalars {
        switch scalar.value {
        case 0x09, 0x0A: shown.append(scalar)
        case 0x00 ... 0x1F: shown.append(Unicode.Scalar(0x2400 + scalar.value) ?? "\u{FFFD}")
        case 0x7F: shown.append("\u{2421}")
        case 0x80 ... 0x9F: shown.append("\u{FFFD}")
        default:
            if hides(scalar) {
                shown.append(contentsOf: "⟨U+\(String(format: "%04X", scalar.value))⟩".unicodeScalars)
            } else {
                shown.append(scalar)
            }
        }
    }
    return String(shown)
}

/// Characters that draw as nothing, or reorder what is around them, so the
/// text on the sheet would not read as the text pasted: right-to-left
/// overrides, zero-width spaces, invisible tags, line and paragraph
/// separators. The joiner that holds an emoji together is left as it is.
private func hides(_ scalar: Unicode.Scalar) -> Bool {
    guard scalar.value != 0x200D else { return false }
    switch scalar.properties.generalCategory {
    case .format, .lineSeparator, .paragraphSeparator: return true
    default: return false
    }
}

@MainActor
private func clipboardPreview(_ text: String) -> NSView {
    let scroll = NSTextView.scrollableTextView()
    scroll.frame = NSRect(x: 0, y: 0, width: 420, height: 140)
    scroll.borderType = .bezelBorder
    if let view = scroll.documentView as? NSTextView {
        view.string = visibleClipboardText(text)
        view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        view.isEditable = false
        view.textContainerInset = NSSize(width: 4, height: 4)
    }
    return scroll
}

/// What closing says of the one agent it would end. An agent goes by its
/// own name, and says if it is in the middle of something, or has left
/// something running. `what`: the thing being closed ("terminal", "tab",
/// "space").
func closingText(agent: String, working: Bool, background: [BackgroundTask.Kind], what: String) -> String {
    if working { return "\(agent) is working in it and will be stopped mid-task." }
    guard !background.isEmpty else { return "\(agent) is running in it and will be stopped." }
    return "\(agent) is running in it, with \(BackgroundTask.summary(background)) still going. "
        + "Closing the \(what) stops \(background.count == 1 ? "it" : "them")."
}

/// Runs `close` at once when none of `terminals` has a program running;
/// otherwise warns first, on the key window, that it would be ended.
/// `what`: the thing being closed ("terminal", "tab", "space").
@MainActor
func confirmClosing(_ terminals: [TerminalSession], what: String, then close: @escaping () -> Void) {
    let running = terminals.filter { $0.runningProgram != nil }
    guard !running.isEmpty else { return close() }

    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Close this \(what)?"
    if running.count == 1, let agent = running[0].agent {
        alert.informativeText = closingText(
            agent: agent.name, working: running[0].agentStatus == .working,
            background: running[0].backgroundTasks.map(\.kind), what: what
        )
    } else if running.count == 1 {
        let name = running[0].runningProgram.flatMap { $0.isEmpty ? nil : "“\($0)”" } ?? "A program"
        alert.informativeText = "\(name) is still running in it and will be ended."
    } else {
        let names = running.compactMap { $0.agent?.name ?? $0.runningProgram }.filter { !$0.isEmpty }
        let list = names.isEmpty ? "" : " (\(Set(names).sorted().joined(separator: ", ")))"
        alert.informativeText = "\(running.count) programs are still running in it\(list) and will be ended."
    }
    alert.addButton(withTitle: "Close")
    alert.addButton(withTitle: "Cancel")

    guard let window = NSApp.keyWindow, window.attachedSheet == nil else {
        if alert.runModal() == .alertFirstButtonReturn { close() }
        return
    }
    alert.beginSheetModal(for: window) { response in
        if response == .alertFirstButtonReturn { close() }
    }
}

/// What quitting would end, as the question to ask about it. There are two,
/// made to look unlike each other: programs that would be killed, and agents
/// whose work in progress would be cut off. An agent with nothing under way
/// is neither: its conversation is what comes back at the next launch.
struct QuitWarning: Equatable {
    var title: String
    var text: String
    /// The button that goes ahead.
    var action: String
    /// Agents are in the middle of something: Cancel is then the default.
    var interruptsAgents: Bool
}

/// One terminal, as far as quitting is concerned.
struct QuitCandidate: Equatable {
    /// Its agent's name, or its program's ("" when it has none).
    var name: String
    var title = ""
    var isAgent = false
    var status: AgentStatus?
    var subAgents = 0
    /// What it left running in the background. Its conversation comes back
    /// at the next launch; these do not.
    var background: [BackgroundTask.Kind] = []

    /// An agent with work under way: at a turn, stopped on a question in the
    /// middle of one, or with sub-agents or background tasks still going.
    var interrupted: Bool {
        isAgent && (status == .working || status == .waiting || subAgents > 0 || !background.isEmpty)
    }
}

extension QuitWarning {
    /// Nil when nothing would be lost: nothing runs, or only agents with no
    /// work under way. Agents with work under way make it the agents'
    /// question, whatever else runs; otherwise it is the programs'.
    init?(_ running: [QuitCandidate]) {
        let agents = running.filter(\.interrupted)
        let programs = running.filter { !$0.isAgent }
        guard !agents.isEmpty || !programs.isEmpty else { return nil }
        let names = Set(programs.map(\.name).filter { !$0.isEmpty }).sorted()
        let list = names.isEmpty ? "" : " (\(names.joined(separator: ", ")))"

        guard !agents.isEmpty else {
            title = "Quit Manija?"
            text = programs.count == 1
                ? "\(names.first.map { "“\($0)”" } ?? "A program") is still running and will be killed."
                : "\(programs.count) programs are still running\(list) and will be killed."
            action = "Quit"
            interruptsAgents = false
            return
        }

        title = agents.count == 1
            ? "Interrupt \(agents[0].name) and quit?"
            : "Interrupt \(agents.count) agents and quit?"
        var lines = agents.prefix(8).map { agent -> String in
            var doing: [String] = []
            switch agent.status {
            case .working: doing.append("working")
            case .waiting: doing.append("waiting for your answer")
            default: break
            }
            if agent.subAgents > 0 {
                doing.append("\(agent.subAgents) sub-agent\(agent.subAgents == 1 ? "" : "s") running")
            }
            if !agent.background.isEmpty {
                doing.append("\(BackgroundTask.summary(agent.background)) running")
            }
            return "• \(agent.name): \(doing.joined(separator: ", "))" + (agent.title.isEmpty ? "" : " — \(agent.title)")
        }
        if agents.count > 8 { lines.append("• and \(agents.count - 8) more") }
        text = (agents.count == 1 ? "Its ongoing work will be interrupted:" : "Their ongoing work will be interrupted:")
            + "\n\n" + lines.joined(separator: "\n")
        if programs.count == 1 {
            text += "\n\n\(names.first.map { "“\($0)”" } ?? "One other program") is also running and will be killed."
        } else if programs.count > 1 {
            text += "\n\n\(programs.count) other programs are also running\(list) and will be killed."
        }
        action = "Interrupt and Quit"
        interruptsAgents = true
    }
}

extension TerminalSession {
    /// Nil when its shell is at its prompt: quitting ends nothing in it.
    /// An agent is always one; whether it counts is `QuitWarning`'s to say.
    var quitCandidate: QuitCandidate? {
        if let agent {
            // What the agent called its terminal, without the mark it animates in front.
            let title = state.title.drop { !$0.isLetter && !$0.isNumber }
            return QuitCandidate(
                name: agent.name, title: String(title), isAgent: true, status: agentStatus,
                subAgents: subAgents.count, background: backgroundTasks.map(\.kind)
            )
        }
        return runningProgram.map { QuitCandidate(name: $0) }
    }
}

/// Whether to quit: yes at once when quitting would lose nothing in
/// `terminals`, otherwise what the person answers.
@MainActor
func confirmQuitting(_ terminals: [TerminalSession]) -> Bool {
    guard let warning = QuitWarning(terminals.compactMap(\.quitCandidate)) else { return true }
    let alert = NSAlert()
    alert.messageText = warning.title
    alert.informativeText = warning.text
    if warning.interruptsAgents {
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: warning.action).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
    alert.alertStyle = .warning
    alert.addButton(withTitle: warning.action)
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
}
