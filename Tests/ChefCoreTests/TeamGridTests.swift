import XCTest
@testable import ChefCore

/// Where the windows of a team go.
final class TeamGridTests: XCTestCase {
    private func shape(_ count: Int, _ width: CGFloat, _ height: CGFloat) -> String {
        TeamGrid.units(count, on: CGSize(width: width, height: height)).map { "\((Double($0.width) * 100).rounded() / 100)x\((Double($0.height) * 100).rounded() / 100)" }.joined(separator: " ")
    }

    func testTheArrangementFitsTheScreen() {
        XCTAssertEqual(shape(1, 1512, 949), "1.0x1.0")
        XCTAssertEqual(shape(2, 1512, 949), "0.5x1.0 0.5x1.0")
        XCTAssertEqual(shape(3, 1512, 949), "0.5x1.0 0.5x0.5 0.5x0.5", "thirds would be narrower than a browser gets")
        XCTAssertEqual(shape(3, 1800, 1130), "0.5x1.0 0.5x0.5 0.5x0.5")
        XCTAssertEqual(shape(4, 1512, 949), "0.5x0.5 0.5x0.5 0.5x0.5 0.5x0.5")
        XCTAssertEqual(shape(3, 1720, 672), "0.33x1.0 0.33x1.0 0.33x1.0", "wide and low: quarters would be too low")
        XCTAssertEqual(shape(4, 1720, 672), "0.5x0.5 0.5x0.5 0.5x0.5 0.5x0.5")
        XCTAssertEqual(shape(4, 3440, 1400), "0.25x1.0 0.25x1.0 0.25x1.0 0.25x1.0")
        XCTAssertEqual(shape(2, 1080, 1870), "1.0x0.5 1.0x0.5", "an upright screen")
    }

    /// Nobody lies over a teammate, nothing sticks out, nothing is left empty.
    func testPartsNeverOverlapAndFillTheScreen() {
        for screen in [CGRect(x: 0, y: 33, width: 1512, height: 949), CGRect(x: -1720, y: 12.5, width: 1720, height: 671.5), CGRect(x: 1512, y: -300, width: 3440, height: 1415), CGRect(x: 0, y: 0, width: 1080, height: 1871), CGRect(x: 0, y: 0, width: 1366, height: 720)] {
            for count in 1...4 {
                let places = TeamGrid.places(count, in: screen)
                XCTAssertEqual(places.count, count)
                for (i, a) in places.enumerated() {
                    XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(a), "\(a) in \(screen)")
                    for b in places[(i + 1)...] { XCTAssertTrue(a.intersection(b).isNull || a.intersection(b).isEmpty, "\(a) and \(b) on \(screen)") }
                }
                XCTAssertEqual(places.reduce(0) { $0 + $1.width * $1.height }, screen.width * screen.height, accuracy: screen.width + screen.height)
            }
        }
    }

    func testKeysThatMoveWindowsAreRefused() throws {
        let before = HostPlatform.current
        defer { HostPlatform.current = before }
        func moves(_ keys: String, in app: String = "Microsoft Edge") throws -> Bool { try XCTUnwrap(KeyCodes.parseCombo(keys), keys).rearrangesWindows(in: app) }
        HostPlatform.current = .windows
        for keys in ["win+up", "win+left", "win+shift+right", "win+ctrl+left", "win+ctrl+d", "win+ctrl+f4", "win+d", "win+m", "win+tab", "win+z", "win+2", "alt+tab", "alt+shift+tab", "alt+esc", "alt+space", "f11"] { XCTAssertTrue(try moves(keys), keys) }
        for keys in ["ctrl+t", "ctrl+w", "cmd+d", "ctrl+left", "ctrl+shift+tab", "ctrl+tab", "ctrl+2", "alt+left", "alt+d", "alt+enter", "alt+f4", "win+v", "win+e", "enter", "f5", "alt+f11", "up", "esc", "ctrl+-"] { XCTAssertFalse(try moves(keys), keys) }
        XCTAssertFalse(try moves("f11", in: "Microsoft Excel"))
        HostPlatform.current = .mac
        for keys in ["ctrl+cmd+f", "fn+f", "ctrl+left", "ctrl+right", "ctrl+up", "fn+ctrl+left", "fn+ctrl+f", "cmd+m", "cmd+h", "cmd+opt+h", "cmd+tab", "cmd+`", "f3", "f11"] { XCTAssertTrue(try moves(keys), keys) }
        for keys in ["cmd+t", "cmd+f", "f", "cmd+left", "opt+left", "cmd+opt+left", "cmd+shift+]", "cmd+1", "cmd+shift+h", "cmd+opt+m", "ctrl+tab", "tab", "m", "ctrl+f", "fn+left", "enter", "esc", "cmd+-"] { XCTAssertFalse(try moves(keys), keys) }
    }

    func testTheyAreToldThatTheWindowStays() {
        let plan = TeamPlan(goal: "compare", opening: "", members: [TeamMember(name: "Basil", app: "Safari", job: "a", line: ""), TeamMember(name: "Pepper", app: "Safari", job: "b", line: "")])
        for ready in [true, false] { XCTAssertTrue(plan.rules(for: "Basil", windowIsReady: ready).contains("never go to another desktop")) }
        XCTAssertTrue(plan.rules(for: "Basil", windowIsReady: true).contains("never look for them in a chat"))
    }
}

