import Foundation
import XCTest
@testable import ChefCore

/// The words of the live voice: what it heard, and whether it says what it was given.
@MainActor
final class LiveWordsTests: XCTestCase {
    private let done = "خلصت. لقيت اتنين مكررين، والشيت على سطح المكتب."

    /// As it comes: a few letters at a time.
    private func hear(_ said: String, _ check: inout SpokenCheck) {
        let all = Array(said.unicodeScalars)
        for from in stride(from: 0, to: all.count, by: 3) {
            var part = String.UnicodeScalarView()
            part.append(contentsOf: all[from..<min(from + 3, all.count)])
            check.hear(String(part))
        }
    }

    // MARK: Two readings of the same words

    func testTheLiveWordsAreTakenAndNothingIsDoneTwice() {
        var turns = LiveTurns()
        XCTAssertNil(turns.local("راجع فوقيه اكتوبر", now: 0, heardLive: true))
        XCTAssertEqual(turns.live("يا شيف، راجع فواتير أكتوبر", now: 900), "راجع فواتير أكتوبر")
        XCTAssertNil(turns.live("يا شيف، راجع فواتير أكتوبر", now: 1200))
        XCTAssertNil(turns.due(9000, stillSpeaking: false))
        // The live one was first.
        XCTAssertNil(turns.live("افتح الفولدر", now: 20000))
        XCTAssertEqual(turns.local("افتح الفولدر", now: 20800, heardLive: true), "افتح الفولدر")
        XCTAssertNil(turns.due(40000, stillSpeaking: false))
    }

    func testWithoutLiveWordsTheOnesFromHereGoOn() {
        var turns = LiveTurns()
        XCTAssertEqual(turns.local("افتح الفولدر", now: 0, heardLive: false), "افتح الفولدر")
        XCTAssertNil(turns.live("افتح الفولدر", now: 3000)) // the same words, late
        XCTAssertNil(turns.local("احفظ الملف", now: 10000, heardLive: true))
        XCTAssertNil(turns.due(10000 + LiveTurns.patience, stillSpeaking: false))
        expect(turns.due(10001 + LiveTurns.patience, stillSpeaking: false), "احفظ الملف", isOrphan: false)
        XCTAssertNil(turns.live("احفظ الملف", now: 15000))
        XCTAssertNil(turns.local("هات التقرير", now: 30000, heardLive: true))
        XCTAssertEqual(turns.alone(30100), "هات التقرير")
    }

    private func expect(_ due: (text: String, isOrphan: Bool)?, _ text: String, isOrphan: Bool, line: UInt = #line) {
        XCTAssertEqual(due?.text, text, line: line)
        XCTAssertEqual(due?.isOrphan, isOrphan, line: line)
    }

    func testOrdersAndTalkInTheRoomAreNotWishesOfTheLiveVoice() {
        var turns = LiveTurns()
        turns.drop(0)
        XCTAssertNil(turns.live("استنى", now: 1500))
        XCTAssertNil(turns.due(10000, stillSpeaking: false))
        _ = turns.local("افتح الفولدر", now: 20000, heardLive: true)
        turns.drop(20500) // somebody coughed
        XCTAssertEqual(turns.live("افتح الفولدر", now: 21000), "افتح الفولدر")
        _ = turns.local("افتح الفولدر", now: 40000, heardLive: true)
        turns.drop(40500, everything: true)
        XCTAssertNil(turns.due(60000, stillSpeaking: false))
    }

    func testWhatOnlyTheLiveVoiceHeardWaitsForSilence() {
        var turns = LiveTurns()
        _ = turns.live("افتح الفولدر", now: 0)
        XCTAssertNil(turns.due(2000, stillSpeaking: false))
        XCTAssertNil(turns.due(3000, stillSpeaking: true))
        expect(turns.due(3000, stillSpeaking: false), "افتح الفولدر", isOrphan: true)
    }

    /// "Start while I'm still talking", with the live voice listening too: it hands its words over only when the user is done.
    func testHeBeginsWhileTheUserTalksOn() {
        var turns = LiveTurns()
        XCTAssertNil(turns.local("قول لي الفرق بين الاكسيل والوورد", now: 0, heardLive: true))
        XCTAssertNil(turns.due(100, stillSpeaking: true))
        expect(turns.due(200, stillSpeaking: true, early: true), "قول لي الفرق بين الاكسيل والوورد", isOrphan: false)
        for now in stride(from: 400, to: 20000, by: 200) { XCTAssertNil(turns.due(now, stillSpeaking: true, early: true)) }
        // The whole of it comes late, and only what he hasn't got yet is new; the ears here have that as well.
        XCTAssertNil(turns.live("قول لي الفرق بين الاكسيل والوورد", now: 20500))
        XCTAssertNil(turns.due(40000, stillSpeaking: false))
    }

