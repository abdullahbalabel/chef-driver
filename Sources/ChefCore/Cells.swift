import Foundation

/// A cell, by row and column from 1.
public struct CellPlace: Hashable, Comparable, Sendable {
    public var row: Int, column: Int
    public init(_ row: Int, _ column: Int) { (self.row, self.column) = (row, column) }
    public static func < (a: Self, b: Self) -> Bool { (a.row, a.column) < (b.row, b.column) }

    /// "B2" or "$B$2"; nil for anything else.
    public init?(_ name: String) {
        guard let m = CellDates.match(Self.pattern, name.trimmingCharacters(in: .whitespaces)) else { return nil }
        let column = m[1].uppercased().unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 }
        guard let row = Int(m[2]), (1...1_048_576).contains(row), column <= 16384 else { return nil }
        self.init(row, column)
    }
    private static let pattern = CellDates.regex(#"^\$?([A-Za-z]{1,3})\$?([0-9]{1,7})$"#)

    public static func letters(_ column: Int) -> String {
        var text = "", column = column
        while column > 0 { text = String(UnicodeScalar(UInt8(65 + (column - 1) % 26))) + text; column = (column - 1) / 26 }
        return text
    }
    public var name: String { Self.letters(column) + "\(row)" }
}

/// "Sheet2!B2:D9": the sheet (empty: the first) and its corners.
public struct CellArea: Equatable, Sendable {
    public var sheet = "", from: CellPlace, to: CellPlace?

    public init(_ text: String) throws {
        let at = text.lastIndex(of: "!")
        sheet = at.map { String(text[..<$0]).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "'")).replacingOccurrences(of: "''", with: "'") } ?? ""
        let ends = text[(at.map(text.index(after:)) ?? text.startIndex)...].split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard let first = CellPlace(ends[0]) else { throw DirectFailure("“\(text)” is not a cell like B2 or Sheet1!A1:C9") }
        from = first
        if ends.count > 1 {
            guard let last = CellPlace(ends[1]) else { throw DirectFailure("“\(text)” is not a range like A1:C9") }
            to = last
        }
    }

    /// The name a new sheet may have.
    public static func mayBeNamed(_ sheet: String) -> Bool {
        !sheet.isEmpty && sheet.utf16.count <= 31 && !sheet.contains(where: { "[]:*?/\\".contains($0) }) && !sheet.hasPrefix("'") && !sheet.hasSuffix("'") && sheet.lowercased() != "history"
    }
}

public enum Cells {
    private static let number = CellDates.regex(#"^-?(0|[1-9][0-9]{0,14})(\.[0-9]+)?$"#)

    /// What is typed into a cell for `text`: a number or a formula as it is, and everything Excel would turn into something else kept as text.
    public static func typed(_ text: String) -> String {
        guard let first = text.first, first != "=", CellDates.match(number, text) == nil else { return text }
        if first == "'", text.dropFirst().contains(where: \.isNumber) { return text } // meant to stay text already
        let isCode = ("0"..."9").contains(first) && text.allSatisfy { ("0"..."9").contains($0) || $0 == "." || $0 == "," }
        return "+-@'".contains(first) || isCode || CellDates.wouldTurn(text) ? "'" + text : text
    }

    /// A number as Excel shows it in a formula: no exponent for days and money, no ".0".
    public static func text(of number: Double) -> String { number == number.rounded() && abs(number) < 1e15 ? String(Int(number)) : String(number) }

    /// Rows with their number, cells with tabs between them.
    public static func table(_ cells: [CellPlace: String], from: CellPlace = CellPlace(1, 1), to: CellPlace = CellPlace(.max, .max)) -> String {
        let inside = cells.filter { !$0.value.isEmpty && (from.row...to.row).contains($0.key.row) && (from.column...to.column).contains($0.key.column) }
        guard let first = inside.keys.map(\.column).min() else { return "(no filled cells)" }
        var lines = ["columns from \(CellPlace.letters(first)), each line starts with its row number"]
        for (row, places) in Dictionary(grouping: inside.keys, by: \.row).sorted(by: { $0.key < $1.key }).prefix(400) {
            let last = min(first + 59, places.map(\.column).max() ?? first)
            lines.append("\(row)\t" + (first...last).map { (inside[CellPlace(row, $0)] ?? "").replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\t"))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// What was written into cells in the running task, so that the user isn't asked about it again. A cell counts as long as it still
/// holds just that: when somebody changed it since, it is theirs.
public struct OwnCells: Sendable {
    private struct Place: Hashable { var file: String, sheet: String, cell: CellPlace }
    private var written: [Place: String] = [:]

    public init() {}
    public mutating func taskStarted() { written = [:] }

    /// `cells` as Excel keeps them: formulas, and dates as numbers; empty ones too.
    public mutating func wrote(_ cells: [CellPlace: String], file: String, sheet: String) {
        for (cell, text) in cells { written[Place(file: file.lowercased(), sheet: sheet.lowercased(), cell: cell)] = text }
    }

    /// How many of these filled cells hold something else than what this task wrote there.
    public func ofOthers(_ cells: [CellPlace: String], file: String, sheet: String) -> Int {
        cells.count { cell, text in !text.isEmpty && !(written[Place(file: file.lowercased(), sheet: sheet.lowercased(), cell: cell)].map { Self.isSame($0, text) } ?? false) }
    }

    /// The file spells numbers with more digits, and marks newer functions.
    private static func isSame(_ a: String, _ b: String) -> Bool {
        func bare(_ text: String) -> String { text.hasPrefix("=") ? text.replacingOccurrences(of: "_xlfn.", with: "").replacingOccurrences(of: "_xlws.", with: "") : text }
        if bare(a) == bare(b) { return true }
        guard let x = Double(a), let y = Double(b) else { return false }
        return abs(x - y) <= abs(x) * 1e-14
    }
}
