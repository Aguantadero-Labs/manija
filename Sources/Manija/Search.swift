import AppKit

// The search behind ⌘P. Each kind of thing that can be found is a
// `SearchSource`. When the search opens, every source lists what it has, once,
// into a `SearchIndex`; from then on each query is matched against that
// index off the main thread. One search runs at a time: a new query cancels
// the one under way and waits for it to stop before it starts.

// MARK: - Matching

/// How well a query matches a text, and which of its characters it took.
struct FuzzyMatch: Equatable, Sendable {
    /// Higher is better; an empty query matches anything with 0.
    let score: Int
    /// The matched characters, as offsets into the text's `Character`s.
    let positions: [Int]
    /// Whether each word of the query began where a word of the text does.
    var startsWords = false
    /// Whether each word of the query is in the text as typed, its letters
    /// together; worked out for actions only (`SearchIndex.search`).
    var literal = false

    static let everything = FuzzyMatch(score: 0, positions: [])
}

/// Fuzzy matching: the query's characters, in order, anywhere in the text,
/// case and accents aside. A match counts for more where it starts a word
/// and where its characters run together; a gap between them counts against
/// it. Words of the query, split at spaces, must each match.
enum Fuzzy {
    /// A text made ready to be matched many times: each character folded to
    /// one number, and what it is worth to start a match there.
    struct Prepared: Sendable {
        let folded: [UInt32]
        let bonuses: [Int]

        init(_ text: String) {
            let characters = Array(text)
            folded = characters.map(Fuzzy.fold)
            bonuses = characters.indices.map { Fuzzy.bonus(at: $0, in: characters) }
        }
    }

    /// A query made ready: its words, each folded.
    struct Query: Sendable {
        let words: [[UInt32]]
        var isEmpty: Bool { words.isEmpty }

        init(_ text: String) {
            words = text.split(whereSeparator: \.isWhitespace).map { $0.map(Fuzzy.fold) }
        }
    }

    private static let base = 16
    private static let consecutive = 6
    private static let gapStart = 3
    private static let gapExtend = 1
    /// The start of the text, or of a word after a space.
    private static let boundary = 10
    /// After a separator such as / - _ . :
    private static let separator = 9
    /// An uppercase letter after a lowercase one, as in camelCase.
    private static let camel = 7
    private static let digits = 4
    private static let none = Int.min / 4

    static func match(_ query: String, in text: String) -> FuzzyMatch? {
        match(Query(query), in: Prepared(text))
    }

    static func match(_ query: Query, in text: Prepared) -> FuzzyMatch? {
        match(query, in: [text])
    }

    /// The query against a title and the other names it goes by: each word
    /// may match any of them, the title first when they match as well.
    /// Only letters of the title are marked, as only it is shown.
    static func match(_ query: Query, in texts: [Prepared]) -> FuzzyMatch? {
        guard !query.isEmpty else { return .everything }
        var score = 0
        var positions: [Int] = []
        var startsWords = true
        for word in query.words {
            var best: FuzzyMatch?
            var inTitle = false
            var starts = false
            for (index, text) in texts.enumerated() {
                guard let found = match(word, in: text), found.score > best?.score ?? Int.min else { continue }
                (best, inTitle) = (found, index == 0)
                starts = found.positions.first.map { text.bonuses[$0] > 0 } ?? false
            }
            guard let best else { return nil }
            score += best.score
            startsWords = startsWords && starts
            if inTitle { positions += best.positions }
        }
        if query.words.count > 1 { positions = Array(Set(positions)).sorted() }
        return FuzzyMatch(score: score, positions: positions, startsWords: startsWords)
    }

    /// Whether each word of the query is in one of the texts as it is, its
    /// letters together.
    static func contains(_ query: Query, in texts: [Prepared]) -> Bool {
        query.words.allSatisfy { word in
            texts.contains { text in
                let chars = text.folded
                guard word.count <= chars.count else { return false }
                return (0 ... chars.count - word.count).contains { start in
                    word.indices.allSatisfy { chars[start + $0] == word[$0] }
                }
            }
        }
    }

