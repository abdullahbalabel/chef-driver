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
}
