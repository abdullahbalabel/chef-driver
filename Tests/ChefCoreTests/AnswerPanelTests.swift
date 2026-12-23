@testable import ChefCore
import Foundation
import XCTest

final class AnswerPanelTests: XCTestCase {
    // MARK: What a task came to

    func testATeamsResultIsACardWithEachOnesWordsAndTheLinks() throws {
        let said = "Basil: **أفضل شقة** القبلتين بـ ١٥٨٠ ريال: https://www.airbnb.com/rooms/123?x=1.\n- والتانية https://www.airbnb.com/rooms/456\nPepper: التفاصيل في [الشيت](https://docs.google.com/a)."
        let panel = try XCTUnwrap(AnswerPanel.result(said, of: "دور على\n شقة"))
        XCTAssertEqual(panel.title, "النتيجة")
        XCTAssertEqual(panel.about, "دور على شقة")
        XCTAssertEqual(panel.parts.map(\.title), ["Basil", "Pepper"])
        XCTAssertEqual(panel.parts[0].lines, ["أفضل شقة القبلتين بـ ١٥٨٠ ريال: airbnb.com.", "والتانية airbnb.com 2"])
        XCTAssertEqual(panel.parts[1].lines, ["التفاصيل في الشيت."])
        XCTAssertEqual(panel.sources.map(\.url), ["https://www.airbnb.com/rooms/123?x=1", "https://www.airbnb.com/rooms/456", "https://docs.google.com/a"])
        XCTAssertTrue(panel.isResult)
    }

    func testALinkKeepsItsOwnBracketsAndNothingElse() throws {
        let panel = try XCTUnwrap(AnswerPanel.result("شوف https://en.wikipedia.org/wiki/Chef_(film)، والتاني (https://a.com/x)، والتالت https://b.com/y،وخلاص. أحجز؟", of: ""))
        XCTAssertEqual(panel.sources.map(\.url), ["https://en.wikipedia.org/wiki/Chef_(film)", "https://a.com/x", "https://b.com/y"])
    }