    /// A character as it is compared: lowercase, without accents, as the
    /// first scalar of what that leaves.
    fileprivate static func fold(_ character: Character) -> UInt32 {
        if character.isASCII, let ascii = character.asciiValue {
            // The common case, without Foundation.
            return UInt32(ascii >= 65 && ascii <= 90 ? ascii + 32 : ascii)
        }
        let folded = String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return folded.unicodeScalars.first?.value ?? 0
    }

    fileprivate static func bonus(at index: Int, in text: [Character]) -> Int {
        guard index > 0 else { return boundary }
        let previous = text[index - 1], current = text[index]
        if previous.isWhitespace { return boundary }
        if !previous.isLetter, !previous.isNumber { return separator }
        if previous.isLowercase, current.isUppercase { return camel }
        if !previous.isNumber, current.isNumber { return digits }
        return 0
    }

    /// The best way for one word to match, scored by dynamic programming:
    /// `best[i * n + j]` is the best score with the word's `i`th character
    /// taken at the text's `j`th, and `from[i * n + j]` where its `i - 1`th was.
    private static func match(_ word: [UInt32], in text: Prepared) -> FuzzyMatch? {
        let chars = text.folded, bonuses = text.bonuses
        let m = word.count, n = chars.count
        guard m > 0, m <= n else { return m == 0 ? .everything : nil }
        // Most texts do not match at all: a plain look first.
        var found = 0
        for character in chars where character == word[found] {
            found += 1
            if found == m { break }
        }
        guard found == m else { return nil }

        var best = [Int](repeating: none, count: m * n)
        var from = [Int](repeating: -1, count: m * n)
        for i in 0 ..< m {
            let row = i * n, above = (i - 1) * n
            // The best earlier match of the previous character that leaves
            // a gap before `j`, less what the gap costs.
            var gap = none, gapFrom = -1
            for j in i ..< n {
                if i > 0, j >= 2, best[above + j - 2] > none {
                    let open = best[above + j - 2] - gapStart
                    let extend = gap - gapExtend
                    if open >= extend { (gap, gapFrom) = (open, j - 2) } else { gap = extend }
                }
                guard chars[j] == word[i] else { continue }
                if i == 0 {
                    // Where the word starts weighs the most.
                    best[j] = base + 2 * bonuses[j]
                    continue
                }
                var score = none, source = -1
                if best[above + j - 1] > none { (score, source) = (best[above + j - 1] + consecutive, j - 1) }
                if gapFrom >= 0, gap > score { (score, source) = (gap, gapFrom) }
                guard source >= 0 else { continue }
                best[row + j] = score + base + bonuses[j]
                from[row + j] = source
            }
        }
        let last = (m - 1) * n
        var end = -1
        for j in 0 ..< n where best[last + j] > none && (end < 0 || best[last + j] > best[last + end]) { end = j }
        guard end >= 0 else { return nil }
        var positions = [Int](repeating: 0, count: m)
        var j = end
        for i in stride(from: m - 1, through: 0, by: -1) {
            positions[i] = j
            if i > 0 { j = from[i * n + j] }
        }
        return FuzzyMatch(score: best[last + end], positions: positions)
    }
}

// MARK: - Results

/// The window a result is in, as the search shows it.
struct SearchWindow: Equatable, Sendable {
    let id: UUID
    /// What it goes by in the Window menu.
    let title: String
    /// Its theme's accent, to tell windows apart at a glance: as it shows
    /// on the search's window (`Palette.mark`).
    let accent: UInt32
    /// The window the search was opened in: its results come first.
    let isCurrent: Bool
}


/// One thing found.
struct SearchResult: Identifiable, Sendable {
    /// What it shows on its left.
    enum Icon: Sendable {
        case none
        case emoji(String)
        case symbol(String)
        case agent(Agent, AgentStatus?)
        /// A window, in its theme's accent: it needs no window named on its right.
        case window(UInt32)
        /// A theme, as the Theme menu shows it: its bars with a dot of its accent.
        case swatch(fill: UInt32, dot: UInt32)
    }

