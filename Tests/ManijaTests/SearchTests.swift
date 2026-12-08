import Foundation
@testable import Manija
import Testing

@Suite struct FuzzyMatching {
    @Test func lettersInOrderAnywhere() {
        #expect(Fuzzy.match("mnj", in: "Manija")?.positions == [0, 2, 4])
        #expect(Fuzzy.match("jm", in: "Manija") == nil)
        #expect(Fuzzy.match("x", in: "Manija") == nil)
        #expect(Fuzzy.match("manijas", in: "Manija") == nil)
    }

    @Test func emptyQueryMatchesEverything() {
        #expect(Fuzzy.match("", in: "Anything") == .everything)
        #expect(Fuzzy.match("   ", in: "") == .everything)
    }

    @Test func caseAndAccentsAside() {
        #expect(Fuzzy.match("CAMION", in: "camión")?.positions == [0, 1, 2, 3, 4, 5])
        #expect(Fuzzy.match("camión", in: "CAMION") != nil)
        #expect(Fuzzy.match("n", in: "Año") != nil)
    }

    /// Starting words and running together count for more than a gap.
    @Test func wordStartsAndRunsWin() throws {
        let words = try #require(Fuzzy.match("fb", in: "foo bar"))
        let inside = try #require(Fuzzy.match("fb", in: "fabric"))
        #expect(words.score > inside.score)

        let run = try #require(Fuzzy.match("bar", in: "xbar"))
        let spread = try #require(Fuzzy.match("bar", in: "xbxaxr"))
        #expect(run.score > spread.score)

        // The best place is taken, not the first: the s that starts a word.
        #expect(Fuzzy.match("sp", in: "these spaces")?.positions == [6, 7])
        #expect(Fuzzy.match("gc", in: "git checkout")?.positions == [0, 4])
        #expect(Fuzzy.match("ad", in: "AgentDetails")?.positions == [0, 5])
    }

    /// Each word of the query must match; the letters of all are marked.
    @Test func wordsMatchEach() {
        #expect(Fuzzy.match("bar foo", in: "foo bar")?.positions == [0, 1, 2, 4, 5, 6])
        #expect(Fuzzy.match("foo baz", in: "foo bar") == nil)
    }
}

@Suite struct SearchOrdering {
    /// This window's results first, then the best matches, then the order on screen.
    @Test func currentWindowFirst() {
        let found = [
            result("other good", current: false, score: 90, position: [0, 0]),
            result("here poor", current: true, score: 10, position: [1, 1]),
            result("here good", current: true, score: 50, position: [1, 2]),
            result("here tie b", current: true, score: 10, position: [1, 0, 3]),
            result("other poor", current: false, score: 5, position: [0, 1]),
        ]
        #expect(SearchResult.ordered(found).map(\.title) == ["here good", "here tie b", "here poor", "other good", "other poor"])
    }

    /// With nothing typed, the order is the sidebar's: each space, then its terminals.
    @Test func emptyQueryIsTheSidebarOrder() {
        let found = [
            result("t2", position: [0, 1, 0]), result("s1", position: [0, 0, -1]),
            result("t1", position: [0, 0, 0]), result("s2", position: [0, 1, -1]),
        ]
        #expect(SearchResult.ordered(found).map(\.title) == ["s1", "t1", "s2", "t2"])
    }

    /// A query that extends the last one, matched among what that one
    /// matched, finds what a search of everything finds.
    @Test func narrowingFindsTheSame() async throws {
        let titles = ["Logs", "Build", "Blog", "Bootstrap log", "glob", "lgtm", "Billing"]
        let index = SearchIndex(titles.enumerated().map { result($0.element, position: [$0.offset]) })
        let first = try #require(await index.search("l", limit: 100))
        #expect(first.matched.count == 7)
        let narrowed = try #require(await index.search("lg", among: first.matched, limit: 100))
        let fresh = try #require(await index.search("lg", limit: 100))
        #expect(narrowed.results.map(\.title) == fresh.results.map(\.title))
        #expect(narrowed.matched.sorted() == fresh.matched.sorted())
        #expect(Set(fresh.results.map(\.title)) == ["lgtm", "Logs", "Blog", "Bootstrap log", "Billing"])
        #expect(fresh.results.first?.title == "lgtm")
        #expect(fresh.results.first { $0.title == "Logs" }?.match.positions == [0, 2])
    }

    /// A word may match an alias, which is not shown, so marks nothing.
    @Test func aliasesAreFoundButNotMarked() throws {
        let texts = ["Fix login", "Claude Code"].map(Fuzzy.Prepared.init)
        #expect(Fuzzy.match(Fuzzy.Query("claude"), in: texts)?.positions == [])
        #expect(Fuzzy.match(Fuzzy.Query("claude fix"), in: texts)?.positions == [0, 1, 2])
        #expect(Fuzzy.match(Fuzzy.Query("codex"), in: texts) == nil)
    }