    @MainActor func testTheResultOfATaskIsAllThatHeSaidAtTheEnd() async {
        let (session, ui) = (MockSession(), MockUI())
        var settings = AgentSettings(settleDelayMs: 0, instantCommands: false)
        settings.showsResults = true
        let controller = AgentController(session: session, perception: MockPerception(), executor: MockExecutor(), ui: ui, settings: { settings })
        func task(_ words: String, _ reply: String) async {
            let sent = session.sent.count
            controller.submit(words, source: .typed)
            await waitUntil { session.sent.count == sent + 1 }
            session.reply(reply)
            await waitUntil { controller.phase == .idle }
        }
        await task("find flats", "say \"Three flats: https://a.com/1\"\nsay \"Shall I book one?\"\ndone")
        XCTAssertEqual(ui.panels.compactMap { $0 }.last?.parts.first?.lines, ["Three flats: a.com", "Shall I book one?"])
        // "Save it" means the document now, not the card that came by itself.
        XCTAssertNil(RoutineWords.panelOrder("save it", byName: true))
        XCTAssertNil(RoutineWords.panelOrder("اقفلها", byName: true))
        XCTAssertEqual(RoutineWords.panelOrder("اقفل الكارت", byName: true), .close)
        XCTAssertEqual(RoutineWords.panelOrder("save the card", byName: true), .save)
        // His own chart stays when he is only asked about it, and its data goes on to the model.
        await task("compare 120 and 150", #"show {"title":"T","parts":[{"kind":"cards","cards":[{"label":"a","value":150}]}],"sources":["compare"]}"# + "\nsay \"There.\"\ndone")
        XCTAssertEqual(controller.panel?.title, "T")
        let shown = ui.panels.count
        // He asks which one is meant, and has done nothing yet.
        await task("open the budget", "say \"I found two files called Budget.\"\nsay \"Which one do you mean?\"\ndone")
        XCTAssertEqual(ui.panels.count, shown)
        await task("which is more?", "say \"150.\"\ndone")
        XCTAssertEqual(ui.panels.count, shown)
        XCTAssertEqual(controller.panel?.title, "T")
    }

    func testWhatHeLaidOutWithSignsIsATableAndAList() throws {
        let said = "تلات فنادق:\n| الفندق | السعر |\n|---|---|\n| **ديوان** | 5216 |\n| روح | 4050 |\nالخطوات:\n1. ديوان روز: قريب من الحرم\n2. روح المدينة - أرخص https://a.com/x\nالأسعار من غير ضرايب."
        let panel = try XCTUnwrap(AnswerPanel.result(said, of: ""))
        XCTAssertEqual(panel.parts.map(\.kind), [.text, .table, .text, .list, .text])
        XCTAssertEqual(panel.parts[1].columns, ["الفندق", "السعر"])
        XCTAssertEqual(panel.parts[1].rows, [["ديوان", "5216"], ["روح", "4050"]])
        XCTAssertEqual(panel.parts[3].items.map(\.title), ["1. ديوان روز", "2. روح المدينة"])
        XCTAssertEqual(panel.parts[3].items.map(\.detail), ["قريب من الحرم", "أرخص a.com"])
        // An empty corner keeps its column, one row is enough, and a row with too much in it isn't cut.
        XCTAssertEqual(AnswerPanel.result("| | Price | Rating |\n|:--|--:|---|\n| Diwan | 5216 | - |", of: "")?.parts.first?.rows, [["Diwan", "5216", "-"]])
        XCTAssertEqual(AnswerPanel.result("| | Price |\n|---|---|\n| Diwan | 5216 | 8.6 |", of: "")?.parts.map(\.kind), [.text])
        XCTAssertEqual(AnswerPanel.result((1...12).map { "\($0). item \($0)" }.joined(separator: "\n"), of: "")?.parts.map(\.items.count), [10, 2])
        // One dash alone, or bars that are no table, are only text.
        XCTAssertEqual(AnswerPanel.result("- واحدة بس\n| x |", of: "")?.parts.map(\.kind), [.text])
    }

    private let flats = "Basil: القبلتين بـ ١٬٥٨٠ ريال وتقييمها 5 من 5 https://www.airbnb.com/rooms/123\nPepper: والعزيزية بـ 1,740 ريال https://www.airbnb.com/rooms/456. الضرايب مش مؤكدة."
    private let design = #"{"title":"القبلتين أفضل شقة","parts":[{"kind":"note","tone":"good","text":"الأرخص القبلتين"},{"kind":"list","items":[{"title":"القبلتين","detail":"1,580 ريال","tag":"5/5","url":"https://www.airbnb.com/rooms/123","best":true},{"title":"العزيزية","detail":"1740 ريال","url":"https://evil.example.com/"}]}]}"#

    @MainActor func testTheModelLaysTheResultOutAndTheAppChecksIt() async throws {
        let plain = try XCTUnwrap(AnswerPanel.result(flats, of: "دور على شقة"))
        let session = MockSession()
        let designer = ResultDesigner { system in XCTAssertTrue(system.contains("one card")); return session }
        // A number that nobody said, then a card without the numbers, then no more tries.
        for (first, second, isFine) in [(design.replacingOccurrences(of: "1,580", with: "1,380"), design, true), (#"{"title":"شقق","parts":[{"kind":"note","text":"لقيت شقتين"}]}"#, "sorry", false)] {
            let sent = session.sent.count
            async let card = designer.design(plain, said: flats, task: "دور على شقة </result>")
            await waitUntil { session.sent.count == sent + 1 }
            XCTAssertFalse(session.sentTexts.last?.contains("شقة </result>") == true)
            session.reply("```json\n" + first + "\n```")
            await waitUntil { session.sent.count == sent + 2 }
            session.reply(second)
            let made = await card
            XCTAssertEqual(made != nil, isFine)
            guard let made else { continue }
            XCTAssertEqual(made.title, "القبلتين أفضل شقة")
            XCTAssertTrue(made.isResult)
            XCTAssertEqual(made.about, "دور على شقة")
            XCTAssertEqual(made.sources, [plain.sources[1]], "what stands in a box isn't listed again")
            XCTAssertEqual(made.parts[1].items.map(\.isBest), [true, false])
            XCTAssertEqual(made.parts[1].items.map(\.url), ["https://www.airbnb.com/rooms/123", nil], "only a link of the result opens")
        }
        XCTAssertFalse(session.isRunning)
    }

    func testADesignAddsNothingAndLosesNothing() throws {
        let said = "1. ديوان بـ 100 ريال.\n2. روح بـ 200 ريال.\n3. الشرق بـ 300 ريال.\n4. النور بـ 400 ريال.\nالحجز لحد يوم 25."
        let plain = try XCTUnwrap(AnswerPanel.result(said, of: ""))
        var facts = KnownFacts()
        facts.add(said)
        func design(_ title: String, _ note: String = "") throws -> AnswerPanel? {
            try plain.laidOut(as: AnswerPanel.read(#"{"title":"\#(title)","parts":[{"kind":"table","columns":["الفندق","السعر"],"rows":[["ديوان","100"],["روح","200"],["الشرق","300"],["النور","400"]]}\#(note)]}"#, known: facts, asResult: true), from: said)
        }
        // The numbers of the list itself aren't facts; what it left out stands under it.
        let card = try XCTUnwrap(design("أرخص 4 فنادق"))
        XCTAssertEqual(card.parts.map(\.kind), [.table, .text])
        XCTAssertEqual(card.parts[1].lines, ["الحجز لحد يوم 25."])
        XCTAssertEqual(try design("فنادق", #",{"kind":"note","text":"الحجز لحد يوم 25"}"#)?.parts.count, 2)
        for (title, note) in [("أرخص من 900", ""), ("فنادق", #",{"kind":"cards","cards":[{"label":"خصم 70","value":"100"}]}"#), ("فنادق", #",{"kind":"cards","cards":[{"label":"المجموع","value":{"sum":[100,200]}}]}"#)] {
            XCTAssertThrowsError(try design(title, note), title)
        }
    }

    @MainActor func testTheDesignedCardComesOnceAndNeverIntoTheNextTask() async {
        let (session, ui, quick) = (MockSession(), MockUI(), MockSession())
        var settings = AgentSettings(settleDelayMs: 0, instantCommands: false)
        settings.showsResults = true
        let controller = AgentController(session: session, perception: MockPerception(), executor: MockExecutor(), ui: ui, settings: { settings })
        controller.designer = ResultDesigner { _ in quick }
        let said = "The flat is 1580 SAR for ten nights and the second one is 1740 SAR, both are free."
        func task(_ words: String) async {
            let sent = session.sent.count, asked = quick.sent.count
            controller.submit(words, source: .typed)
            await waitUntil { session.sent.count == sent + 1 }
            session.reply("say \"\(said)\"\ndone")
            await waitUntil { controller.phase == .idle && quick.sent.count == asked + 1 }
        }
        let card = #"{"title":"Two flats","parts":[{"kind":"table","columns":["Flat","Price"],"rows":[["First","1580"],["Second","1740"]]}]}"#
        await task("find flats")
        XCTAssertEqual(ui.panels.compactMap { $0 }.count, 0, "it waits a moment for the design")
        quick.reply(card)
        await waitUntil { controller.panel != nil }
        XCTAssertEqual(ui.panels.compactMap { $0 }.map(\.title), ["Two flats"])
        // It takes too long: the plain one comes first, and then the design takes its place.
        controller.designPatience = 20
        await task("again")
        await waitUntil { ui.panels.compactMap { $0 }.count == 2 }
        XCTAssertEqual(ui.panels.compactMap { $0 }.last?.title, "The result")
        quick.reply(card)
        await waitUntil { ui.panels.compactMap { $0 }.count == 3 }
        XCTAssertEqual(controller.panel?.title, "Two flats")
        // He closes it, or has the next wish, before the design is there.
        await task("once more")
        await waitUntil { ui.panels.compactMap { $0 }.count == 4 }
        controller.panelClosed()
        quick.reply(card)
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertNil(controller.panel)
        XCTAssertEqual(ui.panels.compactMap { $0 }.count, 4)
        // The old card goes away while the new one is being laid out; and the next wish comes before it is.
        controller.designPatience = 60_000
        await task("keep going")
        await task("and more")
        XCTAssertEqual(ui.panels.compactMap { $0 }.count, 5, "the result of the task before came up as it was")
        controller.panelClosed()
        quick.reply(card)
        await waitUntil { ui.panels.compactMap { $0 }.count == 6 }
        XCTAssertEqual(controller.panel?.title, "Two flats")
        XCTAssertTrue(controller.panelCameItself)
        // The model can't be had: the plain one, at once.
        controller.designPatience = 60_000
        quick.startError = CancellationError()
        controller.submit("last", source: .typed)
        await waitUntil { session.sentTexts.last?.contains("last") == true }
        session.reply("say \"\(said)\"\ndone")
        await waitUntil { ui.panels.compactMap { $0 }.count == 7 }
        XCTAssertEqual(controller.panel?.title, "The result")
    }

    func testWhatIsNoResultGetsNoCard() {
        XCTAssertNil(AnswerPanel.result("  ", of: "x"))
        XCTAssertNil(AnswerPanel.result("تحب أحجزها؟", of: "x"))
        XCTAssertNotNil(AnswerPanel.result("فتحت لك تبويب جديد.", of: "افتح البراوزر"))
        XCTAssertNil(AnswerPanel.result("فتحت لك تبويب جديد.", of: "افتح البراوزر", withSmall: false))
        XCTAssertNotNil(AnswerPanel.result("السعر 120 ريال.", of: "بكام؟", withSmall: false))
        XCTAssertEqual(AnswerPanel.result("Not sent: the address is wrong.", of: "")?.parts.first?.title, nil)
    }

    private func known(_ text: String = "Sheet1 of costs.xlsx: Oct 120, Nov 150, Dec 18,220. Diwan Rose ٥٢١٦ ر.س, rating 8.64") -> KnownFacts { var facts = KnownFacts(); facts.add(text); return facts }
    private func problem(_ json: String, _ facts: KnownFacts? = nil) -> String {
        do { _ = try AnswerPanel.read(json, known: facts ?? known()); return "" } catch { return (error as? AnswerPanel.Problem)?.message ?? "\(error)" }
    }

    func testAChartWithRealNumbers() throws {
        let panel = try AnswerPanel.read(#"{"title":"Costs","parts":[{"kind":"bars","labels":["Oct","Nov"],"series":[{"name":"Costs","values":[120,{"sum":[120,150]}]}]}],"sources":[{"text":"costs.xlsx, Sheet1","url":"javascript:alert(1)"}]}"#, known: known())
        XCTAssertEqual(panel.parts[0].series[0].values, [120, 270])
        XCTAssertTrue(panel.computed)
        XCTAssertNil(panel.sources[0].url, "only web addresses open")
    }

    func testANumberFromNowhereIsRefused() {
        let base = #"{"title":"T","parts":[{"kind":"cards","cards":[{"label":"Total","value":"%"}]}],"sources":[{"text":"costs.xlsx"}]}"#
        XCTAssertEqual(problem(base.replacingOccurrences(of: "%", with: "18220")), "")
        XCTAssertEqual(problem(base.replacingOccurrences(of: "%", with: "5,216 SAR")), "", "read in Arabic digits, written in Latin ones")
        XCTAssertEqual(problem(base.replacingOccurrences(of: "%", with: "8.6")), "", "rounded")
        XCTAssertTrue(problem(base.replacingOccurrences(of: "%", with: "18221")).contains("18221"), "not even one off")
        XCTAssertTrue(problem(base.replacingOccurrences(of: "%", with: "about 47 people")).contains("47"))
    }

    func testNumbersNeedASourceThatWasRead() {
        XCTAssertTrue(problem(#"{"title":"T","parts":[{"kind":"cards","cards":[{"label":"a","value":120}]}]}"#).contains("sources"))
        XCTAssertTrue(problem(#"{"title":"T","parts":[{"kind":"cards","cards":[{"label":"a","value":120}]}],"sources":["Wikipedia"]}"#).contains("none of the sources"))
        XCTAssertEqual(problem(#"{"title":"T","parts":[{"kind":"steps","steps":["Open 3 windows","Close them"],"at":1}]}"#), "", "steps carry no data")
    }

    func testAPictureIsSaidToBeOne() throws {
        var facts = known("nothing")
        facts.sawPicture = true
        let panel = try AnswerPanel.read(#"{"title":"T","parts":[{"kind":"cards","cards":[{"label":"a","value":77}]}],"sources":["the chart on the screen"]}"#, known: facts)
        XCTAssertTrue(panel.fromPicture)
    }

    func testBadPartsSayWhatIsWrong() {
        for (json, word) in [("{", "valid JSON"), (#"{"title":"T"}"#, "no parts"), (#"{"title":"T","parts":[{"kind":"video"}]}"#, "no part “video”"),
                             (#"{"title":"T","parts":[{"kind":"bars","labels":["a","b"],"series":[{"values":[120]}]}],"sources":["costs"]}"#, "one value for each label"),
                             (#"{"title":"T","parts":[{"kind":"table","columns":["a","b"],"rows":[["x"]]}]}"#, "as many cells"),
                             (#"{"title":"T","parts":[{"kind":"cards","cards":[{"label":"a","value":{"percent":[120,0]}}]}],"sources":["costs"]}"#, "can't be worked out")] {
            XCTAssertTrue(problem(json).contains(word), "\(json) -> \(problem(json))")
        }
    }

    func testTheNoteAboutTheFingerIsNotShown() throws {
        let note = "\n\n(كنت بشاور بصباعي على الشاشة وأنا بقول كده: «ده» = ملف «a.pdf» في Finder عند 1,2.)"
        XCTAssertEqual(try XCTUnwrap(AnswerPanel.result("فتحته لك.", of: "افتح ده" + note)).about, "افتح ده")
        XCTAssertEqual(try XCTUnwrap(AnswerPanel.result("I opened it.", of: "Open this\n\n(I pointed at the screen with a finger while saying this: x)")).about, "Open this")
        XCTAssertEqual(try XCTUnwrap(AnswerPanel.result("I opened it.", of: "Open\n\n(the first one)")).about, "Open (the first one)")
    }

    func testWaysToWriteANumber() {
        XCTAssertEqual(KnownFacts.numbers(in: "18,220.50"), [18220.5])
        XCTAssertTrue(KnownFacts.numbers(in: "18.220,50").contains(18220.5))
        XCTAssertEqual(KnownFacts.numbers(in: "١٨٬٢٢٠"), [18220])
        XCTAssertEqual(KnownFacts.written(in: "1.234 and 2,5"), [[1.234, 1234], [2.5]])
        XCTAssertEqual(AnswerPanel.shown(-1234567.891), "-1,234,567.89")
        XCTAssertEqual(AnswerPanel.shown(12), "12")
    }

    @MainActor func testTheLoopShowsChangesAndRefuses() async {
        let (session, ui) = (MockSession(), MockUI())
        var settings = AgentSettings(settleDelayMs: 0, instantCommands: false)
        let controller = AgentController(session: session, perception: MockPerception(), executor: MockExecutor(), ui: ui, settings: { settings })
        controller.submit("compare 120 and 150 from my list", source: .typed)
        await waitUntil { session.sent.count == 1 }
        session.reply(#"show {"title":"T","parts":[{"kind":"cards","cards":[{"label":"a","value":999}]}],"sources":["my list"]}"#, "\nsay \"There.\"\ndone")
        await waitUntil("told what is wrong") { session.sent.count == 2 }
        XCTAssertTrue(session.sentTexts[1].contains("999"), session.sentTexts[1])
        XCTAssertTrue(ui.panels.isEmpty)
        XCTAssertFalse(ui.said.contains("There."))
        session.reply(#"show {"title":"T","parts":[{"kind":"cards","cards":[{"label":"a","value":150}]}],"sources":["my list"]}"#, "\nsay \"There.\"\ndone")
        await waitUntil { controller.phase == .idle }
        XCTAssertEqual(ui.panels.count, 1)
        controller.submit("as a table", source: .voice)
        await waitUntil { session.sent.count == 3 }
        XCTAssertTrue(session.sentTexts[2].contains("<panel>"), "he knows what is on the screen")
        session.reply("done")
        await waitUntil { controller.phase == .idle }
        controller.panelClosed()
        settings.visualAnswers = false
        controller.submit("again", source: .typed)
        await waitUntil { session.sent.count == 4 }
        XCTAssertFalse(session.sentTexts[3].contains("<panel>"))
        session.reply(#"show {"title":"T","parts":[{"kind":"steps","steps":["a"]}]}"#, "\n")
        await waitUntil { session.sent.count == 5 }
        XCTAssertTrue(session.sentTexts[4].contains("turned panels off"))
    }
}
