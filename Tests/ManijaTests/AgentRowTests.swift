import AppKit
@testable import Manija
import SwiftUI
import Testing

@MainActor
@Suite struct AgentRows {
    private typealias Line = AgentRowFacts.Line

    private func facts(_ agent: Agent, mode: AgentMode? = nil, model: AgentModel? = nil) -> AgentRowFacts {
        AgentRowFacts(
            title: "t", agent: agent, status: .idle, folder: "/a", emoji: "🛒", space: "Storefront", mode: mode, model: model
        )
    }

    @Test func theSpaceGivesUpItsNameFirstThenTheAgentItsWords() {
        let row = facts(
            .claudeCode, mode: AgentMode(kind: .auto, label: "auto"),
            model: AgentModel(model: "claude-fable-5-2", effort: "xhigh", ultracode: true)
        )
        #expect(row.lines == [
            Line(spaceNamed: true, agent: "Fable 5.2 · xhigh · ultracode", mode: "auto"),
            Line(spaceNamed: false, agent: "Fable 5.2 · xhigh · ultracode", mode: "auto"),
            Line(spaceNamed: false, agent: "Fable 5.2 · xhigh · ultracode", mode: ""),
            Line(spaceNamed: false, agent: "Fable 5.2 · xhigh", mode: ""),
            Line(spaceNamed: false, agent: "Fable 5.2", mode: ""),
            Line(spaceNamed: false, agent: "", mode: ""),
        ])
    }

    @Test func anAgentIsNamedUntilItsModelIsKnown() {
        #expect(facts(.claudeCode).lines == [
            Line(spaceNamed: true, agent: "Claude Code", mode: ""),
            Line(spaceNamed: false, agent: "Claude Code", mode: ""),
            Line(spaceNamed: false, agent: "", mode: ""),
        ])
        // An effort alone does not say which agent it is.
        #expect(facts(.claudeCode, model: AgentModel(effort: "high")).lines.first?.agent == "Claude Code · high")
    }

    /// Ultracode switched on before the first answer is all that is known
    /// of the model: with it dropped, the name is not left with a dot after it.
    @Test func aModelThatIsUltracodeAloneLeavesTheNameWhole() {
        for agent in [Agent.claudeCode, .crush] {
            let said = facts(agent, model: AgentModel(ultracode: true)).lines.map(\.agent)
            #expect(said == ["\(agent.name) · ultracode", "\(agent.name) · ultracode", agent.name, ""])
        }
    }

    @Test func anAgentWithNoMarkKeepsItsName() {
        #expect(AgentLogo.mark(for: .crush) == nil)
        let lines = facts(.crush, model: AgentModel(model: "gpt-6-luna", effort: "high")).lines
        #expect(lines.map(\.agent) == ["Crush · gpt-6-luna · high", "Crush · gpt-6-luna · high", "Crush · gpt-6-luna", ""])
    }

    @Test func aModeOfTheAgentsOwnKeepsItsWord() {
        let lines = facts(.openCode, mode: AgentMode(kind: .other, label: "review"), model: AgentModel(model: "qwen3:1.7b")).lines
        #expect(lines == [
            Line(spaceNamed: true, agent: "qwen3:1.7b", mode: "review"),
            Line(spaceNamed: false, agent: "qwen3:1.7b", mode: "review"),
            Line(spaceNamed: false, agent: "", mode: "review"),
        ])
    }

    /// A folder's mark is a terminal's while Option is down: drawn again as
    /// the key goes down and as it comes up, with nothing else changing.
    /// Laid out in a window that is never put up.
    @Test func aFolderMarkIsATerminalsWhileOptionIsDown() throws {
        let host = NSHostingView(rootView: FolderButton(path: "/a") {}.environment(\.theme, ThemeColors(palette: .dark)))
        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 20, height: 20),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.contentView = host
        func drawn() throws -> Data {
            // What the key changed is drawn a turn later.
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            host.layoutSubtreeIfNeeded()
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            return Data(bytes: try #require(image.bitmapData), count: image.bytesPerRow * image.pixelsHigh)
        }
        defer { OptionKey.shared.follow([]) }
        OptionKey.shared.follow([])
        let folder = try drawn()
        #expect(folder.contains { $0 != 0 })
        OptionKey.shared.follow([.option])
        let terminal = try drawn()
        #expect(terminal != folder)
        OptionKey.shared.follow([.shift])
        #expect(try drawn() == folder)
    }

    // MARK: Pictures

    private struct Row: Identifiable {
        let id = UUID()
        var facts: AgentRowFacts
        var active = false
        var subAgents: [SubAgent] = []
    }

    private static let rows: [Row] = {
        let code = homeFolder + "/code"
        let started = Date().addingTimeInterval(-134)
        return [
            Row(facts: AgentRowFacts(
                title: "✳ Add discount codes to checkout", agent: .claudeCode, status: .waiting,
                folder: "\(code)/storefront", emoji: "🛒", space: "Storefront",
                mode: AgentMode(kind: .edits, label: "accept edits"), model: AgentModel(model: "claude-opus-5-5", effort: "high")
            )),
            Row(facts: AgentRowFacts(
                title: "✳ Fix the flaky checkout test", agent: .claudeCode, status: .working,
                folder: "\(code)/storefront/.claude/worktrees/flaky-checkout", worktreeOf: "\(code)/storefront",
                emoji: "🛒", space: "Storefront",
                mode: AgentMode(kind: .auto, label: "auto"),
                model: AgentModel(model: "claude-fable-5-2", effort: "xhigh", ultracode: true)
            ), subAgents: [
                SubAgent(id: "a", kind: "Explore", title: "Find the tests that share the cart fixture", started: started),
                SubAgent(id: "b", kind: "general-purpose", title: "Run the suite ten times", started: started.addingTimeInterval(61)),
            ]),
            Row(facts: AgentRowFacts(
                title: "Triage this week's refund tickets", agent: .codex, status: .done,
                folder: "\(code)/support-bot", emoji: "📞", space: "Customer Support",
                mode: AgentMode(kind: .auto, label: "full auto"), model: AgentModel(model: "gpt-6-luna", effort: "medium")
            )),
            Row(facts: AgentRowFacts(
                title: "✳ add-gift-cards-help-page", agent: .claudeCode, status: .idle,
                folder: "\(code)/storefront/.claude/worktrees/gift-cards", worktreeOf: "\(code)/storefront",
                emoji: "🍋", space: "Distribution",
                mode: AgentMode(kind: .auto, label: "auto"), model: AgentModel(model: "claude-fable-5-2", effort: "xhigh")
            ), active: true),
            Row(facts: AgentRowFacts(
                title: "✳ Support inbox cleanup", agent: .claudeCode, status: .idle,
                folder: "\(code)/support-bot", emoji: "📞", space: "Customer Support",
                mode: AgentMode(kind: .auto, label: "auto"), model: AgentModel(model: "claude-opus-5-5", effort: "high")
            )),
            Row(facts: AgentRowFacts(
                title: "OC | Rename the invoice fields", agent: .openCode, status: .error,
                folder: "\(code)/billing", emoji: "🧾", space: "Billing",
                mode: AgentMode(kind: .manual, label: "build"), model: AgentModel(model: "qwen3:1.7b")
            )),
            Row(facts: AgentRowFacts(
                title: "Terminal", agent: .crush, status: .idle,
                folder: "\(code)/billing", emoji: "🧾", space: "Billing"
            )),
        ]
    }()

    /// The right panel as `RightPanel` draws it, down to its list of agents.
    private struct Panel: View {
        @Environment(\.theme) private var theme
        let width: CGFloat
        /// Which row is in front, if not the one the rows say.
        var front: Int?

        var body: some View {
            VStack(spacing: 0) {
                let tabs = PanelTab.allCases
                ViewThatFits(in: .horizontal) {
                    ForEach(0 ... tabs.count, id: \.self) { iconsOnly in
                        HStack(spacing: 3) {
                            ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                                PanelTabItem(
                                    tab: tab, count: tab == .agents ? rows.count : tab == .processes ? 2 : 0,
                                    active: tab == .agents, compact: index >= tabs.count - iconsOnly, select: {}
                                )
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .frame(height: Theme.tabBarHeight)
                theme.border.frame(height: 1)
                VStack(spacing: 2) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        VStack(spacing: 2) {
                            AgentRowView(facts: row.facts, active: front.map { $0 == index } ?? row.active, select: {})
                            ForEach(row.subAgents) { SubAgentRow(subAgent: $0, canShow: true) {} }
                        }
                    }
                }
                .padding(8)
            }
            .frame(width: width)
            .background(theme.chrome)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.border, lineWidth: 1))
        }
    }

    private struct Sheet: View {
        @Environment(\.theme) private var theme
        let widths: [CGFloat]

        var body: some View {
            HStack(alignment: .top, spacing: 28) {
                ForEach(widths, id: \.self) { width in
                    VStack(alignment: .leading, spacing: 12) {
                        Text("\(Int(width)) points")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.foreground)
                        Panel(width: width)
                    }
                }
            }
            .padding(28)
            .background(theme.canvas)
        }
    }

    /// Draws the Agents tab with made-up agents to pictures, to look at:
    /// MANIJA_AGENTS_PICTURE names a folder, and each picture there is one
    /// theme, `agents-<theme>.png`, with the panel at its usual width, at two
    /// narrower ones and at its narrowest. MANIJA_AGENTS_THEMES names the
    /// themes, with commas between; without it, every one. Nothing is shown
    /// on screen: the views are laid out in a window that is never put up.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MANIJA_AGENTS_PICTURE"] != nil))
    func pictures() throws {
        let folder = try #require(ProcessInfo.processInfo.environment["MANIJA_AGENTS_PICTURE"])
        let wanted = ProcessInfo.processInfo.environment["MANIJA_AGENTS_THEMES"]?.split(separator: ",").map(String.init)
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for palette in Palette.all where wanted?.contains(palette.id) != false {
            try draw(
                Sheet(widths: [Theme.panelWidth, 340, 270, Theme.panelMinWidth]).environment(\.theme, ThemeColors(palette: palette)),
                dark: palette.isDark, to: "\(folder)/agents-\(palette.id).png"
            )
        }
    }

    /// A view at its own size, two pixels to a point, as a PNG.
    private func draw(_ view: some View, dark: Bool, to path: String) throws {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // The AppKit views inside (the path, the spinner) are made a turn later.
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        let image = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        image.size = size
        host.cacheDisplay(in: host.bounds, to: image)
        try #require(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
