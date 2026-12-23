import XCTest
@testable import ChefCore

final class InArabicTests: XCTestCase {
    func testWhatHeDoesReadsInArabicWithTheNamesAsTheyAre() {
        for (english, arabic) in [
            ("Click “Save”", "بدوس على “Save”"), ("Click #12 “Send”", "بدوس على “Send”"), ("Click #12", "بدوس على الشاشة"), ("Click 640,400", "بدوس على الشاشة"), ("Set #31 to “Sam”", "بكتب “Sam”"), ("Scroll down 5", "بنزل في الصفحة"), ("Set “Name” to “Sam”", "بكتب “Sam” في “Name”"), ("Open Microsoft Edge", "بفتح Microsoft Edge"),
            ("Read “costs.xlsx” in Excel", "بقرا “costs.xlsx” في الإكسيل"), ("Read “plan.docx”", "بقرا “plan.docx”"), ("Copy “a.txt” to “March”", "بنسخ “a.txt” في “March”"),
            (DirectJob.trash("C:/x/old.txt").shortDescription, "بحذف “old.txt”"), (Action.wait(milliseconds: 500).shortDescription, "مستني لحظة"),
        ] { XCTAssertEqual(InArabic.of(english), arabic, english) }
    }

    func testHisQuestionsSayTheSameThing() {
        XCTAssertEqual(InArabic.of("Delete “old.zip” from Downloads? It goes to the Recycle Bin."), "أحذف “old.zip” من Downloads؟ هيروح سلة المهملات.")
        XCTAssertEqual(InArabic.of("Type into a password field?"), "أكتب في خانة باسورد؟")
        XCTAssertEqual(InArabic.of("Type into a field that may be a password field?"), "مش قادر أقرا الخانة دي، ممكن تكون باسورد. أكتب فيها؟")
        XCTAssertEqual(InArabic.of("Click “Pay” in Edge?"), "أدوس على “Pay” في Edge؟")
        XCTAssertEqual(InArabic.of("Press Return in WhatsApp? It sends the message."), "أبعت الرسالة في WhatsApp؟")
        XCTAssertEqual(InArabic.of("Pepper: Delete “old.zip” from Downloads? It goes to the Recycle Bin."), "Pepper: أحذف “old.zip” من Downloads؟ هيروح سلة المهملات.")
    }

    /// A question he doesn't know stays whole: nothing of it may get lost.
    func testWhatIsNotKnownHasNoArabic() {
        XCTAssertEqual(InArabic.of("Click “What now?”"), "بدوس على “What now?”")
        for text in ["Click something else in Edge?", "Send the email to Sam?", "Pay 45 EUR to Bolt?", "أبعت الرسالة؟", ""] { XCTAssertNil(InArabic.of(text), text) }
    }

    /// The same lines as in windows/ChefDriver.Tests/SidesTests.cs.
    func testTheWholeTextDecidesItsSideNotTheFirstWord() {
        for text in ["Excel اتفتح والملف جاهز", "Microsoft Excel و Google Drive مفتوحين", "report.xlsx اتحفظ على الـ Desktop", "WhatsApp: بعت الرسالة", "خلصت", "فتحت Microsoft Excel Quarterly Report", "«Save» بدوس على الزرار", "OK تمام", "Basil: هات الفواتير من الإيميل", "“شقق المدينة”", "1. افتح Excel"] {
            XCTAssertTrue(InArabic.isArabic(text), text)
        }
        for text in ["Saved as شقق المدينة on the Desktop", "Send the summary to أحمد?", "Open the file “شقق المدينة.xlsx”", "Done", "", "12:30", "شقق المدينة is saved now on the desktop"] { XCTAssertFalse(InArabic.isArabic(text), text) }
    }

    func testOneForeignWordDoesNotChangeTheLanguageHeSpeaks() {
        XCTAssertEqual(InArabic.speaks("افتح Excel", before: nil), true)
        XCTAssertEqual(InArabic.speaks("افتح Excel", before: false), true)
        XCTAssertEqual(InArabic.speaks("OK", before: true), true)
        XCTAssertEqual(InArabic.speaks("Google Drive", before: true), true)
        XCTAssertEqual(InArabic.speaks("open my calendar please", before: true), false)
        XCTAssertEqual(InArabic.speaks("OK", before: nil), false)
        XCTAssertNil(InArabic.speaks("123", before: nil))
    }

