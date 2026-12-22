import ChefCore
@testable import ChefDriver
import XCTest

/// Stands for Excel: takes the same Apple Events and keeps workbooks in memory. No event leaves the test, so macOS asks nobody for permission.
private final class PretendExcel: ExcelDesk, @unchecked Sendable {
    struct Sheet { var name: String; var cells: [CellPlace: String] = [:], looks: [CellPlace: String] = [:] }
    final class Book {
        var name: String, fullName: String, sheets: [Sheet], counts1904 = false, isReadOnly = false, saves = 0
        init(_ fullName: String, sheets: [Sheet] = [Sheet(name: "Sheet1")]) { (self.fullName, name, self.sheets) = (fullName, fullName.split(whereSeparator: { "/:".contains($0) }).last.map(String.init) ?? fullName, sheets) }
    }
    var isInstalled = true, isRunning = false, isAllowed = true, isHidden = false
    var books: [Book] = [], log: [String] = [], failsOn: String?, neverOpens = false

    func start() throws { (isRunning, isHidden) = (true, true); log.append("start") }
    func mayControl() -> Bool { log.append("permission"); return isAllowed }
    func open(_ file: URL) throws {
        log.append("open")
        if neverOpens { return }
        let saved = try WorkbookFile(file)
        books.append(Book(file.path, sheets: try saved.sheets.map { Sheet(name: $0.name, cells: try saved.cells(of: $0.name, asWritten: true)) }))
    }
    func leave() { if isHidden { isRunning = false }; log.append("leave") }
    func wait(_ seconds: TimeInterval) {}

    private struct Refused: Error { let code: Int, text: String }

    func send(_ event: NSAppleEventDescriptor, _ timeout: TimeInterval) throws -> NSAppleEventDescriptor {
        let id = Self.name(event.eventClass) + Self.name(event.eventID), reply = NSAppleEventDescriptor.record()
        // Through its flat form, as on the way to another app.
        guard isRunning else { throw ExcelEvents.Problem(code: ExcelEvents.Problem.notRunning, message: "not running") }
        do { if let answer = try answer(id, event) { reply.setParam(answer, forKeyword: "----".code) } } catch let no as Refused {
            reply.setParam(NSAppleEventDescriptor(int32: Int32(no.code)), forKeyword: "errn".code)
            reply.setParam(NSAppleEventDescriptor(string: no.text), forKeyword: "errs".code)
        }
        return reply
    }

    private static func name(_ code: FourCharCode) -> String { String((0..<4).map { Character(UnicodeScalar(UInt8(code >> (24 - 8 * $0) & 0xFF))) }) }

    private enum Found { case app, book(Book), sheet(Book, Int), cells(Book, Int, CellPlace, CellPlace) }
    private func find(_ d: NSAppleEventDescriptor?) throws -> (Found, property: String?) {
        guard let d, d.descriptorType != "null".code else { return (.app, nil) }
        guard Self.name(d.descriptorType) == "obj ", let want = d.forKeyword("want".code)?.typeCodeValue, let form = d.forKeyword("form".code)?.enumCodeValue, let key = d.forKeyword("seld".code) else { throw Refused(code: -1700, text: "no such thing: \(d)") }
        let (parent, _) = try find(d.forKeyword("from".code))
        switch (Self.name(want), Self.name(form), parent) {
        case ("prop", "prop", _): return (parent, Self.name(key.typeCodeValue))
        case ("X141", "indx", .app) where books.indices.contains(Int(key.int32Value) - 1): return (.book(books[Int(key.int32Value) - 1]), nil)
        case ("X141", "name", .app): if let book = books.first(where: { $0.name == key.stringValue }) { return (.book(book), nil) }
        case let ("XwSH", "indx", .book(book)) where book.sheets.indices.contains(Int(key.int32Value) - 1): return (.sheet(book, Int(key.int32Value) - 1), nil)
        case let ("XwSH", "name", .book(book)): if let at = book.sheets.firstIndex(where: { $0.name == key.stringValue }) { return (.sheet(book, at), nil) }
        case let ("X117", "name", .sheet(book, at)), let ("ccol", "name", .sheet(book, at)):
            let area = try CellArea(key.stringValue ?? "")
            return (.cells(book, at, area.from, area.to ?? area.from), nil)
        default: break
        }
        throw Refused(code: -1728, text: "Can't get that: \(Self.name(want)) \(Self.name(form)) \(key)")
    }
    private static func specifier(_ kind: String, _ name: String, in from: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let r = NSAppleEventDescriptor.record()
        r.setDescriptor(.init(typeCode: kind.code), forKeyword: "want".code); r.setDescriptor(from, forKeyword: "from".code)
        r.setDescriptor(.init(enumCode: "name".code), forKeyword: "form".code); r.setDescriptor(.init(string: name), forKeyword: "seld".code)
        return r.coerce(toDescriptorType: "obj ".code)!
    }