    /// An agent and the terminal it runs in go to the same place: when both
    /// match, the agent is shown, once.
    @Test func anAgentStandsForItsTerminal() async throws {
        let window = SearchWindow(id: UUID(), title: "W", accent: 0, isCurrent: true)
        let index = SearchIndex([
            SearchResult(id: "terminal:1", title: "Fix login", window: window, position: [0, 0, 0], open: {}),
            SearchResult(id: "terminal:2", title: "logs", window: window, position: [0, 0, 1], open: {}),
            SearchResult(
                id: "agent:1", target: "terminal:1", precedence: 1, title: "Fix login", aliases: ["Claude Code"],
                window: window, position: [0, 0, 0], open: {}
            ),
        ])
        func ids(_ query: String) async throws -> [String] {
            try #require(await index.search(query, limit: 100)).results.map(\.id)
        }
        #expect(try await ids("") == ["agent:1", "terminal:2"])
        #expect(try await ids("fix") == ["agent:1"])
        #expect(try await ids("claude") == ["agent:1"])
        #expect(Set(try await ids("lo")) == ["agent:1", "terminal:2"])
    }

    /// An action comes after every place, even one in another window, and
    /// shows only for a query that starts its words.
    @Test func actionsComeLastAndOnlyAtWordStarts() async throws {
        let here = SearchWindow(id: UUID(), title: "W", accent: 0, isCurrent: true)
        let there = SearchWindow(id: UUID(), title: "O", accent: 0, isCurrent: false)
        let index = SearchIndex([
            SearchResult(id: "action", kind: .action, title: "Switch Theme: Blue Dark", window: here, position: [0], open: {}),
            SearchResult(id: "space", title: "Blueprints", window: there, position: [1], open: {}),
        ])
        func ids(_ query: String) async throws -> [String] {
            try #require(await index.search(query, limit: 100)).results.map(\.id)
        }
        #expect(try await ids("") == ["space"])
        #expect(try await ids("blue") == ["space", "action"])
        #expect(try await ids("lue") == ["space"])
        #expect(try await ids("theme") == ["action"])
        #expect(try await ids("switch d") == ["action"])
        #expect(try await ids("switch ark") == [])
    }

    /// Among actions, one with the query in it as typed comes first, even
    /// where one it is spread over scores better.
    @Test func actionsWithTheQueryAsTypedFirst() async throws {
        let here = SearchWindow(id: UUID(), title: "W", accent: 0, isCurrent: true)
        let index = SearchIndex([
            SearchResult(id: "spread", kind: .action, title: "Pink Light", window: here, position: [0], open: {}),
            SearchResult(id: "typed", kind: .action, title: "Purple Dark", window: here, position: [1], open: {}),
            SearchResult(id: "place", title: "plans", window: here, position: [2], open: {}),
        ])
        let found = try #require(await index.search("pl", limit: 100)).results
        #expect(found.map(\.id) == ["place", "typed", "spread"])
        #expect(found[2].match.score > found[1].match.score)
    }

    @Test func atMostTheLimit() async throws {
        let index = SearchIndex((0 ..< 500).map { result("item \($0)", position: [$0]) })
        let found = try #require(await index.search("item", limit: 100))
        #expect(found.results.count == 100)
        #expect(found.matched.count == 500)
        #expect(found.results.first?.title == "item 0")
    }

    /// The limit is for places: many that match do not push the actions out.
    @Test func actionsPastTheLimit() async throws {
        let here = SearchWindow(id: UUID(), title: "W", accent: 0, isCurrent: true)
        let index = SearchIndex((0 ..< 200).map { result("new thing \($0)", position: [$0]) } + [
            SearchResult(id: "action", kind: .action, title: "New Terminal", window: here, position: [0], open: {}),
        ])
        let found = try #require(await index.search("new", limit: 100)).results
        #expect(found.count == 101)
        #expect(found.last?.id == "action")
    }
}

@MainActor
@Suite struct SearchModelTests {
    /// Two windows: the second named, the first with two spaces.
    private func app() -> (AppStore, WindowState, WindowState) {
        let app = AppStore()
        let first = app.newWindow()
        first.activeSpace?.name = "Backend"
        first.newSpace()
        first.activeSpace?.name = "Frontend"
        let second = app.newWindow()
        second.rename("Side project")
        second.activeSpace?.name = "Bakery"
        return (app, first, second)
    }

    @Test func spacesOfEveryWindowByName() async {
        let (app, first, second) = app()
        let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [SpaceSearch()])
        search.query = "bak"
        await search.settle()
        #expect(search.results.map(\.title) == ["Backend", "Bakery"])
        #expect(search.results.map(\.window.isCurrent) == [true, false])
        #expect(search.results[1].window.title == "Side project")
        #expect(search.results.allSatisfy { if case .emoji = $0.icon { true } else { false } })
        #expect(search.selectedID == search.results.first?.id)

