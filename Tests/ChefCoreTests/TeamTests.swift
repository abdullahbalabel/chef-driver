import XCTest
@testable import ChefCore

final class TeamTests: XCTestCase {
    private let reply = """
    lead | Basil gets the prices, Pepper builds the sheet.
    member | Basil | Safari | Open example.com, read the prices and tell Pepper. | I'll send Pepper the prices.
    member | Pepper | Microsoft Excel | Prepare the table, then wait for Basil's prices. | I'll have the table ready.
    """

    func testReadsAPlan() throws {
        let plan = try XCTUnwrap(TeamPlan.parse(reply, goal: "compare"))
        XCTAssertEqual(plan.members.map(\.name), ["Basil", "Pepper"])
        XCTAssertEqual(plan.members[1].app, "Microsoft Excel")
        XCTAssertTrue(plan.rules(for: "Pepper").contains("Basil works in Safari"))
    }

    func testOneAgentIsEnough() {
        XCTAssertNil(TeamPlan.parse("solo", goal: "x"))
        XCTAssertNil(TeamPlan.parse("member | Basil | Notes | a | b\nmember | Pepper | notes | c | d", goal: "x"), "one app is one agent")
        XCTAssertNil(TeamPlan.parse("I can't do that | sorry", goal: "x"))
    }

    func testTheyTakeTurns() throws {
        let script = TeamScript(plan: try XCTUnwrap(TeamPlan.parse(reply, goal: "")), startsAt: 100, screen: CGRect(x: 0, y: 0, width: 1600, height: 1000))
        XCTAssertEqual(script.turns.map(\.speaker), [-1, 0, 1])
        for (a, b) in zip(script.turns, script.turns.dropFirst()) { XCTAssertEqual(a.start + a.length, b.start, accuracy: 0.001) }
        XCTAssertGreaterThan(script.endsAt, 103)
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 1600, height: 1000).contains(script.seat(1)))
    }

    func testTeamCommands() {
        XCTAssertEqual(ActionParser.parse(line: "tell Pepper \"the total is 45\""), .action(.tell("Pepper", "the total is 45")))
        XCTAssertEqual(ActionParser.parse(line: "tell \"Hello there\""), .action(.say("Hello there")))
        XCTAssertEqual(ActionParser.parse(line: "hear Basil"), .action(.hear("Basil")))
        XCTAssertEqual(ActionParser.parse(line: "hear"), .action(.hear(nil)))
    }

    func testAskedForByName() {
        XCTAssertTrue(TeamPlan.isWanted("As a team, compare two phones"))
        XCTAssertTrue(TeamPlan.isWanted("اشتغلوا فريق واعملوا جدول"))
        XCTAssertFalse(TeamPlan.isWanted("open the Teams app"))
    }
}
