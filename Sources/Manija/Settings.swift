import AppKit
import SwiftUI

/// What the person has chosen for the app as a whole, kept in its defaults.
/// Each is read where it is used, and changes apply at once: there is no
/// Save. The keys of one feature share a prefix (`usage...`).
enum Settings {
    static let warnOnCopyKey = "warnOnCopy"
    /// Whether a program in a terminal has to ask before it replaces the
    /// clipboard; off unless turned on.
    static var warnOnCopy: Bool { UserDefaults.standard.bool(forKey: warnOnCopyKey) }

    static let usageShownKey = "usageShown"
    /// Whether the right panel shows how much of each account's plan is
    /// used; on unless turned off. Off, no usage is read or asked for at all.
    static var usageShown: Bool { UserDefaults.standard.object(forKey: usageShownKey) as? Bool ?? true }
    static let usageInEveryTabKey = "usageInEveryTab"
    /// Whether the usage card shows under every tab of the right panel, not
    /// only Agents; off unless turned on. Means nothing while usage is off.
    static var usageInEveryTab: Bool { UserDefaults.standard.bool(forKey: usageInEveryTabKey) }
    /// Whether the usage card is folded down to its one line.
    static let usageCollapsedKey = "usageCollapsed"

    static let randomThemeKey = "randomNewWindowTheme"
    /// Whether a new window takes another theme, picked at random, dark or
    /// light like the window it was opened from; on unless turned off. Off,
    /// it takes that window's theme.
    static var randomTheme: Bool { UserDefaults.standard.object(forKey: randomThemeKey) as? Bool ?? true }

    // MARK: Renamed keys

    /// Keys that were renamed, the old one to the new. `showUsage` became
    /// `usageShown` in 0.1.4-alpha. Kept for at least ten versions, so one
    /// updating from any of them keeps its choice: an entry, and `migrate`
    /// with the last of them, can go from 0.1.14-alpha on (docs/gaps.md).
    static let renamed = ["showUsage": usageShownKey]

    /// Moves what is under an old key to its new one. The old key wins over
    /// a new one already set: only a version from before the rename, or a
    /// script, writes it, so it is the later choice. Run at launch, before
    /// anything reads a setting.
    static func migrate(_ defaults: UserDefaults = .standard) {
        for (old, new) in renamed {
            guard let value = defaults.object(forKey: old) else { continue }
            defaults.set(value, forKey: new)
            defaults.removeObject(forKey: old)
        }
    }
}

/// The settings window's content: grouped by what they are about, each
/// switch named for what it does when on and saying what off means, and a
/// switch that only means something under another indented below it and
/// dimmed, not hidden, while that one is off, so nothing moves.
struct SettingsView: View {
    @AppStorage(Settings.randomThemeKey) private var randomTheme = true
    @AppStorage(Settings.warnOnCopyKey) private var warnOnCopy = false
    @AppStorage(Settings.usageShownKey) private var usageShown = true
    @AppStorage(Settings.usageInEveryTabKey) private var usageInEveryTab = false

    var body: some View {
        Form {
            Section("Windows") {
                Toggle(isOn: $randomTheme) {
                    Text("Randomize new window theme")
                    Text("A new window gets another theme, picked at random, dark or light like the window it was opened from. When off, it gets that window's theme.")
                }
            }
            Section("Terminals") {
                Toggle(isOn: $warnOnCopy) {
                    Text("Warn when copying from a terminal")
                    Text("Ask before a program running in a terminal replaces the clipboard, showing the text.")
                }
            }
            Section("Usage") {
                Toggle(isOn: $usageShown) {
                    Text("Show plan usage")
                    Text("How much of each plan's limits the accounts of a window's agents have used, and when they reset, under the Agents tab. When off, no usage is read or asked for.")
                }
                Toggle(isOn: $usageInEveryTab) {
                    Text("Show in every tab")
                    Text("Under Processes, Outputs and Git as well, not only Agents.")
                }
                .padding(.leading, 20)
                .disabled(!usageShown)
            }
            if let updates = Updates.settings {
                Section("Updates") {
                    UpdatesToggle(settings: updates)
                }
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
            // Where it was last left, from then on.
            made.setFrameAutosaveName("Settings")
            window = made
        }
        window?.makeKeyAndOrderFront(nil)
    }

    static func isKey() -> Bool { window?.isKeyWindow == true }
}