        // Seen from the other window, its own space comes first.
        let other = SearchModel(context: SearchContext(app: app, window: second.id), sources: [SpaceSearch()])
        other.query = "bak"
        await other.settle()
        #expect(other.results.map(\.title) == ["Bakery", "Backend"])
    }

    @Test func terminalsByTitle() async {
        let (app, first, _) = app()
        let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [TerminalSearch()])
        await search.settle()
        // A new terminal is "Terminal" until its program titles it: one per space.
        #expect(search.isReady)
        #expect(search.results.count == 3)
        #expect(search.results.allSatisfy { $0.title == "Terminal" })
        #expect(search.results.map(\.window.isCurrent) == [true, true, false])
        #expect(search.results.map(\.symbol) == ["terminal", "terminal", "terminal"])
    }

    /// A terminal of a split tab has the split's icon, as in the sidebar,
    /// and keeps its place after the others of its space.
    @Test func splitTerminalsHaveTheSplitIcon() async throws {
        let (app, first, _) = app()
        let space = try #require(first.activeSpace)
        space.split(.horizontal)
        space.newTab()
        let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [TerminalSearch()])
        await search.settle()
        #expect(search.results.map(\.symbol) == ["terminal", "square.grid.2x2", "square.grid.2x2", "terminal", "terminal"])
        #expect(search.results.map(\.position) == [[0, 0, 0], [0, 1, 0], [0, 1, 1], [0, 1, 2], [1, 0, 0]])
    }

    /// A shell with no agent in it is a terminal and nothing more.
    @Test func plainShellsAreNoAgents() async {
        let (app, first, _) = app()
        let items = await AgentSearch().items(in: SearchContext(app: app, window: first.id))
        #expect(items.isEmpty)
        let search = SearchModel(context: SearchContext(app: app, window: first.id))
        await search.settle()
        // The other window, three spaces and their three terminals.
        #expect(search.results.count == 7)
    }

    /// Other windows are found by name, before their spaces; the one the
    /// search is open in never is.
    @Test func otherWindowsByName() async throws {
        let (app, first, second) = app()
        let items = await WindowSearch().items(in: SearchContext(app: app, window: first.id))
        #expect(items.map(\.title) == ["Side project"])
        #expect(items.allSatisfy { $0.isWindow })

        let search = SearchModel(context: SearchContext(app: app, window: first.id))
        await search.settle()
        let others = search.results.filter { !$0.window.isCurrent }
        #expect(others.first?.title == "Side project")
        #expect(others.first?.isWindow == true)
        #expect(search.results.filter { $0.isWindow }.count == 1)

        // An unnamed window goes by its space and the app's name.
        let back = SearchModel(context: SearchContext(app: app, window: second.id), sources: [WindowSearch()])
        await back.settle()
        #expect(back.results.map(\.title) == ["Frontend — \(AppIdentity.name)"])

        var revealed: [WindowState.ID] = []
        app.onReveal = { revealed.append($0) }
        search.query = "side"
        await search.settle()
        #expect(search.results.map(\.title) == ["Side project"])
        search.open()
        #expect(revealed == [second.id])
        #expect(app.activeWindowID == second.id)
    }

    @Test func openingGoesToTheWindowAndSpace() async throws {
        let (app, first, second) = app()
        var revealed: [WindowState.ID] = []
        app.onReveal = { revealed.append($0) }
        let search = SearchModel(context: SearchContext(app: app, window: second.id))
        var closed = false
        search.onClose = { closed = true }
        search.query = "backend"
        await search.settle()
        #expect(search.results.first?.title == "Backend")
        #expect(first.activeSpace?.name == "Frontend")
        search.open()
        #expect(closed)
        #expect(revealed == [first.id])
        #expect(app.activeWindowID == first.id)
        #expect(first.activeSpace?.name == "Backend")
    }

    @Test func movingThePickStopsAtTheEnds() async {
        let (app, first, _) = app()
        let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [SpaceSearch()])
        await search.settle()
        let ids = search.results.map(\.id)
        #expect(ids.count == 3)
        #expect(search.selectedID == ids[0])
        search.move(-1)
        #expect(search.selectedID == ids[0])
        search.move(1)
        search.move(1)
        search.move(1)
        #expect(search.selectedID == ids[2])
        #expect(search.scrollTarget == ids[2])
        // A new query puts the pick back on its best result.
        search.query = "f"
        await search.settle()
        #expect(search.selected?.title == "Frontend")
    }

    @Test func themesByNameColorAndSwitchTheme() async {
        let (app, first, second) = app()
        let before = second.palette
        let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [ThemeSearch()])
        await search.settle()
        #expect(search.results.isEmpty)
        search.query = "e"
        await search.settle()
        #expect(search.results.isEmpty)
        // Narrowed from the empty query, whose themes were all hidden.
        search.query = ""
        await search.settle()
        search.query = "bl"
        await search.settle()
        search.query = "blue"
        await search.settle()
        #expect(search.results.map(\.title) == ["Switch Theme: Blue Dark", "Switch Theme: Blue Light"])
        search.query = "gray li"
        await search.settle()
        #expect(search.results.map(\.title) == ["Switch Theme: Grey Light"])
        search.query = "switch theme cyan d"
        await search.settle()
        #expect(search.results.map(\.title) == ["Switch Theme: Cyan Dark"])
        #expect(search.results.allSatisfy { $0.kind == .action && $0.window.isCurrent })
        var closed = false
        search.onClose = { closed = true }
        search.open()
        #expect(closed)
        #expect(first.palette.id == "cyan-dark")
        #expect(second.palette == before)
    }

    @Test func appActionsWithTheirShortcuts() async {
        let (app, first, _) = app()
        func titles(_ query: String) async -> [String] {
            let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [AppActionSearch()])
            search.query = query
            await search.settle()
            return search.results.map(\.title)
        }
        #expect(await titles("").isEmpty)
        #expect(await titles("new") == ["New Window", "New Space", "New Terminal"])
        #expect(await titles("tab") == ["New Terminal"])
        #expect(await titles("split") == ["Split Right", "Split Down"])
        // A place split across takes no second split across.
        first.activeSpace?.split(.horizontal)
        #expect(await titles("split") == ["Split Down"])

        let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [AppActionSearch()])
        search.query = "split"
        await search.settle()
        #expect(search.results.map(\.shortcut) == ["⇧⌘D"])
        #expect(search.results.allSatisfy { $0.kind == .action && $0.window.isCurrent })
    }

    /// The app's actions come before the themes where they match as well.
    @Test func appActionsBeforeThemes() async {
        let (app, first, _) = app()
        let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [ThemeSearch(), AppActionSearch()])
        search.query = "s"
        await search.settle()
        #expect(search.results.prefix(3).map(\.title) == ["New Space", "Split Right", "Split Down"])
        #expect(search.results.dropFirst(3).allSatisfy { $0.title.hasPrefix("Switch Theme") })
    }

    /// The sources are asked once, when the search opens, however much is typed.
    @Test func sourcesAreListedOnce() async {
        let (app, first, _) = app()
        let source = CountingSource()
        let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [source])
        for query in ["a", "ab", "abc", "b", ""] {
            search.query = query
            await search.settle()
        }
        #expect(await source.counter.count == 1)
        #expect(search.results.count == 3)
    }

    /// What is typed while the sources are still being listed is what is matched.
    @Test func typingBeforeTheListIsReady() async {
        let (app, first, _) = app()
        let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [SpaceSearch()])
        search.query = "f"
        search.query = "fr"
        await search.settle()
        #expect(search.results.map(\.title) == ["Frontend"])
    }

    /// Typing over a search under way: only the last query's results are shown.
    @Test func aNewQueryReplacesTheOneUnderWay() async {
        let (app, first, _) = app()
        let search = SearchModel(context: SearchContext(app: app, window: first.id), sources: [ManySource()])
        await search.settle()
        for query in ["q", "qx", "qxz", "z"] { search.query = query }
        await search.settle()
        #expect(!search.results.isEmpty)
        #expect(search.results.allSatisfy { Fuzzy.match("z", in: $0.title) != nil })
        #expect(search.selectedID == search.results.first?.id)
    }
}

private extension SearchResult {
    /// Its symbol, if its icon is one.
    var symbol: String? {
        if case let .symbol(name) = icon { name } else { nil }
    }
}

private func result(_ title: String, current: Bool = true, score: Int = 0, position: [Int] = []) -> SearchResult {
    SearchResult(
        id: title, title: title,
        window: SearchWindow(id: UUID(), title: "W", accent: 0, isCurrent: current),
        position: position, match: FuzzyMatch(score: score, positions: []), open: {}
    )
}

private actor Counter {
    var count = 0
    func add() { count += 1 }
}

private struct CountingSource: SearchSource {
    let counter = Counter()

    func items(in _: SearchContext) async -> [SearchResult] {
        await counter.add()
        return ["abc", "bad", "cab"].map { result($0) }
    }
}

/// Enough to make a search take a while.
private struct ManySource: SearchSource {
    func items(in _: SearchContext) async -> [SearchResult] {
        (0 ..< 50000).map { result("item \($0) \(["qa", "qxz", "zeta", "quux"][$0 % 4])", position: [$0]) }
    }
}
