import Foundation
import GhosttyKit
import GhosttyTerminal
@testable import Manija
import Testing

/// A space moved to another window, or to a new one of its own.
@MainActor
@Suite struct MovingSpaces {
    /// Two windows: the first with two spaces, the second with one.
    private func app() -> (AppStore, WindowState, WindowState) {
        let app = AppStore()
        let first = app.newWindow()
        first.activeSpace?.name = "Backend"
        first.newSpace()
        first.activeSpace?.name = "Frontend"
        let second = app.newWindow()
        second.activeSpace?.name = "Bakery"
        return (app, first, second)
    }

    @Test func aSpaceGoesToAnotherWindowAsItIs() throws {
        let (app, first, second) = app()
        let space = try #require(first.activeSpace)
        space.newTab()
        let terminals = space.terminals
        app.activeWindowID = first.id

        app.moveSpace(space.id, to: second.id)

        // After that window's own, and the one it shows, in front.
        #expect(second.spaces.map(\.name) == ["Bakery", "Frontend"])
        #expect(second.spaces.last === space)
        #expect(second.activeSpaceID == space.id)
        #expect(app.activeWindowID == second.id)
        // The same terminals, tab by tab.
        #expect(space.terminals.map(\.id) == terminals.map(\.id))
        // The window it left shows what it would had the space closed.
        #expect(first.spaces.map(\.name) == ["Backend"])
        #expect(first.activeSpace?.name == "Backend")
        #expect(app.window(of: space.id) === second)
    }

    @Test func itLandsBeforeTheSpaceItWasLetGoOn() throws {
        let (app, first, second) = app()
        let space = try #require(first.spaces.first)
        let bakery = try #require(second.spaces.first)
        app.moveSpace(space.id, to: second.id, before: bakery.id)
        #expect(second.spaces.map(\.name) == ["Backend", "Bakery"])
        // The space it showed is still in the window it left.
        #expect(first.activeSpace?.name == "Frontend")
    }

    @Test func nothingMovesToTheWindowItIsInOrToOneThatIsGone() throws {
        let (app, first, second) = app()
        let space = try #require(first.spaces.first)
        app.moveSpace(space.id, to: first.id)
        app.moveSpace(space.id, to: UUID())
        app.moveSpace(UUID(), to: second.id)
        #expect(first.spaces.map(\.name) == ["Backend", "Frontend"])
        #expect(second.spaces.map(\.name) == ["Bakery"])
    }

    /// Its window is told to close, having nothing left to show.
    @Test func theWindowItLeavesEmptyCloses() throws {
        let (app, first, second) = app()
        var emptied: [WindowState.ID] = []
        app.onEmptied = { emptied.append($0) }
        app.moveSpace(try #require(first.spaces.first).id, to: second.id)
        #expect(emptied.isEmpty)
        app.moveSpace(try #require(first.spaces.first).id, to: second.id)
        #expect(emptied == [first.id])
        #expect(second.spaces.map(\.name) == ["Bakery", "Backend", "Frontend"])
    }

    @Test func aSpaceGoesToAWindowOfItsOwn() throws {
        let (app, first, _) = app()
        let space = try #require(first.spaces.first)
        var opened: [(window: WindowState.ID, from: WindowState.ID)] = []
        app.onOpen = { opened.append(($0.id, $1)) }

        let window = try #require(app.moveSpaceToNewWindow(space.id))

        #expect(app.windows.count == 3)
        #expect(window.spaces.count == 1)
        #expect(window.spaces.first === space)
        #expect(window.activeSpaceID == space.id)
        #expect(app.activeWindowID == window.id)
        #expect(opened.map(\.window) == [window.id])
        #expect(opened.map(\.from) == [first.id])
        // Dark or light as the window it left, like any window opened from it.
        #expect(window.palette.isDark == first.palette.isDark)
        #expect(first.spaces.map(\.name) == ["Frontend"])
        // The only space of a window has one already.
        #expect(app.moveSpaceToNewWindow(space.id) == nil)
        #expect(app.windows.count == 3)
    }

    /// The terminals it had belong to the window they were opened in; the
    /// ones it opens in its new window are that window's.
    @Test func itsNewTerminalsAreItsNewWindows() throws {
        let (app, first, second) = app()
        let space = try #require(first.spaces.first)
        let old = try #require(space.activeTerminal)
        let home = try #require(first.spaces.last?.activeTerminal).state.controller
        let theirs = try #require(second.activeSpace?.activeTerminal).state.controller
        #expect(old.state.controller === home)

        app.moveSpace(space.id, to: second.id)
        space.newTab()

        #expect(old.state.controller === home)
        #expect(space.activeTerminal !== old)
        #expect(space.activeTerminal?.state.controller === theirs)
    }

    /// A file it shows is found in its new window, and no longer in the old.
    @Test func aFileItShowsGoesWithIt() throws {
        let (app, first, second) = app()
        let space = try #require(first.spaces.first)
        let viewer = space.openFile("/a/plan.md")
        app.moveSpace(space.id, to: second.id)
        #expect(second.showFile("/a/plan.md") === viewer)
        #expect(first.activeSpace?.openFile("/a/plan.md") === viewer)
        #expect(first.spaces.flatMap(\.tabs).flatMap(\.viewers).isEmpty)
    }

    /// What a window gives a terminal from another window to wear is that
    /// window's config, read back by libghostty, and no file is left of it.
    @Test(arguments: [Palette.dark, Palette.light])
    func aWindowsConfigLoadsForOneTerminal(palette: Palette) throws {
        let controller = palette.makeTerminalController()
        let files = { Set((try? FileManager.default.contentsOfDirectory(atPath: TerminalController.managedConfigDirectory.path)) ?? []) }
        let before = files()
        let config = try #require(TerminalLook.config(controller.renderedConfig))
        defer { ghostty_config_free(config) }
        #expect(files() == before)
        var color = ghostty_config_color_s()
        #expect(ghostty_config_get(config, &color, "background", 10))
        #expect(UInt32(color.r) << 16 | UInt32(color.g) << 8 | UInt32(color.b) == palette.background)
        #expect(ghostty_config_diagnostics_count(config) == 0)
    }
}