    /// Whether it goes somewhere, or does something.
    enum Kind: Sendable {
        /// A window, space, terminal or agent: opening it goes there.
        case place
        /// Something done to the window the search is open in, such as
        /// switching its theme. Actions come after every place, and only
        /// for a query that matches where their words start: an empty
        /// query, or a letter inside a word, lists none. Those with the
        /// query in them as typed come before those it is spread over.
        case action
    }

    /// Unique among every source's results.
    let id: String
    /// What it goes to. Results that go to the same thing are one: where
    /// several match, the one of highest `precedence` is shown.
    let target: String
    let precedence: Int
    let kind: Kind
    let icon: Icon
    /// What is shown, and what the query is matched against first.
    let title: String
    /// Other names it is found by, which are not shown.
    let aliases: [String]
    let window: SearchWindow
    /// The keys that do the same, shown on its right, as the menus show them.
    let shortcut: String?
    /// Where it comes, among results that match equally well: the order
    /// things are in on screen, compared element by element.
    let position: [Int]
    var match = FuzzyMatch.everything
    /// Goes to it: its window to the front, and it shown there.
    let open: @MainActor @Sendable () -> Void

    init(
        id: String, target: String? = nil, precedence: Int = 0, kind: Kind = .place, icon: Icon = .none,
        title: String, aliases: [String] = [],
        window: SearchWindow, shortcut: String? = nil, position: [Int], match: FuzzyMatch = .everything, open: @escaping @MainActor @Sendable () -> Void
    ) {
        self.id = id
        self.target = target ?? id
        self.precedence = precedence
        self.kind = kind
        self.icon = icon
        self.title = title
        self.aliases = aliases
        self.window = window
        self.shortcut = shortcut
        self.position = position
        self.match = match
        self.open = open
    }

    /// Places before actions; the current window's first; among actions,
    /// those with the query in them as typed before those it is spread
    /// over; then the best matches, then the order they are in on screen.
    static func ordered(_ results: [SearchResult]) -> [SearchResult] {
        results.sorted(by: precedes)
    }

    static func precedes(_ a: SearchResult, _ b: SearchResult) -> Bool {
        if a.kind != b.kind { return a.kind == .place }
        if a.window.isCurrent != b.window.isCurrent { return a.window.isCurrent }
        if a.kind == .action, a.match.literal != b.match.literal { return a.match.literal }
        if a.match.score != b.match.score { return a.match.score > b.match.score }
        return a.position.lexicographicallyPrecedes(b.position)
    }

    /// Whether it is a window itself, which needs no window named beside it.
    var isWindow: Bool {
        if case .window = icon { true } else { false }
    }

    /// Of two results that go to the same thing, whether this one is shown.
    func outranks(_ other: SearchResult) -> Bool {
        precedence != other.precedence ? precedence > other.precedence : match.score > other.match.score
    }
}

/// Everything the search can find, listed when it opens and made ready to
/// be matched: what each query is run against.
struct SearchIndex: Sendable {
    private let items: [SearchResult]
    /// Each item's title, then its aliases.
    private let prepared: [[Fuzzy.Prepared]]

    init(_ items: [SearchResult]) {
        self.items = items
        prepared = items.map { ([$0.title] + $0.aliases).map(Fuzzy.Prepared.init) }
    }

    var count: Int { items.count }

