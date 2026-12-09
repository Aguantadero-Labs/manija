import AppKit

/// Which desktop (a Space of Mission Control) a window is on, and putting
/// it back on one.
///
/// AppKit has no call for either, so these are the window server's own,
/// looked up by name when first needed: if a release of macOS drops or
/// changes one, the lookup or the check after a move fails, and windows
/// open on the desktop in front as they did before any of this.
@MainActor
enum Desktops {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Displays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias SpacesOf = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias Move = @convention(c) (Int32, CFArray, UInt64) -> Void
    private typealias Change = @convention(c) (Int32, CFArray, CFArray) -> Void

    private static func call<T>(_ name: String, _: T.Type) -> T? {
        // RTLD_DEFAULT: every library the app has loaded, the window server's among them.
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }
    }

    private static let connection = call("CGSMainConnectionID", Connection.self)?()

    /// The desktops there are now: the number the window server knows each
    /// by, which changes from one login to the next, and the name it keeps.
    /// Full screen apps and tiled pairs have Spaces of their own; those are
    /// not desktops and are left out.
    private static var all: [(id: UInt64, name: String)] {
        guard let connection, let displays = call("CGSCopyManagedDisplaySpaces", Displays.self)?(connection)?
            .takeRetainedValue() as? [[String: Any]] else { return [] }
        return displays.flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }.compactMap { space in
            guard (space["type"] as? Int ?? 0) == 0, let name = space["uuid"] as? String,
                  let id = (space["ManagedSpaceID"] ?? space["id64"]) as? NSNumber else { return nil }
            return (id.uint64Value, name)
        }
    }

    private static func spaces(of window: NSWindow) -> [UInt64] {
        guard let connection, window.windowNumber > 0,
              let spaces = call("CGSCopySpacesForWindows", SpacesOf.self)?(connection, 7, [window.windowNumber] as CFArray)?
              .takeRetainedValue() as? [NSNumber] else { return [] }
        return spaces.map(\.uint64Value)
    }

    /// The name of the desktop a window is on, to save; nil when it is on
    /// none or on all of them, or in full screen.
    static func name(of window: NSWindow) -> String? {
        let on = spaces(of: window)
        guard on.count == 1 else { return nil }
        return all.first { $0.id == on[0] }?.name
    }

    /// Puts a window on the desktop of that name, if there still is one and
    /// it is not there already. False when it stayed where it was.
    @discardableResult
    static func move(_ window: NSWindow, to name: String) -> Bool {
        guard let connection, window.windowNumber > 0,
              let target = all.first(where: { $0.name == name })?.id else { return false }
        if spaces(of: window) == [target] { return true }
        // A window just ordered front is on no desktop yet as far as the
        // window server says (macOS 27), so this cannot wait for one: the
        // move works all the same, and is checked after.
        let windows = [window.windowNumber] as CFArray
        call("CGSMoveWindowsToManagedSpace", Move.self)?(connection, windows, target)
        let from = spaces(of: window)
        if from == [target] { return true }
        // An older way to the same end, for a macOS where the first does
        // nothing; it needs the desktop the window is on to take it off.
        guard !from.isEmpty else { return false }
        call("CGSAddWindowsToSpaces", Change.self)?(connection, windows, [target] as CFArray)
        call("CGSRemoveWindowsFromSpaces", Change.self)?(connection, windows, from as CFArray)
        return spaces(of: window) == [target]
    }
}
