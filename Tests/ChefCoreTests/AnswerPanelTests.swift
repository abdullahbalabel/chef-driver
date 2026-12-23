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