    private func answer(_ id: String, _ event: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor? {
        let direct = event.paramDescriptor(forKeyword: "----".code), (found, property) = try find(direct)
        if id == failsOn { throw Refused(code: -50, text: "Parameter error.") }
        if !id.hasSuffix("getd"), id != "corecnte", id != "sTBL1515" { log.append(id + (property.map { " " + $0 } ?? "")) }
        switch (id, found, property) {
        case ("corecnte", .app, nil): return .init(int32: Int32(books.count))
        case let ("corecnte", .book(book), nil): return .init(int32: Int32(book.sheets.count))
        case let ("coregetd", .book(book), property?):
            switch property {
            case "pnam": return .init(string: book.name)
            case "1773": return .init(string: book.fullName)
            case "1830": return .init(boolean: book.isReadOnly)
            case "1809": return .init(boolean: book.counts1904)
            case "1107": return Self.specifier("XwSH", book.sheets.last!.name, in: Self.specifier("X141", book.name, in: .null()))
            default: throw Refused(code: -1728, text: property)
            }
        case let ("coregetd", .sheet(book, at), "pnam"?): return .init(string: book.sheets[at].name)
        case let ("coregetd", .sheet(book, at), "1756"?):
            let places = book.sheets[at].cells.filter { !$0.value.isEmpty }.keys
            let to = CellPlace(places.map(\.row).max() ?? 1, places.map(\.column).max() ?? 1), from = CellPlace(places.map(\.row).min() ?? 1, places.map(\.column).min() ?? 1)
            return Self.specifier("X117", "$\(CellPlace.letters(from.column))$\(from.row):$\(CellPlace.letters(to.column))$\(to.row)", in: direct!.forKeyword("from".code)!)
        case let ("sTBL1515", .cells(_, _, from, to), nil): return .init(string: from == to ? from.name : "\(from.name):\(to.name)")
        case let ("coregetd", .cells(book, at, from, to), property?):
            let sheet = book.sheets[at]
            if property == "1593" {
                let looks = Set((from.row...to.row).flatMap { r in (from.column...to.column).map { sheet.looks[CellPlace(r, $0)] ?? "General" } })
                return looks.count == 1 ? .init(string: looks.first!) : .init(typeCode: "msng".code)
            }
            func one(_ place: CellPlace) -> NSAppleEventDescriptor {
                let text = sheet.cells[place] ?? ""
                if property == "1562" { return .init(string: text) }
                if text.hasPrefix("=1/0") { return property == "XRgt" ? .init(string: "#DIV/0!") : .init(typeCode: "msng".code) }
                if property == "XRgt" { return .init(string: CellDates.shows(format: sheet.looks[place] ?? "") ? "####" : text) }
                guard let number = Double(text), !text.hasPrefix("00") else { return .init(string: text) } // 007 is text
                guard CellDates.shows(format: sheet.looks[place] ?? "") else { return .init(double: number) }
                var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .current
                return .init(date: calendar.date(byAdding: .day, value: Int(number) + (book.counts1904 ? 1462 : 0), to: calendar.date(from: DateComponents(year: 1899, month: 12, day: 30))!)!)
            }
            if from == to { return one(from) }
            let rows = NSAppleEventDescriptor.list()
            for r in from.row...to.row { let row = NSAppleEventDescriptor.list(); for c in from.column...to.column { row.insert(one(CellPlace(r, c)), at: 0) }; rows.insert(row, at: 0) }
            return rows
        case let ("coresetd", .cells(book, at, from, to), property?):
            guard let data = event.paramDescriptor(forKeyword: "data".code) else { throw Refused(code: -1701, text: "no data") }
            for r in from.row...to.row { for c in from.column...to.column {
                let place = CellPlace(r, c)
                if property == "1593" { book.sheets[at].looks[place] = data.stringValue; continue }
                guard let text = (from == to ? data : data.atIndex(r - from.row + 1)?.atIndex(c - from.column + 1))?.stringValue else { throw Refused(code: -1700, text: "no text at \(place.name)") }
                book.sheets[at].cells[place] = Self.taken(text)
            } }
        case let ("coresetd", .sheet(book, at), "pnam"?): book.sheets[at].name = event.paramDescriptor(forKeyword: "data".code)!.stringValue!
        case ("corecrel", _, _):
            guard event.paramDescriptor(forKeyword: "kocl".code)?.typeCodeValue == "XwSH".code, let place = event.paramDescriptor(forKeyword: "insh".code), Self.name(place.descriptorType) == "insl",
                  Self.name(place.forKeyword("kpos".code)!.enumCodeValue) == "afte", case let (.sheet(book, at), _) = try find(place.forKeyword("kobj".code)) else { throw Refused(code: -1700, text: "where?") }
            book.sheets.insert(Sheet(name: "New"), at: at + 1)
            return Self.specifier("XwSH", "New", in: Self.specifier("X141", book.name, in: .null()))
        case let ("coresave", .book(book), nil): book.saves += 1; try Self.file(book).write(to: URL(fileURLWithPath: book.fullName))
        case let ("coreclos", .book(book), nil):
            guard Self.name(event.paramDescriptor(forKeyword: "savo".code)!.enumCodeValue) == "no  " else { throw Refused(code: -50, text: "would save") }
            books.removeAll { $0 === book }
        case ("sTBL1524", .cells, nil): break
        default: throw Refused(code: -1708, text: "doesn't understand \(id) \(property ?? "")")
        }
        return nil
    }

    /// What Excel makes of something typed: the American order for dates, and text after an apostrophe.
    private static func taken(_ text: String) -> String {
        if text.hasPrefix("'") { return String(text.dropFirst()) }
        let parts = text.split(separator: "/").compactMap { Int($0) }
        if parts.count == 3, parts[0] <= 12 { return "\(parts[2])-turned-around" }
        return text
    }

    private static func file(_ book: Book) -> Data {
        func safe(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        let names = book.sheets.enumerated().map { "<sheet name=\"\(safe($1.name))\" sheetId=\"\($0 + 1)\" r:id=\"r\($0 + 1)\"/>" }.joined()
        let links = book.sheets.indices.map { "<Relationship Id=\"r\($0 + 1)\" Type=\"t\" Target=\"worksheets/s\($0 + 1).xml\"/>" }.joined()
        return ZipFile.make([("xl/workbook.xml", "<workbook xmlns:r=\"o\"><workbookPr date1904=\"\(book.counts1904 ? 1 : 0)\"/><sheets>\(names)</sheets></workbook>"), ("xl/_rels/workbook.xml.rels", "<Relationships>\(links)</Relationships>"),
                             ("xl/styles.xml", "<styleSheet><cellStyleXfs><xf numFmtId=\"14\"/></cellStyleXfs><cellXfs><xf numFmtId=\"0\"/><xf numFmtId=\"14\"/></cellXfs></styleSheet>")] + book.sheets.enumerated().map { at, sheet in
            ("xl/worksheets/s\(at + 1).xml", "<worksheet><sheetData><row>" + sheet.cells.filter { !$0.value.isEmpty }.map { place, text in
                let style = CellDates.shows(format: sheet.looks[place] ?? "") ? 1 : 0
                if text.hasPrefix("=") { return "<c r=\"\(place.name)\" s=\"\(style)\"><f>\(safe(String(text.dropFirst())))</f><v>1</v></c>" }
                return Double(text) != nil && !text.hasPrefix("0") ? "<c r=\"\(place.name)\" s=\"\(style)\"><v>\(text)</v></c>" : "<c r=\"\(place.name)\" t=\"inlineStr\"><is><t>\(safe(text))</t></is></c>"
            }.joined() + "</row></sheetData></worksheet>")
        })
    }
}

@MainActor
final class MacExcelTests: XCTestCase {
    private var folder: URL!
    private var desk: PretendExcel!
    private var excel: MacExcel!
    private let table = "رقم\tالتاريخ\tالمبلغ\n007\t05/10/2026\t12.5\n1002\t13/10/2026\t=SUM(C2:C2)\nINV\t2026-10-06\t3-4"

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("chef-excel-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        desk = PretendExcel()
        excel = MacExcel(desk: desk)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }
    private func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

    func testANewWorkbookIsMadeFilledSavedAndClosed() async throws {
        let book = file("فواتير.xlsx")
        let before = try await excel.filled(book, at: "A1", text: table)
        XCTAssertEqual(before, 0)
        XCTAssertEqual(desk.log, []) // counting in a file that isn't there needs no Excel
        let note = try await excel.write(book, at: "ملخص!A1", text: table)
        XCTAssertTrue(note.hasPrefix("filled in A1:C4 of فواتير.xlsx and saved it\nB2 read as day/month, as another date in this column shows"), note)
        XCTAssertEqual(desk.log.filter { !$0.hasPrefix("coresetd") && $0 != "sTBL1524" }, ["start", "permission", "open", "coresave", "coreclos", "leave"])
        XCTAssertEqual(desk.books.count, 0)
        XCTAssertFalse(desk.isRunning)
        let text = try await excel.read(book, range: "")
        XCTAssertEqual(text, "Sheet ملخص\ncolumns from A, each line starts with its row number\n1\tرقم\tالتاريخ\tالمبلغ\n2\t007\t2026-10-05\t12.5\n3\t1002\t2026-10-13\t1\n4\tINV\t2026-10-06\t3-4\n")
        // His own cells are his in this task only.
        let own = try await excel.filled(book, at: "ملخص!A1", text: table)
        XCTAssertEqual(own, 0)
        excel.taskStarted()
        let others = try await excel.filled(book, at: "ملخص!A1", text: table)
        XCTAssertEqual(others, 12)
    }

    func testAnOpenWorkbookStaysOpenAndUnsaved() async throws {
        let book = PretendExcel.Book(file("costs.xlsx").path, sheets: [.init(name: "March", cells: [CellPlace(1, 1): "mine"])])
        (desk.isRunning, desk.books) = (true, [PretendExcel.Book("/somewhere/else/costs2.xlsx"), book])
        let there = try await excel.filled(file("costs.xlsx"), at: "A1", text: "x\ty")
        XCTAssertEqual(there, 1)
        let note = try await excel.write(file("costs.xlsx"), at: "march!A2", text: table)
        XCTAssertTrue(note.contains("in the workbook that is open in Excel; it is not saved yet"), note)
        XCTAssertEqual([book.saves, desk.books.count], [0, 2])
        XCTAssertEqual(book.sheets[0].cells[CellPlace(3, 2)], "46300")
        XCTAssertEqual(book.sheets[0].looks[CellPlace(3, 2)], "yyyy-mm-dd")
        XCTAssertNil(book.sheets[0].looks[CellPlace(3, 1)])
        XCTAssertEqual(book.sheets[0].cells[CellPlace(1, 1)], "mine")
        // The user changes one of them: that one is asked about, and the row above.
        book.sheets[0].cells[CellPlace(3, 3)] = "99"
        let changed = try await excel.filled(file("costs.xlsx"), at: "A1", text: "x\ty\tz\n" + table)
        XCTAssertEqual(changed, 2)
        let text = try await excel.read(file("costs.xlsx"), range: "March!A3:C4")
        XCTAssertTrue(text.contains("3\t007\t2026-10-05\t99\n4\t1002\t2026-10-13\t=SUM(C2:C2)"), text)
        XCTAssertFalse(desk.log.contains("open") || desk.log.contains("start") || desk.log.contains("leave"))
    }

    func testASheetThatIsNotThereIsAddedAtTheEnd() async throws {
        let book = PretendExcel.Book(file("a.xlsx").path, sheets: [.init(name: "One"), .init(name: "Two")])
        (desk.isRunning, desk.books) = (true, [book])
        _ = try await excel.write(file("a.xlsx"), at: "ملخص!B2", text: "x")
        XCTAssertEqual(book.sheets.map(\.name), ["One", "Two", "ملخص"])
        XCTAssertEqual(book.sheets[2].cells[CellPlace(2, 2)], "x")
        await fails("can't be the name") { try await self.excel.write(self.file("a.xlsx"), at: "a/b!A1", text: "x") }
        XCTAssertEqual(book.sheets.count, 3)
    }

    func testTheLookOfTheUsersDatesStaysAndTheOrderIsSaid() async throws {
        let looks = [CellPlace(1, 1): "dd/mm/yyyy", CellPlace(2, 1): "@"]
        let book = PretendExcel.Book(file("a.xlsx").path, sheets: [.init(name: "One", looks: looks)])
        book.counts1904 = true
        (desk.isRunning, desk.books) = (true, [book])
        let note = try await excel.write(file("a.xlsx"), at: "A1", text: "05/10/2026\n06/10/2026\n25/10/2026")
        XCTAssertTrue(note.hasSuffix("\nA1 and A2 read as day/month, as another date in this column shows: 05/10/2026 is 5 October 2026. Only if that is wrong, write it again as yyyy-MM-dd"), note)
        XCTAssertEqual((1...3).map { book.sheets[0].looks[CellPlace($0, 1)] }, ["dd/mm/yyyy", "yyyy-mm-dd", "yyyy-mm-dd"])
        XCTAssertEqual(book.sheets[0].cells[CellPlace(1, 1)], "\(46300 - 1462)")
        let text = try await excel.read(file("a.xlsx"), range: "")
        XCTAssertTrue(text.contains("1\t2026-10-05\n2\t2026-10-06"), text)
        // What the column shows already decides for new rows.
        book.sheets[0].cells[CellPlace(9, 1)] = "10/25/2026"
        _ = try await excel.filled(file("a.xlsx"), at: "A10", text: "11/06/2026")
        _ = try await excel.write(file("a.xlsx"), at: "A10", text: "11/06/2026")
        XCTAssertEqual(book.sheets[0].cells[CellPlace(10, 1)], "\(46332 - 1462)")
    }

    /// It is refused before anybody is asked and before anything changes.
    func testADateThatCannotBeKnownChangesNothing() async throws {
        let book = PretendExcel.Book(file("a.xlsx").path, sheets: [.init(name: "One", cells: [CellPlace(1, 1): "mine"])])
        (desk.isRunning, desk.books) = (true, [book])
        for at in ["A1", "ملخص!A1"] {
            await fails("nothing was written") { "\(try await self.excel.filled(self.file("a.xlsx"), at: at, text: "05/10/2026"))" }
            await fails("nothing was written") { try await self.excel.write(self.file("a.xlsx"), at: at, text: "05/10/2026") }
        }
        XCTAssertEqual(book.sheets.map(\.name), ["One"])
        XCTAssertEqual(book.sheets[0].cells, [CellPlace(1, 1): "mine"])
        await fails("nothing was written") { "\(try await self.excel.filled(self.file("new.xlsx"), at: "A1", text: "05/10/2026"))" }
        await fails("nothing was written") { try await self.excel.write(self.file("new.xlsx"), at: "A1", text: "05/10/2026") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("new.xlsx").path))
    }

    func testErrorsInCellsAreRead() async throws {
        (desk.isRunning, desk.books) = (true, [PretendExcel.Book(file("a.xlsx").path, sheets: [.init(name: "One", cells: [CellPlace(1, 1): "=1/0", CellPlace(1, 2): "5"])])])
        let text = try await excel.read(file("a.xlsx"), range: "")
        XCTAssertTrue(text.contains("1\t#DIV/0!\t5"), text)
    }

    func testWithoutPermissionNothingIsLeftBehind() async throws {
        desk.isAllowed = false
        do { _ = try await excel.write(file("new.xlsx"), at: "A1", text: "x"); XCTFail("wrote it") } catch let why as MacExcel.Unreachable { XCTAssertEqual(why, .notAllowed) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("new.xlsx").path))
        XCTAssertFalse(desk.isRunning)
        // What is on the disk can still be read, also while Excel runs.
        try WorkbookFile.empty(sheet: "ملخص").write(to: file("b.xlsx"))
        desk.isRunning = true
        let text = try await excel.read(file("b.xlsx"), range: "")
        XCTAssertEqual(text, "Sheet ملخص\n(no filled cells)")
    }