    /// What matches `query`, one result per thing it goes to, in order and
    /// at most `limit` places of it with every action after them, with the
    /// index of every item that matched.
    /// `among`: the only items that can match, when they are known (those of
    /// a query this one extends). Off the main thread; nil once its task is
    /// cancelled.
    @concurrent
    func search(_ query: String, among: [Int]? = nil, limit: Int) async -> (results: [SearchResult], matched: [Int])? {
        let query = Fuzzy.Query(query)
        var found: [SearchResult] = []
        /// Where in `found` the result for each target is.
        var shown: [String: Int] = [:]
        var matched: [Int] = []
        for (step, index) in (among ?? Array(items.indices)).enumerated() {
            if step % 64 == 0, Task.isCancelled { return nil }
            guard let match = Fuzzy.match(query, in: prepared[index]) else { continue }
            // Every match is kept for narrowing, actions too: one hidden now
            // may show once the query reaches a word's start.
            matched.append(index)
            if items[index].kind == .action, query.isEmpty || !match.startsWords { continue }
            var result = items[index]
            result.match = match
            if result.kind == .action { result.match.literal = Fuzzy.contains(query, in: prepared[index]) }
            if let other = shown[result.target] {
                if result.outranks(found[other]) { found[other] = result }
            } else {
                shown[result.target] = found.count
                found.append(result)
            }
        }
        guard !Task.isCancelled else { return nil }
        found.sort(by: SearchResult.precedes)
        // The limit is for places: the actions, after them and a few dozen
        // at most, are never pushed out by many places that match.
        let places = found.prefix { $0.kind == .place }
        return (Array(places.prefix(limit)) + found[places.endIndex...], matched)
    }
}

/// What a search is run for: the app's windows, and the one it was opened in.
struct SearchContext: Sendable {
    let app: AppStore
    let window: WindowState.ID

    /// Every window, with how the search shows it.
    @MainActor var windows: [(state: WindowState, shown: SearchWindow, index: Int)] {
        // Each window's accent as it shows on this window's background: a
        // light window's black accent on a dark one is its bars instead.
        let here = app.windows.first { $0.id == window }?.palette
        return app.windows.enumerated().map { index, state in
            let shown = SearchWindow(
                id: state.id, title: state.listedTitle, accent: here.map(state.palette.mark(on:)) ?? state.palette.accent,
                isCurrent: state.id == window
            )
            return (state, shown, index)
        }
    }

    /// Every terminal of every window, with where it is and whether its tab
    /// is split.
    @MainActor var terminals: [(window: SearchWindow, windowIndex: Int, space: Space, spaceIndex: Int, terminal: TerminalSession, index: Int, split: Bool)] {
        windows.flatMap { window in
            window.state.spaces.enumerated().flatMap { spaceIndex, space in
                space.tabs.flatMap { tab in tab.terminals.map { ($0, tab.panes.count > 1) } }
                    .enumerated().map { (window.shown, window.index, space, spaceIndex, $1.0, $0, $1.1) }
            }
        }
    }
}

/// Somewhere the search looks: it lists what it has once, when the search
/// opens, and the search matches the query against their titles. No source
/// reads an agent's sessions (its conversations on disk) or a terminal's
/// screen: only what the app already shows (docs/gaps.md, Decisions).
protocol SearchSource: Sendable {
    func items(in context: SearchContext) async -> [SearchResult]
}

enum SearchSources {
    static let all: [any SearchSource] = [
        WindowSearch(), SpaceSearch(), TerminalSearch(), AgentSearch(), AppActionSearch(), ThemeSearch(),
    ]
}

/// The other windows, by the name they go by in the Window menu. The one
/// the search is open in is never among them: it is where the person is.
struct WindowSearch: SearchSource {
    @MainActor func items(in context: SearchContext) async -> [SearchResult] {
        context.windows.filter { !$0.shown.isCurrent }.map { window in
            let (app, windowID) = (context.app, window.state.id)
            return SearchResult(
                id: "window:\(windowID)",
                icon: .window(window.shown.accent),
                title: window.shown.title,
                window: window.shown,
                // Before its spaces.
                position: [window.index, -1],
                open: { app.reveal(window: windowID) }
            )
        }
    }
}

/// The spaces of every window, by name.
struct SpaceSearch: SearchSource {
    @MainActor func items(in context: SearchContext) async -> [SearchResult] {
        context.windows.flatMap { window in
            window.state.spaces.enumerated().map { index, space in
                let (app, windowID, spaceID) = (context.app, window.state.id, space.id)
                return SearchResult(
                    id: "space:\(space.id)",
                    icon: .emoji(space.emoji),
                    title: space.name,
                    window: window.shown,
                    position: [window.index, index, -1],
                    open: { app.reveal(window: windowID, space: spaceID) }
                )
            }
        }
    }
}

