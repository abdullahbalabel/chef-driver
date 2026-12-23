import ChefCore
import Compression
import Foundation

/// An .xlsx file as it was last saved, read without Excel.
struct WorkbookFile {
    private(set) var sheets: [(name: String, part: String)] = []
    private let zip: ZipFile
    private var shared: [String] = [], dates: Set<Int> = []
    private var counts1904 = false

    init(_ url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw DirectFailure("“\(url.lastPathComponent)” is locked with a password or is an old .xls file; open it in its window") }
        guard let zip = ZipFile(data) else { throw DirectFailure("“\(url.lastPathComponent)” can't be read as an Excel file") }
        self.zip = zip

        var targets: [String: String] = [:]
        try zip.scan("xl/_rels/workbook.xml.rels", start: { name, attributes in if name == "Relationship", let id = attributes["Id"] { targets[id] = attributes["Target"] } })
        try zip.scan("xl/workbook.xml", start: { name, attributes in
            if name == "workbookPr" { counts1904 = ["1", "true"].contains(attributes["date1904"] ?? "") }
            guard name == "sheet", let title = attributes["name"], let target = attributes.first(where: { $0.key.hasSuffix(":id") }).flatMap({ targets[$0.value] }) else { return }
            sheets.append((title, target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target))
        })
        guard !sheets.isEmpty else { throw DirectFailure("“\(url.lastPathComponent)” can't be read as an Excel file") }

        var text = "", isText = false, isSound = false
        try zip.scan("xl/sharedStrings.xml", start: { name, _ in
            if name == "si" { text = "" } else if name == "rPh" { isSound = true } else if name == "t" { isText = !isSound }
        }, characters: { if isText { text += $0 } }, end: { name in
            if name == "si" { shared.append(text) } else if name == "rPh" { isSound = false } else if name == "t" { isText = false }
        })

