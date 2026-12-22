@testable import ChefCore
import Foundation
import XCTest

final class AnswerPanelTests: XCTestCase {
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