/// The terminals of every window, by title.
struct TerminalSearch: SearchSource {
    @MainActor func items(in context: SearchContext) async -> [SearchResult] {
        context.terminals.map { place in
            let (app, windowID, spaceID, terminalID) = (context.app, place.window.id, place.space.id, place.terminal.id)
            return SearchResult(
                id: "terminal:\(terminalID)",
                // As the sidebar draws it: alone in its tab, or one of a split.
                icon: .symbol(place.split ? "square.grid.2x2" : "terminal"),
                title: place.terminal.tabTitle,
                window: place.window,
                position: [place.windowIndex, place.spaceIndex, place.index],
                open: { app.reveal(window: windowID, space: spaceID, terminal: terminalID) }
            )
        }
    }
}

/// The agents of every window: by their terminal's title, which is what
/// the agent says it is doing, and by the agent's name. An agent goes to its
/// terminal, and is shown in that terminal's place when both match.
struct AgentSearch: SearchSource {
    @MainActor func items(in context: SearchContext) async -> [SearchResult] {
        context.terminals.compactMap { place in
            guard let agent = place.terminal.agent else { return nil }
            let (app, windowID, spaceID, terminalID) = (context.app, place.window.id, place.space.id, place.terminal.id)
            return SearchResult(
                id: "agent:\(terminalID)",
                target: "terminal:\(terminalID)",
                precedence: 1,
                icon: .agent(agent, place.terminal.agentStatus),
                title: place.terminal.tabTitle,
                aliases: [agent.name],
                window: place.window,
                position: [place.windowIndex, place.spaceIndex, place.index],
                open: { app.reveal(window: windowID, space: spaceID, terminal: terminalID) }
            )
        }
    }
}