        var own: Set<Int> = [], inCells = false, style = 0
        try zip.scan("xl/styles.xml", start: { name, attributes in
            if name == "numFmt", let id = attributes["numFmtId"].flatMap(Int.init), let format = attributes["formatCode"], CellDates.shows(format: format) || format.contains("h") { own.insert(id) }
            else if name == "cellXfs" { inCells = true }
            else if name == "xf", inCells {
                if let id = attributes["numFmtId"].flatMap(Int.init), (14...22).contains(id) || (45...47).contains(id) || own.contains(id) { dates.insert(style) }
                style += 1
            }
        }, end: { if $0 == "cellXfs" { inCells = false } })
    }

    /// The sheet's own spelling of its name; the first one for "". Nil when it isn't there.
    func name(of sheet: String) -> String? { sheet.isEmpty ? sheets[0].name : sheets.first { $0.name.lowercased() == sheet.lowercased() }?.name }

    /// What the cells show, or with `asWritten` what was put into them: formulas, and dates as numbers.
    func cells(of sheet: String, asWritten: Bool = false) throws -> [CellPlace: String] {
        guard let name = name(of: sheet), let part = sheets.first(where: { $0.name == name })?.part else {
            throw DirectFailure("there is no sheet “\(sheet)”; there are: \(sheets.map(\.name).joined(separator: ", "))")
        }
        var cells: [CellPlace: String] = [:]
        var cell: (place: CellPlace?, kind: String, style: Int) = (nil, "", 0), value = "", formula: String?, reads: String?
        try zip.scan(part, start: { name, attributes in
            switch name {
            case "c": (cell, value, formula) = ((attributes["r"].flatMap { CellPlace($0) }, attributes["t"] ?? "n", Int(attributes["s"] ?? "") ?? 0), "", nil)
            case "f": formula = ""; reads = name
            case "v", "t": reads = name
            default: break
            }
        }, characters: { text in
            if reads == "f" { formula? += text } else if reads != nil { value += text }
        }, end: { name in
            if name == reads { reads = nil }
            guard name == "c", let place = cell.place else { return }
            switch cell.kind {
            case "s": value = Int(value).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? value
            case "b": value = value == "1" ? "TRUE" : "FALSE"
            case "n":
                if !asWritten, dates.contains(cell.style), let day = Double(value), day > 0, day < 2_900_000 { value = Self.day(day + (counts1904 ? 1462 : 0)) }
            default: break
            }
            if asWritten, let formula { value = "=" + formula }
            if !value.isEmpty { cells[place] = value }
        })
        return cells
    }

    var text: String {
        get throws { try sheets.map { "Sheet \($0.name)\n" + Cells.table(try cells(of: $0.name)) }.joined(separator: "\n") }
    }

    private static func day(_ serial: Double) -> String {
        let minutes = Int((serial * 1440).rounded())
        let date = Date(timeIntervalSince1970: Double(minutes - 25569 * 1440) * 60)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0) + (minutes % 1440 == 0 ? "" : String(format: " %02d:%02d", minutes % 1440 / 60, minutes % 60))
    }

    // MARK: A new one

    /// An empty workbook with one sheet. Excel opens it as any file: a file it makes itself, it would have to ask the user for.
    static func empty(sheet: String) -> Data {
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main", office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships", package = "http://schemas.openxmlformats.org/package/2006"
        let head = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n", kind = "application/vnd.openxmlformats-officedocument.spreadsheetml."
        let name = sheet.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        return ZipFile.make([
            ("[Content_Types].xml", head + #"<Types xmlns="\#(package)/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="\#(kind)sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="\#(kind)worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="\#(kind)styles+xml"/></Types>"#),
            ("_rels/.rels", head + #"<Relationships xmlns="\#(package)/relationships"><Relationship Id="rId1" Type="\#(office)/officeDocument" Target="xl/workbook.xml"/></Relationships>"#),
            ("xl/workbook.xml", head + #"<workbook xmlns="\#(main)" xmlns:r="\#(office)"><sheets><sheet name="\#(name)" sheetId="1" r:id="rId1"/></sheets></workbook>"#),
            ("xl/_rels/workbook.xml.rels", head + #"<Relationships xmlns="\#(package)/relationships"><Relationship Id="rId1" Type="\#(office)/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="\#(office)/styles" Target="styles.xml"/></Relationships>"#),
            ("xl/worksheets/sheet1.xml", head + #"<worksheet xmlns="\#(main)"><sheetData/></worksheet>"#),
            ("xl/styles.xml", head + #"<styleSheet xmlns="\#(main)"><fonts count="1"><font><sz val="12"/><name val="Calibri"/><family val="2"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>"#),
        ])
    }
}

/// The little of the zip format that Office files need.
struct ZipFile {
    private let data: Data
    private var entries: [String: (method: Int, packed: Int, size: Int, at: Int)] = [:]
    static let most = 60_000_000

    init?(_ data: Data) {
        self.data = data
        // The list of files is at the end, before a comment of up to 64 KB.
        guard data.count > 22, let end = data.range(of: Data([0x50, 0x4B, 5, 6]), options: .backwards, in: max(data.startIndex, data.endIndex - 65_557)..<data.endIndex)?.lowerBound,
              let count = number(end + 10, 2), var at = number(end + 16, 4) else { return nil }
        for _ in 0..<count {
            guard number(at, 4) == 0x0201_4B50, let method = number(at + 10, 2), let packed = number(at + 20, 4), let size = number(at + 24, 4), let nameLength = number(at + 28, 2),
                  let extra = number(at + 30, 2), let comment = number(at + 32, 2), let local = number(at + 42, 4), at + 46 + nameLength <= data.count else { return nil }
            entries[String(decoding: data[data.startIndex + at + 46..<data.startIndex + at + 46 + nameLength], as: UTF8.self)] = (method, packed, size, local)
            at += 46 + nameLength + extra + comment
        }
    }

    private func number(_ at: Int, _ bytes: Int) -> Int? {
        guard at >= 0, at + bytes <= data.count else { return nil }
        return (0..<bytes).reduce(0) { $0 | Int(data[data.startIndex + at + $1]) << (8 * $1) }
    }

    /// Nil when it isn't in there.
    func part(_ name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        guard entry.size <= Self.most else { throw DirectFailure("this file is too big to read directly") }
        guard let nameLength = number(entry.at + 26, 2), let extra = number(entry.at + 28, 2), entry.at + 30 + nameLength + extra + entry.packed <= data.count else { throw DirectFailure("this file is damaged") }
        let start = data.startIndex + entry.at + 30 + nameLength + extra
        let packed = data[start..<start + entry.packed]
        if entry.method == 0 { return Data(packed) }
        guard entry.method == 8 else { throw DirectFailure("this file is packed in a way that can't be read") }
        guard entry.size > 0 else { return Data() }
        var out = Data(count: entry.size)
        let written = out.withUnsafeMutableBytes { to in
            packed.withUnsafeBytes { from in
                compression_decode_buffer(to.bindMemory(to: UInt8.self).baseAddress!, entry.size, from.bindMemory(to: UInt8.self).baseAddress!, entry.packed, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == entry.size else { throw DirectFailure("this file is damaged") }
        return out
    }

    /// Reads a part from start to end; does nothing when it isn't in there.
    func scan(_ name: String, start: (String, [String: String]) -> Void, characters: (String) -> Void = { _ in }, end: (String) -> Void = { _ in }) throws {
        guard let xml = try part(name) else { return }
        let isWhole = withoutActuallyEscaping(start) { start in
            withoutActuallyEscaping(characters) { characters in
                withoutActuallyEscaping(end) { end in
                    let reader = Reader(start: start, characters: characters, end: end)
                    return withExtendedLifetime(reader) {
                        let parser = XMLParser(data: xml)
                        parser.delegate = reader
                        return parser.parse()
                    }
                }
            }
        }
        guard isWhole else { throw DirectFailure("this file is damaged") }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        let start: (String, [String: String]) -> Void, characters: (String) -> Void, end: (String) -> Void
        init(start: @escaping (String, [String: String]) -> Void, characters: @escaping (String) -> Void, end: @escaping (String) -> Void) { (self.start, self.characters, self.end) = (start, characters, end) }
        /// Without the prefix some programs write.
        private func bare(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) { start(bare(name), attributes) }
        func parser(_ parser: XMLParser, foundCharacters text: String) { characters(text) }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { end(bare(name)) }
    }

    /// Small files, not packed.
    static func make(_ parts: [(name: String, text: String)]) -> Data {
        /// Numbers one after the other, each with its count of bytes. As a sum this takes older compilers too long.
        func bytes(_ numbers: (value: Int, count: Int)...) -> [UInt8] {
            var all: [UInt8] = []
            for number in numbers { for i in 0..<number.count { all.append(UInt8(truncatingIfNeeded: number.value >> (8 * i))) } }
            return all
        }
        var out = Data(), list = Data()
        for (name, text) in parts {
            let body = Data(text.utf8), title = Data(name.utf8), at = out.count
            // version, flags, method, time, date (1 January 1980), checksum, size twice, length of the name, extra
            let facts = bytes((20, 2), (0x800, 2), (0, 2), (0, 2), (0x21, 2), (checksum(body), 4), (body.count, 4), (body.count, 4), (title.count, 2), (0, 2))
            out.append(contentsOf: [0x50, 0x4B, 3, 4] as [UInt8])
            out.append(contentsOf: facts)
            out.append(title)
            out.append(body)
            list.append(contentsOf: [0x50, 0x4B, 1, 2] as [UInt8])
            list.append(contentsOf: bytes((20, 2)))
            list.append(contentsOf: facts)
            list.append(contentsOf: bytes((0, 2), (0, 2), (0, 2), (0, 4), (at, 4)))
            list.append(title)
        }
        let end = bytes((0, 4), (parts.count, 2), (parts.count, 2), (list.count, 4), (out.count, 4), (0, 2))
        out.append(list)
        out.append(contentsOf: [0x50, 0x4B, 5, 6] as [UInt8])
        out.append(contentsOf: end)
        return out
    }

    private static func checksum(_ data: Data) -> Int {
        var sum: UInt32 = 0xFFFF_FFFF
        for byte in data { sum ^= UInt32(byte); for _ in 0..<8 { sum = sum >> 1 ^ (sum & 1 == 1 ? 0xEDB8_8320 : 0) } }
        return Int(sum ^ 0xFFFF_FFFF)
    }
}
