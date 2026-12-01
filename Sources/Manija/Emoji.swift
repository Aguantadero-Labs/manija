import CoreText
import SwiftUI

/// Emoji that are pictures of things: nature, animals, food, vehicles, toys.
/// No smileys or people, no symbols, letters or flags.
enum Emoji {
    private static let ranges: [ClosedRange<UInt32>] = [
        0x1F300 ... 0x1F320, // weather, earth, moon, stars
        0x1F330 ... 0x1F37C, // plants, fruit, food, drink
        0x1F400 ... 0x1F42C, // animals
        0x1F680 ... 0x1F6A2, // vehicles
        0x1F950 ... 0x1F96F, // food
        0x1F980 ... 0x1F9AE, // animals
        0x1F9C0 ... 0x1F9CB, // food, drink
        0x1FA80 ... 0x1FA86, // toys
    ]

    /// Those of the ranges that draw as emoji on their own and are not a
    /// face ("moon with face", "lion face").
    static let pictures: [String] = ranges.joined()
        .compactMap(Unicode.Scalar.init)
        .filter { $0.properties.isEmojiPresentation && !($0.properties.name ?? "FACE").contains("FACE") }
        .map { String(Character($0)) }

    /// A random picture, one not in `used` while any is left.
    static func random(avoiding used: Set<String> = []) -> String {
        (pictures.filter { !used.contains($0) }.randomElement() ?? pictures.randomElement())!
    }
}

extension Emoji {
    /// Every emoji that is a single character, plus the country flags: what
    /// the picker offers. Skin tones and joined sequences (families,
    /// professions) are left out.
    static let all: [String] = {
        let blocks: [ClosedRange<UInt32>] = [0x1F300 ... 0x1FAFF, 0x1F000 ... 0x1F2FF, 0x203C ... 0x3299]
        let single = blocks.joined().compactMap { value -> String? in
            guard let scalar = Unicode.Scalar(value), scalar.properties.isEmoji,
                  !scalar.properties.isEmojiModifier, !(0x1F1E6 ... 0x1F1FF).contains(value),
                  // Hair styles: parts of joined sequences, not pictures.
                  !(0x1F9B0 ... 0x1F9B3).contains(value) else { return nil }
            // Those that draw as text on their own need the emoji selector.
            return scalar.properties.isEmojiPresentation ? String(scalar) : String(scalar) + "\u{FE0F}"
        }
        return single + flags.map(\.emoji)
    }()

    /// A flag is its region's two letters as regional indicators.
    private static let flags: [(emoji: String, name: String)] = {
        let font = CTFontCreateWithName("Apple Color Emoji" as CFString, 12, nil)
        return Locale.Region.isoRegions.compactMap { region in
            let code = region.identifier
            guard code.count == 2, code.allSatisfy({ $0.isASCII && $0.isUppercase }),
                  let name = Locale(identifier: "en_US").localizedString(forRegionCode: code) else { return nil }
            let emoji = String(String.UnicodeScalarView(code.unicodeScalars.compactMap { Unicode.Scalar(0x1F1A5 + $0.value) }))
            // A region with no flag (QO, EZ) draws as its two letters.
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: emoji, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            )
            guard CTLineGetGlyphCount(line) == 1 else { return nil }
            return (emoji, "flag \(name)".lowercased())
        }
    }()

    /// Unicode's name for an emoji, lowercased: what the search matches.
    static let names: [String: String] = {
        var names = Dictionary(uniqueKeysWithValues: flags.map { ($0.emoji, $0.name) })
        for emoji in all where names[emoji] == nil {
            names[emoji] = emoji.unicodeScalars.first?.properties.name?.lowercased() ?? ""
        }
        return names
    }()

    /// An emoji's name as a space's: "Hot Air Balloon".
    static func title(_ emoji: String) -> String {
        (names[emoji] ?? "").capitalized
    }

    /// Emoji picked by hand, most recent first.
    static var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: "recentEmoji") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(18)), forKey: "recentEmoji") }
    }

    static func noteUsed(_ emoji: String) {
        recent = [emoji] + recent.filter { $0 != emoji }
    }
}

/// Runs its action once the window it is in has the keyboard. A popover's
/// window gets it only after its content has appeared, and focus asked for
/// before that is dropped.
private struct WhenWindowIsKey: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context _: Context) -> Probe { Probe(action: action) }
    func updateNSView(_ view: Probe, context _: Context) { view.action = action }

    final class Probe: NSView {
        var action: () -> Void
        private var observer: NSObjectProtocol?

        init(action: @escaping () -> Void) {
            self.action = action
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.action() }
            }
        }
    }
}

/// The popover to choose a space's emoji from: a search field, then the
/// recently used emoji, then all of them.
struct EmojiGrid: View {
    let current: String
    let onPick: (String) -> Void
    @State private var query = ""
    @State private var hovered: String?
    @State private var recent = Emoji.recent
    @FocusState private var searching: Bool

    private static let cell: CGFloat = 32
    private static let gap: CGFloat = 4
    private static let perRow = 8
    private static let margin: CGFloat = 12
    private static let columns = Array(repeating: GridItem(.fixed(cell), spacing: gap), count: perRow)

    private var words: [String] {
        query.lowercased().split(separator: " ").map(String.init)
    }

    /// Matches for the search, recently used ones first.
    private var results: [String] {
        let matches = Emoji.all.filter { emoji in
            let name = Emoji.names[emoji] ?? ""
            return words.allSatisfy(name.contains)
        }
        let recentMatches = recent.filter(matches.contains)
        return recentMatches + matches.filter { !recentMatches.contains($0) }
    }

    private func pick(_ emoji: String) {
        Emoji.noteUsed(emoji)
        onPick(emoji)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("Search emoji", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($searching)
                    .onSubmit { if let first = results.first { pick(first) } }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
            .padding(Self.margin)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if !words.isEmpty {
                        if results.isEmpty {
                            Text("No emoji found")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        } else {
                            grid(results)
                        }
                    } else {
                        if !recent.isEmpty {
                            header("Recently Used")
                            grid(recent)
                            header("All").padding(.top, 6)
                        }
                        grid(Emoji.all)
                    }
                }
                .padding(Self.margin)
            }
            .scrollIndicators(.never)
        }
        .frame(
            width: CGFloat(Self.perRow) * Self.cell + CGFloat(Self.perRow - 1) * Self.gap + 2 * Self.margin,
            height: 340
        )
        .onAppear { DispatchQueue.main.async { searching = true } }
        .background(WhenWindowIsKey { searching = true })
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.leading, 2)
    }

    private func grid(_ emoji: [String]) -> some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Self.gap) {
            ForEach(emoji, id: \.self) { emoji in
                Text(emoji)
                    .font(.system(size: 20))
                    .frame(width: Self.cell, height: Self.cell)
                    .background(
                        emoji == hovered ? Color.primary.opacity(0.12) : emoji == current ? Color.accentColor.opacity(0.28) : .clear,
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { pick(emoji) }
                    .onHover { inside in
                        if inside { hovered = emoji } else if hovered == emoji { hovered = nil }
                    }
                    .help((Emoji.names[emoji] ?? "").capitalized)
            }
        }
    }
}
