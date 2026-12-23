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

    /// The plan came up while he was still talking: the rest is his too, and nothing goes on meanwhile.
    func testTheRestOfTheSentence() {
        var holds = 0, unclear = 0
        conversation.onHold = { holds += 1 }
        conversation.onUnclear = { unclear += 1 }
        var works = false
        conversation.isBusy = { works }
        conversation.partial("يا شيف راجع فواتير شهر أكتوبر")
        conversation.finished("يا شيف راجع فواتير شهر أكتوبر")
        (works, conversation.talk.busy) = (true, true)
        conversation.partial("شوف المكرر")
        XCTAssertEqual(holds, AgentOptions.startEarly ? 0 : 1, "what belongs to the same wish is added while he works")
        conversation.finished("شوف المكرر والغلط", gap: 0.6)
        _ = conversation.asks(OpenTalk.planQuestion)
        conversation.partial("واكتب تقرير")
        conversation.finished("واكتب تقرير بالمشاكل", gap: 0.9)
        XCTAssertEqual(asked, ["راجع فواتير شهر أكتوبر", "شوف المكرر والغلط", "واكتب تقرير بالمشاكل"])
        _ = conversation.asks(OpenTalk.planQuestion)
        conversation.finished("الأكل جاهز على السفرة", gap: 9)
        XCTAssertEqual(unclear, 1, "heard, and it shows")
        XCTAssertEqual(asked.count, 3)
        conversation.finished("ابدأ", gap: 3)
        XCTAssertEqual(answers, [true])
    }

    /// While he works, alone or as a team: "wait" and "stop" always count, and writing to him makes him wait.
    func testInterruptedAtAnyTime() {
        func says(_ text: String) { conversation.partial(text); conversation.finished(text) }
        var holds = 0, releases = 0, stops = 0
        conversation.onHold = { holds += 1 }
        conversation.onRelease = { releases += 1 }
        conversation.onStop = { stops += 1 }
        conversation.isBusy = { true }
        conversation.busy(true)
        says("يا شيف استنى")
        XCTAssertEqual(holds, 1)
        says("يا شيف كمل")
        XCTAssertEqual(releases, 1)
        conversation.typing()
        conversation.typing()
        XCTAssertEqual(holds, 2)
        conversation.wrote()
        says("خلاص وقف اللي بتعمله")
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(asked, [])
    }

    func testOneWindowIsForOneAgent() throws {
        let board = try TeamBoard.create(TeamScript(plan: TeamPlan(goal: "", opening: "", members: []), startsAt: 0, screen: .zero))
        defer { board.remove() }
        XCTAssertTrue(board.claim(window: 7))
        XCTAssertTrue(board.claim(window: 7), "its own, asked again")
        try "99999".write(to: board.folder.appendingPathComponent("window-9"), atomically: true, encoding: .utf8)
        XCTAssertFalse(board.claim(window: 9), "a teammate has it")
        XCTAssertTrue(TeamBoard(folder: board.folder).claim(window: 8))
        XCTAssertTrue(board.claim(usersWindowOf: 1))
        XCTAssertTrue(board.claim(usersWindowOf: 1), "still his")
        try "99999".write(to: board.folder.appendingPathComponent("users-2"), atomically: true, encoding: .utf8)
        XCTAssertFalse(board.claim(usersWindowOf: 2), "a teammate has the user's window of that program")
    }

    func testHisNameReadWrongTheSecondTimeIsNoTask() {
        conversation.partial("يا شيف")
        conversation.finished("Is she...")
        XCTAssertEqual(asked, [])
        conversation.partial("راجع الفواتير")
        conversation.finished("راجع الفواتير", gap: 1)
        XCTAssertEqual(asked, ["راجع الفواتير"])
    }

    func testWhatHeExpectsIsToldToTheRecognizer() {
        var last: ([String], Bool) = ([], false)
        conversation.onExpect = { last = ($0, $1) }
        _ = conversation.asks(OpenTalk.planQuestion)
        XCTAssertTrue(last.1 && last.0.contains("ابدأ") && last.0.contains("كمل"))
        conversation.answered()
        XCTAssertFalse(last.1)
        let word = conversation.asks("Delete “old.zip”?")?.word
        XCTAssertFalse(last.1 || last.0.contains { $0 == word?.arabic })
    }

    func testTheSignThatHeHeard() {
        XCTAssertNil(VoiceAnswerHint.unclear(word: nil, plan: true).word)
        XCTAssertEqual(VoiceAnswerHint.unclear(word: "تفاح", plan: false).word, "تفاح", "the word stays on the screen")
        for hint in [VoiceAnswerHint.unclear(word: nil, plan: true), .unclear(word: nil, plan: false), .unclear(word: "تفاح", plan: false)] { XCTAssertTrue(CalmWords.of(hint.text, true).hasPrefix("سمعتك"), hint.text) }
    }

    /// Spoken replies are off: no question is said aloud, not the plan's and not a routine's.
    func testSilentWithRepliesOff() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "chef-silence-test"))
        defer { defaults.removePersistentDomain(forName: "chef-silence-test") }
        let settings = AppSettings(defaults: defaults)
        settings.speaks = .never
        let speaker = ReplySpeaker(settings: settings)
        let talk = Conversation(speaker: speaker)
        talk.microphone(on: true)
        _ = talk.asks(OpenTalk.planQuestion)
        XCTAssertNil(speaker.saying)
        talk.asksForValue("فواتير أنهي شهر؟", guess: "")
        XCTAssertNil(speaker.saying)
        XCTAssertFalse(speaker.isSpeaking)
        talk.microphone(on: false)
    }

    func testSendingStillNeedsQuiet() async {
        _ = conversation.asks("Send the email to Sam?")
        voice.saying = "Send the email to Sam?"
        conversation.partial("yes")
        try? await Task.sleep(for: .milliseconds(1100))
        conversation.finished("yes")
        XCTAssertEqual(answers, [])
    }

    /// His long answer came back in two parts. The first was handed over while the second was still heard, and that one only when he
    /// was quiet: it was taken for the user's.
    func testTheSecondPartOfHisOwnAnswerIsNoTaskEither() {
        conversation.talk.answered()
        let answer = "بعض البرامج بتطلب إن الـoverlay ما يظهرش في التصوير، والفيديوهات المحمية زي Netflix"
        voice.saying = answer
        conversation.partial("بعض البرامج بتطلب", own: conversation.ownWords())
        conversation.partial("ال overlay ما يظهرش", own: conversation.ownWords())
        conversation.finished("بعض البرامج بتطلب", own: OwnWords(now: answer))
        conversation.partial("", own: OwnWords(now: answer))
        voice.saying = nil
        conversation.finished("ال overlay ما يظهرش في التصوير والفيديوهات المحمايه زي", own: OwnWords(now: answer))
        XCTAssertEqual(asked, [])
    }

    /// And the other way round: what the user said while he was quiet counts, also when he speaks by the time it is handed over.
    func testTheUsersWordsCountAlsoWhenHeSpeaksByNow() {
        conversation.talk.always = false
        _ = conversation.talk.hears("يا شيف")
        conversation.partial("افتح الإكسيل", own: conversation.ownWords())
        voice.saying = "والباقي مكتوب قدامك"
        conversation.finished("افتح الإكسيل", own: OwnWords())
        XCTAssertEqual(asked, ["افتح الإكسيل"])
    }
}