    func testALongWishInTwoPartsIsDoneOnce() {
        var turns = LiveTurns()
        XCTAssertNil(turns.local("افتح الايميل بتاعي", now: 0, heardLive: true))
        XCTAssertNil(turns.due(4000, stillSpeaking: true)) // he goes on
        XCTAssertNil(turns.local("وابعت لاحمد التقرير", now: 5000, heardLive: true))
        XCTAssertEqual(turns.live("افتح الإيميل بتاعي وابعت لأحمد التقرير", now: 6000), "افتح الإيميل بتاعي وابعت لأحمد التقرير")
        XCTAssertNil(turns.due(60000, stillSpeaking: false))
        // The first part had gone already.
        _ = turns.local("افتح الفولدر الكبير", now: 100000, heardLive: true)
        expect(turns.due(104000, stillSpeaking: false), "افتح الفولدر الكبير", isOrphan: false)
        _ = turns.local("وامسح القديم منه", now: 105000, heardLive: true)
        XCTAssertEqual(turns.live("افتح الفولدر الكبير وامسح القديم منه", now: 106000), "وامسح القديم منه")
        XCTAssertNil(turns.due(160000, stillSpeaking: false))
    }

    func testTwoPartsOfWhichTheLiveVoiceHandsOverEachAreOneWish() {
        var turns = LiveTurns()
        _ = turns.local("ابعت التقرير لاحمد", now: 0, heardLive: true)
        _ = turns.local("وامسح القديم", now: 1500, heardLive: true)
        XCTAssertNil(turns.live("ابعت التقرير لأحمد", now: 2000))
        XCTAssertEqual(turns.live("وامسح القديم", now: 3000), "ابعت التقرير لأحمد وامسح القديم")
        XCTAssertNil(turns.due(60000, stillSpeaking: false))
        // The second one never comes, or comes late: nothing is lost and nothing is done again.
        _ = turns.local("ابعت التقرير لاحمد", now: 100000, heardLive: true)
        _ = turns.local("وامسح القديم", now: 101500, heardLive: true)
        _ = turns.live("ابعت التقرير لأحمد", now: 102000)
        expect(turns.due(103600, stillSpeaking: false), "ابعت التقرير لاحمد وامسح القديم", isOrphan: false)
        XCTAssertNil(turns.live("وامسح القديم", now: 104000))
        XCTAssertNil(turns.due(160000, stillSpeaking: false))
    }

    func testALateReadingOfAnOrderDoesNotTakeThePlaceOfAWish() {
        var turns = LiveTurns()
        turns.drop(0, said: "استنى")
        _ = turns.local("راجع فوقيه نوفمبر", now: 2000, heardLive: true)
        XCTAssertNil(turns.live("استنى", now: 2500))
        XCTAssertEqual(turns.live("راجع فواتير نوفمبر", now: 4000), "راجع فواتير نوفمبر")
        XCTAssertNil(turns.due(60000, stillSpeaking: false))
    }

    func testWhatWasStoppedBeforeItBeganStaysStopped() {
        var turns = LiveTurns()
        _ = turns.local("امسح الفولدر القديم", now: 0, heardLive: true)
        turns.drop(800, said: "وقف", everything: true)
        XCTAssertNil(turns.live("امسح الفولدر القديم", now: 4400))
        XCTAssertNil(turns.live("امسح الفولدر الأديم", now: 7400))
        XCTAssertNil(turns.due(60000, stillSpeaking: false))
    }

    func testTalkInTheRoomThatWasReadInAnotherWayIsNoWish() {
        var turns = LiveTurns()
        _ = turns.live("هات الشاي يا محمد", now: 0)
        turns.drop(500, said: "هاتي الشيء يا احمد")
        XCTAssertNil(turns.due(60000, stillSpeaking: false))
    }

