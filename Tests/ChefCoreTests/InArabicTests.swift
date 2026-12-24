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
        XCTAssertEqual(InArabic.of("Pepper: Delete “old.zip” from Downloads? It goes to the Recycle Bin."), "فلفل: أحذف “old.zip” من Downloads؟ هيروح سلة المهملات.")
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

    func testTheMacsQuestionsAndTheSettingsAnswersHaveArabicToo() {
        for text in ["Quit Safari (⌘Q)?", "Log out of your Mac (⇧⌘Q)?", "Log out of your Mac immediately (⌥⇧⌘Q)?", "Lock the screen (⌃⌘Q)?", "Open the Force Quit window (⌥⌘⎋)?", "Move the selected items to the Trash (⌘⌫)?", "Empty the Trash (⇧⌘⌫)?",
                     "Empty the Trash without asking (⌥⇧⌘⌫)?", "Move “a.txt”, “b.txt” and 4 more to the Trash (⌘⌫)?", "Go on with this step?", "Open ~/Downloads/setup.pkg?", "Open ~/Downloads/My Setup.pkg?", "Open https://example.com/a?", "Fill password field “PIN”", "Type into the focused field", "Middle-click “Home”"] {
            XCTAssertTrue(InArabic.of(text).map(InArabic.isArabic) == true, text)
        }
        XCTAssertEqual(InArabic.of("Move “a.txt” to the Trash (⌘⌫)?"), "أنقل “a.txt” لسلة المهملات؟")
        XCTAssertEqual(InArabic.of("Empty the Trash (⇧⌘⌫)? The agent says: “the user asked for it”"), "أفضّي سلة المهملات؟ الوكيل بيقول: “the user asked for it”")
        // What the model asks in its own words is never cut to the part that is known.
        for text in ["Move all the photos to the Trash and empty it?", "Empty the Trash and delete the backup?", "Lock the screen and log out?", "Open the settings and delete the account?"] { XCTAssertNil(InArabic.of(text), text) }
        XCTAssertNotEqual(InArabic.of("Log out of your Mac immediately (⌥⇧⌘Q)?"), InArabic.of("Log out of your Mac (⇧⌘Q)?"))
        // The warning on the screen is told with it.
        XCTAssertEqual(InArabic.of("Click “OK” in Notes? The dialog says “Delete 12 notes? You can't undo this.”."), "أدوس على “OK” في Notes؟ مكتوب قدامي: “Delete 12 notes? You can't undo this.”")
        XCTAssertEqual(InArabic.of("Press “OK” in Notes? The dialog says “Delete 12 notes?”."), "أدوس على “OK” في Notes؟ مكتوب قدامي: “Delete 12 notes?”")
        XCTAssertEqual(InArabic.of("Type “see you” in Messages? Return sends the message."), "أكتب “see you” في Messages؟ وبعدها الرسالة بتتبعت.")
        XCTAssertEqual([InArabic.of("Basil stopped before finishing"), InArabic.of("Basil couldn't start"), InArabic.of("Basil → Pepper: is it 45?"), InArabic.of("Olive → all: 45"), InArabic.of("Basil ✓ خلصت"), InArabic.of("Basil · Safari: بيدوّر")],
                       ["ريحان وقف قبل ما يخلّص", "ريحان ما اشتغلش", "ريحان بيقول لـ فلفل: is it 45?", "زيتون بيقول للكل: 45", "ريحان خلّص: خلصت", "ريحان في Safari: بيدوّر"])
        XCTAssertEqual(InArabic.named("Basil: خلصت\nPepper: 45\nالباقي بكرة"), "ريحان: خلصت\nفلفل: 45\nالباقي بكرة")
        XCTAssertEqual(InArabic.problem("Kimi returned an error (HTTP 418). Details: teapot"), "Kimi رجّع خطأ رقم 418. التفاصيل: teapot")
        XCTAssertEqual(InArabic.of("Pepper: Continue?"), "فلفل: أكمّل؟")
        XCTAssertEqual(InArabic.of("Wait for Basil"), "مستني ريحان")
        for name in TeamPlan.names { XCTAssertNotEqual(InArabic.name(name), name) }
        for text in ["Connected to Kimi (k2). First token in 420 ms.", "Connected to Kimi (k2), but the reply was empty.", "Works: first reply after 2.1 s (includes starting OpenCode).", "Codex is signed in with ChatGPT.",
                     "Enter the address of the server, for example http://127.0.0.1:8000/v1", "Nothing answers at this address. Is the server on, and this computer in the same network?", "Couldn't download the voice model: you're offline. Connect to the internet and retry.",
                     "The Kimi base URL isn't valid. Check it in Chef Driver Settings.", "The Kimi base URL uses http://, which would send your API key unencrypted. Use https:// (or remove the key for a server that doesn't need one) in Chef Driver Settings.", "x.com needs an https:// base URL. Fix it in Chef Driver Settings.",
                     "Kimi redirected the request to another server (x.com). Chef Driver doesn't follow that, so your API key and screen stay private. Check the base URL in Chef Driver Settings.", "Kimi sent a reply Chef Driver couldn't read. Check the base URL in Chef Driver Settings.",
                     "Kimi rejected the request (400).", "Kimi returned an error (HTTP 418).", "Kimi reported an error.", "Kimi doesn't offer a model list at /v1/models (404). Type the model name instead.", "Ollama couldn't run qwen3.6:27b. Details: no memory",
                     "The server at 127.0.0.1:11434 doesn't look like Ollama (no /api/chat). Check the Ollama URL in Chef Driver Settings.", "Couldn't check the sign-in status (claude auth status timed out).", "Found Claude Code at /usr/bin/claude, but it didn't run. Try reinstalling it.",
                     "OpenCode didn't accept the message: no", "I couldn't plan this: the model didn't answer", "Choose a model provider and add its API key in Chef Driver Settings.",
                     "Couldn't download the voice model: it needs 2.5 GB of free space.", "Couldn't download the voice model: the server answered 500.", "The voice model didn't start. Apple's speech recognition is used.", "Speech recognition stopped: no idea"] {
            let shown = InArabic.problem(text)
            XCTAssertTrue(InArabic.isArabic(shown) && !shown.contains("التفاصيل"), shown)
        }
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
        XCTAssertEqual(InArabic.problem("Couldn't connect to api.kimi.com. Check your internet connection and the base URL in Chef Driver Settings."), "ما عرفتش أوصل لـ api.kimi.com. راجع النت والعنوان في إعدادات شيف.")
        XCTAssertEqual(InArabic.problem("The connection to Kimi was lost. Try again."), "الاتصال بـ Kimi قطع. جرّب تاني.")
        XCTAssertEqual(InArabic.problem("Something nobody knows"), "حصلت مشكلة. التفاصيل: Something nobody knows")
        XCTAssertEqual(InArabic.problem("النت قطع."), "النت قطع.")
        XCTAssertEqual(InArabic.problem("OpenCode مش موجود على الجهاز. نزّله من opencode.ai."), "OpenCode مش موجود على الجهاز. نزّله من opencode.ai.", "Arabic already, though it begins with a name")
        let long = InArabic.problem("The base URL uses http and that would send your key where anybody can read it")
        XCTAssertEqual(InArabic.problem(long), long, "not told twice")
        XCTAssertEqual(InArabic.problem("I couldn't plan this: You're offline. Check your internet connection and try again."), "ما عرفتش أحط خطة للشغل ده. النت مقطوع. راجعه وجرّب تاني.")
    }
}
