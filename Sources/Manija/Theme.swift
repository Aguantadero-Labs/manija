import GhosttyTerminal
import SwiftUI

/// Metrics lifted from Herdr's default "space" layout. Colors are per
/// window: views read them from the environment (`\.theme`).
enum Theme {
    // MARK: Metrics

    static let sidebarWidth: CGFloat = 268
    static let sidebarMinWidth: CGFloat = 180
    /// Wide enough for every panel tab with its name and a two-digit count.
    static let panelWidth: CGFloat = 400
    static let panelMinWidth: CGFloat = 200
    /// The most of the window's width the sidebar, or the right panel, can
    /// be dragged to take.
    static let sideMaxShare: CGFloat = 0.4
    static let brandHeight: CGFloat = 46
    static let tabBarHeight: CGFloat = 42
    /// The arrow over an end of the tab bar while tabs are out of view that
    /// way, and the stretch beside it that the tabs fade over.
    static let tabArrowWidth: CGFloat = 22
    static let tabArrowFade: CGFloat = 14
    /// What an arrow and its fade cover of the tabs: a tab brought into view
    /// stops this far short of the end.
    static let tabArrowInset = tabArrowWidth + tabArrowFade
    static let paneHeaderHeight: CGFloat = 30
    static let paneRadius: CGFloat = 10
    static let workPadding: CGFloat = 8
    /// How narrow, or short, dragging a divider can make a terminal of a split.
    static let paneMinLength: CGFloat = 120
    /// Top-left of the close button, from the window's top-left corner.
    static let trafficLights = CGPoint(x: 16, y: 18)
    /// Room the brand row leaves for the window buttons.
    static let trafficLightsInset: CGFloat = 76

    static let terminalFontSize: Float = 14
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Herdr's small square button: 26pt, radius 6, hover fill.
struct IconButton: View {
    @Environment(\.theme) private var theme
    let systemName: String
    var size: CGFloat = 12
    var help: String = ""
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(hovered ? theme.foreground : theme.dim)
                .frame(width: 26, height: 26)
                .background(hovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
    }
}
