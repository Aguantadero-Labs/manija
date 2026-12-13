import Foundation
@testable import Manija
import Testing

/// What a double click on the window's top bars does, by the choice in
/// System Settings.
@Suite struct TitleBarDoubleClicks {
    @Test(arguments: [nil, "Maximize", "Fill", "something newer"] as [String?])
    func zoomsUnlessToldOtherwise(setting: String?) {
        #expect(TitleBarDoubleClick(setting: setting) == .zoom)
    }

    @Test func minimizesOrDoesNothingWhenThatIsChosen() {
        #expect(TitleBarDoubleClick(setting: "Minimize") == .minimize)
        #expect(TitleBarDoubleClick(setting: "None") == .nothing)
    }
}

/// Which scroll bars the app asks AppKit for, by the choice in System
/// Settings.
@Suite struct ScrollBarChoices {
    @Test(arguments: [nil, "Automatic", "WhenScrolling", "something newer"] as [String?])
    func liesOverTheContentUnlessToldOtherwise(setting: String?) {
        #expect(ScrollBars.choice(over: setting) == "WhenScrolling")
    }

    @Test func leavesAlwaysAlone() {
        #expect(ScrollBars.choice(over: "Always") == nil)
    }

    /// The choice is read back as the setting, and what else the app was
    /// launched with is still there.
    @Test func goesAmongTheLaunchArguments() {
        let defaults = UserDefaults.standard
        let other = "scrollBarsTestArgument"
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[other] = "kept"
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        let before = defaults.string(forKey: ScrollBars.key)

        ScrollBars.choose(defaults)

        #expect(defaults.string(forKey: ScrollBars.key) == (before == "Always" ? "Always" : "WhenScrolling"))
        #expect(defaults.string(forKey: other) == "kept")
    }
}

/// The arrows over the ends of the tab bar: which tab each brings into
/// view, and that a press on one is not a press on the tab under it.
@MainActor
@Suite struct TabBarArrows {
    /// A window whose space has `count` tabs, each 100 wide and 3 apart as
    /// the bar draws them, in a strip from `strip.lowerBound` to
    /// `strip.upperBound` across the window that is scrolled by `scrolled`.
    private func window(tabs count: Int, strip: ClosedRange<CGFloat> = 200 ... 600, scrolled: CGFloat = 0) throws -> (WindowState, [Tab.ID]) {
        let window = AppStore().newWindow()
        let space = try #require(window.activeSpace)
        while space.tabs.count < count { space.newTab() }
        window.tabStrip = CGRect(x: strip.lowerBound, y: 0, width: strip.upperBound - strip.lowerBound, height: Theme.tabBarHeight)
        for (index, tab) in space.tabs.enumerated() {
            window.tabFrames[tab.id] = CGRect(x: strip.lowerBound - scrolled + CGFloat(index) * 103, y: 6, width: 100, height: 29)
        }
        return (window, space.tabs.map(\.id))
    }

    /// Where a tab 100 wide ends up in the strip, from its start, when the
    /// two are lined up at `anchor` along both.
    private func place(_ anchor: CGFloat?, strip: CGFloat = 400) throws -> CGFloat {
        try #require(anchor) * (strip - 100)
    }

    @Test func forwardBringsInTheFirstTabCutOffAtTheEnd() throws {
        // Tabs 0 to 2 are whole; 3 runs past the end, from 509 to 609.
        let (window, tabs) = try window(tabs: 8)
        let scroll = try #require(window.tabScroll(forward: true))
        #expect(scroll.tab == tabs[3])
        // It goes to the start, clear of the arrow that will be there.
        #expect(abs(try place(scroll.anchor) - Theme.tabArrowInset) < 0.001)
        // At the start, there is none to go back to.
        #expect(window.tabScroll(forward: false) == nil)
    }

    @Test func aTabUnderWhereAnArrowWouldBeCountsAsCutOff() throws {
        // Tab 3 ends at 590, inside the strip but under the arrow's stretch.
        let (window, tabs) = try window(tabs: 8, scrolled: 19)
        #expect(window.tabScroll(forward: true)?.tab == tabs[3])
    }

    @Test func itGoesOnFromTheTabItBroughtIn() throws {
        // As the bar is once tab 3 is at the start, clear of the arrow there.
        let (window, tabs) = try window(tabs: 8, scrolled: 309 - Theme.tabArrowInset)
        #expect(window.tabScroll(forward: true)?.tab == tabs[6])
        // Back: tab 2 is the last one cut off at the start, and goes to the
        // end, clear of the arrow there.
        let back = try #require(window.tabScroll(forward: false))
        #expect(back.tab == tabs[2])
        #expect(abs(try place(back.anchor) + 100 - (400 - Theme.tabArrowInset)) < 0.001)
    }

