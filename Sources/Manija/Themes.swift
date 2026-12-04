import AppKit
import GhosttyTerminal
import SwiftUI

/// A theme: the colors of the app's chrome and of its terminals, as 0xRRGGBB.
struct Palette: Identifiable, Equatable {
    let id: String
    let name: String
    let isDark: Bool

    var background: UInt32 // terminals, cards
    var canvas: UInt32 // behind cards
    var chrome: UInt32 // sidebar, bars
    var raised: UInt32
    var border: UInt32
    var accent: UInt32
    var foreground: UInt32
    var muted: UInt32
    var dim: UInt32
    var selection: UInt32
    /// Hover and selection fills take the accent, not plain white or black.
    var washed = false

    /// The terminal's side of the theme. Dark themes keep Ghostty's own 16
    /// colors; light ones swap in a set that reads on a pale background.
    var terminalTheme: TerminalTheme {
        let look = TerminalConfiguration { b in
            b.withBackground(Self.hex(background))
            b.withForeground(Self.hex(foreground))
            b.withSelectionBackground(Self.hex(selection))
            b.withSelectionForeground(Self.hex(foreground))
            b.withCursorColor(Self.hex(foreground))
            if !isDark {
                for (index, color) in Self.lightANSI.enumerated() { b.withPalette(index, color: Self.hex(color)) }
            }
        }
        // The same in both system appearances: the theme decides, not the system.
        return TerminalTheme(light: look, dark: look)
    }

    private static func hex(_ value: UInt32) -> String { String(format: "#%06x", value) }

    private static let lightANSI: [UInt32] = [
        0x1F2328, 0xCF222E, 0x116329, 0x7D4E00, 0x0969DA, 0x8250DF, 0x1B7C83, 0x6E7781,
        0x57606A, 0xA40E26, 0x1A7F37, 0x953800, 0x218BFF, 0xA475F9, 0x3192AA, 0x8C959F,
    ]
}

extension Palette {
    /// Dark: Herdr's graphite, as the app first shipped.
    static let dark = Palette(
        id: "dark", name: "Dark", isDark: true,
        background: 0x131619, canvas: 0x0E1013, chrome: 0x111316, raised: 0x202225, border: 0x25282C,
        accent: 0x3B82F6, foreground: 0xE8E9EB, muted: 0xA9ADB3, dim: 0x8B8F95, selection: 0x264F78
    )

    static let light = tinted(id: "light", name: "Light", dark: false, hue: 220, tint: 0.12, accent: 0x2563EB)

    /// The plain pair, then a dark and a light theme around each color.
    static let all: [Palette] = [dark, light] + colors.flatMap { color in
        [true, false].map { dark in
            tinted(
                id: "\(color.name.lowercased())-\(dark ? "dark" : "light")",
                name: "\(color.name) \(dark ? "Dark" : "Light")",
                dark: dark, hue: color.hue, tint: color.tint
            )
        }
    }

    /// `tint`: how much of the hue the surfaces take; brown is orange, muted.
    private static let colors: [(name: String, hue: Double, tint: Double)] = [
        ("Blue", 215, 1), ("Purple", 268, 1), ("Orange", 24, 1), ("Red", 356, 1),
        ("Green", 140, 1), ("Brown", 30, 0.55), ("Yellow", 48, 1), ("Pink", 330, 1),
        ("Cyan", 188, 1),
    ]

    /// Every surface is the one hue at a fixed lightness, so the themes
    /// differ in color and not in contrast.
    private static func tinted(id: String, name: String, dark: Bool, hue: Double, tint: Double, accent: UInt32? = nil) -> Palette {
        func c(_ saturation: Double, _ lightness: Double) -> UInt32 { hsl(hue, saturation * tint, lightness) }
        return dark
            ? Palette(
                id: id, name: name, isDark: true,
                background: c(0.58, 0.115), canvas: c(0.62, 0.070), chrome: c(0.60, 0.092), raised: c(0.50, 0.190), border: c(0.45, 0.240),
                accent: accent ?? hsl(hue, 0.35 + 0.55 * tint, 0.64), foreground: c(0.45, 0.93), muted: c(0.30, 0.72), dim: c(0.26, 0.58),
                selection: c(0.60, 0.32), washed: accent == nil
            )
            : Palette(
                id: id, name: name, isDark: false,
                background: c(0.75, 0.972), canvas: c(0.55, 0.860), chrome: c(0.58, 0.915), raised: c(0.80, 0.990), border: c(0.42, 0.780),
                accent: accent ?? hsl(hue, 0.30 + 0.55 * tint, 0.42), foreground: c(0.50, 0.14), muted: c(0.32, 0.36), dim: c(0.24, 0.46),
                selection: c(0.80, 0.82), washed: accent == nil
            )
    }

    private static func hsl(_ hue: Double, _ saturation: Double, _ lightness: Double) -> UInt32 {
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let sector = hue / 60
        let x = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double) = switch Int(sector) % 6 {
        case 0: (chroma, x, 0)
        case 1: (x, chroma, 0)
        case 2: (0, chroma, x)
        case 3: (0, x, chroma)
        case 4: (x, 0, chroma)
        default: (chroma, 0, x)
        }
        let m = lightness - chroma / 2
        func byte(_ v: Double) -> UInt32 { UInt32(((v + m) * 255).rounded().clamped(0, 255)) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }
}

