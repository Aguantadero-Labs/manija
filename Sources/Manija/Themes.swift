import AppKit
import GhosttyKit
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

    /// How far apart two colors are to the eye: WCAG's contrast ratio, from
    /// 1 (the same) to 21 (black and white).
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            func channel(_ shift: UInt32) -> Double {
                let v = Double((hex >> shift) & 0xFF) / 255
                return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// The accent can hardly be told from the text, as in the black and
    /// white and the grey themes: what the accent alone would mark, such as
    /// a link or a matched letter, needs another mark too. Near the text's
    /// lightness and with next to no color: yellow on a dark theme is as
    /// light as its text, but yellow.
    var accentIsText: Bool {
        let channels = [accent >> 16 & 0xFF, accent >> 8 & 0xFF, accent & 0xFF]
        let colorful = (channels.max() ?? 0) - (channels.min() ?? 0) > 24
        return !colorful && Self.contrast(accent, foreground) < 1.6
    }

    /// The color that stands for this theme on `other`'s background: its
    /// accent, unless that hardly shows there (black on black), then
    /// whichever of its bars and its text shows best.
    func mark(on other: Palette) -> UInt32 {
        let ground = other.background
        if Self.contrast(accent, ground) >= 2 { return accent }
        return [accent, chrome, foreground].max { Self.contrast($0, ground) < Self.contrast($1, ground) } ?? accent
    }

    private static let lightANSI: [UInt32] = [
        0x1F2328, 0xCF222E, 0x116329, 0x7D4E00, 0x0969DA, 0x8250DF, 0x1B7C83, 0x6E7781,
        0x57606A, 0xA40E26, 0x1A7F37, 0x953800, 0x218BFF, 0xA475F9, 0x3192AA, 0x8C959F,
    ]
}

extension Palette {
    /// Dark: black and white, with a subtle grey for the bars and edges.
    static let dark = Palette(
        id: "dark", name: "Dark", isDark: true,
        background: 0x000000, canvas: 0x0A0A0A, chrome: 0x0D0D0D, raised: 0x1C1C1C, border: 0x2A2A2A,
        accent: 0xFFFFFF, foreground: 0xFFFFFF, muted: 0xA6A6A6, dim: 0x7A7A7A, selection: 0x333333
    )

    /// Light: white and black, the same way round.
    static let light = Palette(
        id: "light", name: "Light", isDark: false,
        background: 0xFFFFFF, canvas: 0xF0F0F0, chrome: 0xF5F5F5, raised: 0xFFFFFF, border: 0xDCDCDC,
        accent: 0x000000, foreground: 0x000000, muted: 0x4D4D4D, dim: 0x737373, selection: 0xD0D0D0
    )

    /// Grey: mid greys and nothing else, well off black and white, but for
    /// the light one's terminals, near-white as in the other light themes.
    static let greyDark = Palette(
        id: "grey-dark", name: "Grey Dark", isDark: true,
        background: 0x262626, canvas: 0x1E1E1E, chrome: 0x222222, raised: 0x363636, border: 0x404040,
        accent: 0xD4D4D4, foreground: 0xEEEEEE, muted: 0xB4B4B4, dim: 0x929292, selection: 0x525252
    )

    static let greyLight = Palette(
        id: "grey-light", name: "Grey Light", isDark: false,
        background: 0xF8F8F8, canvas: 0xCCCCCC, chrome: 0xD6D6D6, raised: 0xFFFFFF, border: 0xB3B3B3,
        accent: 0x2B2B2B, foreground: 0x121212, muted: 0x383838, dim: 0x525252, selection: 0xD0D0D0
    )

    /// The plain pair and the grey one, then a dark and a light theme around
    /// each color.
    static let all: [Palette] = [dark, light, greyDark, greyLight] + colors.flatMap { color in
        [true, false].map { dark in
            tinted(
                id: "\(color.name.lowercased())-\(dark ? "dark" : "light")",
                name: "\(color.name) \(dark ? "Dark" : "Light")",
                dark: dark, tone: (dark ? color.dark : color.light) ?? color.tone
            )
        }
    }

    /// A color as a theme takes it. `tint`: how much of the hue the surfaces
    /// take. `accent`: the accent's own saturation and lightness, where the
    /// usual ones would not tell it from a neighbor's.
    private struct Tone {
        var hue: Double
        var tint = 1.0
        var accent: (saturation: Double, lightness: Double)?
    }