    @Test func thereIsNothingToBringInPastTheLastTab() throws {
        // Scrolled to the end: tab 7 ends where the strip does, and tab 4
        // starts before it, from 191 to 291.
        let (window, tabs) = try window(tabs: 8, scrolled: 8 * 103 - 3 - 400)
        #expect(window.tabScroll(forward: true) == nil)
        #expect(window.tabScroll(forward: false)?.tab == tabs[4])
    }

    @Test func aTabWiderThanTheStripDoesNotHoldTheArrow() throws {
        // A strip 130 wide: no tab fits between its arrows. Tab 1 is at the start.
        let (window, tabs) = try window(tabs: 4, strip: 200 ... 330, scrolled: 103 - Theme.tabArrowInset)
        // Each goes to the very end of the strip, having no room to spare.
        #expect(window.tabScroll(forward: true) == TabScroll(tab: tabs[2], anchor: 0))
        #expect(window.tabScroll(forward: false) == TabScroll(tab: tabs[0], anchor: 1))
    }

    @Test func theTabInFrontIsShownClearOfTheArrows() throws {
        let (window, tabs) = try window(tabs: 8, scrolled: 309 - Theme.tabArrowInset)
        // Tabs 3 to 5 show whole: the strip stays.
        #expect(window.tabScroll(showing: tabs[3]) == nil)
        #expect(window.tabScroll(showing: tabs[5]) == nil)
        // Tab 6 runs from 545 past the end, under its arrow: to the end, clear of it.
        let later = try #require(window.tabScroll(showing: tabs[6]))
        #expect(abs(try place(later.anchor) + 100 - (400 - Theme.tabArrowInset)) < 0.001)
        // Tab 1 is out of view before the start: to the start, clear of that arrow.
        let earlier = try #require(window.tabScroll(showing: tabs[1]))
        #expect(abs(try place(earlier.anchor) - Theme.tabArrowInset) < 0.001)
        // One the bar has not drawn yet is only scrolled into view.
        let new = Tab.ID()
        #expect(window.tabScroll(showing: new) == TabScroll(tab: new, anchor: nil))
    }

    @Test func aTabUnderAnArrowThatIsThereIsBroughtClearOfIt() throws {
        // Tab 3 starts 5 into the strip: whole, until an arrow is over its start.
        let (window, tabs) = try window(tabs: 8, scrolled: 304)
        #expect(window.tabScroll(showing: tabs[3]) == nil)
        window.tabArrows = TabOverflow(leading: true, trailing: true)
        let start = try #require(window.tabScroll(showing: tabs[3]))
        #expect(abs(try place(start.anchor) - Theme.tabArrowInset) < 0.001)
        // Tab 4, clear of both, shows whole either way.
        #expect(window.tabScroll(showing: tabs[4]) == nil)

        // And tab 5 ending 5 short of the strip's end, with an arrow there.
        let (other, others) = try self.window(tabs: 8, scrolled: 220)
        #expect(other.tabScroll(showing: others[5]) == nil)
        other.tabArrows = TabOverflow(leading: true, trailing: true)
        let end = try #require(other.tabScroll(showing: others[5]))
        #expect(abs(try place(end.anchor) + 100 - (400 - Theme.tabArrowInset)) < 0.001)
    }

    @Test func aTabIsInTheStripOrCutOffByIt() throws {
        let (window, _) = try window(tabs: 8)
        #expect(window.tabIsInStrip(CGRect(x: 200, y: 6, width: 400, height: 29)))
        #expect(!window.tabIsInStrip(CGRect(x: 520, y: 6, width: 100, height: 29)))
        #expect(!window.tabIsInStrip(CGRect(x: 150, y: 6, width: 100, height: 29)))
    }

    @Test func aPressOnAnArrowIsNotOnTheTabUnderIt() throws {
        let (window, tabs) = try window(tabs: 8, scrolled: 309 - Theme.tabArrowInset)
        let start = CGPoint(x: 210, y: 20)
        let end = CGPoint(x: 590, y: 20)
        // With no arrows, the tabs drawn there.
        #expect(window.tab(at: start) == tabs[2])
        #expect(window.tab(at: end) == tabs[6])
        window.tabArrows = TabOverflow(leading: true, trailing: true)
        #expect(window.tab(at: start) == nil)
        #expect(window.tab(at: end) == nil)
        // Clear of them, a tab is still pressed, and one out of the strip never is.
        #expect(window.tab(at: CGPoint(x: 300, y: 20)) == tabs[3])
        #expect(window.tab(at: CGPoint(x: 610, y: 20)) == nil)
    }
}