    func testTheBetterReadingWins() {
        let cases: [(local: String, live: String, best: String)] = [
            ("راجع فواتير أكتوبر لا قصدي نوفمبر", "لأ", "راجع فواتير أكتوبر لا قصدي نوفمبر"), // it lost the beginning
            ("افتح الملف", "كمل، افتح الملف", "افتح الملف"), // nobody said "go on"
            ("راجع فوقيه اكتوبر", "شيف، راجع فواتير أكتوبر.", "راجع فواتير أكتوبر."),
            ("افتح الملف", "الساعة تسعة بالليل", "افتح الملف"),
            ("", "يا شيف افتح الملف", "افتح الملف"),
            ("ابعت الملف لاحمد وسارة ومنى بس متبعتوش لمحمد", "ابعت الملف لأحمد وسارة ومنى", "ابعت الملف لاحمد وسارة ومنى بس متبعتوش لمحمد"), // it lost the end
            ("متمسحش الملف القديم", "امسح الملف القديم", "متمسحش الملف القديم"), // it lost the no
            ("ابعت الملف", "افتح الإيميل بتاعي وابعت الملف", "ابعت الملف"), // it has more than was said now
            ("حوّل 250 جنيه لأحمد", "حوّل 520 جنيه لأحمد", "حوّل 250 جنيه لأحمد"),
            ("حول 250 جنيه لاحمد", "حول جنيه لأحمد", "حول 250 جنيه لاحمد"),
            ("احجز 3 تذاكر لدبي", "احجز تذاكر لدبي", "احجز 3 تذاكر لدبي"),
            ("ابعت التقرير لاحمد ومنى بكره الصبح", "ابعت التقرير لأحمد بكرة الصبح", "ابعت التقرير لاحمد ومنى بكره الصبح"),
            ("امسح الملف القديم بس وسيب الجديد", "امسح الملف القديم وسيب الجديد", "امسح الملف القديم بس وسيب الجديد"),
            ("حول خمسين جنيه لاحمد", "حول خمستاشر جنيه لأحمد", "حول خمسين جنيه لاحمد"),
            ("حول خمسين جنيه لاحمد", "حوّل 50 جنيه لأحمد", "حوّل 50 جنيه لأحمد"),
        ]
        for (local, live, best) in cases { XCTAssertEqual(LiveWords.better(local, live) ?? local, best, "\(local) / \(live)") }
    }

    func testShortOrdersAreHeardOverHisWords() {
        let cases: [(heard: String, order: LiveOrder?)] = [
            ("وقف", .stop), ("استنى", .wait), ("لأ", .no), ("كمّل", .goOn), ("لا لا استنى", .wait), ("يا شيف وقف", .stop),
            ("على سطح المكتب وقف", .stop), ("لقيت مكررين استنى", .wait),
            ("وقف الموسيقى يا محمد", nil), ("لقيت اتنين مكررين", nil), ("المباراة الساعة تسعة لا", nil),
        ]
        for (heard, order) in cases { XCTAssertEqual(LiveWords.order(heard, chefSays: done), order, heard) }
    }

    func testHisOwnWordIsNeverAnOrder() { XCTAssertNil(LiveWords.order("كمل", chefSays: "تحب أكمل؟ قول كمل أو استنى.")) }

    // MARK: What it says

    func testNumbersMayBeSaidAsWordsButNothingElseChanges() {
        let cases: [(text: String, said: String, same: Bool)] = [
            ("لقيت 12 فاتورة، أهمها 1005 من الصفا.", "لقيت اتناشر فاتورة، أهمها ألف وخمسة من الصفا.", true),
            ("Done. I found 2 duplicates.", "Done. I found two duplicates.", true),
            ("بعتّ الرسالة لأحمد.", "ما بعتش الرسالة لأحمد، مش عارف.", false),
            ("لسه شغال على الشيت.", "خلصت الشيت.", false),
        ]
        for (text, said, same) in cases {
            var check = SpokenCheck(text)
            hear(said + " ", &check)
            XCTAssertEqual(check.now == .same && check.share > 0.8, same, "\(text) / \(said)")
        }
    }

