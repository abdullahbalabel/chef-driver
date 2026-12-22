@testable import ChefCore
import XCTest

/// A date must never turn into another one on its way into a sheet.
final class SheetDatesTests: XCTestCase {
    private func clean(_ text: String) throws -> String { try SheetDates.clean(text) }

    func testClearDatesGoInAsYearMonthDay() throws {
        for (said, date) in ["2026-10-05": "2026-10-05", "2026/10/5": "2026-10-05", "23/10/2026": "2026-10-23", "10/23/2026": "2026-10-23", "05/05/2026": "2026-05-05", "23.10.2026": "2026-10-23",
                             "٢٣/١٠/٢٠٢٦": "2026-10-23", "5 October 2026": "2026-10-05", "Oct 5, 2026": "2026-10-05", "٥ أكتوبر ٢٠٢٦": "2026-10-05", "2026-10-05 9:30": "2026-10-05 09:30"] {
            XCTAssertEqual(try clean(said), date, said)
        }
    }

    func testTheOtherDatesOfTheColumnShowWhichIsTheDay() throws {
        let days = try SheetDates.clear("INV-1\t05/10/2026\t10\nINV-2\t23/10/2026\t20\nINV-3\t03/10/2026\t30", name: { "R\($0)C\($1)" }, there: { _ in nil })
        XCTAssertEqual(days.text, "INV-1\t2026-10-05\t10\nINV-2\t2026-10-23\t20\nINV-3\t2026-10-03\t30")
        XCTAssertTrue(days.notes.first?.hasPrefix("R0C1 and R2C1 read as day/month, as another date in this column shows: 05/10/2026 is 5 October 2026") == true, "and it is said, not done silently: \(days.notes)")
        XCTAssertEqual(try clean("10/05/2026\n10/23/2026"), "2026-10-05\n2026-10-23")
        XCTAssertEqual(try clean("5.10.2026\n23.10.2026"), "2026-10-05\n2026-10-23")
    }

    func testNothingIsGuessed() {
        for unclear in ["05/10/2026", "Date\n05/10/2026\n03/10/2026", "05/10/2026\t23/10/2026", "05/10/2026\n23/10/2026\n10/23/2026", "05/10/26", "23/10/26", "5-10-2026 14:30", "\u{200F}05/10/2026", "05/10/2026 2:30 PM"] {
            XCTAssertThrowsError(try clean(unclear), unclear) { XCTAssertTrue($0.localizedDescription.contains("nothing was written"), "\($0)") }
        }
    }

    func testWhatIsNoDateStays() throws {
        for text in ["1/2", "12.5", "007", "10-12", "99/99/2026", "31/02/2026", "5.10.26", "1.2.2026", "'05/10/2026", "'5 October 2026", "=DATE(2026,10,5)", "أكتوبر 2026", "INV-05-10-2026", "+966 50 123 4567", "", "a\tb\n\nc"] { XCTAssertEqual(try clean(text), text) }
        XCTAssertEqual(try clean("a\r\nb"), "a\nb")
    }

    func testWhatIsASheet() {
        XCTAssertTrue(SheetDates.isSheet(app: "com.microsoft.Excel", opened: nil))
        XCTAssertTrue(SheetDates.isSheet(app: "win.notes", opened: "Microsoft Excel"))
        XCTAssertFalse(SheetDates.isSheet(app: "win.excel", opened: "Notepad"))
        XCTAssertFalse(SheetDates.isSheet(app: "win.notes", opened: nil))
    }
}
