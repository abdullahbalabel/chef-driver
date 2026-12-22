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
        XCTAssertTrue(plan.rules(for: "Pepper", windowIsReady: true).contains("Basil works in Safari"))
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

    /// The same sentences are tested in the Windows app.
    func testAskedForByName() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("team-words.txt")
        let lines = try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }
        XCTAssertGreaterThan(lines.count, 30)
        for line in lines { XCTAssertEqual(TeamPlan.isWanted(String(line.dropFirst(2))), line.hasPrefix("+"), String(line)) }
    }

    func testAllBrowsersAreOneApp() throws {
        for (a, b) in [("Google Chrome", "Microsoft Edge"), ("Edge", "Firefox"), ("Safari", "Brave Browser"), ("Opera GX", "Arc"), ("chrome.exe", "browser")] {
            XCTAssertNil(TeamPlan.parse("member | Basil | \(a) | search one | a\nmember | Pepper | \(b) | search two | b", goal: "x"), "\(a) and \(b)")
        }
        for app in ["Search", "Archive Utility", "Word", "Operator", "Microsoft Excel"] { XCTAssertFalse(TeamPlan.isBrowser(app), app) }
        let plan = try XCTUnwrap(TeamPlan.parse("""
        lead | Basil and Pepper search, Mango writes what Pepper finds.
        member | Basil | Google Chrome | Find the first price and tell Mango. | On it.
        member | Pepper | Microsoft Edge | Find the second price and tell Mango. | Me too.
        member | Mango | Excel | Wait for Basil and Pepper, then fill the table. | I wait for Pepper.
        """, goal: "x"))
        XCTAssertEqual(plan.members.map(\.name), ["Basil", "Mango"])
        XCTAssertTrue(plan.members[0].job.contains("Find the first price") && plan.members[0].job.contains("Find the second price"))
        XCTAssertFalse(plan.members[1].job.contains("Pepper") || plan.members[1].line.contains("Pepper") || plan.opening.contains("Pepper"), "nobody waits for someone who isn't there")
    }

    /// Where each agent gets a window of its own, several search at once, all in one browser. Other apps stay one agent each.
    func testSeveralSearchInOneBrowser() throws {
        let plan = try XCTUnwrap(TeamPlan.parse("""
        lead | Each of you takes one site.
        member | Basil | Google Chrome | Search Booking, then wait for Pepper and Mango. | On it.
        member | Pepper | Microsoft Edge | Search Agoda and tell Basil. | Me too.
        member | Mango | Chrome | Search Gathern and tell Basil. | And me.
        """, goal: "x", sharesBrowser: true))
        XCTAssertEqual(plan.members.map(\.name), ["Basil", "Pepper", "Mango"])
        XCTAssertEqual(Set(plan.members.map(\.app)), ["Google Chrome"])
        XCTAssertTrue(plan.rules(for: "Pepper", windowIsReady: true).contains("a window of its own"))
        XCTAssertNil(TeamPlan.parse("member | Basil | Excel | a | b\nmember | Pepper | excel | c | d", goal: "x", sharesBrowser: true))
        for asked in [true, false] {
            let prompt = TeamPlan.plannerPrompt(browser: "Google Chrome", asked: asked)
            XCTAssertTrue(prompt.contains("one browser: Google Chrome") && prompt.contains("one agent for each website"))
            XCTAssertFalse(prompt.contains("never give two agents a browser each") || prompt.contains("reply solo, also when"), "every rule was found and changed")
            XCTAssertEqual(prompt.contains("find a way to divide it"), asked)
        }
    }

    func testOneWindowForEachAgent() throws {
        let plan = try XCTUnwrap(TeamPlan.parse(reply, goal: "compare"))
        let ready = plan.rules(for: "Basil", windowIsReady: true)
        XCTAssertTrue(ready.contains("never open another window") && ready.contains("new tab"))
        XCTAssertFalse(ready.contains("new window or document"))
        XCTAssertTrue(ready.contains("What is in it is theirs") && ready.contains("Your first page goes in a new tab."))
        XCTAssertTrue(plan.rules(for: "Pepper", windowIsReady: true).contains("begin a new document"))
        XCTAssertFalse(plan.rules(for: "Pepper", windowIsReady: true).contains("new tab"), "only for a browser")
        XCTAssertTrue(plan.rules(for: "Basil", windowIsReady: false).contains("Begin with one new window"))
        XCTAssertTrue(TeamPlan.plannerPrompt.contains("count as one app: never give two agents a browser each"))
    }
}
