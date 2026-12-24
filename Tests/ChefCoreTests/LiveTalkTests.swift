import XCTest
@testable import ChefCore

/// The live voice beside the ears and the voice of this computer, with a pretend line.
@MainActor
final class LiveTalkTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chef-talk-tests-" + UUID().uuidString)
    private let codex = LiveVoiceTests.FakeCodex(), sound = LiveVoiceTests.FakeSound()
    private var isChosen = true, isListening = true, isHearing = false, asks = false, isLocked = false, speaks = Speaks.spoken, localHelps = false, usesCredits = false
    private var now = 1_000_000, isBusy = false, waited = 0
    private var wishes: [String] = [], here: [String] = [], trouble: [String] = [], saying: String?, opened = 0

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func make() -> LiveTalk {
        let live = LiveVoice(settings: LiveSettings(isChosen: { self.isChosen }, voiceName: { "" }, minutes: { 15 }, usesCredits: { self.usesCredits }), use: LiveUse(folder: folder), connect: { self.codex }, makeSound: { self.sound }, clock: { self.now })
        let talk = LiveTalk(live: live, here: .init(say: { text, _ in self.here.append(text) }, saying: { self.saying }, stop: { self.saying = nil }), clock: { self.now })
        talk.state.isListening = { self.isListening }
        talk.state.isHearing = { self.isHearing }
        talk.state.asksSomething = { self.asks }
        talk.state.isLocked = { self.isLocked }
        talk.state.speaks = { self.speaks }
        talk.state.localHelps = { self.localHelps }
        talk.onWish = { self.wishes.append($0) }
        talk.onTrouble = { self.trouble.append($0) }
        talk.onOpened = { self.opened += 1 }
        talk.understand = { [unowned talk] in if $0.contains("لي") { talk.isWish($0) } }
        talk.state.isBusy = { self.isBusy }
        talk.onWait = { self.waited += 1 }
        return talk
    }

    private func settle() async { for _ in 0..<60 { await Task.yield() } }
    private func after(_ ms: Int, _ talk: LiveTalk) async {
        for _ in 0..<((ms + 249) / 250) { now += 250; talk.tick() }
        await settle()
    }
    private func called() async -> LiveTalk {
        let talk = make()
        talk.called()
        XCTAssertTrue(!isChosen || talk.isOpening)
        await settle()
        await after(250, talk)
        return talk
    }

    func testOnlyHisNameOpensTheLineAndOnlyWhenItIsChosen() async {
        isChosen = false
        let off = await called()
        XCTAssertEqual(off.live.state, .off)
        isChosen = true
        let talk = await called()
        XCTAssertTrue(talk.live.isOn && sound.micOn)
        XCTAssertEqual(opened, 1)
        XCTAssertTrue(sound.isFed)
    }

    func testAClearOrderReachesAWishThatWaitsForItsBetterWords() async {
        let talk = await called()
        talk.heardHere("افتح الإيميل", heardLive: true)
        XCTAssertEqual(wishes, [])
        talk.told(.stop, waits: false)
        await after(5000, talk)
        XCTAssertEqual(wishes, [], "stopped before he began")
        isBusy = true
        talk.heardHere("خليها شهر مارس", heardLive: true)
        talk.told(.wait, waits: true)
        await after(5000, talk)
        XCTAssertEqual(wishes, ["خليها شهر مارس"])
        XCTAssertEqual(waited, 1, "it counts, and he waits on")
        talk.heardHere("وبالدولار", heardLive: true)
        await after(5000, talk)
        XCTAssertEqual(waited, 1)
        talk.heardHere("وابعتها", heardLive: true, atOnce: true)
        XCTAssertEqual(wishes.count, 3)
        // Two wishes, and then a wait: both together, so that neither ends it.
        talk.heardHere("وكمان الجدول", heardLive: true)
        talk.isWish("وابعتها لأحمد", thenWaits: true)
        await after(5000, talk)
        XCTAssertEqual(wishes.last, "وكمان الجدول وابعتها لأحمد")
        XCTAssertEqual(wishes.count, 4)
    }

    func testNothingIsHeardWhileAQuestionIsOpenWhileHeSpeaksOrWhileHeSleeps() async {
        let talk = await called()
        asks = true
        talk.questionIsOpen()
        XCTAssertFalse(sound.micOn)
        asks = false
        await after(250, talk)
        XCTAssertTrue(sound.micOn)
        saying = "أهلا"
        await after(250, talk)
        XCTAssertFalse(sound.micOn)
        saying = nil
        isListening = false
        await after(250, talk)
        XCTAssertFalse(sound.micOn)
        isLocked = true
        await after(250, talk)
        XCTAssertEqual(talk.live.state, .off)
    }

    func testItDoesNotBeginToHearInTheMiddleOfASentence() async {
        isHearing = true
        let talk = await called()
        XCTAssertTrue(talk.live.isOn)
        XCTAssertFalse(sound.micOn)
        isHearing = false
        await after(250, talk)
        XCTAssertTrue(sound.micOn)
    }

    func testTheBetterWordsAreTakenAndTheWishIsDoneOnce() async {
        let talk = await called()
        talk.words()
        talk.wordsOver()
        talk.heardHere("افتح النتابة وكتب اجتماع بكره")
        XCTAssertEqual(wishes, [])
        codex.handsOver("يا شيف، افتح النوتة واكتب اجتماع بكره")
        await after(1000, talk)
        XCTAssertEqual(wishes, ["افتح النوتة واكتب اجتماع بكره"])
        await after(8000, talk)
        XCTAssertEqual(wishes.count, 1)
    }

    func testAWishIsNeverLostWhenTheLiveVoiceSaysNothing() async {
        let talk = await called()
        talk.words()
        talk.wordsOver()
        talk.heardHere("افتح فولدر المستندات")
        await after(4000, talk)
        XCTAssertEqual(wishes, ["افتح فولدر المستندات"])
    }

    func testAWaitingWishGoesBeforeAQuestion() async {
        let talk = await called()
        talk.words()
        talk.wordsOver()
        talk.heardHere("افتح فولدر المستندات")
        talk.beforeQuestion()
        XCTAssertEqual(wishes, ["افتح فولدر المستندات"])
    }

    func testWhatOnlyTheLiveVoiceHeardIsUnderstoodFirst() async {
        let talk = await called()
        codex.handsOver("محمد جه امبارح")
        await after(4000, talk)
        XCTAssertEqual(wishes, [])
        codex.handsOver("قول لي الساعة كام")
        await after(4000, talk)
        XCTAssertEqual(wishes, ["قول لي الساعة كام"])
    }

    func testASpokenTaskIsAnsweredAloudAndAWrittenOneIsNot() async {
        let talk = await called()
        talk.speak("خلصت الشيت.", afterwards: false)
        await settle()
        XCTAssertEqual(codex.read, [])
        talk.heardHere("اعمل الشيت")
        await after(4000, talk)
        talk.speak("خلصت الشيت.", afterwards: false)
        await settle()
        XCTAssertEqual(codex.read.count, 1)
        talk.wrote()
        talk.speak("خلصت التاني.", afterwards: false)
        await settle()
        XCTAssertEqual(codex.read.count, 1)
        XCTAssertEqual(here, [])
    }

    /// The line was closed meanwhile, or he was asked in writing: it opens for the answer, and still nobody is heard.
    func testAnAnswerOpensTheLineAgain() async {
        let talk = make()
        speaks = .always
        talk.speak("خلصت الشيت.", afterwards: false)
        await settle()
        XCTAssertEqual(talk.live.state, .on)
        XCTAssertEqual(codex.read, ["Read aloud: خلصت الشيت."])
        XCTAssertEqual(here, [])
        await after(1000, talk)
        XCTAssertFalse(talk.live.hears || sound.micOn)
        // Also when he is done and the conversation could go on: nobody called him.
        talk.state.isListening = { true }
        talk.answerIsNext()
        await after(1000, talk)
        XCTAssertFalse(talk.live.hears || sound.micOn)
        talk.called()
        await after(500, talk)
        XCTAssertTrue(talk.live.hears)
    }

    func testStopIsKnownOverHisOwnWords() async {
        let talk = await called()
        XCTAssertEqual(talk.order("المشي يوميا بيقوي القلب وقف", over: "المشي يوميا بيقوي القلب والرئتين"), .stop)
        XCTAssertNil(talk.order("المشي يوميا بيقوي", over: "المشي يوميا بيقوي القلب والرئتين"))
        isChosen = false
        XCTAssertNil(talk.order("وقف", over: "المشي"))
    }

    func testWhenTheLineBreaksHeSaysSoOnceAndGoesOnHereIfTheUserWantsThat() async {
        localHelps = true
        let talk = await called()
        sound.lost?("closed")
        await settle()
        XCTAssertEqual(talk.live.state, .off)
        XCTAssertEqual(trouble.count, 1)
        XCTAssertEqual(here, trouble)
    }

    /// The plan's limit is used up: the answer stays written, the bar says why and until when, and no other voice comes in.
    func testNoOtherVoiceComesInWhenTheLiveOneCannotSpeak() async throws {
        let back = Date().addingTimeInterval(3600)
        codex.answers["account/rateLimits/read"] = { _ in ["ordinaryUsageAllowed": false, "rateLimits": ["primary": ["usedPercent": 100, "resetsAt": back.timeIntervalSince1970], "secondary": ["usedPercent": 39, "resetsAt": back.timeIntervalSince1970 + 90000], "credits": ["hasCredits": true]]] }
        let talk = make()
        talk.heardHere("دور على شقة", atOnce: true)
        talk.speak("لقيت تلات شقق.", afterwards: false)
        XCTAssertNil(talk.silence, "the line is still opening")
        await settle()
        XCTAssertEqual(here, [])
        XCTAssertEqual(trouble, [], "a line of its own would stand in the place of the answer")
        let silence = try XCTUnwrap(talk.silence)
        XCTAssertEqual(silence.why, .planLimit)
        XCTAssertEqual(silence.backAt?.timeIntervalSince1970 ?? 0, back.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(LiveSign(silence).words(true), "حد ChatGPT خلص، فالرد مكتوب بس")
        XCTAssertTrue(LiveSign(silence).time(true).hasPrefix("بيرجع "))
        await after(21000, talk)
        XCTAssertNil(talk.silence)
        // The next answer, while it isn't tried again yet.
        talk.speak("وده الرابع.", afterwards: false)
        XCTAssertEqual(talk.silence?.why, .planLimit)
        XCTAssertEqual(here, [])
        // It is back.
        codex.answers["account/rateLimits/read"] = nil
        now += 200_000
        talk.speak("وده الخامس.", afterwards: false)
        await settle()
        XCTAssertNil(talk.silence)
        XCTAssertEqual(codex.read.count, 1)
        XCTAssertEqual(here, [])
    }

    func testTheVoiceHereHelpsOutOnlyWhenTheUserWantsThat() async {
        codex.answers["account/rateLimits/read"] = { _ in ["ordinaryUsageAllowed": false] }
        localHelps = true
        let talk = make()
        talk.heardHere("دور على شقة", atOnce: true)
        talk.speak("لقيت تلات شقق.", afterwards: false)
        await settle()
        XCTAssertEqual(here.last, "لقيت تلات شقق.")
        XCTAssertNil(talk.silence)
    }

    /// The user's own voice server doesn't answer: the bar says so for a while, with or without the live voice, and nobody speaks for it.
    func testAVoiceServerThatFailsIsExplained() async throws {
        for chosen in [false, true] {
            isChosen = chosen
            codex.answers["account/rateLimits/read"] = { _ in ["ordinaryUsageAllowed": false] }
            (localHelps, speaks, here) = (true, .always, [])
            let talk = make()
            talk.speak("خلصت الجدول.", afterwards: false)
            await settle()
            XCTAssertEqual(here.last, "خلصت الجدول.")
            XCTAssertNil(talk.silence)
            let before = here
            talk.serverFailed("it answered 500")
            XCTAssertEqual(talk.silence?.why, .voiceServer)
            XCTAssertEqual(LiveSign(try XCTUnwrap(talk.silence)).words(true), "سيرفر الصوت مش بيرد، فالرد مكتوب بس")
            await after(5000, talk)
            XCTAssertNotNil(talk.silence)
            await after(16000, talk)
            XCTAssertNil(talk.silence)
            XCTAssertEqual(here, before)
            talk.serverFailed("again")
            talk.speak("وده التاني.", afterwards: false)
            await settle()
            XCTAssertNil(talk.silence, "it is asked again")
        }
    }

    /// He finishes what he says, and then the line closes: nothing goes on beyond the plan.
    func testTheLimitCanBeReachedWhileTheLineIsOpen() async {
        let talk = await called()
        let back = Date(timeIntervalSince1970: 1_798_046_064)
        codex.answers["account/rateLimits/read"] = { _ in ["ordinaryUsageAllowed": false, "rateLimits": ["primary": ["usedPercent": 100, "resetsAt": 1_798_046_064]]] }
        isBusy = true
        await after(61000, talk)
        await after(500, talk)
        XCTAssertEqual(talk.live.state, .off)
        XCTAssertEqual(talk.silence, LiveSilence(why: .planLimit, backAt: back))
        XCTAssertEqual(here, [])
    }

    func testCreditsStayUntouchedWhenTheLimitIsNotKnown() async {
        for wants in [false, true] {
            codex.answers["account/rateLimits/read"] = { _ in throw LiveProblem(.network) }
            usesCredits = wants
            let talk = make()
            talk.called()
            await settle()
            XCTAssertEqual(talk.live.isOn, wants)
            talk.live.close()
        }
    }

    func testCreditsAreOnlySpentWhenTheUserSaysSo() async {
        for (wants, has) in [(false, true), (true, false), (true, true)] {
            codex.answers["account/rateLimits/read"] = { _ in ["ordinaryUsageAllowed": false, "rateLimits": ["primary": ["usedPercent": 100], "credits": ["hasCredits": has]]] }
            usesCredits = wants
            let talk = make()
            talk.called()
            await settle()
            XCTAssertEqual(talk.live.isOn, wants && has)
            talk.live.close()
        }
    }

    /// One setting for both voices.
    func testWhenHeSpeaksIsOneSettingForBothVoices() async {
        for chosen in [false, true] {
            isChosen = chosen
            for (when, afterSpeech, afterWriting) in [(Speaks.always, true, true), (.spoken, true, false), (.never, false, false)] {
                speaks = when
                for (spoken, expected) in [(true, afterSpeech), (false, afterWriting)] {
                    here = []
                    codex.asks = []
                    let talk = make()
                    if spoken { talk.heardHere("افتح الشيت", atOnce: true) } else { talk.wrote() }
                    talk.speak("خلصت الشيت.", afterwards: false)
                    await settle()
                    XCTAssertEqual(chosen ? codex.read.count : here.count, expected ? 1 : 0, "\(when) \(spoken) \(chosen)")
                    XCTAssertEqual(chosen ? here.count : codex.read.count, 0, "never the other voice")
                    talk.live.close()
                }
            }
        }
    }

    func testTheFullestLimitCounts() {
        func limits(_ first: Double, _ second: Double) -> LiveLimits { LiveLimits(["rateLimits": ["primary": ["usedPercent": first, "resetsAt": 1000], "secondary": ["usedPercent": second, "resetsAt": 9000]]]) }
        XCTAssertEqual(limits(100, 39).used, 100)
        XCTAssertEqual(limits(100, 39).backAt, Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(limits(100, 100).backAt, Date(timeIntervalSince1970: 9000))
        XCTAssertEqual(limits(12, 40).used, 40)
        XCTAssertNil(limits(12, 40).backAt)
        XCTAssertNil(LiveLimits([:]).used)
        let zone = TimeZone(identifier: "Asia/Riyadh")!, at = Date(timeIntervalSince1970: 1_798_046_064)
        XCTAssertEqual(LiveTexts.time(at, arabic: false, now: at, zone: zone), "8:14 PM")
        XCTAssertTrue(LiveTexts.time(at, arabic: true, now: at, zone: zone).hasPrefix("8:14 "))
    }

    func testOfALongAnswerThePointIsSaidAndAQuestionIsNeverLost() {
        let long = "لقيت تلات شقق في المدينة، وأحسنهم القبلتين بـ 1580 ريال. تقييمها 5 من 5 والضيوف بيقولوا إنها هادية. التانية بـ 1740 ريال وأقرب للحرم بخمس دقايق. التالتة بـ 1900 ريال وفيها أوضتين وصالة كبيرة ومطبخ كامل. الروابط كلها في الكارت قدامك دلوقتي."
        let short = LiveWords.short(long, arabic: true)
        XCTAssertTrue(short.hasPrefix("لقيت تلات شقق في المدينة، وأحسنهم القبلتين بـ 1580 ريال."))
        XCTAssertTrue(short.hasSuffix("والباقي مكتوب قدامك."))
        XCTAssertLessThan(short.count, long.count)
        XCTAssertTrue(LiveWords.short(long + " أحجز الأولى؟", arabic: true).hasSuffix("أحجز الأولى؟"))
        XCTAssertEqual(LiveWords.short("خلصت الشيت.", arabic: true), "خلصت الشيت.")
        for end in ["أحجز الأولى؟»", "أحجز الأولى؟ (أيوه/لا)", "أحجز الأولى؟ مستنيك."] { XCTAssertTrue(LiveWords.short(long + " " + end, arabic: true).contains("أحجز الأولى؟"), end) }
        let list = (1...12).map { "الشقة رقم \($0) في حي القبلتين" }.joined(separator: "\n")
        XCTAssertLessThan(LiveWords.short(list, arabic: true).count, 210)
    }

    func testTheTextsAreThere() {
        for kind in LiveTrouble.allCases { for arabic in [true, false] { XCTAssertTrue(LiveTexts.why(kind, arabic: arabic, now: true).count > LiveTexts.why(kind, arabic: arabic, now: false).count) } }
        let out = LiveSign(.on, hears: true, used: 3, limit: 15), stays = LiveSign(.on, hears: false, used: 3, limit: 0)
        XCTAssertEqual(out?.words(true), "صوتك رايح لـ OpenAI دلوقتي")
        XCTAssertEqual(out?.time(true), "3 من 15 دقيقة")
        XCTAssertEqual(stays?.time(false), "")
        XCTAssertEqual(stays?.meaning(false), "The live voice is open; your voice stays here")
        XCTAssertNil(LiveSign(.off, hears: false, used: 3, limit: 15))
    }

    func testTheSettingsShowTheAccountsOwnVoicesArabicFirst() async {
        codex.answers["account/read"] = { _ in ["account": ["type": "chatgpt", "planType": "plus"]] }
        codex.answers["account/rateLimits/read"] = { _ in ["rateLimits": ["secondary": ["usedPercent": 12]]] }
        let account = await LiveAccount.look { self.codex }
        XCTAssertEqual(account.voices.map(\.id), ["noor", "orbit"])
        XCTAssertEqual(account.line(false), "Codex is ready, signed in with ChatGPT Plus. 12% of its limit is used.")
        XCTAssertEqual(account.line(true), "Codex جاهز، ومسجل دخول بحساب ChatGPT Plus، واستخدمت 12% من حده.")
        XCTAssertTrue(codex.isStopped)
        let none = await LiveAccount.look { throw LiveProblem(.noCodex) }
        XCTAssertEqual(none.missing, .noCodex)
        XCTAssertEqual([none.line(false), none.line(true)].map(InArabic.isArabic), [false, true], "one language, never both")
    }
}