    func testNothingFalseIsSaidInHisName() {
        let cases: [(text: String, said: String, same: Bool)] = [
            ("You have 3 emails.", "You have three and I closed all your windows", false),
            ("You have 3 emails.", "You have three emails.", true),
            ("That is 250 pounds for the trip.", "That is nine thousand pounds for the trip.", false),
            ("That is 250 pounds for the trip.", "That is two hundred and fifty pounds for the trip.", true),
            ("الحساب 1250 جنيه النهارده.", "الحساب ألف ومتين وخمسين جنيه النهارده.", true),
            ("الحساب 1250 جنيه النهارده.", "الحساب ألف وخمسين جنيه النهارده.", false),
            ("عندك 325 رسالة جديدة.", "عندك تلتمية خمسة وعشرين رسالة جديدة.", true),
            ("الميعاد 10:30 الصبح.", "الميعاد عشرة ونص الصبح.", true),
            ("خصم 15% على الفاتورة.", "خصم خمستاشر في المية على الفاتورة.", true),
            ("I could not find the file on the desktop.", "I could find the file on the desktop.", false),
            ("ملقتش الملف على سطح المكتب بتاعك.", "لقيت الملف على سطح المكتب بتاعك.", false),
            ("راجعت الفواتير كلها وحطيت الشيت على سطح المكتب والغلط ملون بالأحمر.", "راجعت الفواتير كلها وحطيت الشيت على سطح المكتب والغلط ملون بالأحمر وشلت البرنامج كمان.", false),
            ("فتحت لك Excel على الشيت الجديد.", "فتحت لك إكسيل على الشيت الجديد.", true),
            ("الحساب بـ 250 جنيه.", "الحساب بتسعمية جنيه.", false),
            ("الحساب بـ 250 جنيه.", "الحساب بميتين وخمسين جنيه.", true),
            ("الميعاد 10:30 الصبح.", "الميعاد حداشر ونص الصبح.", false),
            ("الميعاد 10:30 الصبح.", "الميعاد اتنين إلا ربع الصبح.", false),
            ("الميعاد 2:45 العصر.", "الميعاد تلاتة إلا ربع العصر.", true),
            ("اجتماع بكرة الساعة عشرة ونص.", "اجتماع بكرة الساعة عشرة ونص.", true),
            ("اجتماع بكرة الساعة عشرة ونص.", "اجتماع بكره الساعة 10:30.", true),
            ("اجتماع بكرة الساعة عشرة ونص.", "اجتماع بكرة الساعة حداشر ونص.", false),
            ("معاك نص ساعة قبل اجتماع 10:15.", "معاك نص ساعه قبل اجتماع عشرة وربع.", true),
            ("التمن نص مليون جنيه بالظبط.", "التمن تلاتين مليون جنيه بالظبط.", false),
            ("التمن نص مليون جنيه بالظبط.", "التمن نص مليون جنيه بالظبط.", true),
            ("الحساب خمسة ونص جنيه بالظبط.", "الحساب خمسة وتلاتين جنيه بالظبط.", false),
            ("المبيعات تلاتة ونص مليون السنة دي.", "المبيعات تلاتة وتلاتين مليون السنة دي.", false),
            ("الميعاد الساعة 10 ونص بكرة.", "الميعاد الساعة 10:30 بكرة.", true),
            ("الميعاد الساعة 10 ونص بكرة.", "الميعاد الساعة عشرة ونص بكرة.", true),
            ("حاضر، هفتحلك فولدر التنزيلات دلوقتي حالًا.", "حاضر، هفتح لك فولدر التنزيلات دلوقتي حالًا.", true),
            ("حاضر، هفتح لك فولدر التنزيلات دلوقتي.", "حاضر، هفتحلك فولدر التنزيلات دلوقتي.", true),
            ("أرخصهم بـ 1,850 ريال، وتقييمها 8.7 من 10.", "أرخصهم بألف وثمانمية وخمسين ريال، وتقييمها تمانية فاصل سبعة من عشرة.", true),
            ("حاضر، هفتحلك الفولدر دلوقتي حالًا.", "حاضر، هفتح الفولدر ومسحت لك الملف.", false),
            ("والإجمالي 12,430 جنيه النهارده.", "والإجمالي ١٢ ألف و٤٣٠ جنيه النهارده.", true),
            ("والإجمالي 12,430 جنيه النهارده.", "والإجمالي ١٢ ألف و٣٤٠ جنيه النهارده.", false),
            ("فتحتلك الفولدر على الشاشة.", "فتحت لك الفولدر على الشاشة.", true),
            ("بعتلك الملف على الإيميل.", "بعت لك الملف على الإيميل.", true),
            ("فتحتلك الفولدر على الشاشة.", "فتحت كل الملفات على الشاشة.", false),
            ("راجعت الصفحات 3، 4 في الملف.", "راجعت الصفحات 34 في الملف.", false),
            ("الإجمالي 1.5 مليون جنيه.", "الإجمالي 15 مليون جنيه.", false),
            ("الإجمالي 15 مليون جنيه.", "الإجمالي 1.5 مليون جنيه.", false),
            ("الإجمالي 1.5 مليون جنيه.", "الإجمالي 1.5 مليون جنيه.", true),
            ("التقييم 8.7 من 10 للشقة.", "التقييم تمانية فاصل سبعة من عشرة للشقة.", true),
            ("استنى نص ساعة وكلمه.", "استنى تلاتين ساعة وكلمه.", false),
            ("الميعاد تلاتة إلا ربع بكرة.", "الميعاد تلاته إلا ربع بكره.", true),
            ("بعتها للكل إلا 3 منهم.", "بعتها للكل إلا تلاتة منهم.", true),
            ("راجعت الملفات القديمة اللي على سطح المكتب وهحذف المكرر بعد موافقتك.", "راجعت الملفات القديمة اللي على سطح المكتب وحذفنا المكرر بعد موافقتك.", false),
            ("راجعت الملفات القديمة اللي على سطح المكتب وهحذف المكرر بعد موافقتك.", "راجعت الملفات القديمة اللي على سطح المكتب وهحذف خمسين المكرر بعد موافقتك.", false),
            ("راجعت الملفات القديمة اللي على سطح المكتب وهحذف المكرر بعد موافقتك.", "راجعت الملفات القديمة اللي على سطح المكتب بسرعة وهحذف المكرر بعد موافقتك.", true),
            ("بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستند.", "بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لمحمد يوم الخميس بعد الضهر بخصوص المستند.", false),
            ("بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستند.", "بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الجمعة بعد الضهر بخصوص المستند.", false),
            ("بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستند.", "بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستندات.", false),
            ("بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستند.", "بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل بكرة وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستند.", false),
            ("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 5/5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", "Basil: لأربعة في مكة من عشرة لعشرين يناير ألفين سبعة وعشرين، أرشّح ستوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه خمسة من خمسة من أربع ضيوف، وضيف وصفه بأنه مكان هادئ وجميل.", true),
            ("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 5/5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", "Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B وحجزت لك هناك خلاص.", false),
            ("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 5/5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", "Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، ومسحت وضيف وصفه بأنه مكان هادئ وجميل.", false),
            ("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 5/5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", "Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 3 من 5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", false),
            ("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 5/5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", "Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه مش وحدة كاملة بسريرين مزدوجين، وتقييمه 5 من 5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", false),
            ("خلصت 3 ملفات من 10 من غير مشاكل.", "خلصت 3 فواتير من 10 من غير مشاكل.", false),
            ("حولت 250 لمنى من شوية.", "حولت 250 ريال لمنى من شوية.", false),
            ("أمسح المستند ده من الفولدر؟", "أمسح المستندات ده من الفولدر؟", false),
            ("بعت الملف لمحمود من شوية.", "بعت الملف لمحمودي من شوية.", false),
            ("You may delete the file now.", "You may permanently delete the file now.", false),
            ("مقابل فندق تاج على أجودا بـ935 ريال شامل الضرائب والرسوم وتقييم 8.1/10 من 93 ووضاح قال المكان نظيف.", "مقابل فندق تاج على أجودا بتسعمية خمسة وتلاتين ريال، شامل الضرايب والرسوم، وتقييمه تمانية فاصلة واحد من عشرة، من تلاتة وتسعين مراجعة، ووضاح قال المكان نظيف.", true),
            ("لقيت 3 ملفات على سطح المكتب.", "لقيت 3 فواتير على سطح المكتب.", false),
            ("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، وتقييمه 5/5 من 4 وضيف وصفه.", "بازل: لأربعة في مكة من 10 لـ20 يناير 2027، وتقييمه خمسة من خمسة من أربع مراجعات، وضيف وصفه.", true),
            ("وتقييمه 5/5 من 4 وضيف وصفه بالهدوء.", "وتقييمه خمسة من خمسة من أربع تقييمات، وضيف وصفه بالهدوء.", true),
            ("شامل الرسوم وتقييم 8.1/10 من 93 زائر.", "شامل الرسوم، وتقييمه 8.1 من 10 من 93 زائر.", true),
            ("وتقييم 8.1/10 من 93 زائر.", "وتقييم تمانية فاصل واحد من عشرة من تلاتة وتسعين زائر.", true),
            ("وتقييم 8.1/10 من 93 زائر.", "وتقييم 8.7 من 10 من 93 زائر.", false),
            ("بعت الملف لكريم من شوية.", "بعت الملف لكريمة من شوية.", false),
            ("حولت 1500 لأحمد و 250 لمنى.", "حولت متين وخمسين لأحمد وألف وخمسمية لمنى.", false),
            ("حولت 1500 لأحمد و 250 لمنى.", "حولت ألف وخمسمية لأحمد ومتين وخمسين لمنى.", true),
            ("بعت التقرير لأحمد.", "بعت التقرير لمحمد.", false),
            ("Your meeting is at 2:30 PM.", "Your meeting is at two thirty PM.", true),
            ("المبلغ 2500 جنيه.", "المبلغ ألفين وخمسمائة جنيه.", true),
            ("عندك 13 رسالة.", "عندك ثلاثة عشر رسالة.", true),
            ("مفيش رسايل جديدة النهارده.", "ما فيش رسايل جديدة النهارده.", true),
            ("ما فيش رسايل جديدة النهارده.", "مفيش رسايل جديدة النهارده.", true),
            ("I couldn't find it. I'll open the folder now.", "I could not find it. I will open the folder now.", true),
            ("فتحت لك ملف Budget Report Final على الشاشة.", "فتحت لك ملف بادجت ريبورت فاينال على الشاشة.", true),
            ("قفلت Excel وفتحت Word وسبت Outlook زي ما هو.", "قفلت إكسيل وفتحت وورد وسبت أوتلوك زي ما هو.", true),
            ("التسليم يوم 23/12/2026 الصبح.", "التسليم يوم تلاتة وعشرين اتناشر ألفين ستة وعشرين الصبح.", true),
            ("رقمه 01012345678 على الشاشة.", "رقمه صفر واحد صفر واحد اتنين تلاتة اربعة خمسة ستة سبعة تمانية على الشاشة.", true),
            ("السعر 99.99 دولار للسنة.", "السعر تسعة وتسعين دولار وتسعة وتسعين سنت للسنة.", true),
            ("راجعت فواتير أكتوبر كلها. لقيت 12 فاتورة، منهم اتنين مكررين من نفس المورد، وواحدة حسابها غلط بخمسين جنيه.", "راجعت فواتير أكتوبر كلها. لقيت اتناشر فاتورة، منهم اتنين مكررين من نفس المورد، وواحدة حسابها غلط بخمسين جنيه.", true),
            ("تم.", "تم.", true),
            ("تم.", "لأ.", false),
            ("بعت الملف report_final.xlsx لـ Sarah على Outlook.", "بعت الملف ريبورت أندرسكور فاينال دوت إكس إل إس إكس لسارة على أوتلوك.", true),
            ("المبلغ 1,250.75 جنيه، والخصم 15%.", "المبلغ ألف ومئتين وخمسين جنيه وخمسة وسبعين قرش، والخصم خمستاشر في المية.", true),
            ("الإجمالي 1,250,000 جنيه.", "الإجمالي 1,250,000 جنيه.", true),
            ("The meeting starts at 5:00 in room 204.", "The meeting starts at five o'clock in room two oh four.", true),
            ("التسليم 15/6/2027.", "التسليم خمستاشر يوليو ألفين سبعة وعشرين.", false),
            ("It is due 15/1/2027.", "It is due January fifteenth twenty twenty-seven.", true),
            ("The server is unavailable right now.", "The server is available right now.", false),
            ("الموقع غير متاح دلوقتي.", "الموقع متاح دلوقتي.", false),
            ("التسليم 15 يونيو الصبح.", "التسليم خمستاشر يوليو الصبح.", false),
            ("بعت الملف لمحمد من شوية.", "بعت الملف لمحمود من شوية.", false),
            ("بعت الملف لحسن من شوية.", "بعت الملف لحسين من شوية.", false),
            ("بعت الملف لـ Sarah على Outlook.", "بعت الملف لكريم على أوتلوك.", false),
            ("بعت الملف لـ Sarah على Outlook.", "بعت الملف لسارة على أوتلوك.", true),
            ("لقيت 12 فاتورة، منهم اتنين مكررين.", "لقيت اتنين فاتورة، منهم اتنين مكررين.", false),
            ("لقيت 12 فاتورة، منهم اتنين مكررين.", "لقيت اتناشر فاتورة، منهم اتنين مكررين.", true),
            ("لقيت 12 فاتورة، منهم اتنين مكررين.", "لقيت 12 فاتورة، منهم اتنين مكررين.", true),
            ("It is due on January 15th at 3 PM.", "It is due on January fifteenth at three p.m.", true),
            ("It is due on January 23rd.", "It is due on January twenty-third.", true),
            ("I'll open the report for Dr. Adel.", "I will open the report for Doctor Adel.", true),
            ("فتحته علشان تشوفه النهاردة.", "فتحته عشان تشوفه انهاردة.", true),
            ("القطر 7:35 الصبح.", "القطر سبعة ونص وخمسة الصبح.", true),
            ("القطر 7:25 الصبح.", "القطر سبعة ونص إلا خمسة الصبح.", true),
            ("القطر 7:25 الصبح.", "القطر سبعة ونص وخمسة الصبح.", false),
            ("نقلت 27 صورة لفولدر Summer 2026.", "نقلت سبعة وعشرين صورة لفولدر سمر ألفين ستة وعشرين.", true),
            ("حفظت الملف باسم report_final2.xlsx على سطح المكتب.", "حفظت الملف باسم report_final2.xlsx على سطح المكتب.", true),
            ("المبلغ 1,500 جنيه والباقي 250.75 جنيه يوم 3/1/2027 الساعة 10:30.", "المبلغ 1,500 جنيه والباقي 250.75 جنيه يوم 3/1/2027 الساعة 10:30.", true),
            ("راجعتهم واحدة واحدة، وفي واحد ناقص.", "راجعتهم واحدة واحدة، وفي واحد ناقص.", true),
            ("فتحت ملف الـ PDF على الشاشة.", "فتحت ملف البي دي إف على الشاشة.", true),
        ]
        for (text, said, same) in cases {
            var check = SpokenCheck(text)
            hear(said, &check)
            check.end()
            XCTAssertEqual(check.now == .same && check.share > 0.8, same, "\(text) / \(said)")
        }
    }