    func testAFailureClosesTheWorkbookAndRemovesTheEmptyFile() async throws {
        desk.failsOn = "coresave"
        await fails("Excel says: Parameter error.") { try await self.excel.write(self.file("new.xlsx"), at: "A1", text: "x") }
        XCTAssertEqual(desk.books.count, 0)
        XCTAssertFalse(desk.isRunning || FileManager.default.fileExists(atPath: file("new.xlsx").path))
        (desk.failsOn, desk.neverOpens) = (nil, true)
        await fails("didn't open") { try await self.excel.write(self.file("new.xlsx"), at: "A1", text: "x") }
        XCTAssertFalse(desk.isRunning || FileManager.default.fileExists(atPath: file("new.xlsx").path))
        try Data([0xD0, 0xCF, 0x11, 0xE0, 1, 2]).write(to: file("locked.xlsx"))
        await fails("password") { try await self.excel.write(self.file("locked.xlsx"), at: "A1", text: "x") }
    }

    func testTheUserHearsWhyOnceInATask() async throws {
        let files = MacDirectFiles(excel: excel)
        var said: [String] = []
        files.tellUser = { said.append($0) }
        desk.isAllowed = false
        for _ in 0..<2 {
            do { _ = try await files.writeCells(file("a.xlsx").path, at: "A1", text: "x", onlyCount: false); XCTFail("wrote it") } catch let failure as DirectFailure { XCTAssertTrue(failure.message.contains("mouse"), failure.message) }
        }
        XCTAssertEqual(said.count, 1)
        XCTAssertFalse(said[0].contains("\n"))
        files.taskStarted()
        desk.isInstalled = false
        do { _ = try await files.writeCells(file("a.xlsx").path, at: "A1", text: "x", onlyCount: true); XCTFail("counted") } catch let failure as DirectFailure { XCTAssertTrue(failure.message.contains("isn't installed"), failure.message) }
        XCTAssertEqual(said.count, 2)
    }