    /// Brown is orange, muted, and ash the faint sage of ash grey (#B2BEB5).
    /// `dark` and `light`: where one of the pair differs from the color's
    /// own tone. On a dark surface red and pink, and orange and brown, came
    /// out alike: pink leans to magenta with a lighter accent, orange is
    /// brighter, brown duller. On a light one, red came out pink and green
    /// and cyan glaring: red is warmer and greyer, green and cyan greyer.
    private static let colors: [(name: String, tone: Tone, dark: Tone?, light: Tone?)] = [
        ("Ash", Tone(hue: 135, tint: 0.15), nil, nil),
        ("Blue", Tone(hue: 215), nil, nil),
        ("Purple", Tone(hue: 268), nil, nil),
        ("Orange", Tone(hue: 24), Tone(hue: 26, accent: (0.90, 0.58)), nil),
        ("Red", Tone(hue: 356), nil, Tone(hue: 4, tint: 0.75, accent: (0.75, 0.44))),
        ("Green", Tone(hue: 140), nil, Tone(hue: 135, tint: 0.60, accent: (0.60, 0.34))),
        ("Brown", Tone(hue: 30, tint: 0.55), Tone(hue: 28, tint: 0.40, accent: (0.42, 0.56)), nil),
        ("Yellow", Tone(hue: 48), nil, nil),
        ("Pink", Tone(hue: 330), Tone(hue: 318, accent: (0.90, 0.72)), nil),
        ("Cyan", Tone(hue: 188), nil, Tone(hue: 190, tint: 0.75, accent: (0.70, 0.36))),
    ]

    /// Every surface is the one hue at a fixed lightness, so the themes
    /// differ in color and not in contrast.
    private static func tinted(id: String, name: String, dark: Bool, tone: Tone) -> Palette {
        let (hue, tint) = (tone.hue, tone.tint)
        func c(_ saturation: Double, _ lightness: Double) -> UInt32 { hsl(hue, saturation * tint, lightness) }
        return dark
            ? Palette(
                id: id, name: name, isDark: true,
                background: c(0.58, 0.115), canvas: c(0.62, 0.070), chrome: c(0.60, 0.092), raised: c(0.50, 0.190), border: c(0.45, 0.240),
                accent: hsl(hue, tone.accent?.saturation ?? 0.35 + 0.55 * tint, tone.accent?.lightness ?? 0.64),
                foreground: c(0.45, 0.93), muted: c(0.30, 0.72), dim: c(0.26, 0.58),
                selection: c(0.60, 0.32), washed: true
            )
            : Palette(
                id: id, name: name, isDark: false,
                // Near-white where text is read, the color plain around it.
                background: c(0.75, 0.972), canvas: c(0.68, 0.830), chrome: c(0.72, 0.895), raised: c(0.80, 0.990), border: c(0.56, 0.740),
                accent: hsl(hue, tone.accent?.saturation ?? 0.42 + 0.48 * tint, tone.accent?.lightness ?? 0.41),
                foreground: c(0.55, 0.13), muted: c(0.40, 0.34), dim: c(0.32, 0.44),
                selection: c(0.90, 0.80), washed: true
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
    /// `Palette.accentIsText`.
    var accentIsText: Bool { palette.accentIsText }
    var hover: Color { palette.washed ? accent.opacity(0.10) : (isDark ? Color.white : .black).opacity(0.05) }
    var selected: Color { palette.washed ? accent.opacity(0.20) : (isDark ? Color.white : .black).opacity(0.09) }
}

extension EnvironmentValues {
    /// The colors of the window a view is in.
    @Entry var theme = ThemeColors(palette: .dark)
}

extension Palette {
    /// The theme in small, for its swatch in the Theme menu: a square of its
    /// sidebar and bars with a dot of its accent, so a pair that shares a color
    /// still tells dark from light.
    var swatch: NSImage {
        let fill = NSColor(Color(hex: chrome)), dot = NSColor(Color(hex: accent))
        return NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            let square = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            fill.setFill()
            square.fill()
            // Half-strength grey edges the square on a light menu and a dark
            // one alike, whatever the theme's own lightness.
            NSColor(white: 0.5, alpha: 0.5).setStroke()
            square.stroke()
            dot.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 6, dy: 6)).fill()
            return true
        }
    }

    @MainActor static func menu() -> NSMenu { ThemeMenu() }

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

    /// How much of what has scrolled off each terminal keeps, in bytes,
    /// its screen included. Ghostty's own is 10 MB, for every terminal
    /// that has filled it. What this saves was not measured (docs/gaps.md).
    static let scrollbackBytes = 4 << 20
    /// The most a terminal keeps of the pictures programs draw in it
    /// (Kitty's protocol), in bytes, for each of its two screens.
    /// Ghostty's own is 320 MB, which any program can fill.
    static let pictureBytes = 32 << 20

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
                b.withCustom("scrollback-limit", String(Self.scrollbackBytes))
                b.withCustom("image-storage-limit", String(Self.pictureBytes))
            }
        }
    }
}