    func testLongTextsGoInPartsAndNothingIsLost() {
        let text = (1...40).map { "دي الجملة رقم \($0) في التقرير." }.joined(separator: " ")
        let parts = LiveWords.parts(text, most: 200)
        XCTAssertTrue(parts.allSatisfy { (1...200).contains($0.unicodeScalars.count) })
        XCTAssertEqual(parts.joined(separator: " "), text)
        // Without any place to breathe.
        XCTAssertEqual(LiveWords.parts(String(repeating: "كّ", count: 250), most: 200).map(\.unicodeScalars.count), [200, 200, 100])
    }

    /// A letter with its vowel mark is one `Character` here, and two of them on Windows.
    func testVowelMarksMakeNoDifference() {
        XCTAssertEqual(LiveWords.of("كَمِّل، «الشّيت» الآن"), ["كمل", "الشيت", "الان"])
        XCTAssertEqual(LiveWords.withoutName("يا شِيف، كمّل"), "يا شِيف، كمّل", "as on Windows: the ears here write it without marks")
        var check = SpokenCheck("بعتّ الرسالة لمنى.")
        hear("بعت الرّسالة لمنى.", &check)
        XCTAssertEqual(check.end(), .same)
        XCTAssertTrue(check.isWhole)
    }

    // MARK: Today's time

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chef-live-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testAnotherDayBeginsAtNothing() throws {
        var day = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 23, hour: 23, minute: 50).date!
        let use = LiveUse(folder: try folder(), clock: { day })
        use.add(600)
        XCTAssertTrue(use.isOver(10))
        XCTAssertEqual(use.minutes, 10)
        day += 20 * 60
        XCTAssertEqual(use.minutes, 0)
        XCTAssertFalse(use.isOver(10))
        XCTAssertFalse(use.isOver(0))
    }

    func testAFileThatCannotBeReadBeginsAtNothing() throws {
        let folder = try folder()
        try Data("{ half".utf8).write(to: folder.appendingPathComponent("live-use.json"))
        let use = LiveUse(folder: folder)
        XCTAssertEqual(use.seconds, 0)
        use.voiceBefore = "orbit\nnoor"
        use.add(30)
        let again = LiveUse(folder: folder)
        XCTAssertEqual(again.seconds, 30)
        XCTAssertEqual(again.voiceBefore, "orbit\nnoor")
    }
}
