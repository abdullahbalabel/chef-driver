import ChefCore
import XCTest
@testable import ChefDriver

/// What the microphone hears while he speaks himself: his own words and the user's in one text that grows.
@MainActor
final class ConversationTests: XCTestCase {
    private final class FakeVoice: Voice {
        var saying: String?
        var spoken: [(String, Bool)] = []
        func speak(_ text: String, afterwards: Bool) { spoken.append((text, afterwards)) }
        func stop() { saying = nil; stops += 1 }
        var stops = 0
    }
    private let voice = FakeVoice()
    private var asked: [String] = [], answers: [Bool] = []
    private lazy var conversation: Conversation = {
        let made = Conversation(speaker: voice)
        made.onAsk = { [unowned self] in self.asked.append($0) }
        made.onAnswer = { [unowned self] in self.answers.append($0) }
        made.planIsArabic = { true }
        made.microphone(on: true)
        made.talk.always = true
        return made
    }()
    private let plan = "هعملها في 4 خطوات. أشوف فواتير أكتوبر، وبعدها أعمل شيت إكسيل."

    func testAWholeTaskInTheMiddleOfHisWords() {
        voice.saying = "خلصت: الشيت والتقرير في فولدر النتائج"
        for text in ["الشيت والتقرير", "الشيت والتقرير يا شيف", "الشيت والتقرير يا شيف احفظها"] { conversation.partial(text) }
        XCTAssertEqual(voice.stops, 1, "quiet at once, and only once")
        conversation.partial("الشيت والتقرير يا شيف احفظها باسم فواتير الشهر")
        conversation.finished("الشيت والتقرير يا شيف احفظها باسم فواتير الشهر")
        XCTAssertEqual(asked, ["احفظها باسم فواتير الشهر"])
    }

    func testAYesWhileHeReadsThePlan() async {
        _ = conversation.asks(OpenTalk.planQuestion)
        XCTAssertEqual(voice.spoken.map(\.0), ["تحب أمشي كده؟"])
        XCTAssertEqual(voice.spoken.map(\.1), [true], "after the plan, not instead of it")
        voice.saying = plan
        conversation.partial("هعملها في أربعة خطوات")
        conversation.partial("هعملها في أربعة خطوات ابدأ")
        XCTAssertEqual(answers, [])
        for _ in 0..<40 where answers.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(answers, [true])
        XCTAssertGreaterThan(voice.stops, 0)
        // The rest of the same words is his own and starts nothing.
        conversation.partial("هعملها في أربعة خطوات ابدأ أشوف فواتير")
        conversation.finished("هعملها في أربعة خطوات ابدأ أشوف فواتير")
        XCTAssertEqual(asked, [])
        XCTAssertEqual(answers, [true])
    }

    func testMoreThanAYesIsNotTaken() async {
        _ = conversation.asks(OpenTalk.planQuestion)
        voice.saying = plan
        conversation.partial("ابدأ")
        conversation.partial("ابدأ بالتقرير الأول")
        try? await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(answers, [])
    }

    func testHisOwnPlanIsNoTask() {
        _ = conversation.asks(OpenTalk.planQuestion)
        voice.saying = plan
        conversation.partial("هعملها في أربع خطوات أشوف فواتير أكتوبر")
        voice.saying = nil // he is done, and only then the text is finished
        conversation.partial("هعملها في أربع خطوات أشوف فواتير أكتوبر وبعدها أعمل شيت إكسيل")
        conversation.finished("هعملها في أربع خطوات أشوف فواتير أكتوبر وبعدها أعمل شيت إكسيل")
        XCTAssertEqual(asked, [])
        XCTAssertEqual(answers, [])
        conversation.partial("ابدأ")
        conversation.finished("ابدأ")
        XCTAssertEqual(answers, [true])
    }

    /// The main way he is used: he is silent and people talk the way they do.
    func testHeIsSilentAndAtWork() {
        voice.saying = nil
        func says(_ text: String) { conversation.partial(text); conversation.finished(text) }
        says("طيب هنتعشى إيه النهارده يا جماعة")
        XCTAssertEqual(asked, [], "nobody called him")
        says("يا شيف راجع فواتير أكتوبر، لا، قصدي نوفمبر")
        XCTAssertEqual(asked, ["راجع فواتير أكتوبر، لا، قصدي نوفمبر"])
        conversation.talk.busy = true
        says("يا شيف استنى حط اللي بالدولار في صفحة لوحدها")
        XCTAssertEqual(asked.last, "استنى حط اللي بالدولار في صفحة لوحدها")
        says("يا شيف وصلت لفين؟")
        XCTAssertEqual(asked.last, "وصلت لفين؟")
        let before = asked.count
        says("يا محمد هات المفاتيح")
        says("اممم")
        XCTAssertEqual(asked.count, before)
    }

    func testSendingStillNeedsQuiet() async {
        _ = conversation.asks("Send the email to Sam?")
        voice.saying = "Send the email to Sam?"
        conversation.partial("yes")
        try? await Task.sleep(for: .milliseconds(1100))
        conversation.finished("yes")
        XCTAssertEqual(answers, [])
    }
}