    /// The whole short way on the Mac: its question, the sheet and a text file, as the executor runs them.
    func testOnlyTheUsersCellsAreAskedAbout() async throws {
        let own = OwnWork()
        var questions: [String] = []
        let files = MacDirectFiles(excel: excel)
        let work = DirectWork(host: files, home: folder, own: own) { questions.append($0) }
        for _ in 0..<2 { _ = try await work.run(.writeCells("Documents/a.xlsx", at: "A1", text: table)) }
        for text in ["one", "two"] { _ = try await work.run(.write("Documents/mail.txt", text: text)) }
        XCTAssertEqual(questions, [])
        own.taskStarted()
        excel.taskStarted()
        _ = try await work.run(.writeCells("Documents/a.xlsx", at: "A1", text: table))
        _ = try await work.run(.write("Documents/mail.txt", text: "three"))
        XCTAssertEqual(questions.count, 2)
        XCTAssertTrue(questions[0].hasPrefix("Replace 12 filled cells from A1"), questions[0])
    }

    func testNamesOfOpenWorkbooks() {
        let cloud = "/Users/me/Library/CloudStorage/OneDrive-Personal/Desktop/شقق March.xlsx"
        XCTAssertTrue(MacExcel.isSame("https://d.docs.live.net/12ab/Desktop/%D8%B4%D9%82%D9%82%20March.xlsx", cloud))
        XCTAssertTrue(MacExcel.isSame(cloud.decomposedStringWithCanonicalMapping, cloud))
        XCTAssertFalse(MacExcel.isSame("https://d.docs.live.net/12ab/Old/شقق%20March.xlsx", cloud))
        XCTAssertFalse(MacExcel.isSame("https://d.docs.live.net/12ab/Desktop/a.xlsx", "/Users/me/Desktop/a.xlsx"))
        XCTAssertTrue(MacExcel.isSame("Macintosh HD:Users:me:a.xlsx", "/Users/me/a.xlsx") && MacExcel.isSame("Stick:a.xlsx", "/Volumes/Stick/a.xlsx"))
        XCTAssertFalse(MacExcel.isSame("Macintosh HD:Users:me:b.xlsx", "/Users/me/a.xlsx"))
    }

    /// CHEF_XLSX: a workbook made by Excel itself. CHEF_XLSX_OUT: where an empty one of ours goes, to be opened by Excel.
    func testFilesOfTheRealExcel() throws {
        let environment = ProcessInfo.processInfo.environment
        if let out = environment["CHEF_XLSX_OUT"] { try WorkbookFile.empty(sheet: "ملخص & <1>").write(to: URL(fileURLWithPath: out)) }
        guard let path = environment["CHEF_XLSX"] else { throw XCTSkip("no workbook given") }
        print("READ>>\n" + (try WorkbookFile(URL(fileURLWithPath: path)).text) + "<<READ")
    }

    private func fails(_ part: String, _ work: () async throws -> String, line: UInt = #line) async {
        do { let note = try await work(); XCTFail("did it: \(note)", line: line) } catch { XCTAssertTrue(error.localizedDescription.contains(part), error.localizedDescription, line: line) }
    }
}
