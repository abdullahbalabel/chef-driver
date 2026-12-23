@testable import ChefCore
import Foundation
import XCTest

final class OpenTalkTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func talk(always: Bool = true) -> OpenTalk {
        let talk = OpenTalk()
        talk.always = always
        return talk
    }

    // MARK: The name

    func testHisNameInTheSpellingsSpeechModelsGive() {
        for text in ["يا شيف", "يشيف", "يَا شِيف!", "ياشيف استنى", "يا شيف، افتح الإكسل", "إيه شيف؟", "Hey Chef", "Hey, Chef. Open my calendar", "هاي شف", "Hej Sjef!", "شيف", "إشيف وقف", "يشف كامل", "هشف", "Yeah, sheaf".replacingOccurrences(of: "sheaf", with: "shef")] {
            XCTAssertTrue(ChefName.called(text), text)
        }
    }

    func testTalkAboutAChefAndNamesLikeItDoNotCallHim() {
        for text in ["الشيف قال إن الأكل جاهز", "شيف قال إن الأكل جاهز", "يا شريف تعالى هنا", "يا شيخ سيبك", "يسيف هات المفاتيح", "شايف العربية دي", "شفت الصور", "برنامج الشيف شربيني", "يشوف الفيلم",
                     "The chef prepared a great dinner", "Hey Jeff", "Hey Chief, what's up", "chef de cuisine", "", "...", "كلمت يا شيف امبارح"] {
            XCTAssertFalse(ChefName.called(text), text)
        }
    }

    func testWhatIsSaidAfterTheName() {
        XCTAssertEqual(ChefName.after("يا شيف، افتح الإكسل"), "افتح الإكسل")
        XCTAssertEqual(ChefName.after("Hey Chef, it's \"Plan B\"."), "it's \"Plan B\".")
        XCTAssertEqual(ChefName.after("يَشِيف: فواتير الشهر"), "فواتير الشهر")
        XCTAssertEqual(ChefName.after("Hey, Chef!"), "")
        XCTAssertNil(ChefName.after("open the calendar"))
    }

    // MARK: Listening for the name

    func testWordsBeforeTheNameAreForgotten() {
        let talk = talk()
        XCTAssertEqual(talk.heard("امسح كل الملفات", at: now), .ignore)
        XCTAssertEqual(talk.heard("يا شيف", at: now), .listen)
        XCTAssertEqual(talk.heard("افتح الإكسل", at: now + 3), .ask("افتح الإكسل"))
        XCTAssertEqual(talk.heard("وقال له روح البيت", at: now + 60), .ignore)
    }

    func testNameAndTaskInOneBreath() {
        XCTAssertEqual(talk().heard("يا شيف افتح الإكسل", at: now), .ask("افتح الإكسل"))
        // The first look heard his name; the final text spells it in a way nobody would.
        XCTAssertEqual(talk().heard("افتح الإكسل", called: true, at: now), .ask("افتح الإكسل"))
    }

    func testByHandEverythingIsForHim() {
        XCTAssertEqual(talk(always: false).heard("open the calendar", at: now), .ask("open the calendar"))
        XCTAssertEqual(talk(always: false).heard("يا شيف افتح الإكسل", at: now), .ask("افتح الإكسل"))
    }

    func testAfterAnAnswerHeListensForAMomentWithoutTheName() {
        let talk = talk()
        talk.answered(at: now)
        XCTAssertEqual(talk.heard("طب والشهر اللي فات", at: now + 5), .ask("طب والشهر اللي فات"))
        XCTAssertEqual(talk.heard("هات الملح", at: now + 30), .ignore)
    }

    // MARK: While he works

    func testInterruptStopGoOnAndChange() {
        let talk = talk()
        talk.busy = true
        XCTAssertEqual(talk.heard("يا شيف استنى", at: now), .listen)
        XCTAssertEqual(talk.heard("خليها شهر مارس", at: now + 20), .ask("خليها شهر مارس"))
        XCTAssertEqual(talk.heard("يا شيف كمل", at: now + 60), .goOn)
        XCTAssertEqual(talk.heard("يا شيف وقف", at: now + 90), .stop)
        XCTAssertEqual(talk.heard("Hey Chef, stop the music", at: now + 90), .ask("stop the music"))
        XCTAssertEqual(talk.heard("Hey Chef stop", at: now + 90), .stop)
    }

    // MARK: The way people really talk

    private func atWork(_ since: TimeInterval = 1) -> OpenTalk {
        let talk = talk()
        talk.busy = true
        _ = talk.heard("يا شيف راجع فواتير أكتوبر", at: now - since)
        return talk
    }

    func testHesitationWaitsForTheRest() {
        let talk = talk()
        XCTAssertEqual(talk.heard("يا شيف...", at: now), .listen)
        for sound in ["اممم", "أمم", "ممم.", "Hmm.", "um, uh", "يعني"] { XCTAssertEqual(talk.heard(sound, at: now + 5), .ignore, sound) }
        XCTAssertEqual(talk.heard("اعمل ملخص لفواتير أكتوبر", at: now + 12), .ask("اعمل ملخص لفواتير أكتوبر"), "a sound keeps him listening")
        XCTAssertEqual(self.talk().heard("يا شيف، اممم", at: now), .listen)
        for half in ["يا شيف اعمل ملخص يعني", "يا شيف اممم", "اعمل ملخص لـ...", "راجع فواتير أكتوبر قصدي", "هات اللي"] { XCTAssertEqual(SpeechPause.enough(after: half, setting: 0.9, early: true), 1.5, half) }
        for whole in ["ابدأ", "يا شيف استنى", "لا لا استنى", "أيوه", "يشيف خلاص سيبك منها", "وصلت لفين؟", "Stop."] { XCTAssertEqual(SpeechPause.enough(after: whole, setting: 0.9, early: false), SpeechPause.breath, whole) }
        XCTAssertEqual(SpeechPause.enough(after: "راجع فواتير شهر أكتوبر كلها واحدة واحدة وشوف المكرر والغلط", setting: 0.9, early: true), 0.55, "something longer needs a real breath, and begins as well")
        XCTAssertEqual(SpeechPause.enough(after: "راجع فواتير شهر أكتوبر كلها واحدة واحدة وشوف المكرر والغلط", setting: 1.5, early: true, spokenFor: 8), 0.35, "without a pause for long: a shorter one")
        XCTAssertEqual(SpeechPause.enough(after: "وبعدها ابعت الملخص لأحمد", setting: 1.5, early: true, goesOn: true), 0.9, "the rest isn't cut into pieces")
        XCTAssertEqual(SpeechPause.enough(after: "راجع فواتير شهر أكتوبر كلها واحدة واحدة وشوف المكرر والغلط", setting: 0.9, early: true, spokenFor: 26), 0.25)
        for start in ["افتح", "اعمل", "يا شيف اعمل", "طيب أنا عايز أسألك على حاجة", "أنا قابلت مشكلة تانية دلوقتي", "الملفات اللي زي", "عايزك تدور على"] { XCTAssertEqual(SpeechPause.enough(after: start, setting: 1.5, early: true), 2.1, start) }
        for end in ["turn the light on", "tell me what this is", "log me in"] { XCTAssertEqual(SpeechPause.enough(after: end, setting: 0.9, early: true), 0.9, end) }
        for start in ["اعمل", "الملفات اللي زي"] { XCTAssertEqual(SpeechPause.enough(after: start, setting: 0.9, early: false), 0.9, start) }
        for more in ["يا شيف", "الإكسل"] { XCTAssertEqual(SpeechPause.enough(after: more, setting: 0.9, early: true), 0.9, more) }
        XCTAssertEqual(SpeechPause.enough(after: "اعمل ملخص لفواتير أكتوبر", setting: 0.9, early: true), SpeechPause.breath)
    }

    func testACorrectionInTheSameBreath() {
        XCTAssertEqual(talk().heard("يا شيف راجع فواتير أكتوبر، لا، قصدي نوفمبر", at: now), .ask("راجع فواتير أكتوبر، لا، قصدي نوفمبر"))
        XCTAssertEqual(atWork().heard("لا قصدي نوفمبر", open: true, at: now), .ask("لا قصدي نوفمبر"))
        // The plan came in between: it is changed, not refused, and nobody has to say his name for that.
        for change in ["لا قصدي نوفمبر", "خليها نوفمبر", "استنى حط الدولار في صفحة لوحدها", "no, make it November"] {
            let talk = atWork()
            talk.asks("Start with this plan?")
            XCTAssertEqual(talk.heard(change, at: now), .ask(change))
        }
    }

    /// He began at the first breath, and his plan was on the screen before the user had said it all.
    func testTheRestOfASentenceAfterHisQuestionCameUp() {
        let talk = atWork()
        talk.asks("Start with this plan?")
        XCTAssertEqual(talk.heard("شوف المكرر والغلط في الحساب", gap: 0.8, at: now), .ask("شوف المكرر والغلط في الحساب"))
        XCTAssertNil(talk.approval, "the plan is told again")
        talk.asks("Start with this plan?")
        XCTAssertEqual(talk.heard("واكتب تقرير بالمشاكل", gap: 1.5, at: now + 6), .ask("واكتب تقرير بالمشاكل"), "and so on")
        talk.asks("Start with this plan?")
        XCTAssertEqual(talk.heard("ابدأ", gap: 1, at: now + 8), .approve)
        // After a real pause it is talk in the room again, also when it follows such talk.
        let room = atWork()
        room.asks("Start with this plan?")
        XCTAssertEqual(room.heard("الأكل جاهز على السفرة", gap: 5, at: now), .unclear)
        XCTAssertEqual(room.heard("والعيال مستنيين من بدري", gap: 1, at: now), .unclear)
        XCTAssertNotNil(room.approval)
        // And in one breath with his own words, somebody else is still somebody else.
        let other = atWork()
        other.asks("Start with this plan?")
        XCTAssertEqual(other.heard("هات المفاتيح يا محمد", gap: 1, at: now), .ignore)
        // While he works: also after the few seconds in which no name is needed.
        XCTAssertEqual(atWork(20).heard("في صفحة لوحدها", gap: 1, at: now), .ask("في صفحة لوحدها"))
        XCTAssertEqual(atWork(20).heard("في صفحة لوحدها", gap: 5, at: now), .ignore)
    }

    /// Going on in one breath is never a yes to paying or deleting; the question is only taken back.
    func testGoingOnApprovesNothingRisky() {
        for question in ["Delete “old.zip”?", "Pay 300 SAR?"] {
            let talk = atWork()
            let word = talk.asks(question).word
            for words in ["تمام", "ابدأ", "أيوه أيوه"] { XCTAssertNotEqual(talk.heard(words, gap: 0.5, at: now), .approve, words) }
            let more = atWork()
            more.asks(question)
            XCTAssertEqual(more.heard("وابعت التقرير للحسابات على الإيميل", gap: 0.5, at: now), .ask("وابعت التقرير للحسابات على الإيميل"))
            XCTAssertFalse(more.expected.contains { $0 == word?.arabic || $0 == word?.english })
            XCTAssertFalse(talk.expectsAnswer)
        }
    }

    func testHeardButNotUnderstood() {
        let talk = atWork()
        talk.asks("Start with this plan?")
        for words in ["Ebda", "الأكل جاهز على السفرة", "if that"] { XCTAssertEqual(talk.heard(words, gap: 6, at: now), .unclear, words) }
        XCTAssertNotNil(talk.approval, "the question stays")
        XCTAssertEqual(talk.heard("ابدأ", gap: 6, at: now), .approve)
        XCTAssertEqual(self.talk().heard("الأكل جاهز على السفرة", at: now), .ignore, "no question, no sign")
    }

    func testWhatIsExpected() {
        let talk = talk()
        XCTAssertTrue(talk.expected.contains("يا شيف"))
        XCTAssertFalse(talk.expectsAnswer)
        talk.asks("Start with this plan?")
        XCTAssertTrue(["ابدأ", "أيوه", "لا", "كمل", "Start"].allSatisfy(talk.expected.contains), "\(talk.expected)")
        XCTAssertTrue(talk.expectsAnswer)
    }

    /// The "يا" is lost easily: "شيف احفظها باسم…" is still only "احفظها باسم…".
    func testHisNameWithoutItsCallIsNotPartOfTheWish() {
        for awake in [false, true] {
            let talk = talk()
            if awake { talk.answered(at: now) }
            XCTAssertEqual(talk.heard("شيف احفظها باسم فواتير الشهر", called: !awake, at: now), .ask("احفظها باسم فواتير الشهر"))
        }
        let talk = talk()
        talk.answered(at: now)
        XCTAssertEqual(talk.heard("Chef, save it as Monthly invoices", at: now), .ask("save it as Monthly invoices"))
        XCTAssertEqual(talk.heard("الشيف قال الأكل جاهز", at: now), .ask("الشيف قال الأكل جاهز"))
        XCTAssertEqual(self.talk().heard("شيف كويس في الرياض", at: now), .ignore, "nobody called him")
        let clicked = OpenTalk()
        XCTAssertEqual(clicked.heard("Chef recipes for tonight", at: now), .ask("Chef recipes for tonight"))
        XCTAssertEqual(RoutineWords.nameToSave(ChefName.without("شيف، احفظها باسم فواتير الشهر")), "فواتير الشهر")
    }

    /// "Save it as…" while his question is open: about the work, so the question stays.
    func testSavingLeavesTheQuestionOpen() {
        for question in ["Start with this plan?", "Delete “old.zip”?"] {
            let talk = atWork()
            talk.asks(question)
            XCTAssertEqual(talk.heard("يا شيف احفظها باسم فواتير الشهر", at: now), .ask("احفظها باسم فواتير الشهر"))
            XCTAssertNotNil(talk.approval)
        }
    }

    func testQuestionsOnTheSide() {
        for yes in ["الساعة كام", "هي الساعة كام دلوقتي؟", "يا شيف مين أغلى مورد", "أغلى فاتورة بتاعة مين", "what time is it", "هو ده جاهز؟"] { XCTAssertTrue(SideQuestion.isQuestion(yes), yes) }
        for no in ["رجع فواتير أكتوبر، لا، قصدي نوفمبر؟", "خليها بالإنجليزي؟", "شوف مين أغلى مورد", "استنى، حط الدولار في صفحة لوحدها", "رتبهم من الأغلى للأرخص"] { XCTAssertFalse(SideQuestion.isQuestion(no), no) }
    }

    func testNoNoWait() {
        XCTAssertEqual(atWork().heard("لا لا استنى", at: now), .listen)
        XCTAssertEqual(atWork().heard("No, no, wait!", at: now), .listen)
        XCTAssertEqual(atWork().heard("لا لا وقف", at: now), .stop)
        XCTAssertEqual(atWork().heard("لا", at: now), .listen)
        let waiting = atWork()
        XCTAssertEqual(waiting.heard("يا شيف لا لا استنى", at: now), .listen)
        XCTAssertTrue(waiting.waits)
        XCTAssertEqual(waiting.heard("خليها بالإنجليزي", at: now + 20), .ask("خليها بالإنجليزي"))
        // While he asks: the question waits too.
        for question in ["Start with this plan?", "Send the email to Sam?", "Delete “old.zip”?"] {
            for no in ["لا لا استنى", "لا لا، استنى أنا", "لا لا استنك", "لا لا استنك الـ", "يا شيف لا لا استنى"] {
                let talk = atWork()
                talk.asks(question)
                XCTAssertEqual(talk.heard(no, at: now), .decline, "\(no): a no needs no word")
            }
            let talk = atWork()
            let before = talk.asks(question)
            XCTAssertEqual(talk.heard("استنى", at: now), .listen, question)
            XCTAssertEqual(talk.approval, before, "still open, and no try is used up")
        }
        let idle = talk()
        idle.answered(at: now)
        XCTAssertEqual(idle.heard("لا", at: now), .ask("لا"), "the answer to something he asked in his reply")
    }

    /// He works and nobody called him: "wait" still makes him stand still. Only when it is all that was said.
    func testWaitCountsWithoutHisNameWhileHeWorks() {
        for wait in ["استنى", "لا لا استنى", "استنى أنا", "wait"] {
            let talk = atWork(60)
            XCTAssertFalse(talk.isAwake(at: now))
            XCTAssertTrue(talk.hears(wait, at: now), wait)
            XCTAssertEqual(talk.heard(wait, called: true, at: now + 1), .listen, wait)
            XCTAssertTrue(talk.waits)
        }
        let other = atWork(60)
        XCTAssertTrue(other.hears("استنى", at: now))
        XCTAssertTrue(other.wokeWithoutName, "so nothing may leave this computer yet")
        XCTAssertTrue(other.hears("يا شيف", at: now) && !other.wokeWithoutName)
        XCTAssertTrue(atWork(60).hears("يا شيف استنى", at: now))
        other.sleep()
        XCTAssertTrue(other.hears("استنى", at: now))
        XCTAssertEqual(other.heard("استنى يا محمد أنا جاي", called: true, at: now + 1), .ignore)
        XCTAssertFalse(other.isAwake(at: now + 1), "and he sleeps again")
        for stop in ["وقف", "stop", "خلاص وقف"] { // and so does "stop": he can always be interrupted
            let talk = atWork(60)
            XCTAssertTrue(talk.hears(stop, at: now), stop)
            XCTAssertEqual(talk.heard(stop, called: true, at: now + 1), .stop, stop)
        }
        XCTAssertFalse(talk().hears("وقف", at: now), "he does nothing")
        for not in ["كمل", "أيوه", "لا", "وقف العربية يا كريم", "ابدأ", "استنى لما أخلص الأكل"] { XCTAssertFalse(atWork(60).hears(not, at: now), not) }
        XCTAssertFalse(talk().hears("استنى", at: now), "he does nothing")
    }

    /// "إبداع" is what the speech model makes of "ابدأ". Good enough for his plan, and for nothing else.
    func testNearlyYesCountsForThePlanOnly() {
        for near in ["إبداع", "ابداع.", "كمنا", "تمام. مشي.", "كمرا", "يا شيف إبداع"] {
            let talk = atWork()
            talk.asks("Start with this plan?")
            XCTAssertEqual(talk.heard(near, at: now), .approve, near)
            for question in ["Delete “old.zip”?", "Pay 300 SAR?", "Send the email to Sam?"] {
                let risky = atWork()
                risky.asks(question)
                XCTAssertNotEqual(risky.heard(near, at: now), .approve, "\(near) to \(question)")
            }
        }
        for not in ["أبعد", "إبداع جميل ده", "لا إبداع", "كلام"] {
            let talk = atWork()
            talk.asks("Start with this plan?")
            XCTAssertNotEqual(talk.heard(not, at: now), .approve, not)
        }
    }

    /// What the speech model is told to expect must not be something people say in that order: it writes the next word by itself.
    func testHintsDontFollowEachOther() {
        for hint in [SpokenOrder.hint(arabic: true), SpokenOrder.startHint(arabic: true), SpokenOrder.breakHint(arabic: true)] {
            for said in ["لا، استنى", "لا. استنى", "استنى، كمل", "استنى. كمل", "احفظ"] { XCTAssertFalse(hint.contains(said), "\(hint): \(said)") }
        }
    }

    /// "Which month?" is open: a no is an answer, and it gets there.
    @MainActor func testANoToAValue() {
        for no in ["لا لا استنى", "خلاص سيبك منها", "استنى", "لا"] {
            let talk = talk()
            _ = talk.hears("يا شيف", at: now)
            talk.wantsValue = true
            XCTAssertEqual(talk.heard(no, open: true, at: now), .ask(no))
            XCTAssertNil(RoutineDesk.answer(no, suggestion: "نوفمبر"), no)
        }
    }

    /// Nobody says only "stop" to somebody who does the wrong thing.
    func testStopWithWordsAroundIt() {
        for words in ["خلاص وقف", "وقف اللي بتعمله", "وقف خالص", "لا لا وقف كده", "وقف الشغل", "كفاية كده خلاص", "اوقف", "يا شيف وقف كل حاجة", "ستوب", "Stop what you're doing.", "Stop right there", "Cancel the task", "stop everything"] {
            XCTAssertEqual(atWork().heard(words, at: now), .stop, words)
        }
        for words in ["استنى شوية", "اصبر", "ثواني", "استنى بس"] { XCTAssertEqual(atWork().heard(words, at: now), .listen, words) }
        for words in ["وقف الموسيقى", "stop the music", "اقف عند الصف العاشر", "كل حاجة", "الغي الصف التاني"] { XCTAssertEqual(atWork().heard(words, at: now), .ask(words), words) }
    }

    func testNeverMind() {
        for words in ["خلاص سيبك منها", "خلاص سيب الشغل", "الغي المهمة", "سيبها", "يا شيف خلاص سيبها", "انسى الموضوع", "Never mind.", "forget it"] {
            XCTAssertEqual(atWork().heard(words, at: now), .stop, words)
            XCTAssertTrue(RoutineWords.leavesIt(words.replacingOccurrences(of: "يا شيف ", with: "")), words)
            let talk = atWork()
            talk.asks("Delete “old.zip”?")
            XCTAssertEqual(talk.heard(words, at: now), .decline, words)
        }
        XCTAssertEqual(atWork().heard("سيب الملف ده مفتوح", at: now), .ask("سيب الملف ده مفتوح"))
        XCTAssertEqual(talk().heard("خلاص سيبك منها", at: now), .ignore, "nobody called him")
    }

    func testHowFarAreYouLeavesAQuestionOpen() {
        let talk = atWork()
        talk.asks("Start with this plan?")
        XCTAssertEqual(talk.heard("يا شيف وصلت لفين؟", at: now), .ask("وصلت لفين؟"))
        XCTAssertNotNil(talk.approval)
        for yes in ["وصلت لفين؟", "وصلت الفين", "يا شيف خلصت ولا لسه", "فاضل قد إيه", "How far are you?", "How's it going?"] { XCTAssertTrue(SideQuestion.isProgress(yes), yes) }
        for no in ["وصلت الفاتورة", "خلصت فواتير أكتوبر؟", "فين فاتورة الصفا؟", "what are you doing tomorrow"] { XCTAssertFalse(SideQuestion.isProgress(no), no) }
    }

    func testTheRoomIsNotForHim() {
        for words in ["طيب هنتعشى إيه النهارده يا جماعة", "يا محمد هات المفاتيح", "تعالى يا جويرية", "لا يا ماما", "وقف العربية يا كريم"] {
            XCTAssertEqual(talk().heard(words, at: now), .ignore, words)
            XCTAssertEqual(atWork().heard(words, at: now), .ignore, "also right after he was spoken to: \(words)")
            let asked = atWork()
            asked.asks("Start with this plan?")
            XCTAssertEqual(asked.heard(words, at: now), .ignore, words)
            XCTAssertNotNil(asked.approval)
        }
        for (words, order) in [("تمام يا باشا", OpenTalk.Order.approve), ("ابدأ يا ريس", .approve)] {
            let talk = atWork()
            talk.asks("Start with this plan?")
            XCTAssertEqual(talk.heard(words, at: now), order, words)
        }
        let talk = atWork()
        talk.asks("Start with this plan?")
        XCTAssertEqual(talk.heard("الأكل جاهز على السفرة", at: now), .unclear)
        XCTAssertEqual(talk.heard("لا لا، المباراة الساعة تسعة", at: now), .unclear)
        XCTAssertNotNil(talk.approval)
        XCTAssertEqual(talk.heard("لا، نوفمبر", at: now), .ask("لا، نوفمبر"))
    }

    func testHisNameHalfHeardInArabicIsNear() {
        for near in ["نشيف احفظها", "شيف", "بشيف", "يشوف"] { XCTAssertTrue(ChefName.isNear(near), near) }
        for far in ["الشيف قال", "شيف قال إن الأكل جاهز", "أرشيف الصور", "كشف الحساب", "شنطة", "رشيف"] { XCTAssertFalse(ChefName.isNear(far), far) }
    }

    // MARK: Approval

    /// Nothing about paying and deleting became easier.
    func testLooseTalkNeverPaysOrDeletes() {
        for question in ["Delete “old.zip”?", "Pay 300 SAR?", "Buy now?"] {
            for words in ["تمام", "ماشي يا باشا", "أيوه أيوه", "ابدأ", "كمل", "اعملها", "yes yes", "لا لا استنى", "وصلت لفين؟", "اممم", "خليها بكرة", "تمام تمام خلاص", "يا شيف أيوه", "يا شيف ابدأ"] {
                let talk = atWork()
                talk.asks(question)
                XCTAssertNotEqual(talk.heard(words, open: true, at: now), .approve, "\(question) \(words)")
                XCTAssertNotEqual(talk.heard(words, called: true, open: true, chefSays: "لقيت الملف", at: now), .approve, "\(question) \(words)")
            }
        }
    }

    func testPayingAndDeletingNeedTheWord() {
        for question in ["Delete “old.zip” from Downloads? It goes to the Recycle Bin.", "Click “Buy now” in Edge?", "Pay 120 to the shop?", "أمسح الملف ده؟", "أدفع الفاتورة؟", "هيدفع 200 جنيه، تمام؟", "Send $50 to Sam?", "Run “setup.exe”?",
                         "Type into a password field?", "Continue?", "نكمل؟", "Move to Trash?", "Send the payment?", "Soll ich das löschen?", "Submit the order?"] {
            XCTAssertTrue(VoiceApproval.needsWord(question), question)
        }
        for question in ["Send the email to Sam?", "أبعت الإيميل لسامي؟", "Click “Reply” in Outlook?", "Press Return in Slack? It sends the message."] {
            XCTAssertFalse(VoiceApproval.needsWord(question), question)
        }
    }

    func testAPlainYesNeverApprovesADeletion() throws {
        let talk = talk()
        let word = try XCTUnwrap(talk.asks("Delete “old.zip”?").word)
        XCTAssertEqual(talk.heard("أيوه", at: now), .tryAgain(clickOnly: false))
        XCTAssertEqual(talk.heard("yes, delete it", at: now), .tryAgain(clickOnly: false))
        XCTAssertEqual(talk.heard("لا مش \(word.arabic)", at: now), .tryAgain(clickOnly: false))
        XCTAssertEqual(talk.heard("أيوه \(word.arabic)", at: now), .approve)
        XCTAssertNil(talk.approval)
        XCTAssertEqual(talk.heard(word.arabic, at: now + 30), .ignore, "the word counts once")
    }

    func testWordsCannotBeGuessed() throws {
        let talk = talk()
        let word = try XCTUnwrap(talk.asks("Delete “old.zip”?").word)
        let others = VoiceApproval.words.filter { $0.arabic != word.arabic }
        for (i, other) in others.prefix(6).enumerated() { XCTAssertEqual(talk.heard(other.arabic, at: now), .tryAgain(clickOnly: i >= 2), other.arabic) }
        XCTAssertEqual(talk.heard(word.english, at: now), .tryAgain(clickOnly: true), "only a click counts now")
        XCTAssertEqual(talk.heard("لا", at: now), .decline)
    }

    /// What the speech models really wrote when the words were said, in either language.
    func testTheWordCountsHoweverItIsWritten() {
        for (word, heard) in [("orange", "برتقالي"), ("orange", "Orange."), ("orange", "برتقال برتقال orange"), ("key", "كي"), ("key", "الكلمة مفتاح"), ("potato", "بطاطا"), ("chocolate", "شوكولاته"), ("chair", "كورسي"), ("soap", "Sope"),
                              ("lion", "أسد"), ("cat", "قطه"), ("tomato", "طما طم"), ("crocodile", "يا شيف تمساح"), ("fish", "أيوه سمكة")] {
            var question: VoiceApproval
            repeat { question = VoiceApproval(question: "Delete “old.zip”?") } while question.word?.english != word
            XCTAssertEqual(question.answer(heard), .yes, "\(word): \(heard)")
        }
    }

    /// Talk in the room with the word in it, or a word that only sounds like it, approves nothing.
    func testTheWordInOtherTalkApprovesNothing() {
        for (word, heard) in [("key", "مفتاح العربية فين"), ("key", "هات المفتاح"), ("key", "لحظة مفتاح"), ("orange", "hold on, orange"), ("orange", "an orange car"), ("camel", "he came in"), ("camel", "came"), ("camel", "كامل"), ("chair", "hair"), ("school", "المدرس"), ("cat", "وقف قطة")] {
            var question: VoiceApproval
            repeat { question = VoiceApproval(question: "Delete “old.zip”?") } while question.word?.english != word
            XCTAssertNotEqual(question.answer(heard), .yes, "\(word): \(heard)")
        }
    }

    /// "Stop" to a question stops everything, "cancel" and "no" only answer it.
    func testStopWhileHeAsks() {
        for question in ["Delete “old.zip”?", "Send the email to Sam?"] {
            for (words, order) in [("وقف", OpenTalk.Order.stop), ("خلاص وقف اللي بتعمله", .stop), ("stop", .stop), ("لا", .decline), ("cancel", .decline), ("استنى", .listen)] {
                let talk = atWork()
                talk.asks(question)
                XCTAssertEqual(talk.heard(words, at: now), order, "\(question) \(words)")
            }
        }
    }

    func testOrdersInWriting() {
        for (text, order) in [("وقف", SpokenOrder.stop), ("استنى", .wait), ("كمل", .goOn), ("stop", .stop), ("خلاص سيبها", .stop), ("بطل", .stop), ("بطل كده", .stop)] as [(String, SpokenOrder?)] { XCTAssertEqual(SpokenOrder.written(text), order, text) }
        for text in ["وقف الموسيقى", "كمل التقرير", "يا بطل", "stop the music", "لا"] { XCTAssertNil(SpokenOrder.written(text), text) }
    }

    /// Heard badly, or talk in the room, is no try at guessing, so his own word still counts afterwards. It never approves either.
    func testOnlyOtherWordsAreGuesses() {
        var question: VoiceApproval
        repeat { question = VoiceApproval(question: "Delete “old.zip”?") } while question.word?.english != "lemon"
        for noise in ["انا بحب اعمل ازاي", "بي لونا", "تمام يا عم", "هات الشاحن", "ايوه ابدا", "ليه", "لمبة"] { XCTAssertNotEqual(question.answer(noise), .yes, noise) }
        XCTAssertEqual(question.misses, 0)
        XCTAssertEqual(question.answer("مش ليمون"), .wrongWord)
        XCTAssertEqual(question.answer("ليمون ولا تفاح"), .wrongWord, "going through the words")
        XCTAssertEqual(question.answer("ليمون"), .yes)
    }

    func testWordChangesEveryTime() {
        let talk = talk()
        var last = ""
        for _ in 0..<60 {
            let word = talk.asks("Delete it?").word!.arabic
            XCTAssertNotEqual(word, last)
            last = word
        }
        for _ in 0..<60 { XCTAssertNotEqual(VoiceApproval(question: "Delete “apple” and book?").word?.english, "apple") }
    }

    func testNoTwoWordsAreTakenForEachOther() {
        for word in VoiceApproval.words {
            for other in VoiceApproval.words where other.arabic != word.arabic {
                var approval = VoiceApproval(question: "Delete it?")
                while approval.word?.arabic != word.arabic { approval = VoiceApproval(question: "Delete it?") }
                XCTAssertNotEqual(approval.answer(other.arabic), .yes, "\(word) \(other)")
                XCTAssertNotEqual(approval.answer(other.english), .yes, "\(word) \(other)")
            }
        }
    }

    func testAYesWithSomethingElseIsNoYes() {
        for (said, order) in [("أيوه ابعت", OpenTalk.Order.approve), ("yes, send it", .approve), ("لا", .decline), ("no, don't", .decline), ("لا مش موافق", .decline)] {
            let talk = talk()
            talk.asks("Send the email to Sam?")
            XCTAssertEqual(talk.heard(said, at: now), order, said)
        }
        let talk = talk(always: false)
        talk.asks("Send the email to Sam?")
        XCTAssertEqual(talk.heard("أيوه بس غير العنوان الأول", at: now), .ask("أيوه بس غير العنوان الأول"))
        XCTAssertNil(talk.approval)
    }

    func testTalkInTheRoomDoesNotChangeAnOpenQuestion() {
        let talk = talk()
        talk.busy = true
        talk.asks("Send the email to Sam?")
        XCTAssertEqual(talk.heard("العشا جاهز يا جماعة تعالوا", at: now), .ignore)
        XCTAssertNotNil(talk.approval)
        XCTAssertEqual(talk.heard("يا شيف خليها لعمر", at: now), .ask("خليها لعمر"))
    }

    // MARK: His own voice

    func testHisOwnVoiceIsNeverTheUser() {
        let talk = talk(always: false)
        talk.asks("Send the email to Sam?")
        XCTAssertEqual(talk.heard("yes send it", chefSays: "Say yes to send it", at: now), .ignore)
        XCTAssertEqual(talk.heard("yes", chefSays: "I found three files", at: now), .ignore)
        XCTAssertEqual(talk.heard("يا شيف أيوه", chefSays: "لقيت تلات ملفات", at: now), .listen, "his name stops him talking, but approves nothing")
        XCTAssertNotNil(talk.approval)
        XCTAssertEqual(talk.heard("قول يا شيف", chefSays: "قول يا شيف لما تحتاجني", at: now), .ignore)
        XCTAssertEqual(talk.heard("يا شيف لما تحتاجني", chefSays: "قول يا شيف لما تحتاجني", at: now), .ignore)
    }

    func testHisNameGetsThroughWhileHeSpeaks() {
        let talk = talk()
        XCTAssertTrue(talk.hears("الملف فيه تلات يا شيف استنى", chefSays: "الملف فيه تلات صفحات", at: now))
        XCTAssertTrue(talk.isAwake(at: now + 2))
        XCTAssertFalse(talk.hears("the chef cooks", chefSays: "It is about how the chef cooks", at: now))
        XCTAssertFalse(talk.hears("a page about a chef", chefSays: "It is a page about food", at: now))
        XCTAssertFalse(talk.hears("الملف فيه تلات يا شيف استنى", at: now), "only while he speaks may it be in the middle")
        XCTAssertEqual(talk.heard("يا شيف استنى", chefSays: "الملف فيه تلات صفحات", at: now), .listen, "nothing runs: just be quiet")
        XCTAssertTrue(talk.isAwake(at: now + 2))
        XCTAssertEqual(talk.heard("يا شيف افتح الملف", chefSays: "لقيت تلات نتايج", at: now), .ask("افتح الملف"))
    }

    /// From the demo of 22 December: "ابدأ" while he was still reading the plan out was lost without a sign.
    func testAPlanIsAnsweredWhileHeStillReadsItOut() {
        let plan = "هعملها في 4 خطوات. أشوف فواتير أكتوبر، وبعدها أعمل شيت إكسيل، وبعدها أبعت الملخص."
        for (said, order) in [("ابدأ.", OpenTalk.Order.approve), ("أيوه", .approve), ("تمام ابدأ", .approve), ("فواتير أكتوبر ابدأ وبعدها أعمل", .approve), ("okay, start", .approve), ("ابدأ اشوفو فواتير اكتوب", .approve), ("تعملها ابدأ", .approve), ("تعملها في أربعة خطوات ابدأ أشوفوا فوطير", .approve), ("تعملها في أردو ابدأ", .approve), ("تعملها في أربع خطوات ابدأ أشوفوا فوطير أكتب", .approve), ("اعملها في أربعة خطوات ابدأ اشوفو فرحة", .approve), ("خطوات لازم ابدأ من الأول", .ignore), ("ابدأ بالإكسيل", .ignore), ("خطوات ابدأ بالتقرير الأول", .ignore), ("لا", .decline), ("شيت إكسيل بلاش", .decline),
                              // His own words, or not an answer.
                              ("أبعت", .ignore), ("وبعدها أبعت الملخص", .ignore), ("أشوف فواتير أكتوبر", .ignore), ("لازم حد يكلم محمود النهارده", .ignore), ("تمام يا محمود هات الشاي", .ignore), ("", .ignore)] {
            let talk = talk()
            talk.asks("Start with this plan?")
            XCTAssertEqual(talk.heard(said, chefSays: plan, at: now), order, said)
            XCTAssertEqual(talk.approval == nil, order != .ignore, said)
        }
        // How he asks aloud has nothing in it that would count as an answer.
        for arabic in [true, false] {
            let talk = talk()
            talk.asks("Start with this plan?")
            let aloud = OpenTalk.planQuestionAloud(arabic: arabic)
            XCTAssertNil(talk.answers(aloud, chefSays: ""), aloud)
            XCTAssertEqual(talk.heard("ابدأ", chefSays: aloud, at: now), .approve)
        }
    }

    func testOnlyAPlanIsAnsweredLikeThat() {
        for question in ["Send the email to Sam?", "Delete “old.zip”?", "Pay 300 SAR?"] {
            let talk = talk()
            let word = talk.asks(question).word
            for said in ["أيوه", "ابدأ", "yes", word?.arabic ?? "تمام", "يا شيف أيوه", "يا شيف \(word?.arabic ?? "تمام")"] {
                XCTAssertNotEqual(talk.heard(said, chefSays: "لقيت الملف", at: now), .approve, "\(question) \(said)")
                XCTAssertNotNil(talk.approval)
            }
            XCTAssertNil(talk.answers("أيوه", chefSays: "لقيت الملف"))
        }
        let talk = talk()
        XCTAssertNil(talk.answers("ابدأ", chefSays: "لقيت الملف"), "no question is open")
    }

    /// "Hey Chef, <task>" while he speaks: all of it counts, whatever of his own words is in front.
    func testAWholeSentenceInTheMiddleOfHisWords() {
        let says = "خلصت: الشيت والتقرير في فولدر النتائج. فيه 4 مشاكل، راجعهم قبل الدفع."
        for said in ["يا شيف احفظها باسم فواتير الشهر", "والتقرير في فولدر يا شيف احفظها باسم فواتير الشهر", "فيه 4 مشاكل يشيف، احفظها باسم فواتير الشهر"] {
            XCTAssertEqual(talk().heard(said, called: true, chefSays: says, at: now), .ask("احفظها باسم فواتير الشهر"), said)
            XCTAssertEqual(talk().heard(said, chefSays: says, at: now), .ask("احفظها باسم فواتير الشهر"), said)
        }
        // The first look heard his name, the final text doesn't.
        XCTAssertEqual(talk().heard("في فولدر النتائج وريني مصاريف أكتوبر", called: true, chefSays: says, at: now), .ask("وريني مصاريف أكتوبر"))
        XCTAssertEqual(talk().heard("شيف احفظها باسم فواتير الشهر", called: true, chefSays: says, at: now), .ask("احفظها باسم فواتير الشهر"))
        XCTAssertEqual(talk().heard("شيف احفظها باسم فواتير الشهر", called: true, at: now), .ask("احفظها باسم فواتير الشهر"))
        XCTAssertEqual(talk().heard("يا شيخ وريني مصاريف أكتوبر", called: true, chefSays: says, at: now), .ask("وريني مصاريف أكتوبر"))
        XCTAssertFalse(talk().hears("شيف احفظها باسم فواتير الشهر", chefSays: says, at: now), "a second look first")
        XCTAssertFalse(talk().hears("شيف ذات او او لنبتو", chefSays: "Is that all right?", at: now), "heard of his own voice")
        XCTAssertTrue(ChefName.isBeginning("شيف احفظها باسم"))
        XCTAssertFalse(talk().hears("فولدر النتائج شيف فيه 4 مشاكل راجعهم", chefSays: says, at: now))
        XCTAssertEqual(talk().heard("في فولدر شيف احفظها باسم فواتير الشهر", called: true, chefSays: says, at: now), .ask("احفظها باسم فواتير الشهر"))
        for half in ["والتقرير يشي", "في فولدر يا شي", "يشير"] { XCTAssertTrue(ChefName.isBeginning(half), half) }
        for no in ["والتقرير في فولدر", "أشوف", ""] { XCTAssertFalse(ChefName.isBeginning(no), no) }
        XCTAssertEqual(talk().heard("فولدر النتائج يا شيف", called: true, chefSays: says, at: now), .listen)
        XCTAssertEqual(talk().heard("يا شيف وريني ملف الشيف", called: true, chefSays: says, at: now), .ask("وريني ملف الشيف"))
        // A change to the plan, and a task instead of an answer.
        let planned = talk()
        planned.asks("Start with this plan?")
        XCTAssertEqual(planned.heard("أكتوبر يا شيف استنى حط الدولار في صفحة لوحدها", called: true, chefSays: "أشوف فواتير أكتوبر", at: now), .ask("استنى حط الدولار في صفحة لوحدها"))
        let asked = talk()
        asked.asks("Send the email to Sam?")
        XCTAssertEqual(asked.heard("يا شيف لا", called: true, chefSays: says, at: now), .decline)
    }

    func testAnOrderCountsAlsoWhenHisNameWasHeardWrong() {
        var talk = OpenTalk()
        talk.always = true
        talk.busy = true
        XCTAssertEqual(talk.heard("نشيف استنى", open: true), .listen)
        XCTAssertEqual(talk.heard("نعم شيف كمل", open: true), .goOn)
        XCTAssertEqual(talk.heard("Paychef, stop!", open: true), .stop)
        XCTAssertEqual(talk.heard("نشيف الهدوم", open: true), .ask("نشيف الهدوم"))
        talk.sleep()
        XCTAssertEqual(talk.heard("نشيف استنى", at: Date() + 60), .ignore) // asleep, only his real name counts
    }

    func testOnlyWhatSoundsLikeHisNameGetsASecondLook() {
        for near in ["Pay shift, stop!", "Haysef.", "Pacef.", "Yes, sheaf", "Hey, ship."] { XCTAssertTrue(ChefName.isNear(near), near) }
        for far in ["Tisadil", "Come al portugal", "This is the same", "perfume and manzine", "It's a very good day.", "يا شيف", ""] { XCTAssertFalse(ChefName.isNear(far), far) }
        XCTAssertFalse(ChefName.called("Pay shift, stop!"))
    }

    func testABareChefDoesNotWakeHim() {
        var talk = OpenTalk()
        talk.always = true
        for other in ["Chef.", "أشف", "Yassif, hat elmafatih", "يا سيف هات المفاتيح"] { XCTAssertFalse(talk.hears(other), other) }
        XCTAssertTrue(talk.hears("Hey, Chef."))
        XCTAssertTrue(talk.hears("يا شيف"))
    }

    /// Heard from a real voice: "Hey Chef" came out as "Yes, chief." after he was awake, and he took it for a task.
    func testHisNameHeardAsAnotherWordIsNoTask() {
        var talk = OpenTalk()
        talk.always = true
        XCTAssertEqual(talk.heard("Yes, chief.", called: true), .listen)
        XCTAssertEqual(talk.heard("Yes, chief. Open the browser."), .ask("Open the browser."))
        XCTAssertEqual(talk.heard("Haysef.", called: true), .listen)
        XCTAssertEqual(talk.heard("Open the shift plan", called: true), .ask("Open the shift plan"))
        // It approves nothing, and it doesn't wake him.
        talk.asks("Send the mail to Sam?")
        XCTAssertEqual(talk.heard("Yes, chief."), .listen)
        XCTAssertNotNil(talk.approval)
        talk = OpenTalk()
        talk.always = true
        XCTAssertEqual(talk.heard("Yes, chief."), .ignore)
        XCTAssertFalse(talk.hears("Yes, chief."))
    }

    /// 23 Dec 2026: what the microphone made of the end of his own answer became the next task, twice.
    func testTheEndOfHisOwnWordsIsNoTask() {
        let said = "ده غالباً طبيعي، لأن بعض البرامج بتطلب من الماك إن الـoverlay بتاعها ما يظهرش في التصوير، والفيديوهات المحمية زي Netflix ممكن تطلع سودا. والباقي مكتوب قدامك."
        let asked = "تقصد الـoverlay والفيديوهات المحمية زي Netflix؟"
        for (heard, words) in [("ممكن تطلع سوده والباقي مكتوب قدامك", said), ("والباقي مكتوب قدامك", said), ("ال overlay والفيديوهات المحمية زي", asked)] {
            let talk = OpenTalk()
            talk.always = true
            let now = Date()
            XCTAssertEqual(talk.heard(heard, open: true, justSaid: words, at: now), .ignore, heard)
            XCTAssertEqual(talk.heard(heard, open: true, at: now), .ask(heard), "said by the user: \(heard)")
        }
        // An answer to his question is made of its words too, but it never comes that soon.
        XCTAssertEqual(OpenTalk.echoLasts(after: asked + " "), 0.4)
        XCTAssertEqual(OpenTalk.echoLasts(after: "ليه؟ " + said), 2)
        // "تمام" or his name is never an echo.
        let talk = OpenTalk()
        for (heard, words) in [("افتح أول شقة", said), ("أيوه مكتوب قدامك", said), ("مكتوب", said), ("يا شيف والباقي مكتوب قدامك", said), ("افتح لي صفحة الشقة على بوكينج", said)] { XCTAssertFalse(talk.isTail(heard, of: words), heard) }
        let waiting = OpenTalk()
        waiting.wantsValue = true
        XCTAssertFalse(waiting.isTail("والباقي مكتوب قدامك", of: said), "he waits for a value")
    }

    /// He begins to speak while somebody's words are still coming in: the newest are kept when they are not his.
    func testTheNewestWordsAreTheUsersWhenHeBegins() {
        XCTAssertEqual(OpenTalk.withoutHis("افتح الإكسيل وابعت الملف", knownBefore: "افتح الإكسيل وابعت", says: "خلصت، والنتيجة قدامك"), "افتح الإكسيل وابعت الملف")
        XCTAssertEqual(OpenTalk.withoutHis("افتح الإكسيل وابعت خلصت والنتيجة", knownBefore: "افتح الإكسيل وابعت", says: "خلصت، والنتيجة قدامك"), "افتح الإكسيل وابعت")
        XCTAssertEqual(OpenTalk.withoutHis("افتح", knownBefore: "افتح الإكسيل", says: "خلصت"), "افتح الإكسيل")
    }
}
