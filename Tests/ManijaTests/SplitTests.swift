import Foundation
@testable import Manija
import Testing

@MainActor
@Suite struct Splitting {
    private let controller = Palette.dark.makeTerminalController()
    private let area = CGRect(x: 0, y: 0, width: 1008, height: 608)
    private let gap: CGFloat = 8

    private func leaf() -> PaneNode { .leaf(TerminalSession(folder: NSTemporaryDirectory(), controller: controller)) }

    @Test func aDividerSitsAtItsShare() throws {
        let root = PaneNode.split(.horizontal, leaf(), leaf())
        let frames = root.frames(in: area, gap: gap, shares: SplitShares(horizontal: 0.25))
        #expect(frames.map(\.rect) == [
            CGRect(x: 0, y: 0, width: 250, height: 608),
            CGRect(x: 258, y: 0, width: 750, height: 608),
        ])
        let divider = try #require(root.dividers(in: area, gap: gap, shares: SplitShares(horizontal: 0.25)).first)
        #expect(divider.rect == CGRect(x: 250, y: 0, width: 8, height: 608))
        #expect(divider.room == 1000)
        #expect(divider.first == 250)
    }

    /// Two columns, each stacked: one line across, level in both.
    @Test func linesAcrossBothColumnsMoveTogether() {
        let root = PaneNode.split(.horizontal, .split(.vertical, leaf(), leaf()), .split(.vertical, leaf(), leaf()))
        let shares = SplitShares(horizontal: 0.6, vertical: 0.3)
        let frames = root.frames(in: area, gap: gap, shares: shares).map(\.rect)
        #expect(frames.map(\.height) == [180, 420, 180, 420])
        #expect(frames.map(\.width) == [600, 600, 400, 400])

        let dividers = root.dividers(in: area, gap: gap, shares: shares)
        #expect(dividers.map(\.axis) == [.horizontal, .vertical, .vertical])
        let across = dividers.filter { $0.axis == .vertical }
        #expect(across.map(\.rect.minY) == [180, 180])
        #expect(across.map(\.room) == [600, 600])
    }

    /// A first divider that way starts in the middle; a second joins the one there.
    @Test func newDividersStartInTheMiddleOrInLine() throws {
        let space = Space(name: "A", emoji: "🌵", controller: controller)
        space.newTab()
        let tab = try #require(space.activeTab)
        tab.shares = SplitShares(horizontal: 0.7, vertical: 0.2)

        #expect(space.split(.horizontal))
        #expect(tab.shares == SplitShares(horizontal: 0.5, vertical: 0.2))

        tab.shares.vertical = 0.3
        #expect(space.split(.vertical))
        #expect(tab.shares.vertical == 0.5)

        // Over to the other column, where the line across lines up with this one.
        tab.shares.vertical = 0.3
        space.select(tab.terminals[0].id)
        #expect(space.split(.vertical))
        #expect(tab.shares.vertical == 0.3)
    }

    @Test func sharesAreSaved() throws {
        let space = Space(name: "A", emoji: "🌵", controller: controller)
        space.newTab()
        space.split(.horizontal)
        space.activeTab?.shares.horizontal = 0.35
        let data = try JSONEncoder().encode(space.snapshot)
        let saved = try JSONDecoder().decode(SpaceSnapshot.self, from: data)
        #expect(saved.tabs?.first?.shares == SplitShares(horizontal: 0.35, vertical: 0.5))

        let restored = Space(restoring: saved, controller: controller)
        #expect(restored.activeTab?.shares.horizontal == 0.35)
    }
}
