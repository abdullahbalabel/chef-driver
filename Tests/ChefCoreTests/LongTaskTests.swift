@testable import ChefCore
import Foundation
import XCTest

@MainActor
final class LongTaskTests: XCTestCase {
    private var session: MockSession!
    private var executor: MockExecutor!
    private var ui: MockUI!
    private var controller: AgentController!
    private var settings = AgentSettings()
    private var file: TaskPlaceFile!

    override func setUp() async throws {
        settings = AgentSettings(settleDelayMs: 0, instantCommands: false)
        settings.goesOnAlone = true
        file = TaskPlaceFile(file: FileManager.default.temporaryDirectory.appendingPathComponent("chef-place-\(UUID().uuidString).json"))
        make()
    }

    override func tearDown() async throws { file.clear() }

    /// Also what a restart of the app looks like: only the file is left.
    private func make() {
        (session, executor, ui) = (MockSession(), MockExecutor(), MockUI())
        controller = AgentController(session: session, perception: MockPerception(), executor: executor, ui: ui, settings: { [unowned self] in self.settings })
        controller.settleRechecks = [.milliseconds(1)]
        controller.settleQuiet = .milliseconds(1)
        controller.settleCap = .milliseconds(3)
        controller.comebackSecond = 0.001
        controller.placeFile = { [unowned self] in self.file }
    }

    private func begin(_ text: String = "collect the invoices and write the mail") async {
        let before = session.sent.count
        controller.submit(text, source: .typed)
        await waitUntil("first message") { session.sent.count == before + 1 }
    }

    private static let plan = "plan \"Get the invoices\" \"Put them in a table\" \"Write the mail\"\n"
    private static let lost = TurnResult(isError: true, subtype: "error_during_execution", text: "You're offline. Check your internet connection and try again.", terminalReason: TurnResult.modelAPIErrorReason)

    func testTellsThePlanAndSavesHisPlaceAfterEachStep() async {
        await begin()
        session.reply(Self.plan, "click #1\n", "finished 1 \"6 invoices in Documents/dec.xlsx\"\n", "look\n")
        await waitUntil("next message") { session.sent.count == 2 }
        XCTAssertEqual(ui.places.first?.place?.steps.count, 3)
        XCTAssertTrue(ui.places.first?.aloud.contains("3 steps") == true)
        XCTAssertEqual(ui.places.last?.aloud, "1 of 3 done. Now: Put them in a table.")
        XCTAssertEqual(file.load()?.steps.first?.note, "6 invoices in Documents/dec.xlsx")
        XCTAssertEqual(file.load()?.finished, 1)
        session.reply("done")
        await waitUntil { controller.phase == .idle }
        XCTAssertNil(file.load(), "a finished task leaves nothing behind")
        XCTAssertNil(controller.place)
    }

    func testHowFarAreYouIsAnsweredWithoutDisturbingHim() async {
        XCTAssertNil(controller.progress(askedWith: "وصلت لفين؟"), "nothing is going on")
        await begin()
        session.reply(Self.plan, "click #1\n", "finished 1 \"6 invoices\"\n", "look\n")
        await waitUntil("next message") { session.sent.count == 2 }
        session.push(.messageStart)
        XCTAssertEqual(controller.progress(askedWith: "يا شيف، وصلت لفين؟"), "خلصت 1 من 3. دلوقتي: Put them in a table.")
        XCTAssertEqual(controller.progress(askedWith: "how far are you?"), "1 of 3 done. Now: Put them in a table.")
        XCTAssertNil(controller.progress(askedWith: "خليها بالإنجليزي"))
        XCTAssertEqual(session.interrupts, 0)
        XCTAssertEqual(session.sent.count, 2, "no turn of the model for that")
        session.push(.textDelta("done\n"), .messageStop)
    }

    func testAConditionInTheMiddleKeepsWhatIsDone() async {
        await begin()
        session.reply(Self.plan, "click #1\n", "finished 1 \"6 invoices\"\n", "look\n")
        await waitUntil("next message") { session.sent.count == 2 }
        session.push(.messageStart)
        controller.submit("استنى، حط اللي بالدولار في صفحة لوحدها", source: .voice)
        session.push(.result(.interrupted))
        await waitUntil("the condition is sent") { session.sent.count == 3 }
        XCTAssertTrue(session.sentTexts[2].contains("Keep what is already done"))
        XCTAssertTrue(session.sentTexts[2].contains("never do a finished step again"))
        XCTAssertEqual(controller.place?.finished, 1)
        XCTAssertTrue(controller.place?.task.contains("بالدولار") == true, "also remembered for after a break")
        let task = controller.place?.task
        session.push(.messageStart, .textDelta("look\n"))
        controller.submit("هي الساعة كام؟", source: .voice)
        XCTAssertEqual(controller.place?.task, task, "a question on the side isn't part of the task")
        controller.stop()
    }

