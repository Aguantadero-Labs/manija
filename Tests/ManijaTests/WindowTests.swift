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