private extension Double {
    func clamped(_ low: Double, _ high: Double) -> Double { Swift.min(Swift.max(self, low), high) }
}

/// A palette as SwiftUI colors: what a window's views draw with.
struct ThemeColors {
    let palette: Palette

    var isDark: Bool { palette.isDark }
    var background: Color { Color(hex: palette.background) }
    var canvas: Color { Color(hex: palette.canvas) }
    var chrome: Color { Color(hex: palette.chrome) }
    var raised: Color { Color(hex: palette.raised) }
    var border: Color { Color(hex: palette.border) }
    var accent: Color { Color(hex: palette.accent) }
    var foreground: Color { Color(hex: palette.foreground) }
    var muted: Color { Color(hex: palette.muted) }
    var dim: Color { Color(hex: palette.dim) }
    var hover: Color { palette.washed ? accent.opacity(0.10) : (isDark ? Color.white : .black).opacity(0.05) }
    var selected: Color { palette.washed ? accent.opacity(0.20) : (isDark ? Color.white : .black).opacity(0.09) }
}

extension EnvironmentValues {
    /// The colors of the window a view is in.
    @Entry var theme = ThemeColors(palette: .dark)
}

extension Palette {
    /// The theme in small, for its entry in the Theme menu: a square of its
    /// sidebar and bars with a dot of its accent, so a pair that shares a color
    /// still tells dark from light.
    var swatch: NSImage {
        let fill = NSColor(Color(hex: chrome)), dot = NSColor(Color(hex: accent))
        return NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            let square = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5)
            fill.setFill()
            square.fill()
            // Half-strength grey edges the square on a light menu and a dark
            // one alike, whatever the theme's own lightness.
            NSColor(white: 0.5, alpha: 0.5).setStroke()
            square.stroke()
            dot.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 4, dy: 4)).fill()
            return true
        }
    }

    /// The Theme menu, in the View menu and under the palette button at the
    /// end of the window's title row. Its items go up the responder chain to the app
    /// delegate, which themes the key window and ticks its theme.
    @MainActor static func menu() -> NSMenu {
        let menu = NSMenu(title: "Theme")
        for (index, palette) in all.enumerated() {
            // The plain pair, then each color's pair, set apart.
            if index >= 2, index % 2 == 0 { menu.addItem(.separator()) }
            let item = menu.addItem(withTitle: palette.name, action: #selector(AppDelegate.selectTheme(_:)), keyEquivalent: "")
            item.representedObject = palette.id
            item.image = palette.swatch
        }
        return menu
    }

    static func named(_ id: String?) -> Palette? { all.first { $0.id == id } }

    /// A theme other than `palette`, dark if it is dark and light if it is
    /// light, picked at random: one no window has yet (`avoiding`, by id)
    /// while there is one.
    static func another<G: RandomNumberGenerator>(like palette: Palette, avoiding used: Set<String> = [],
                                                  using generator: inout G) -> Palette {
        let kin = all.filter { $0.isDark == palette.isDark && $0.id != palette.id }
        let unused = kin.filter { !used.contains($0.id) }
        return (unused.isEmpty ? kin : unused).randomElement(using: &generator) ?? palette
    }

    static func another(like palette: Palette, avoiding used: Set<String> = []) -> Palette {
        var generator = SystemRandomNumberGenerator()
        return another(like: palette, avoiding: used, using: &generator)
    }

    /// A libghostty app in this theme. Each window has its own, since a
    /// terminal takes its colors from its app.
    @MainActor func makeTerminalController() -> TerminalController {
        ConfigFiles.noting {
            TerminalController(theme: terminalTheme) { b in
                b.withFontFamily("JetBrains Mono")
                b.withFontSize(Theme.terminalFontSize)
                b.withWindowPaddingX(10)
                b.withWindowPaddingY(6)
                // A program writing the clipboard (OSC 52) asks first; one
                // reading it is refused (`confirmClipboard`).
                b.withCustom("clipboard-write", "ask")
                b.withCustom("clipboard-read", "ask")
            }
        }
    }
}

/// The config files libghostty writes for each window's controller, one per
/// theme it is given, in a temporary folder all copies of the app share. A
/// controller removes its own when it goes, which a quit never lets it do.
@MainActor
enum ConfigFiles {
    private static var directory: URL { TerminalController.managedConfigDirectory }
    /// Those this process had written for it.
    private static var own: Set<String> = []

    private static func names() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
    }

    /// Runs `work`, which makes or re-themes a controller, and counts the
    /// files that appear meanwhile as this process's.
    static func noting<T>(_ work: () -> T) -> T {
        let before = names()
        defer { own.formUnion(names().subtracting(before)) }
        return work()
    }

    /// At quit: removes this process's files, and no other's.
    static func removeOwn() {
        for name in own { try? FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
        own = []
    }

    /// At launch: removes what a crash or a force quit left, going by age so
    /// that another copy of the app running now keeps its files.
    static func removeStale(olderThan age: TimeInterval = 24 * 60 * 60) {
        for name in names() where name.hasPrefix("ghostty-config-") {
            let url = directory.appendingPathComponent(name)
            guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified.timeIntervalSinceNow < -age else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}
