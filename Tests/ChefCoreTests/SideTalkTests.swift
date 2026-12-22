@testable import ChefCore
import XCTest

final class SideTalkTests: XCTestCase {
    func testWordsThatCantChangeATask() {
        for text in ["وصلت لفين؟", "وصلت الفين.", "الساعة كام دلوقتي؟", "لا لا، استنى أنا", "لا لا، استنى، كمل،", "تمام، ماشي", "بتعمل إيه دلوقتي", "فاضل قد إيه؟", "خلصت ولا لسه؟", "How far are you?", "what time is it", "ok thanks", "وصلت لفين؟; تمام"] {
            XCTAssertTrue(SideTalk.isAside(text), text)
        }
        for text in ["خليهم أقل من 3000", "حط الفواتير اللي بالدولار في صفحة لوحدها", "make it March", "ورتبهم من الأغلى للأرخص", "بالإنجليزي", "ساكم دلوات", "خلي الساعة 5", "وصلت لفين؟; بالإنجليزي", "stop the music at 5", "الساعة 5"] {
            XCTAssertFalse(SideTalk.isAside(text), text)
        }
    }

    func testLettingATaskGo() {
        for text in ["خلاص سيبك منها", "خلصت سيبك منها", "سيبها", "مش عايزها خلاص", "forget it", "وقف", "leave it for now, I don't want it"] { XCTAssertTrue(SideTalk.dropsTask(text), text) }
        for text in ["وصلت لفين؟", "ساكم دلوات", "لا لا، استنى أنا", "سيب العنوان زي ما هو", "خليهم أقل من 3000", "make it March"] { XCTAssertFalse(SideTalk.dropsTask(text), text) }
    }

    func testAnswer() {
        XCTAssertEqual(SideTalk.answer(in: "aside \"لسه في الأولى\""), "لسه في الأولى")
        XCTAssertEqual(SideTalk.answer(in: "Aside: “Half way.”"), "Half way.")
        XCTAssertNil(SideTalk.answer(in: "Aside from that, it is done."))
        XCTAssertNil(SideTalk.answer(in: "aside"))
    }
}