/// The Theme menu, in the View menu and under the palette button at the end
/// of the window's title row: the dark themes in one row of swatches and the
/// light ones in another, and a line under them that names the theme under
/// the pointer, or the window's own. Its items go up the responder chain to
/// the app delegate, which themes the key window and ticks its theme.
@MainActor
final class ThemeMenu: NSMenu, NSMenuDelegate {
    private let name = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var rows: [NSMenu] = []

    init() {
        super.init(title: "Theme")
        for dark in [true, false] {
            let kind = dark ? "Dark" : "Light"
            addItem(.sectionHeader(title: kind))
            let row = NSMenu(title: kind)
            row.presentationStyle = .palette
            row.selectionMode = .selectOne
            row.delegate = self
            for palette in Palette.all where palette.isDark == dark {
                let item = row.addItem(withTitle: palette.name, action: #selector(AppDelegate.selectTheme(_:)), keyEquivalent: "")
                item.representedObject = palette.id
                item.image = palette.swatch
            }
            addItem(withTitle: kind, action: nil, keyEquivalent: "").submenu = row
            rows.append(row)
        }
        addItem(.separator())
        name.isEnabled = false
        addItem(name)
        delegate = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The window's theme, as validation ticked it when the menu opened.
    private var own = ""

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self else { return }
        rows.forEach { $0.update() }
        own = rows.flatMap(\.items).first { $0.state == .on }?.title ?? ""
        name.title = own
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        name.title = item?.representedObject is String ? item?.title ?? own : own
    }
}

/// A window's config for one terminal to take by itself: a terminal moved
/// in from another window belongs to that window's libghostty app, which
/// gives it its own colors (`TerminalSession.wear`).
@MainActor
enum TerminalLook {
    /// What a controller rendered, as a config libghostty can give a
    /// surface; the caller frees it. libghostty reads a config from a file
    /// only, so it is written out for the read and removed after it.
    static func config(_ contents: String) -> ghostty_config_t? {
        let url = TerminalController.managedConfigDirectory
            .appendingPathComponent("ghostty-config-\(UUID().uuidString).conf")
        guard (try? contents.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let config = ghostty_config_new() else { return nil }
        ghostty_config_load_file(config, url.path)
        ghostty_config_finalize(config)
        made += 1
        return config
    }

    /// How many configs have been made: what the tests count a pass by.
    private(set) static var made = 0

    /// The configs made in the pass under way, by their contents; nil
    /// outside one.
    private static var pass: [String: ghostty_config_t]?

    /// Runs `work`, a pass that gives several terminals their window's
    /// config. All the terminals of a window take the same one, and making
    /// it writes a file and has libghostty read it back, on the main
    /// thread: in a pass each config is made once, for the first terminal
    /// that takes it, and freed when the pass is over.
    static func sharing<T>(_ work: () -> T) -> T {
        // A pass inside another is part of it.
        guard pass == nil else { return work() }
        pass = [:]
        defer {
            for config in (pass ?? [:]).values { ghostty_config_free(config) }
            pass = nil
        }
        return work()
    }

    /// Hands `use` the config with these contents: the one the pass under
    /// way has made of them, else one made now, which is the pass's from
    /// then on or, outside a pass, freed once `use` returns. False when it
    /// could not be made.
    static func with(_ contents: String, _ use: (ghostty_config_t) -> Void) -> Bool {
        if let kept = pass?[contents] {
            use(kept)
            return true
        }
        guard let config = config(contents) else { return false }
        use(config)
        if pass != nil { pass?[contents] = config } else { ghostty_config_free(config) }
        return true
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