    /// "What time is it?" in the middle: the model answers and writes `done`, and that used to be the end of the task.
    func testAnAnswerInBetweenDoesNotEndTheTask() async {
        for (words, reply) in [("الساعة كام؟", "say \"الساعة 7:57\"\ndone\n"), ("الساعة كام", "say \"الساعة 7:57\"\n"), ("ساكم دلوت", "say \"مش فاهم قصدك: أوقف ولا أكمل؟\"\ndone\n")] {
            make()
            await begin()
            session.reply(Self.plan, "click #1\n", "finished 1 \"6 invoices\"\n", "look\n")
            await waitUntil { session.sent.count == 2 }
            session.push(.messageStart)
            controller.submit(words, source: .voice)
            session.push(.result(.interrupted))
            await waitUntil { session.sent.count == 3 }
            XCTAssertEqual(session.sentTexts[2].contains("changes nothing about the task"), SideQuestion.isQuestion(words), words)
            session.reply(reply)
            await waitUntil("the task goes on: \(words)") { session.sent.count == 4 }
            XCTAssertTrue(session.sentTexts[3].contains("do what is left of it now"))
            XCTAssertTrue(controller.phase.isBusy)
            if SideQuestion.isQuestion(words) { XCTAssertFalse(controller.place?.task.contains(words) == true) }
            session.reply("done\n") // said once more: then it is
            await waitUntil { controller.phase == .idle }
            XCTAssertEqual(session.sent.count, 4, "asked only once")
        }
    }

    /// Whatever the model makes of a change to the plan: nothing is done before the yes.
    func testAChangedPlanIsAskedAboutAgain() async {
        settings.goesOnAlone = false
        ui.holdsConfirm = true
        await begin()
        session.reply(Self.plan)
        await waitUntil { ui.questions.count == 1 }
        controller.submit("خليها بالإنجليزي", source: .voice)
        ui.answerConfirm(false)
        await waitUntil { session.sent.count == 2 }
        session.reply("click #1\nfile write \"Desktop/a.txt\" \"x\"\n") // straight to work
        await waitUntil("it is told off") { session.sent.count == 3 }
        XCTAssertTrue(session.sentTexts[2].contains("hasn't agreed to the plan yet"))
        XCTAssertFalse(executor.performed.contains { $0.touchesUI || $0.changesFiles })
        session.reply("plan \"Get the invoices\" \"Write the mail in English\"\n")
        await waitUntil { ui.questions.count == 2 }
        // A question instead of an answer: it is answered, and the plan is asked about once more.
        controller.submit("الساعة كام؟", source: .voice)
        ui.answerConfirm(false)
        await waitUntil { session.sent.count == 4 }
        session.reply("say \"7:57\"\ndone\n")
        await waitUntil { ui.questions.count == 3 }
        XCTAssertFalse(executor.performed.contains { $0.touchesUI || $0.changesFiles })
        ui.answerConfirm(true)
        await waitUntil { session.sent.count == 5 }
        XCTAssertTrue(session.sentTexts[4].contains("agreed to the plan"))
        session.reply("click #1\nlook\n")
        await waitUntil { executor.performed.contains { $0.touchesUI } }
        controller.stop()
    }

    /// The plan is on the screen and the user wants out, in words that nobody foresaw: it ends, and isn't asked about for ever.
    func testThereIsAWayOutOfThePlan() async {
        settings.goesOnAlone = false
        ui.holdsConfirm = true
        for replies in [["done\n"], ["say \"تمام، مش هعملها.\"\ndone\n", "done\n"]] {
            make()
            ui.holdsConfirm = true
            await begin()
            session.reply(Self.plan)
            await waitUntil { ui.questions.count == 1 }
            controller.submit("لا أنا غيّرت رأيي في الحكاية دي كلها", source: .voice)
            ui.answerConfirm(false)
            for (i, reply) in replies.enumerated() {
                await waitUntil { session.sent.count == 2 + i }
                session.reply(reply)
            }
            await waitUntil("it is over") { controller.phase == .idle }
            XCTAssertEqual(ui.questions.count, 1, "not asked again")
            XCTAssertEqual(session.sent.count, 1 + replies.count)
            XCTAssertNil(file.load())
            XCTAssertFalse(controller.canGoOn)
            XCTAssertFalse(executor.performed.contains { $0.touchesUI || $0.changesFiles })
        }
        // He only didn't understand: the plan comes back.
        make()
        ui.holdsConfirm = true
        await begin()
        session.reply(Self.plan)
        await waitUntil { ui.questions.count == 1 }
        controller.submit("ساكم دلوت", source: .voice)
        ui.answerConfirm(false)
        await waitUntil { session.sent.count == 2 }
        session.reply("say \"مش فاهم قصدك\"\ndone\n")
        await waitUntil { session.sent.count == 3 }
        XCTAssertTrue(session.sentTexts[2].contains("still waits for the user's yes"))
        session.reply("look\n")
        await waitUntil { ui.questions.count == 2 }
        ui.answerConfirm(false)
        await waitUntil { controller.phase == .idle }
    }

