import Foundation
import ChefCore

/// The Apple Events Excel understands, by the codes in its own dictionary (Excel.sdef). Nothing is sent here: `send` does that, so
/// the tests can answer in Excel's place.
struct ExcelEvents {
    struct Problem: Error, Equatable {
        let code: Int
        let message: String
        static let noAnswer = -1712, notAllowed = -1743, notRunning = -600, connectionGone = -609
    }

    /// Something in Excel: a workbook, a sheet, cells.
    struct Thing {
        fileprivate(set) var descriptor: NSAppleEventDescriptor
        static let app = Thing(descriptor: .null())

        private func part(_ kind: String, form: String, _ key: NSAppleEventDescriptor) -> Thing {
            let record = NSAppleEventDescriptor.record()
            record.setDescriptor(NSAppleEventDescriptor(typeCode: kind.code), forKeyword: "want".code)
            record.setDescriptor(descriptor, forKeyword: "from".code)
            record.setDescriptor(NSAppleEventDescriptor(enumCode: form.code), forKeyword: "form".code)
            record.setDescriptor(key, forKeyword: "seld".code)
            return Thing(descriptor: record.coerce(toDescriptorType: "obj ".code) ?? record)
        }
        func named(_ kind: Kind, _ name: String) -> Thing { part(kind.rawValue, form: "name", NSAppleEventDescriptor(string: name)) }
        func at(_ kind: Kind, _ index: Int) -> Thing { part(kind.rawValue, form: "indx", NSAppleEventDescriptor(int32: Int32(index))) }
        func property(_ property: Property) -> Thing { part("prop", form: "prop", NSAppleEventDescriptor(typeCode: property.rawValue.code)) }
    }

    enum Kind: String { case workbook = "X141", worksheet = "XwSH", range = "X117", columns = "ccol" }

    enum Property: String {
        case name = "pnam"
        // workbook
        case fullName = "1773", path = "1289", readOnly = "1830", counts1904 = "1809", activeSheet = "1107"
        // worksheet
        case usedRange = "1756"
        // range
        case formula = "1562", value = "DPVu", shownText = "XRgt", numberFormat = "1593"
    }

    let send: (_ event: NSAppleEventDescriptor, _ timeout: TimeInterval) throws -> NSAppleEventDescriptor
    /// Whom the events are for; the tests need nobody.
    var target: NSAppleEventDescriptor = .null()