    func testEveryLineReadsFromItsOwnSideAndNamesStayWhole() {
        XCTAssertEqual(InArabic.sided("Excel اتفتح\nخلصت"), "\u{200F}Excel اتفتح\n\u{200F}خلصت")
        XCTAssertEqual(InArabic.sided("Done"), "Done")
        XCTAssertEqual(InArabic.sided("Saved as شقق المدينة on the Desktop"), "\u{200E}Saved as شقق المدينة on the Desktop")
        XCTAssertEqual(InArabic.sided("12:30", otherwise: true), "\u{200F}12:30")
        func inside(_ text: String) -> String { String(InArabic.sided(text).dropFirst()).replacingOccurrences(of: "\u{200E}", with: "|").replacingOccurrences(of: "\u{200F}", with: "<") }
        XCTAssertEqual(inside("شغّلت C++ خلاص"), "شغّلت |C++| خلاص")
        XCTAssertEqual(inside("@Basil  هات الملف"), "|@Basil|  هات الملف")
        XCTAssertEqual(inside("الملف في /Users/abdul/ جاهز"), "الملف في |/Users/abdul/| جاهز")
        XCTAssertEqual(inside("فتحت report (final) دلوقتي"), "فتحت |report (final)| دلوقتي")
        XCTAssertEqual(inside("خلصت (Excel) كله"), "خلصت |(Excel)| كله")
        XCTAssertEqual(inside("الملف على الـ Desktop. Microsoft Edge مفتوح"), "الملف على الـ Desktop.< Microsoft Edge مفتوح")
        XCTAssertEqual(inside("فتحت Excel، Word، Outlook"), "فتحت Excel،< Word،< Outlook")
        for text in ["بدوس على “Send”", "فتحت Excel.", "Excel  ·  خلصت", "الوقت 12:30 والملف report.xlsx جاهز", "فتحت Excel، وبعدها Word"] { XCTAssertEqual(inside(text), text) }
        XCTAssertEqual(InArabic.sided("شغّلت C++ خلاص", whole: false), "شغّلت C++ خلاص")
        for clean in ["/Users/abdul/شقق المدينة/a.xlsx", "/Users/abdul/شقق-المدينة.xlsx", "https://airbnb.com/rooms/1", "خلصت الملف"] { XCTAssertEqual(InArabic.sided("اتفضل الملف:\n" + clean, whole: false), "اتفضل الملف:\n" + clean, "copied as it is") }
        XCTAssertEqual(InArabic.sided("Excel اتفتح", whole: false), "\u{200F}Excel اتفتح")
        XCTAssertEqual(InArabic.sided("https://airbnb.com/rooms/1 ده لينك الشقة", whole: false), "\u{200F}https://airbnb.com/rooms/1 ده لينك الشقة")
        XCTAssertEqual(InArabic.sided("على Desktop. Edge مفتوح", whole: false), "على Desktop.\u{200F} Edge مفتوح")
    }

    func testWhatHeSaysOfHimselfAndWhatWentWrongIsInArabic() {
        for text in ["Okay, I stopped there.", "I stopped: commands kept failing. The last one, “click #4”, failed: no such element", "I stopped: the same steps kept repeating without changing anything.", "I don't keep passwords, codes or card numbers.",
                     "I couldn't turn Claude's reply into commands, so I stopped.", "I paused after 40 steps. Say \"keep going\" to continue.", "The AI model lost track of the real screen, so I stopped. Please check what was done, or try a smarter model.", "I'm not certain the last step worked."] {
            XCTAssertTrue(InArabic.of(text).map(InArabic.isArabic) == true, text)
        }
        for text in ["Claude Code stopped unexpectedly. zsh: killed", "You're offline. Check your internet connection and try again.", "OpenAI rejected the API key (invalid api key). Check it in Chef Driver Settings.", "Couldn't connect to api.kimi.com. Check your internet connection and the base URL in Chef Driver Settings.",
                     "Kimi is rate limiting requests (429). Wait a moment, then try again.", "Something nobody knows", "Couldn't do a thing nobody knows"] {
            let shown = InArabic.problem(text)
            XCTAssertTrue(InArabic.isArabic(shown), text)
            XCTAssertFalse(shown.contains("بجرّب طريقة تانية") || shown.contains("$"), shown)
        }
        XCTAssertEqual(InArabic.problem("Couldn't connect to api.kimi.com. Check your internet connection and the base URL in Chef Driver Settings."), "ما عرفتش أوصل لـ api.kimi.com. راجع النت والعنوان في إعدادات Chef.")
        XCTAssertEqual(InArabic.problem("The connection to Kimi was lost. Try again."), "الاتصال بـ Kimi قطع. جرّب تاني.")
        XCTAssertEqual(InArabic.problem("Something nobody knows"), "حصلت مشكلة. التفاصيل: Something nobody knows")
        XCTAssertEqual(InArabic.problem("النت قطع."), "النت قطع.")
        let long = InArabic.problem("The base URL uses http and that would send your key where anybody can read it")
        XCTAssertEqual(InArabic.problem(long), long, "not told twice")
        XCTAssertEqual(InArabic.problem("I couldn't plan this: You're offline. Check your internet connection and try again."), "ما عرفتش أحط خطة للشغل ده. النت مقطوع. راجعه وجرّب تاني.")
    }
}
