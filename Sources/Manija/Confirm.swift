import AppKit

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