    func testDatesTypedIntoASheet() async {
        await begin()
        session.reply("open \"Microsoft Excel\"\ntype \"Day\\n23/10/2026\\n05/10/2026\"\nlook\n")
        await waitUntil { session.sent.count == 2 }
        XCTAssertTrue(executor.enqueued.contains(.type("Day\n2026-10-23\n2026-10-05")), "\(executor.enqueued)")
        session.reply("open \"Microsoft Excel\"\ntype \"05/10/2026\"\nlook\n")
        await waitUntil { session.sent.count == 3 }
        XCTAssertTrue(session.sentTexts[2].contains("nothing was written"))
        session.reply("open \"Notepad\"\ntype \"05/10/2026\"\nlook\n")
        await waitUntil { session.sent.count == 4 }
        XCTAssertTrue(executor.enqueued.contains(.type("05/10/2026")), "only sheets")
        controller.stop()
    }

    func testAFailedCommandBeforeItLeavesTheStepOpen() async {
        await begin()
        executor.failNext = "#1 is covered"
        session.reply(Self.plan, "click #1\n", "finished 1 \"all there\"\n")
        await waitUntil { session.sent.count == 2 }
        XCTAssertEqual(controller.place?.finished, 0)
    }

    func testAsksFirstWhenTheUserWantsThat() async {
        settings.goesOnAlone = false
        await begin()
        session.reply(Self.plan, "click #1\n")
        await waitUntil { session.sent.count == 2 }
        XCTAssertEqual(ui.questions, ["Start with this plan?"])
        XCTAssertFalse(executor.performed.contains { $0.touchesUI }, "nothing runs before the yes")
        XCTAssertTrue(session.sentTexts[1].contains("agreed to the plan"))
        XCTAssertNil(VoiceApproval(question: "Start with this plan?").word, "a plain yes is enough: nothing risky happens by it")
    }

    /// The user was still talking when the plan came: it is told again with the rest, and nothing begins before the yes.
    func testTheRestOfTheSentenceChangesThePlan() async {
        settings.goesOnAlone = false
        ui.holdsConfirm = true
        controller.submit("راجع فواتير أكتوبر", source: .voice)
        await waitUntil { session.sent.count == 1 }
        session.reply(Self.plan)
        await waitUntil { ui.questions.count == 1 }
        controller.submit("واكتب تقرير بالمشاكل", source: .voice)
        await waitUntil("the rest is sent") { session.sent.count == 2 }
        XCTAssertTrue(session.sentTexts[1].contains("still talking and goes on"))
        XCTAssertTrue(session.sentTexts[1].contains("hasn't agreed to your plan yet"))
        ui.answerConfirm(false) // the old question goes away: it counts for nothing
        session.reply("plan \"Get the invoices\" \"Put them in a table\" \"Write the report\"\n")
        await waitUntil { ui.questions.count == 2 }
        XCTAssertEqual(controller.place?.steps.last?.text, "Write the report")
        XCTAssertTrue(controller.place?.task.contains("واكتب تقرير") == true)
        XCTAssertFalse(executor.performed.contains { $0.touchesUI })
        ui.answerConfirm(true)
        await waitUntil { session.sent.count == 3 }
        XCTAssertTrue(session.sentTexts[2].contains("agreed to the plan"))
        controller.stop()
    }

    /// He stands still while somebody talks; when nothing comes of it, the plan is still asked about.
    func testHeldBeforeThePlanWasAskedAbout() async {
        settings.goesOnAlone = false
        await begin()
        session.push(.messageStart, .textDelta(Self.plan))
        await waitUntil { controller.place?.steps.count == 3 }
        XCTAssertTrue(controller.hold())
        XCTAssertEqual(ui.questions, [])
        controller.release()
        await waitUntil { ui.questions == ["Start with this plan?"] }
        await waitUntil { session.sent.count == 2 }
        XCTAssertTrue(session.sentTexts[1].contains("agreed to the plan"))
        controller.stop()
    }

