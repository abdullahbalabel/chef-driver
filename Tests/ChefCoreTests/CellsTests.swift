@testable import ChefCore
import XCTest

final class CellsTests: XCTestCase {
    private func dates(_ rows: [[String]], there: [String] = []) throws -> (cells: [[String]], notes: [String]) {
        let found = try CellDates.find(in: rows, name: { CellPlace($0 + 1, $1 + 1).name }, there: { _ in there })
        return (found.cells.map { $0.map { $0.map { String(format: "%04d-%02d-%02d", $0.year, $0.month, $0.day) + ($0.hasTime ? String(format: " %02d:%02d", $0.hour, $0.minute) : "") } ?? "" } }, found.notes)
    }

    func testADateIsNeverTurnedAround() throws {
        let (cells, notes) = try dates([["رقم", "التاريخ"], ["1", "05/10/2026"], ["2", "13/10/2026"], ["3", "2026-10-06"], ["4", "2026/10/07"], ["5", "\u{200F}٠٨/١٠/٢٠٢٦"], ["6", "09-10-2026 2:30 PM"], ["7", "10 Oct 2026"], ["8", "October 11, 2026"]])
        XCTAssertEqual(cells.map { $0[1] }, ["", "2026-10-05", "2026-10-13", "2026-10-06", "2026-10-07", "2026-10-08", "2026-10-09 14:30", "2026-10-10", "2026-10-11"])
        XCTAssertEqual(notes, ["B2 and 2 more below it read as day/month, as another date in this column shows: 05/10/2026 is 5 October 2026. Only if that is wrong, write it again as yyyy-MM-dd"])
    }

    func testTheColumnShowsTheOrder() {
        XCTAssertEqual(try dates([["10/05/2026"], ["10/25/2026"]]).cells, [["2026-10-05"], ["2026-10-25"]])
        XCTAssertTrue(try dates([["10/05/2026"], ["10/25/2026"]]).notes[0].contains("month/day"))
        XCTAssertEqual(try dates([["11/06/2026"]], there: ["10/25/2026"]).cells, [["2026-11-06"]])
    }

    func testNothingIsGuessed() throws {
        XCTAssertThrowsError(try dates([["05/10/2026"], ["06/10/2026"]])) { XCTAssertTrue("\($0.localizedDescription)".hasPrefix("“05/10/2026” (A1) can be read as 5 October 2026 or as 10 May 2026, so nothing was written"), "\($0)") }
        XCTAssertThrowsError(try dates([["25/10/2026"], ["10/26/2026"], ["05/10/2026"]])) { XCTAssertTrue($0.localizedDescription.contains("(A3)"), "\($0)") }
        XCTAssertThrowsError(try dates([["05/10/2026"]], there: ["25/10/2026", "10/26/2026"]))
        XCTAssertThrowsError(try dates([["05/10/26"]]))
        // Left to whoever can see the sheet.
        let open = try CellDates.find(in: [["05/10/2026"], ["2026-10-06"]], name: { _, _ in "" }, there: { _ in nil })
        XCTAssertNil(open.cells[0][0])
        XCTAssertEqual(open.cells[1][0]?.iso, "2026-10-06")
        XCTAssertTrue(try dates([["31/02/2026"]]).notes[0].contains("is not a date"))
        XCTAssertEqual(try dates([["05/10/1447"]]).notes, [])
    }

    func testDaysAreCountedAsExcelDoes() {
        XCTAssertEqual(CellDate(year: 2026, month: 10, day: 5)?.serial, 46300)
        XCTAssertEqual(CellDate(year: 2000, month: 2, day: 29)?.serial, 36585)
        XCTAssertEqual(CellDate(year: 1901, month: 1, day: 1)?.serial, 367)
        XCTAssertEqual(CellDate(year: 2026, month: 10, day: 5, hour: 12, hasTime: true)?.serial, 46300.5)
        XCTAssertNil(CellDate(year: 2100, month: 2, day: 29))
    }

    func testCodesStayAndNumbersAndFormulasDoToo() {
        for text in ["12.5", "-3", "=A1", "فاتورة 05/10/2026", "INV-05-10-2026", "10%", "'05/10/2026", ""] { XCTAssertEqual(Cells.typed(text), text) }
        for text in ["007", "1234567890123456", "+966 5", "3-4", "1/2", "12E5", "Oct 26", "MAR1", "1.2.2026", "-x", "@a", "05/10/1447", "'quoted"] { XCTAssertEqual(Cells.typed(text), "'" + text) }
        XCTAssertTrue(CellDates.shows(format: "dd/mm/yyyy") && !CellDates.shows(format: "#,##0 \"days\"") && !CellDates.shows(format: "[Red]0.00") && !CellDates.shows(format: "General"))
    }

    func testPlaces() throws {
        XCTAssertEqual(CellPlace("$AB$28"), CellPlace(28, 28))
        XCTAssertNil(CellPlace("ABCD1"))
        XCTAssertEqual(CellPlace(3, 703).name, "AAA3")
        let area = try CellArea("'ملخص ''1'!B2:D9")
        XCTAssertEqual([area.sheet, area.from.name, area.to?.name], ["ملخص '1", "B2", "D9"])
        XCTAssertThrowsError(try CellArea("Sheet1!banana"))
        XCTAssertEqual(Cells.table([CellPlace(2, 2): "a", CellPlace(3, 3): "b"]), "columns from B, each line starts with its row number\n2\ta\n3\t\tb\n")
        XCTAssertTrue(CellArea.mayBeNamed("ملخص") && !CellArea.mayBeNamed("a/b") && !CellArea.mayBeNamed(String(repeating: "x", count: 32)))
    }

    func testOwnCells() {
        var own = OwnCells()
        let sum = CellPlace(5, 2), value = CellPlace(4, 2)
        own.wrote([sum: "=SUM(B3:B4)", value: "0.1"], file: "/a/B.xlsx", sheet: "One")
        XCTAssertEqual(own.ofOthers([sum: "=SUM(B3:B4)", value: "0.10000000000000001"], file: "/A/b.xlsx", sheet: "one"), 0)
        XCTAssertEqual(own.ofOthers([sum: "=SUM(B3:B9)", value: "0.2", CellPlace(1, 1): "x", CellPlace(1, 2): ""], file: "/a/b.xlsx", sheet: "One"), 3)
        XCTAssertEqual(own.ofOthers([value: "0.1"], file: "/a/b.xlsx", sheet: "Two"), 1)
        own.taskStarted()
        XCTAssertEqual(own.ofOthers([value: "0.1"], file: "/a/b.xlsx", sheet: "One"), 1)
    }
}
