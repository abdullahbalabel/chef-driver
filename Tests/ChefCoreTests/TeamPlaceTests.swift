@testable import ChefCore
import Foundation
import XCTest

/// A team's task that was interrupted: only what isn't finished goes on, each part from where it was.
@MainActor
final class TeamPlaceTests: XCTestCase {
    private var ui: MockUI!
    private var session: MockSession!
    private var controller: AgentController!
    private var settings = AgentSettings()
    private var folder: URL!
    private var file: TaskPlaceFile!
    private var started: [TaskPlace] = []

    private let plan = TeamPlan(goal: "as a team, find both prices and put them in Excel", opening: "Go.", members: [
        TeamMember(name: "Basil", app: "Edge", job: "Find both prices and tell Pepper.", line: "On it."),
        TeamMember(name: "Pepper", app: "Excel", job: "Make a table, hear Basil, fill it in.", line: "I wait."),
        TeamMember(name: "Mango", app: "Word", job: "Write a summary.", line: "Fine."),
    ])

    override func setUp() async throws {
        settings = AgentSettings(settleDelayMs: 0, instantCommands: false)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("chef-team-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = TaskPlaceFile(file: folder.appendingPathComponent("task.json"))
        make(file)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func make(_ file: TaskPlaceFile) {
        (session, ui, started) = (MockSession(), MockUI(), [])
        controller = AgentController(session: session, perception: MockPerception(), executor: MockExecutor(), ui: ui, settings: { [unowned self] in self.settings })
        (controller.settleRechecks, controller.settleQuiet, controller.settleCap, controller.comebackSecond) = ([.milliseconds(1)], .milliseconds(1), .milliseconds(3), 0.001)
        controller.placeFile = { file }
        controller.goOnWithTeam = { [unowned self] in self.started.append($0) }
    }

    private func work() {
        controller.teamBegan(plan)
        controller.teamTold(from: "Basil", to: "Pepper", "A is 5, B is 7")
        controller.teamDone("Basil", said: "A is 5, B is 7")
        controller.teamTold(from: "Pepper", to: nil, "the table is ready")
        controller.teamWorks("Pepper", in: 4711)
    }

    func testOnlyTheUnfinishedPartsGoOnAfterARestart() throws {
        work()
        make(file) // Chef Driver was closed in the middle
        controller.pickUpPlace()
        XCTAssertTrue(started.isEmpty, "he asks first")
        XCTAssertEqual(ui.places.last?.place?.interrupted, .closed)
        XCTAssertEqual(ui.places.last?.place?.steps.map(\.done), [true, false, false])
        XCTAssertTrue(controller.goOn())
        let left = try XCTUnwrap(started.first)
        XCTAssertEqual(left.restOfTeam.members.map(\.name), ["Pepper", "Mango"])
        let pepper = try XCTUnwrap(left.unfinished.first)
        XCTAssertEqual(pepper.told.map(\.text), ["A is 5, B is 7"], "he hears it again")
        XCTAssertEqual(pepper.window, 4711)
        XCTAssertEqual(left.unfinished.last?.told.map(\.from), ["Pepper"], "told to everybody")
        let rules = left.teamRules(for: "Pepper")
        XCTAssertTrue(rules.contains("[finished: “A is 5, B is 7”]") && rules.contains("goes on now") && rules.contains("never do anything twice"), rules)
        XCTAssertFalse(rules.contains("Begin with one new window"))
        XCTAssertTrue(session.sent.isEmpty, "the lead itself doesn't start on the task")
    }

    func testGoesOnAloneAfterALostConnectionAndEndsClean() async {
        settings.goesOnAlone = true
        work()
        controller.teamLeft(nil, problem: "Pepper didn't finish: You're offline. Check your internet connection.")
        XCTAssertEqual(file.load()?.interrupted, .connection)
        await waitUntil("the team comes back") { self.started.count == 1 }
        XCTAssertNil(controller.place?.interrupted)
        controller.teamDone("Pepper", said: "filled in")
        controller.teamDone("Mango", said: "written")
        XCTAssertEqual(file.load()?.unfinished.count, 0)
        file.part("Pepper").save(TaskPlace(task: "x"))
        controller.teamOver()
        XCTAssertNil(file.load())
        XCTAssertNil(file.part("Pepper").load(), "nothing of the agents is left either")
        XCTAssertFalse(controller.canGoOn)
    }

    func testWhatTheTeamFoundIsKnownToTheNextRequestOnce() async {
        controller.submit("open Calculator", source: .typed) // his conversation is older than the team
        await waitUntil("the first request") { self.session.sent.count == 1 }
        controller.stop()
        work()
        controller.teamOver("compare both sites", result: "Site A: Nakhla, 1,806 SAR. Site B: Cozy <flat>, 2,046 SAR.")
        controller.submit("put them on a card", source: .typed)
        await waitUntil("the next request") { self.session.sent.count == 2 }
        let said = session.sentTexts[1]
        XCTAssertTrue(said.contains("<team_result>") && said.contains("Nakhla, 1,806 SAR") && said.contains("Cozy ‹flat>, 2,046 SAR"), said)
        controller.stop()
        controller.submit("and the weather?", source: .typed)
        await waitUntil("the one after") { self.session.sent.count == 3 }
        XCTAssertFalse(session.sentTexts[2].contains("<team_result>"), "he has read it")
    }

    func testANewConversationForgetsTheTeam() async {
        controller.teamOver("compare", result: "Nakhla, 1,806 SAR")
        controller.newConversation()
        controller.submit("put them on a card", source: .typed)
        await waitUntil("the request") { self.session.sent.count == 1 }
        XCTAssertFalse(session.sentTexts[0].contains("<team_result>"))
    }

    func testATeamIsAskedHowFarItIs() {
        work()
        XCTAssertEqual(controller.progress(askedWith: "وصلت لفين؟"), "خلص 1 من 3. لسه شغالين: Pepper، Mango.")
        XCTAssertEqual(controller.progress(askedWith: "How far are you?"), "1 of 3 parts are done. Still working: Pepper, Mango.")
        XCTAssertTrue(started.isEmpty)
    }

    func testWhatStopsATeam() {
        controller.teamBegan(plan)
        controller.teamLeft(.stopped)
        XCTAssertFalse(controller.canGoOn, "nothing was finished, so nothing is kept")
        work()
        controller.teamLeft(.sleep)
        controller.teamLeft(nil, problem: "whatever comes after it")
        XCTAssertEqual(file.load()?.interrupted, .sleep)
        controller.forgetPlace()
        XCTAssertNil(file.load())
        work()
        controller.pickUpPlace()
        XCTAssertNil(controller.place?.interrupted, "it is still at work")
    }

    func testAPlanThatNeverCame() async {
        controller.teamNotPlanned("as a team, do it", problem: "You're offline.")
        XCTAssertFalse(controller.canGoOn)
        settings.goesOnAlone = true
        controller.teamNotPlanned("as a team, do it", problem: "You're offline.")
        await waitUntil { self.started.count == 1 }
        XCTAssertEqual(started.first?.team?.isEmpty, true)
    }

    func testSecretsAreNotWrittenDown() {
        controller.teamBegan(plan)
        controller.teamTold(from: "Basil", to: "Pepper", "the password is hunter2")
        XCTAssertFalse((try? String(contentsOf: file.file, encoding: .utf8))?.contains("hunter2") ?? true)
        var secret = plan
        secret.members[0].job = "Sign in with password hunter2"
        controller.teamBegan(secret)
        XCTAssertNil(file.load())
    }

    /// The agent itself: his place is kept in his own file, and he waits for the lead instead of coming back by himself.
    func testAnAgentKeepsWhatHeDid() async {
        settings.isInTeam = true
        settings.goesOnAlone = true
        let own = file.part("Pepper")
        XCTAssertEqual(own.file.lastPathComponent, "task-pepper.json")
        XCTAssertEqual(file.part("../Pép 1").file.deletingLastPathComponent().path, folder.path)
        make(own)
        controller.submit("Make a table", source: .typed)
        await waitUntil { self.session.sent.count == 1 }
        session.reply("click #1\n", "confirm \"Save over prices.xlsx?\"\n", "look\n")
        await waitUntil { self.session.sent.count == 2 }
        session.push(.result(TurnResult(isError: true, subtype: "error_during_execution", text: "You're offline.", terminalReason: TurnResult.modelAPIErrorReason)))
        await waitUntil { own.load()?.interrupted == .connection }
        await settle(60)
        XCTAssertEqual(session.sent.count, 2, "the lead decides when")
        make(own)
        let left = own.load()!
        controller.start(left.task, place: left)
        await waitUntil { self.session.sent.count == 1 }
        XCTAssertTrue(session.sentTexts[0].contains("Click #1") && session.sentTexts[0].contains("“Save over prices.xlsx?”") && session.sentTexts[0].contains("the connection was lost"), session.sentTexts[0])
    }
}