    func testANoToThePlanEndsTheTask() async {
        settings.goesOnAlone = false
        ui.confirmAnswer = false
        await begin()
        session.reply(Self.plan)
        await waitUntil { controller.phase == .idle }
        XCTAssertNil(file.load())
        XCTAssertFalse(controller.canGoOn)
    }

    func testALostConnectionGoesOnAloneFromTheSameStep() async {
        await begin()
        session.reply(Self.plan, "click #1\n", "finished 1 \"6 invoices\"\n", "click #2\n", "confirm \"Send the email to Sam?\"\n", "click #3\n")
        await waitUntil { session.sent.count == 2 }
        session.push(.result(Self.lost))
        await waitUntil("he comes back") { session.sent.count == 3 }
        let text = session.sentTexts[2]
        XCTAssertTrue(ui.places.contains { $0.goesOn && $0.place?.interrupted == .connection })
        XCTAssertTrue(text.contains("1. Get the invoices [finished] -> 6 invoices"), text)
        XCTAssertTrue(text.contains("2. Put them in a table [you were here]"))
        XCTAssertTrue(text.contains("Click #2"), "what he did since then")
        XCTAssertTrue(text.contains("may already have happened: “Send the email to Sam?”"), "nothing is sent twice")
        XCTAssertTrue(text.contains("<screen"), "he looks at the screen before he goes on")
        XCTAssertTrue(text.hasSuffix("<user>collect the invoices and write the mail</user>"))
        XCTAssertNil(controller.place?.interrupted)
    }

    func testAsksBeforeGoingOnAndKeepGoingIsAYes() async {
        await begin()
        session.reply(Self.plan, "click #1\n", "finished 1 \"6 invoices\"\n")
        await waitUntil { session.sent.count == 2 }
        settings.goesOnAlone = false
        session.push(.result(Self.lost))
        await settle(40)
        XCTAssertEqual(session.sent.count, 2, "waits for the user")
        XCTAssertTrue(controller.canGoOn)
        controller.submit("كمّل", source: .voice)
        await waitUntil { session.sent.count == 3 }
        XCTAssertTrue(session.sentTexts[2].contains("[you were here]"))
        XCTAssertFalse(session.sentTexts[2].contains("<user>كمّل"))
    }

    func testPicksUpAfterARestartOfTheApp() async {
        await begin()
        session.reply(Self.plan, "click #1\n", "finished 1 \"6 invoices\"\n")
        await waitUntil { session.sent.count == 2 }
        settings.goesOnAlone = false
        make() // it was closed in the middle
        controller.pickUpPlace()
        XCTAssertEqual(ui.places.last?.place?.interrupted, .closed)
        XCTAssertEqual(ui.places.last?.goesOn, false)
        XCTAssertTrue(controller.goOn())
        await waitUntil { session.sent.count == 1 }
        XCTAssertTrue(session.sentTexts[0].contains("Chef Driver was closed"))
        XCTAssertTrue(session.sentTexts[0].contains("6 invoices"))
    }

    func testSomethingOldIsAskedAboutAlsoWhenHeGoesOnAlone() async {
        var place = TaskPlace(task: "a", at: Date(timeIntervalSinceNow: -5 * 3600))
        place.plan(["x", "y"])
        file.save(place)
        controller.pickUpPlace()
        XCTAssertEqual(ui.places.last?.goesOn, false)
        XCTAssertFalse(controller.phase.isBusy)
        place.touched = Date(timeIntervalSinceNow: -5 * 24 * 3600)
        file.save(place)
        make()
        controller.pickUpPlace()
        XCTAssertTrue(ui.places.isEmpty, "a task from last week is forgotten")
    }

    func testSleepStopsCleanlyAndKeepsThePlace() async {
        await begin()
        session.reply(Self.plan, "click #1\n", "finished 1 \"6 invoices\"\n")
        await waitUntil { session.sent.count == 2 }
        controller.suspend()
        XCTAssertFalse(controller.phase.isBusy)
        XCTAssertEqual(file.load()?.interrupted, .sleep)
        controller.pickUpPlace()
        await waitUntil { session.sent.count == 3 }
        XCTAssertTrue(session.sentTexts[2].contains("went to sleep"))
    }