    @discardableResult
    private func tell(_ id: String, _ thing: Thing, _ more: [String: NSAppleEventDescriptor] = [:], timeout: TimeInterval = 30) throws -> NSAppleEventDescriptor? {
        let event = NSAppleEventDescriptor(eventClass: String(id.prefix(4)).code, eventID: String(id.suffix(4)).code, targetDescriptor: target,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(thing.descriptor, forKeyword: "----".code)
        for (key, value) in more { event.setParam(value, forKeyword: key.code) }
        let reply = try send(event, timeout)
        if let code = reply.paramDescriptor(forKeyword: "errn".code)?.int32Value, code != 0 {
            throw Problem(code: Int(code), message: reply.paramDescriptor(forKeyword: "errs".code)?.stringValue ?? "error \(code)")
        }
        return reply.paramDescriptor(forKeyword: "----".code)
    }

    func get(_ thing: Thing, _ property: Property) throws -> NSAppleEventDescriptor? { try tell("coregetd", thing.property(property)) }
    func text(_ thing: Thing, _ property: Property) throws -> String { try get(thing, property)?.stringValue ?? "" }
    /// A thing Excel answers with, such as the sheet in front.
    func thing(_ thing: Thing, _ property: Property) throws -> Thing? { try get(thing, property).map(Thing.init) }
    func set(_ thing: Thing, _ property: Property, to value: NSAppleEventDescriptor) throws { try tell("coresetd", thing.property(property), ["data": value], timeout: 120) }
    func set(_ thing: Thing, _ property: Property, to text: String) throws { try set(thing, property, to: NSAppleEventDescriptor(string: text)) }

    func count(_ kind: Kind, in thing: Thing) throws -> Int { Int(try tell("corecnte", thing, ["kocl": NSAppleEventDescriptor(typeCode: kind.rawValue.code)])?.int32Value ?? 0) }
    /// "$A$1:$C$9"
    func address(of range: Thing) throws -> String { try tell("sTBL1515", range)?.stringValue ?? "" }
    func fitColumns(_ columns: Thing) throws { try tell("sTBL1524", columns) }
    func save(_ book: Thing) throws { try tell("coresave", book, timeout: 120) }
    func close(_ book: Thing) throws { try tell("coreclos", book, ["savo": NSAppleEventDescriptor(enumCode: "no  ".code)]) }
    /// A new sheet behind `last`.
    func addSheet(after last: Thing) throws -> Thing? {
        let place = NSAppleEventDescriptor.record()
        place.setDescriptor(last.descriptor, forKeyword: "kobj".code)
        place.setDescriptor(NSAppleEventDescriptor(enumCode: "afte".code), forKeyword: "kpos".code)
        return try tell("corecrel", .app, ["kocl": NSAppleEventDescriptor(typeCode: Kind.worksheet.rawValue.code), "insh": place.coerce(toDescriptorType: "insl".code) ?? place]).map(Thing.init)
    }

    // MARK: What cells hold

    static func grid(_ rows: [[String]]) -> NSAppleEventDescriptor {
        if rows.count == 1, rows[0].count == 1 { return NSAppleEventDescriptor(string: rows[0][0]) }
        return list(rows.map { list($0.map(NSAppleEventDescriptor.init(string:))) })
    }
    private static func list(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for item in items { list.insert(item, at: 0) } // 0: at the end
        return list
    }

    /// Excel's answer for some cells: one value for one cell, else rows of values. Empty ones are left out unless `withEmpty`.
    static func cells(_ answer: NSAppleEventDescriptor?, from: CellPlace, rows: Int, columns: Int, withEmpty: Bool = false) -> [CellPlace: String] {
        guard let answer else { return [:] }
        var cells: [CellPlace: String] = [:]
        func put(_ row: Int, _ column: Int, _ value: NSAppleEventDescriptor?) {
            let text = value.map(shown) ?? ""
            if withEmpty || !text.isEmpty { cells[CellPlace(from.row + row, from.column + column)] = text }
        }
        guard isList(answer) else { put(0, 0, answer); return cells }
        for r in 0..<answer.numberOfItems {
            guard let row = answer.atIndex(r + 1) else { continue }
            if isList(row) { for c in 0..<row.numberOfItems { put(r, c, row.atIndex(c + 1)) } }
            else if rows == 1 { put(0, r, row) } else if columns == 1 { put(r, 0, row) } // a single row or column may come without its brackets
        }
        return cells
    }
    private static func isList(_ value: NSAppleEventDescriptor) -> Bool { value.descriptorType == "list".code }

    /// Something in the cell that Excel gives no value for, as an error like #N/A.
    static func isMissing(_ value: NSAppleEventDescriptor) -> Bool { value.descriptorType == "type".code && value.typeCodeValue == "msng".code }

    private static func shown(_ value: NSAppleEventDescriptor) -> String {
        switch value.descriptorType {
        case "doub".code, "sing".code, "long".code, "shor".code, "comp".code, "exte".code, "magn".code: return Cells.text(of: value.doubleValue)
        case "true".code, "fals".code, "bool".code: return value.booleanValue ? "TRUE" : "FALSE"
        case "ldt ".code:
            guard let date = value.dateValue else { return "" }
            let p = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let day = String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
            return p.hour == 0 && p.minute == 0 ? day : day + String(format: " %02d:%02d", p.hour ?? 0, p.minute ?? 0)
        case "null".code, "type".code: return ""
        default: return value.stringValue ?? ""
        }
    }
}

extension String {
    /// Four characters as the code Apple Events use.
    var code: FourCharCode { unicodeScalars.reduce(0) { $0 << 8 | ($1.value & 0xFF) } }
}
