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
/// so none hides, and a long text cut short.
func visibleClipboardText(_ text: String, limit: Int = 4000) -> String {
    var shown = String.UnicodeScalarView()
    for scalar in text.unicodeScalars.prefix(limit) {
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
    let rest = text.unicodeScalars.count - limit
    return String(shown) + (rest > 0 ? "\n… and \(rest) more characters" : "")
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
        // An agent goes by its own name, and says if it is in the middle of something.
        alert.informativeText = running[0].agentStatus == .working
            ? "\(agent.name) is working in it and will be stopped mid-task."
            : "\(agent.name) is running in it and will be stopped."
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