    func testAWrongKeyIsNotAnInterruption() async {
        await begin()
        session.push(.result(TurnResult(isError: true, subtype: "x", text: "Example rejected the API key (invalid api key).", terminalReason: TurnResult.modelAPIErrorReason)))
        await settle(40)
        XCTAssertFalse(controller.canGoOn)
        XCTAssertEqual(session.sent.count, 1)
    }

    func testLongConversationsStartAfreshBetweenSteps() async {
        await begin()
        session.reply(Self.plan, "click #1\n", "finished 1 \"6 invoices\"\n", result: TurnResult(isError: false, subtype: "success", cacheReadTokens: 80_000))
        await waitUntil { session.sent.count == 2 }
        XCTAssertEqual(session.restarts, 1)
        XCTAssertTrue(session.sentTexts[1].contains("6 invoices"))
        XCTAssertTrue(session.sentTexts[1].contains("[you were here]"))
        XCTAssertTrue(controller.phase.isBusy)
    }

    func testEachStepHasItsOwnRounds() async {
        settings.maxStepsPerTask = 1
        await begin()
        session.reply(Self.plan, "click #1\n")
        await waitUntil { session.sent.count == 2 }
        session.reply("click #2\n", "finished 1 \"ok\"\n")
        await waitUntil("the next step has its own") { session.sent.count == 3 }
        session.reply("click #3\n")
        await waitUntil { session.sent.count == 4 || controller.phase == .idle }
        session.reply("click #4\n")
        await waitUntil { controller.phase == .idle }
        XCTAssertEqual(controller.place?.interrupted, .limit)
    }

    func testStoppedByTheUserStaysAndANewTaskReplacesIt() async {
        await begin()
        session.reply(Self.plan, "click #1\n", "finished 1 \"6 invoices\"\n")
        await waitUntil { session.sent.count == 2 }
        controller.stop()
        XCTAssertTrue(controller.canGoOn)
        await begin("something else")
        XCTAssertFalse(session.sentTexts.last!.contains("<place>"))
        XCTAssertNil(file.load())
    }

    func testASmallTaskInBetweenDoesNotCostThePlace() async {
        settings.goesOnAlone = false
        ui.confirmAnswer = true
        await begin()
        session.reply(Self.plan)
        await waitUntil { session.sent.count == 2 }
        session.reply("click #1\n", "finished 1 \"6 invoices\"\n")
        await waitUntil { session.sent.count == 3 }
        session.push(.result(Self.lost))
        await waitUntil { controller.canGoOn }
        // "كمّل" heard as something else, or simply another wish.
        await begin("كم بقى")
        XCTAssertFalse(session.sentTexts.last!.contains("<place>"))
        XCTAssertEqual(file.load()?.finished, 1, "still on the disk")
        session.reply("say \"?\"\ndone")
        await waitUntil { controller.canGoOn }
        XCTAssertEqual(controller.place?.steps.first?.note, "6 invoices")
        // Another long task takes its place.
        await begin("another")
        session.reply("plan \"x\" \"y\"\n")
        await waitUntil { file.load()?.steps.first?.text == "x" }
    }

    func testANewPlanKeepsWhatIsFinished() {
        var place = TaskPlace(task: "t")
        place.plan(["a", "b", "c"])
        XCTAssertTrue(place.finish(1, note: "my password is 1234"))
        XCTAssertNil(place.steps[0].note, "no secrets on the disk")
        XCTAssertFalse(place.finish(1, note: "again"))
        XCTAssertFalse(place.finish(9, note: "none"))
        place.plan(["d", "a", "e"])
        XCTAssertEqual(place.steps.map(\.text), ["a", "d", "e"])
        XCTAssertEqual(place.current, 1)
        var arabic = TaskPlace(task: "t")
        arabic.plan(["أجمع الفواتير", "أكتب الرسالة"])
        XCTAssertTrue(arabic.planAloud.hasPrefix("هعملها في خطوتين"))
        arabic.finish(1, note: "")
        XCTAssertEqual(arabic.stepAloud, "خلصت 1 من 2. دلوقتي: أكتب الرسالة.")
    }

    func testCommands() {
        XCTAssertEqual(ActionParser.parse(line: "plan \"a\" \"b\""), .action(.plan(["a", "b"])))
        XCTAssertEqual(ActionParser.parse(line: "finished 2 \"x y\""), .action(.finished(2, "x y")))
        XCTAssertEqual(ActionParser.parse(line: "finished"), .action(.done))
        XCTAssertEqual(ActionParser.parse(line: "show {\"a\":\"}\"}"), .action(.show("{\"a\":\"}\"}")))
        if case .action(.plan)? = ActionParser.parse(line: "plan \"only one\"") { XCTFail("one step is no plan") }
    }
}