/// What the File menu does to the window the search is open in: a new
/// window, space or terminal, and the splits that place can still take.
/// Each is sent as the menu sends it, to the app delegate, which acts on
/// the key window: the one the search is in.
struct AppActionSearch: SearchSource {
    @MainActor func items(in context: SearchContext) async -> [SearchResult] {
        guard let current = context.windows.first(where: { $0.shown.isCurrent }) else { return [] }
        let tab = current.state.activeSpace?.activeTab
        let actions: [(id: String, symbol: String, title: String, aliases: [String], shortcut: String, action: Selector, shown: Bool)] = [
            ("new-window", "macwindow.badge.plus", "New Window", [], "⇧⌘N", #selector(AppDelegate.newWindow), true),
            ("new-space", "plus.square.on.square", "New Space", [], "⌘N", #selector(AppDelegate.newSpace), true),
            ("new-terminal", "plus.rectangle", "New Terminal", ["New Tab"], "⌘T", #selector(AppDelegate.newTab), true),
            ("split-right", "rectangle.split.2x1", "Split Right", [], "⌘D", #selector(AppDelegate.splitRight),
             tab?.canSplit(.horizontal) ?? false),
            ("split-down", "rectangle.split.1x2", "Split Down", [], "⇧⌘D", #selector(AppDelegate.splitDown),
             tab?.canSplit(.vertical) ?? false),
        ]
        return actions.enumerated().filter(\.element.shown).map { index, action in
            let selector = action.action
            return SearchResult(
                id: "action:\(action.id)",
                kind: .action,
                icon: .symbol(action.symbol),
                title: action.title,
                aliases: action.aliases,
                window: current.shown,
                shortcut: action.shortcut,
                position: [0, index],
                open: { NSApp.sendAction(selector, to: nil, from: nil) }
            )
        }
    }
}

/// The themes, as actions on the window the search is open in: "Switch
/// Theme: Blue Dark", found by its name, its color or the words before it.
struct ThemeSearch: SearchSource {
    @MainActor func items(in context: SearchContext) async -> [SearchResult] {
        guard let current = context.windows.first(where: { $0.shown.isCurrent }) else { return [] }
        let (app, windowID) = (context.app, current.state.id)
        return Palette.all.enumerated().map { index, palette in
            let id = palette.id
            return SearchResult(
                id: "theme:\(id)",
                kind: .action,
                icon: .swatch(fill: palette.chrome, dot: palette.accent),
                title: "Switch Theme: \(palette.name)",
                // Grey by its other spelling.
                aliases: palette.name.contains("Grey") ? [palette.name.replacingOccurrences(of: "Grey", with: "Gray")] : [],
                window: current.shown,
                // After the app's actions, where they match as well.
                position: [1, index],
                open: {
                    guard let palette = Palette.named(id) else { return }
                    app.windows.first { $0.id == windowID }?.palette = palette
                }
            )
        }
    }
}

// MARK: - The search in a window

/// The search as it is open in one window: the query, what it found, and
/// which result is picked.
@MainActor
@Observable
final class SearchModel {
    let context: SearchContext
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            pickedByHand = false
            run()
        }
    }
    private(set) var results: [SearchResult] = []
    /// The result Return opens. Kept across new results while it is among them.
    var selectedID: SearchResult.ID?
    /// The result to bring into view: the pick, once moved with the keys.
    private(set) var scrollTarget: SearchResult.ID?
    /// Whether what the sources have has been listed yet.
    private(set) var isReady = false

    /// No more results are listed than this.
    static let limit = 100

    @ObservationIgnored private var index: SearchIndex?
    /// The one search under way, listing or matching.
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The last query matched, and which items matched it: a query that
    /// extends it can only match among those.
    @ObservationIgnored private var last: (query: String, matched: [Int])?
    /// Whether the pick was moved with the keys since the query last changed.
    @ObservationIgnored private var pickedByHand = false
    /// Closes the search; set by the window that shows it.
    @ObservationIgnored var onClose: (() -> Void)?

    init(context: SearchContext, sources: [any SearchSource] = SearchSources.all) {
        self.context = context
        task = Task { [weak self] in
            var items: [SearchResult] = []
            for source in sources {
                items += await source.items(in: context)
            }
            let index = await Self.prepare(items)
            guard let self, !Task.isCancelled else { return }
            self.index = index
            self.isReady = true
            await self.match()
        }
    }

    /// Off the main thread: every title is folded once, here.
    @concurrent
    nonisolated private static func prepare(_ items: [SearchResult]) async -> SearchIndex {
        SearchIndex(items)
    }

    var selected: SearchResult? { results.first { $0.id == selectedID } }

    /// Moves the pick up or down the list, stopping at its ends.
    func move(_ offset: Int) {
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == selectedID } ?? (offset > 0 ? -1 : results.count)
        pickedByHand = true
        selectedID = results[min(max(index + offset, 0), results.count - 1)].id
        scrollTarget = selectedID
    }

    /// Goes to a result, or to the one picked, and closes the search.
    func open(_ result: SearchResult? = nil) {
        guard let result = result ?? selected else { return }
        // A place takes the keyboard where it goes; an action leaves it here.
        close(refocus: result.kind == .action)
        result.open()
    }

    /// `refocus`: the terminal it was opened over gets the keyboard back.
    func close(refocus: Bool = true) {
        task?.cancel()
        task = nil
        onClose?()
        if refocus { context.app.windows.first { $0.id == context.window }?.activeSpace?.activeTerminal?.state.requestFocus() }
    }

    /// Matches the query, once the one before has stopped: only one search
    /// runs at a time, and those typed over before they start never do.
    private func run() {
        // Still listing: that ends by matching whatever the query is then.
        guard index != nil else { return }
        let previous = task
        previous?.cancel()
        task = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            await self?.match()
        }
    }

    private func match() async {
        guard let index else { return }
        let query = query
        let among = last.flatMap { query.hasPrefix($0.query) ? $0.matched : nil }
        guard let found = await index.search(query, among: among, limit: Self.limit),
              !Task.isCancelled, query == self.query
        else { return }
        last = (query, found.matched)
        results = found.results
        // The pick follows the best result until it is moved by hand; then
        // it stays on what it was on while that is listed.
        if !pickedByHand || !results.contains(where: { $0.id == selectedID }) { selectedID = results.first?.id }
    }

    /// Waits for the search under way; for the tests.
    func settle() async {
        while let task {
            await task.value
            if task == self.task { return }
        }
    }
}
