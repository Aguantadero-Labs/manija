import AppKit
import Combine
import Sparkle
import SwiftUI

/// Looking for a new version and installing it, which is Sparkle's work: it
/// reads the feed `SUFeedURL` names in Info.plist, asks once whether to look
/// by itself from then on, and takes only an update signed with the key
/// `SUPublicEDKey` holds.
@MainActor
enum Updates {
    /// The updater, started when first read, or nil in an app that does not
    /// update itself. Only the production app's Info.plist names a feed:
    /// scripts/build-app.sh takes it out of the development app's, and the
    /// bare binary from `swift run` has no Info.plist at all.
    static let controller: SPUStandardUpdaterController? = {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") is String else { return nil }
        return SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }()

    /// The app menu's item, which the updater greys out while it is busy.
    static func menuItem() -> NSMenuItem? {
        guard let controller else { return nil }
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        item.target = controller
        return item
    }

    /// What the settings window shows, or nil in an app that does not update itself.
    static let settings: UpdateSettings? = controller.map { UpdateSettings($0.updater) }
}

/// Whether the updater looks for a new version by itself. The updater keeps
/// the choice (in the app's defaults, as `SUEnableAutomaticChecks`) and its
/// own question at the second launch changes it too, so this follows the
/// updater instead of reading the defaults.
@MainActor
final class UpdateSettings: ObservableObject {
    private let updater: SPUUpdater
    @Published private var checks: Bool

    init(_ updater: SPUUpdater) {
        self.updater = updater
        checks = updater.automaticallyChecksForUpdates
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: RunLoop.main)
            .assign(to: &$checks)
    }

    var checksAutomatically: Bool {
        get { checks }
        set { updater.automaticallyChecksForUpdates = newValue }
    }
}

/// The switch in the settings window.
struct UpdatesToggle: View {
    @ObservedObject var settings: UpdateSettings

    var body: some View {
        Toggle(isOn: $settings.checksAutomatically) {
            Text("Check for updates automatically")
            Text("Look for a new version once a day and offer to install it. When off, only Check for Updates in the \(AppIdentity.name) menu looks.")
        }
    }
}
