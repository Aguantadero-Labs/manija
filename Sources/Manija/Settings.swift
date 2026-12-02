import AppKit
import SwiftUI

/// What the person has chosen for the app as a whole, kept in its defaults.
enum Settings {
    static let warnOnCopyKey = "warnOnCopy"
    /// Whether a program in a terminal has to ask before it replaces the
    /// clipboard; off unless turned on.
    static var warnOnCopy: Bool { UserDefaults.standard.bool(forKey: warnOnCopyKey) }

    static let showUsageKey = "showUsage"
    /// Whether the Agents tab shows how much of each account's plan is used;
    /// on unless turned off. Off, no usage is read or asked for at all.
    static var showUsage: Bool { UserDefaults.standard.object(forKey: showUsageKey) as? Bool ?? true }
    /// Whether the usage card is folded down to its one line.
    static let usageCollapsedKey = "usageCollapsed"
}

/// The settings window's content.
struct SettingsView: View {
    @AppStorage(Settings.warnOnCopyKey) private var warnOnCopy = false
    @AppStorage(Settings.showUsageKey) private var showUsage = true

    var body: some View {
        Form {
            Toggle(isOn: $warnOnCopy) {
                Text("Warn when copying from a terminal")
                Text("Ask before a program running in a terminal replaces the clipboard, showing the text.")
            }
            Toggle(isOn: $showUsage) {
                Text("Show usage in the Agents tab")
                Text("How much of each plan's limits the accounts of a window's agents have used, and when they reset. When off, no usage is read or asked for.")
            }
            if let updates = Updates.settings {
                UpdatesToggle(settings: updates)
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
