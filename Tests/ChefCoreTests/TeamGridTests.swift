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
        for keys in ["cmd+t", "cmd+f", "f", "cmd+left", "opt+left", "cmd+opt+left", "cmd+shift+]", "cmd+1", "ctrl+tab", "tab", "m", "ctrl+f", "fn+left", "enter", "esc", "cmd+-"] { XCTAssertFalse(try moves(keys), keys) }
    }

    func testTheyAreToldThatTheWindowStays() {
        let plan = TeamPlan(goal: "compare", opening: "", members: [TeamMember(name: "Basil", app: "Safari", job: "a", line: ""), TeamMember(name: "Pepper", app: "Safari", job: "b", line: "")])
        for ready in [true, false] { XCTAssertTrue(plan.rules(for: "Basil", windowIsReady: ready).contains("never go to another desktop")) }
    }
}
