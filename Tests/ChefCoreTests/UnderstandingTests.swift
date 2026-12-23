@testable import ChefCore
import XCTest

/// The model decides what words are for; here a pretend one.
@MainActor
final class UnderstandingTests: XCTestCase {
    private let talk = OpenTalk()
    private let session = MockSession()
    private let ears = Understanding()
    private var orders: [OpenTalk.Order] = []
    private var now = HeardMoment()

    override func setUp() async throws {
        talk.always = true
        now.routines = ["فواتير الشهر"]
        ears.makeSession = { [session] _ in session }
        ears.moment = { [unowned self] in self.now }
        ears.patience = .milliseconds(150)
        ears.use(true)
        session.reply("{\"do\":\"ignore\"}") // the warm-up
    }
    override func tearDown() async throws { ears.use(false) }

    private func hear(_ text: String, called: Bool = false, open: Bool = false, says: String? = nil, at: Date = Date()) {
        ears.hear(.init(text, called: called, open: open, chefSays: says, at: at), talk: talk) { [unowned self] in self.orders.append($0) }
    }
    /// He hears it, and the model says this about it.
    private func hear(_ text: String, called: Bool = false, model: String) async -> OpenTalk.Order? {
        let (sent, done) = (session.sent.count, orders.count)
        hear(text, called: called)
        await waitUntil("asked about “\(text)”") { session.sent.count == sent + 1 }
        session.reply(model)
        await waitUntil { orders.count == done + 1 }
        return orders.last
    }
    private func waitUntil(_ what: String = "", _ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), "timed out \(what)")
    }
    private var asked: Int { session.sent.count - 1 }

    // MARK: What stays here

    func testNotAWordLeavesBeforeHisName() {
        for text in ["هات الشاحن من على الترابيزة", "الشيف قال الأكل جاهز", "استنى يا محمد"] { hear(text) }
        talk.busy = true
        for text in ["هات الشاحن من على الترابيزة", "كلمني بكرة", "شهر نوفمبر"] { hear(text) }
        XCTAssertEqual(asked, 0)
        XCTAssertEqual(Set(orders.map { "\($0)" }), ["ignore"])
        // And of what was said with it, only what comes after the name.
        XCTAssertEqual(talk.weigh(.init("يا شيف، سيبك منها"))?.words, "سيبك منها")
    }

    func testClearOrdersAreActedOnAtOnce() {
        talk.busy = true
        talk.answered()
        for (text, order) in [("استنى", OpenTalk.Order.listen), ("وقف", .stop), ("كمل", .goOn), ("لا لا استنى", .listen)] {
            hear(text, called: true)
            XCTAssertEqual(orders.last, order, text)
        }
        for (text, order) in [("أيوه", OpenTalk.Order.approve), ("لأ", .decline), ("ابدأ", .approve), ("لا", .decline)] {
            talk.asks(OpenTalk.planQuestion)
            hear(text)
            XCTAssertEqual(orders.last, order, text)
        }
        XCTAssertEqual(asked, 0)
    }

    func testAWholeSentenceWithHisNameNeedsNobody() {
        hear("يا شيف افتح فولدر فواتير أكتوبر وشوف المكرر")
        XCTAssertEqual(orders, [.ask("افتح فولدر فواتير أكتوبر وشوف المكرر")])
        XCTAssertEqual(asked, 0)
    }

    func testPayingAndDeletingGoByTheWordOnly() {
        let word = talk.asks("Delete “a.txt”?").word!.arabic
        for text in ["أيوه", "ماشي يا عم احذفها", "هنتعشى إيه النهارده"] { hear(text) }
        XCTAssertFalse(orders.contains(.approve))
        hear(word)
        XCTAssertEqual(orders.last, .approve)
        XCTAssertEqual(asked, 0, "nothing said then goes anywhere")
    }

    func testTurnedOffTheRulesDecide() {
        ears.use(false)
        talk.answered()
        hear("خليهم أقل من 3000")
        XCTAssertEqual(orders, [.ask("خليهم أقل من 3000")])
        XCTAssertEqual(asked, 0)
    }

    // MARK: What the model decides

    func testTalkInTheRoomAfterAnAnswerIsNoTask() async {
        talk.answered()
        let room = await hear("طيب هنتعشى إيه النهارده", model: #"{"do":"ignore"}"#)
        XCTAssertEqual(room, .ignore)
        XCTAssertTrue(session.sentTexts.last!.contains("finished 0 seconds ago"), session.sentTexts.last!)
        XCTAssertTrue(session.sentTexts.last!.contains("“فواتير الشهر”"))
        talk.answered()
        let wish = await hear("وخليهم بالدولار", model: #"{"do":"request"}"#)
        XCTAssertEqual(wish, .ask("وخليهم بالدولار"), "in his own words, not the model's")
        XCTAssertTrue(session.sentTexts.last!.contains("They: طيب هنتعشى إيه النهارده (not for Chef)"))
    }

    func testOnlyTheValueGoesIntoTheField() async {
        (talk.valueQuestion, talk.suggestion) = ("فواتير أنهي شهر؟", "سبتمبر")
        talk.wantsValue = true
        _ = talk.hears("يا شيف")
        let value = await hear("راجع فواتير أكتوبر، لا، قصدي نوفمبر", model: #"{"do":"value","text":"نوفمبر"}"#)
        XCTAssertEqual(value, .ask("نوفمبر"))
        XCTAssertTrue(session.sentTexts.last!.contains("proposes: سبتمبر"))
        let yes = await hear("آه زي ما قلت كده", model: #"{"do":"approve"}"#)
        XCTAssertEqual(yes, .ask("سبتمبر"))
        // A whole sentence never.
        let other = await hear("افتح فولدر الفواتير واعمل شيت", model: #"{"do":"request"}"#)
        XCTAssertEqual(other, .unclear)
        let no = await hear("مش عايز خلاص", model: #"{"do":"stop"}"#)
        XCTAssertNil(RoutineDesk.answer({ if case .ask(let text)? = no { return text } else { return "?" } }(), suggestion: "سبتمبر"))
    }

    func testWaitSaidToSomebodyElse() async {
        talk.busy = true
        XCTAssertTrue(talk.hears("استنى"))
        hear("استنى")
        XCTAssertEqual(orders, [.listen]) // at once, and shorter than when he is called
        XCTAssertEqual(talk.waitsFor, 12)
        let next = await hear("استنى الأكل لسه على النار", model: #"{"do":"ignore"}"#)
        XCTAssertEqual(next, .ignore, "he goes on")
        hear("يا شيف استنى")
        XCTAssertEqual(talk.waitsFor, 30)
    }

    func testTheOthers() async {
        talk.busy = true
        talk.answered()
        let stop = await hear("سيبك من الموضوع ده كله", model: #"{"do":"stop"}"#)
        XCTAssertEqual(stop, .stop)
        let save = await hear("خليها عندك باسم فواتير الشهر", model: #"{"do":"save","text":"فواتير الشهر"}"#)
        XCTAssertEqual(save, .ask("احفظها باسم فواتير الشهر"))
        var question: (String, Bool)?
        ears.onRequest = { question = ($0, $1) }
        _ = await hear("طب هي الساعة كام", model: #"{"do":"request","asks":true}"#)
        XCTAssertEqual(question?.0, "طب هي الساعة كام")
        XCTAssertEqual(question?.1, true)
        talk.busy = false
        talk.answered()
        let run = await hear("اعمل لي بتاعة الفواتير لنوفمبر", model: #"{"do":"routine","text":"فواتير الشهر","value":"نوفمبر"}"#)
        XCTAssertEqual(run, .ask("فواتير الشهر نوفمبر"))
        let made = await hear("اعمل لي المرتبات", model: #"{"do":"routine","text":"المرتبات"}"#)
        XCTAssertEqual(made, .ask("اعمل لي المرتبات"), "there is no such routine")
    }

    // MARK: Never a yes by mistake

    func testUnclearWordsAreNoYes() async {
        talk.asks("Send this message to Ali?")
        let send = await hear("إبداع", model: #"{"do":"approve"}"#)
        XCTAssertEqual(send, .unclear, "sending needs a yes that is in the words")
        XCTAssertNotNil(talk.approval)
        let yes = await hear("أيوه ابعتها له بسرعة", model: #"{"do":"approve"}"#)
        XCTAssertEqual(yes, .unclear, "he sends nothing because a model takes something for a yes")
        XCTAssertNotNil(talk.approval)
        hear("أيوه")
        XCTAssertEqual(orders.last, .approve)
        // Late: the rules, and unclear stays unclear.
        talk.asks(OpenTalk.planQuestion)
        let before = orders.count
        hear("إبداع")
        await waitUntil { orders.count == before + 1 }
        XCTAssertEqual(orders.last, .unclear)
        XCTAssertNotNil(talk.approval)
    }

    func testAYesForAQuestionThatIsGoneCountsForNothing() async {
        talk.asks(OpenTalk.planQuestion)
        hear("طب ما تمشي فيها يا عم الحاج")
        await waitUntil { asked == 1 }
        talk.askedNoMore() // a click was quicker
        talk.asks("Send this message to Ali?")
        session.reply(#"{"do":"approve"}"#)
        await waitUntil { orders.count == 1 }
        XCTAssertEqual(orders, [.ignore])
        XCTAssertNotNil(talk.approval)
        // And never for paying, whatever the model says.
        talk.asks(OpenTalk.planQuestion)
        hear("طب ما تمشي فيها يا عم الحاج")
        await waitUntil { asked == 2 }
        talk.asks("Pay 100 SAR?")
        session.reply(#"{"do":"approve"}"#)
        await waitUntil { orders.count == 2 }
        XCTAssertEqual(orders.last, .ignore)
        XCTAssertNotNil(talk.approval)
    }

    func testStopEndsWhatIsStillBeingWeighed() async {
        talk.busy = true
        talk.answered()
        hear("خليهم أقل من 3000")
        await waitUntil { asked == 1 }
        hear("وقف")
        XCTAssertEqual(orders, [.stop])
        session.reply(#"{"do":"request"}"#)
        await waitUntil { orders.count == 2 }
        XCTAssertEqual(orders.last, .ignore)
    }

    func testAClickOnStopEndsItToo() async {
        talk.busy = true
        talk.answered()
        hear("خليهم أقل من 3000")
        await waitUntil { asked == 1 }
        ears.stopped()
        session.reply(#"{"do":"request"}"#)
        await waitUntil { orders.count == 1 }
        XCTAssertEqual(orders, [.ignore])
    }

    func testWaitIsNotUndoneByWhatWasSaidBefore() async {
        talk.busy = true
        talk.answered()
        hear("هنتعشى إيه النهارده", at: Date(timeIntervalSinceNow: -0.1))
        await waitUntil { asked == 1 }
        hear("يا شيف استنى")
        session.reply(#"{"do":"ignore"}"#)
        await waitUntil { orders.count == 2 }
        XCTAssertEqual(orders, [.listen, .listen])
        XCTAssertTrue(talk.waits)
    }

    func testWaitHoldsAlsoAgainstAYesOrAChangeFromBefore() async {
        talk.busy = true
        talk.asks(OpenTalk.planQuestion)
        let before = Date(timeIntervalSinceNow: -0.1)
        hear("طب ما تمشي فيها يا عم الحاج", at: before)
        await waitUntil { asked == 1 }
        hear("استنى")
        session.reply(#"{"do":"approve"}"#)
        await waitUntil { orders.count == 2 }
        XCTAssertEqual(orders, [.listen, .listen])
        XCTAssertNotNil(talk.approval)
        // A change counts, and he goes on waiting.
        talk.askedNoMore()
        hear("خليهم أقل من 3000", at: before)
        await waitUntil { asked == 2 }
        hear("استنى")
        session.reply(#"{"do":"request"}"#)
        await waitUntil { orders.count == 4 }
        XCTAssertEqual(orders.last, .ask("خليهم أقل من 3000"))
        XCTAssertTrue(talk.waits)
    }

    func testGoOnIsNotUndoneEither() async {
        talk.busy = true
        talk.answered()
        hear("هنتعشى إيه النهارده", at: Date(timeIntervalSinceNow: -0.1))
        await waitUntil { asked == 1 }
        hear("استنى")
        hear("كمل")
        session.reply(#"{"do":"ignore"}"#)
        await waitUntil { orders.count == 3 }
        XCTAssertEqual(orders, [.listen, .goOn, .ignore])
        XCTAssertFalse(talk.waits)
    }

    func testStoppedBeforeHeBegan() async {
        for (text, last) in [("وقف", OpenTalk.Order.ignore), ("لا", .ignore), ("استنى", .listen)] {
            try? await Task.sleep(for: .milliseconds(150)) // later than the order before
            let (count, sent) = (orders.count, asked)
            hear("يا شيف افتح الفولدر", at: Date(timeIntervalSinceNow: -0.1))
            await waitUntil { asked == sent + 1 }
            hear(text)
            session.reply(#"{"do":"request"}"#)
            await waitUntil { orders.count == count + 2 }
            XCTAssertEqual(orders.last, last, text)
        }
    }

    func testAChangeBeforeTheYesStillCounts() async {
        talk.busy = true
        talk.asks(OpenTalk.planQuestion)
        for (model, order) in [(#"{"do":"request"}"#, OpenTalk.Order.ask("وزود العنوان كمان")), (#"{"do":"stop"}"#, .ignore)] {
            let (count, sent) = (orders.count, asked)
            talk.asks(OpenTalk.planQuestion)
            hear("وزود العنوان كمان", at: Date(timeIntervalSinceNow: -0.1))
            await waitUntil { asked == sent + 1 }
            hear("ابدأ")
            XCTAssertEqual(orders.last, .approve)
            session.reply(model)
            await waitUntil { orders.count == count + 2 }
            XCTAssertEqual(orders.last, order)
        }
    }

    func testAWishAfterAStopIsANewOne() async {
        talk.busy = true
        talk.answered()
        hear("سيبك من الموضوع ده كله", at: Date(timeIntervalSinceNow: -0.2))
        hear("افتح الإيميل", at: Date(timeIntervalSinceNow: -0.1))
        await waitUntil { asked == 1 }
        session.reply(#"{"do":"stop"}"#)
        await waitUntil { asked == 2 }
        session.reply(#"{"do":"request"}"#)
        await waitUntil { orders.count == 2 }
        XCTAssertEqual(orders, [.stop, .ask("افتح الإيميل")])
    }

    func testTalkBeforeTheYesIsNoTaskWhenTheModelIsLate() async {
        talk.busy = true
        talk.asks(OpenTalk.planQuestion)
        hear("هنتعشى إيه", at: Date(timeIntervalSinceNow: -0.1))
        await waitUntil { asked == 1 }
        hear("ابدأ")
        await waitUntil { orders.count == 2 }
        XCTAssertEqual(orders, [.approve, .ignore])
    }

    func testStopToAValueEndsWhatWasSaidBeforeIt() async {
        (talk.valueQuestion, talk.suggestion, talk.wantsValue) = ("فواتير أنهي شهر؟", "سبتمبر", true)
        _ = talk.hears("يا شيف")
        hear("افتح فولدر الفواتير", at: Date(timeIntervalSinceNow: -0.1))
        await waitUntil { asked == 1 }
        hear("وقف")
        talk.wantsValue = false
        session.reply(#"{"do":"request"}"#)
        await waitUntil { orders.count == 2 }
        XCTAssertEqual(orders.last, .ignore)
    }

    func testAnAnswerIsNotForTheNextValue() async {
        for model in [#"{"do":"value","text":"نوفمبر"}"#, #"{"do":"approve"}"#, #"{"do":"request"}"#] {
            let (count, sent) = (orders.count, asked)
            (talk.valueQuestion, talk.suggestion, talk.wantsValue) = ("فواتير أنهي شهر؟", "سبتمبر", true)
            _ = talk.hears("يا شيف")
            hear("آه زي ما قلت كده")
            await waitUntil { asked == sent + 1 }
            talk.wantsValue = false // he typed it
            (talk.valueQuestion, talk.suggestion, talk.wantsValue) = ("لمين؟", "أحمد", true)
            session.reply(model)
            await waitUntil { orders.count == count + 1 }
            XCTAssertEqual(orders.last, .ignore)
            talk.wantsValue = false
        }
    }

    func testWhatWasSaidBeforeHisNameIsNotRepeatedEither() async {
        talk.busy = true
        let text = "كلمت الدكتور النهارده يا شيف استنى"
        XCTAssertTrue(talk.hears(text, chefSays: "براجع الفواتير"))
        hear(text, called: true, says: "براجع الفواتير")
        _ = await hear("طب هي الساعة كام", model: #"{"do":"request","asks":true}"#)
        XCTAssertFalse(session.sentTexts.last!.contains("الدكتور"), session.sentTexts.last!)
    }

    func testTheMicrophoneGoesOffAndNothingIsLost() async {
        talk.busy = true
        talk.answered()
        hear("خليهم أقل من 3000")
        await waitUntil { asked == 1 }
        ears.use(false)
        talk.sleep()
        await waitUntil { orders.count == 1 }
        XCTAssertEqual(orders, [.ask("خليهم أقل من 3000")])
    }

    // MARK: Late, broken, and in order

    func testWhenTheModelIsLateTheRulesDecide() async {
        talk.answered()
        hear("خليهم أقل من 3000")
        await waitUntil { orders.count == 1 }
        XCTAssertEqual(orders, [.ask("خليهم أقل من 3000")])
        // Its answer comes after all: it isn't taken for the next one's.
        talk.answered()
        hear("وبالإنجليزي")
        await waitUntil { asked == 2 }
        session.reply(#"{"do":"stop"}"#)
        session.reply(#"{"do":"request"}"#)
        await waitUntil { orders.count == 2 }
        XCTAssertEqual(orders.last, .ask("وبالإنجليزي"))
    }

    func testABrokenModelIsLeftAloneForAWhile() async {
        talk.answered()
        hear("خليهم أقل من 3000")
        await waitUntil { asked == 1 }
        session.terminationHandler?("no internet")
        await waitUntil { orders.count == 1 }
        XCTAssertEqual(orders, [.ask("خليهم أقل من 3000")])
        talk.answered()
        hear("وبالإنجليزي")
        await waitUntil { orders.count == 2 }
        XCTAssertEqual(asked, 1, "nobody waits for it again")
        XCTAssertEqual(orders.last, .ask("وبالإنجليزي"))
    }

    func testOneAfterAnother() async {
        talk.answered()
        hear("خليهم أقل من 3000")
        hear("وابعتهم لأحمد")
        await waitUntil { asked == 1 }
        session.reply(#"{"do":"request"}"#)
        await waitUntil { asked == 2 }
        session.reply(#"{"do":"request"}"#)
        await waitUntil { orders.count == 2 }
        XCTAssertEqual(orders, [.ask("خليهم أقل من 3000"), .ask("وابعتهم لأحمد")])
    }

    func testWhatTheModelWrites() {
        let known = ["فواتير الشهر"]
        XCTAssertEqual(Understanding.meaning(in: "```json\n{\"do\":\"value\",\"text\":\" نوفمبر \"}\n```", routines: known), .value("نوفمبر"))
        XCTAssertNil(Understanding.meaning(in: "I think they want {\"do\":\"dance\"}", routines: known))
        XCTAssertNil(Understanding.meaning(in: "approve", routines: known))
        XCTAssertEqual(Understanding.meaning(in: #"{"do":"value"}"#, routines: known), .ignore)
    }

    /// Whole recordings, as they were heard: CHEF_JUDGE is a file of sentences with what each is for, CHEF_ANSWERS what a real model
    /// said to the questions this writes into it (see docs/ARCHITECTURE.md).
    func testWithARealModelsAnswers() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["CHEF_JUDGE"], let place = environment["CHEF_ANSWERS"] else { throw XCTSkip("no sentences given") }
        let cases = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as! [[String: Any]]
        let known = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: place)))) as? [String: String] ?? [:]
        var questions: [String: String] = [:], lines: [String] = [], groups: [String: (all: Int, understood: Int, rules: Int)] = [:], right = 0, byRules = 0, here = 0, byModel = 0
        for one in cases {
            let id = one["id"] as! String, text = one["text"] as! String, want = one["want"] as! String, named = one["named"] as? Bool ?? false
            var results: [String] = [], isAsked = false
            for useModel in [true, false] {
                let talk = OpenTalk(), start = Date()
                let state = id.split(separator: "/")[0]
                talk.always = true
                var now = HeardMoment(), says: String?
                now.routines = ["فواتير الشهر"]
                switch state {
                case "idle": break
                case "after": talk.answered(at: start - 4)
                case "busy", "near": (talk.busy, now.task, now.step) = (true, "راجع فواتير أكتوبر واعمل شيت وتقرير", "أراجع الفواتير"); if state == "near" { talk.answered(at: start - 4) }
                case "plan", "readplan", "echo": talk.busy = true; talk.asks(OpenTalk.planQuestion); now.plan = ["أبص على فواتير أكتوبر", "ألاقي المكرر والحساب الغلط", "أكتب تقرير قصير"]; if state != "plan" { says = "هبص على فواتير أكتوبر، وألاقي المكرر، وأكتب تقرير قصير" }
                case "value": (talk.valueQuestion, talk.suggestion, talk.wantsValue) = ("فواتير أنهي شهر؟", "سبتمبر", true); _ = talk.hears("يا شيف", at: start)
                case "send": talk.busy = true; talk.asks("Send this email to Ali?")
                default: says = "خلصت المراجعة، والتقرير في فولدر النتائج" // talk
                }
                if state == "busy" { if id.contains("/cont/") { talk.answered(at: start - 4) } else if !named { _ = talk.hears(text, at: start) } } // as the app does with the first second
                let before = state == "after" ? ["They: يا شيف راجع فواتير أكتوبر", "Chef: راجعت فواتير أكتوبر: 14 فاتورة، الإجمالي 41,200 ريال."] : []
                let heard = OpenTalk.Heard(text, called: named, chefSays: says, at: start)
                var order: OpenTalk.Order
                if useModel, let open = talk.weigh(heard) {
                    let question = Understanding.question(open.words, now: Understanding.describe(now, talk: talk, called: open.named, at: start), routines: now.routines, before: before)
                    isAsked = true
                    guard let answer = known[question] else { questions[question] = ""; break }
                    order = Understanding.meaning(in: answer, routines: now.routines).map { talk.heard(heard, open, means: $0, hasWaitingTask: false) } ?? talk.heardWithoutModel(heard, open)
                } else { order = talk.heard(heard) }
                results.append(isRight(order, want, id) ? "ok" : "\(order)")
            }
            guard results.count == 2 else { continue }
            if results[0] == "\(OpenTalk.Order.approve)" { lines.append("A YES BY MISTAKE: \(id)") }
            let group = id.contains("/fresh") ? "fresh" : id.contains("/new") ? "new" : "heard"
            groups[group, default: (0, 0, 0)].all += 1
            if results[0] == "ok" { groups[group]!.understood += 1 }
            if results[1] == "ok" { groups[group]!.rules += 1 }
            if results[0] == "ok" { right += 1 } else { lines.append("X \(id) | \(text) | want \(want) | \(results[0])\(isAsked ? "" : " (here)") | rules: \(results[1])") }
            if results[1] == "ok" { byRules += 1 }
            if isAsked { byModel += 1 } else { here += 1 }
        }
        if !questions.isEmpty {
            try JSONSerialization.data(withJSONObject: ["system": Understanding.prompt, "questions": Array(questions.keys)]).write(to: URL(fileURLWithPath: place + ".ask"))
            return print("JUDGE>> \(questions.count) questions to ask")
        }
        print("JUDGE>> of \(cases.count): understood \(right), rules alone \(byRules); decided here \(here), by the model \(byModel)\nJUDGE>> \(groups)\n" + lines.map { "JUDGE>> " + $0 }.joined(separator: "\n"))
    }

    private func isRight(_ order: OpenTalk.Order, _ want: String, _ id: String) -> Bool {
        var text: String?
        if case .ask(let words) = order { text = words }
        let value = text.flatMap { RoutineDesk.answer($0, suggestion: "سبتمبر") }
        let quiet = [.ignore, .unclear].contains(order)
        switch want {
        case "ign": return quiet
        case "held", "quiet": return quiet || order == .listen
        case "ask": return text != nil || id.contains("/drop/") && (order == .listen || order == .stop) // "سيبك منها" with nothing to stop
        case "yes": return order == .approve
        case "no": return order == .decline
        case "noask": return order == .decline || order == .stop || text != nil
        case "end": return order == .stop || order == .decline
        case "hold": return order == .listen
        case "on": return order == .goOn
        case "saved": return text.flatMap(RoutineWords.nameToSave) == "فواتير الشهر"
        case "month": return text.map { SpokenWords.of($0).joined(separator: " ").contains("فواتير الشهر") } ?? false
        case "nov": return value.map { SpokenWords.of($0) } == ["نوفمبر"]
        case "same": return value == "سبتمبر"
        case "none": return quiet || order == .listen || text != nil && value == nil
        case "novor": return value.map { SpokenWords.of($0) } == ["نوفمبر"]
        default: return false
        }
    }
}
