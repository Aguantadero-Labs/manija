import AppKit
import GhosttyTerminal

/// Answers a clipboard request the terminal will not decide alone, on a sheet
/// over `window` that shows the text. A paste that could run commands (line
/// breaks into a program that did not ask for pastes to be marked, or the
/// mark itself) and a program writing the clipboard both ask, with Cancel
/// as the default; a program reading the clipboard is refused.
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
/// drawn as their pictures (␛, ␍) so none hides, and a long text cut short.
func visibleClipboardText(_ text: String, limit: Int = 4000) -> String {
    var shown = String.UnicodeScalarView()
    for scalar in text.unicodeScalars.prefix(limit) {
        switch scalar.value {
        case 0x09, 0x0A: shown.append(scalar)
        case 0x00 ... 0x1F: shown.append(Unicode.Scalar(0x2400 + scalar.value) ?? "\u{FFFD}")
        case 0x7F: shown.append("\u{2421}")
        case 0x80 ... 0x9F: shown.append("\u{FFFD}")
        default: shown.append(scalar)
        }
    }
    let rest = text.unicodeScalars.count - limit
    return String(shown) + (rest > 0 ? "\n… and \(rest) more characters" : "")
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
/// `what`: the thing being closed ("terminal", "tab", "workspace").
@MainActor
func confirmClosing(_ terminals: [TerminalSession], what: String, then close: @escaping () -> Void) {
    let programs = terminals.compactMap(\.runningProgram)
    guard !programs.isEmpty else { return close() }

    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Close this \(what)?"
    let names = programs.filter { !$0.isEmpty }
    if programs.count == 1 {
        alert.informativeText = "\(names.first.map { "“\($0)”" } ?? "A program") is still running in it and will be ended."
    } else {
        let list = names.isEmpty ? "" : " (\(Set(names).sorted().joined(separator: ", ")))"
        alert.informativeText = "\(programs.count) programs are still running in it\(list) and will be ended."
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
