import AppKit
import SwiftUI

/// What the person has chosen for the app as a whole, kept in its defaults.
enum Settings {
    static let warnOnCopyKey = "warnOnCopy"
    /// Whether a program in a terminal has to ask before it replaces the
    /// clipboard; off unless turned on.
    static var warnOnCopy: Bool { UserDefaults.standard.bool(forKey: warnOnCopyKey) }
}

/// The settings window's content.
struct SettingsView: View {
    @AppStorage(Settings.warnOnCopyKey) private var warnOnCopy = false

    var body: some View {
        Form {
            Toggle(isOn: $warnOnCopy) {
                Text("Warn when copying from a terminal")
                Text("Ask before a program running in a terminal replaces the clipboard, showing the text.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The one settings window, made when first asked for.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let made = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            made.styleMask = [.titled, .closable]
            made.title = "Settings"
            made.isReleasedWhenClosed = false
            made.center()
            window = made
        }
        window?.makeKeyAndOrderFront(nil)
    }

    static func isKey() -> Bool { window?.isKeyWindow == true }
}