/// The window stays in its part, and the user has the last word.
final class WindowKeeperTests: XCTestCase {
    private let area = CGRect(x: 756, y: 33, width: 756, height: 474), screen = CGRect(x: 0, y: 33, width: 1512, height: 949)
    private func state(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> WindowKeeper.State { .init(frame: CGRect(x: x, y: y, width: width, height: height)) }

    func testGoesBackAndThenItIsFine() {
        var keeper = WindowKeeper(area: area, on: screen)
        XCTAssertEqual(keeper.step(state(0, 33, 1512, 949), at: 10, actedAt: 9.9, touchedAt: 0), .put(area))
        XCTAssertEqual(keeper.step(state(300, 33, 1100, 700), at: 10.1, actedAt: 9.9, touchedAt: 0), .wait, "it is on its way")
        XCTAssertEqual(keeper.step(state(764, 41, 740, 458), at: 10.4, actedAt: 9.9, touchedAt: 0), .fine, "with the margin of macOS")
        XCTAssertEqual(keeper.step(state(756, 33, 756, 949), at: 11, actedAt: 9.9, touchedAt: 0), .put(area), "a window as wide but twice as high isn't in its quarter")
    }

    func testFullScreenAndMinimizedWindowsComeBack() {
        var keeper = WindowKeeper(area: area, on: screen)
        var whole = state(0, 0, 1512, 982)
        whole.isFullScreen = true
        XCTAssertEqual(keeper.step(whole, at: 10, actedAt: 9.9, touchedAt: 0), .leaveFullScreen)
        XCTAssertEqual(keeper.step(whole, at: 11, actedAt: 9.9, touchedAt: 0), .wait, "that takes longer")
        XCTAssertEqual(keeper.step(state(0, 33, 1512, 949), at: 11.7, actedAt: 9.9, touchedAt: 0), .put(area))
        var hidden = state(756, 33, 756, 474)
        hidden.isMinimized = true
        XCTAssertEqual(keeper.step(hidden, at: 13, actedAt: 12.9, touchedAt: 0), .unminimize)
    }

    func testAWindowThatIsTooLargeStaysOnTheScreen() {
        let narrow = CGRect(x: 1134, y: 33, width: 378, height: 949)
        var keeper = WindowKeeper(area: narrow, on: screen)
        let asked = state(1134, 33, 500, 949)
        for i in 0..<3 { XCTAssertEqual(keeper.step(asked, at: 10 + Double(i), actedAt: 0, touchedAt: 0), .put(narrow)) }
        XCTAssertEqual(keeper.step(asked, at: 13, actedAt: 0, touchedAt: 0), .put(CGRect(x: 1012, y: 33, width: 500, height: 949)))
        for i in 0..<5 { XCTAssertEqual(keeper.step(state(1012, 33, 500, 949), at: 14 + Double(i), actedAt: 0, touchedAt: 0), .fine, "nobody fights with it") }
        // Made larger and put back: again it must not stick out.
        for i in 0..<3 { XCTAssertEqual(keeper.step(asked, at: 30 + Double(i), actedAt: 29, touchedAt: 0), .put(narrow)) }
        XCTAssertEqual(keeper.step(asked, at: 33, actedAt: 29, touchedAt: 0), .put(CGRect(x: 1012, y: 33, width: 500, height: 949)))
    }

    /// He clicks while the window is still on its way: that isn't where he wants it.
    func testWhatIsOnItsWayIsNotTheUsersChoice() {
        var keeper = WindowKeeper(area: area, on: screen)
        let old = state(0, 33, 1512, 949)
        XCTAssertEqual(keeper.step(old, at: 10, actedAt: 0, touchedAt: 0), .put(area))
        XCTAssertEqual(keeper.step(old, at: 10.2, actedAt: 0, touchedAt: 10.1), .wait)
        XCTAssertEqual(keeper.step(old, at: 10.5, actedAt: 0, touchedAt: 10.1), .put(area))
    }

    func testAWindowThatNeverMovesIsLeftAlone() {
        var keeper = WindowKeeper(area: area, on: screen)
        let stuck = state(1300, 700, 600, 600)
        var steps: [WindowKeeper.Step] = []
        for i in 0..<20 { steps.append(keeper.step(stuck, at: Double(i), actedAt: -9, touchedAt: -9)) }
        XCTAssertEqual(steps.filter { $0 != .fine }.count, 7, "\(steps)")
        XCTAssertEqual(steps.last, .fine)
    }

    func testWhereTheUserPutItItStays() {
        var keeper = WindowKeeper(area: area, on: screen)
        let his = state(100, 100, 900, 600)
        XCTAssertEqual(keeper.step(state(756, 33, 756, 474), at: 10, actedAt: 0, touchedAt: 9.9), .fine)
        XCTAssertEqual(keeper.step(his, at: 20, actedAt: 15, touchedAt: 19.8), .fine)
        XCTAssertEqual(keeper.step(his, at: 60, actedAt: 59.9, touchedAt: 19.8), .fine, "also later")
        XCTAssertEqual(keeper.step(state(0, 33, 1512, 949), at: 61, actedAt: 60.9, touchedAt: 60.8), .put(area), "a step of the agent did that, though the mouse moved")
    }
}
