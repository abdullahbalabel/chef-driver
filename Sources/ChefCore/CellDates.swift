import Foundation

/// A day, and maybe a time, on its way into a cell.
public struct CellDate: Equatable, Sendable {
    public var year: Int, month: Int, day: Int, hour = 0, minute = 0, second = 0
    public var hasTime = false

    /// Nil for a day that isn't there. Excel knows none before 1900, and counts one too many in the first weeks; a year like 1447 is another calendar.
    init?(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0, hasTime: Bool = false) {
        let isLeap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        guard (1901...9999).contains(year), (1...12).contains(month), hour < 24, minute < 60, second < 60,
              day >= 1, day <= [31, isLeap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1] else { return nil }
        (self.year, self.month, self.day, self.hour, self.minute, self.second, self.hasTime) = (year, month, day, hour, minute, second, hasTime)
    }

    /// The number Excel keeps it as, in a workbook that counts from 1900.
    public var serial: Double {
        // Days since 1899-12-30, counted without a calendar or a time zone.
        let y = month > 2 ? year : year - 1, m = month > 2 ? month - 3 : month + 9
        let days = 365 * y + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + day - 1 - 693_899
        return Double(days) + Double(hour * 3600 + minute * 60 + second) / 86400
    }

    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    var inWords: String { "\(day) \(Self.months[month - 1]) \(year)" }
}

/// Dates on their way into cells. Excel reads 05/10/2026 as May 10 on every computer and leaves 13/10/2026 as text, without a word.
/// Here the order never depends on the computer: yyyy-MM-dd is what it says; with the year last it is day/month, unless a day above 12
/// in the same column shows the other order. What can't be known is told to the model. (The same rules as `CellDates.cs`.)
public enum CellDates {
    private enum Order { case unknown, dayFirst, monthFirst, mixed }

    private static let time = #"(?:[ T]+([0-9]{1,2}):([0-9]{2})(?::([0-9]{2}))?(?: ?([AaPp])[Mm])?)?$"#
    private static let yearFirst = regex(#"^([0-9]{4})([-/])([0-9]{1,2})\2([0-9]{1,2})"# + time)
    private static let yearLast = regex(#"^([0-9]{1,2})([-/])([0-9]{1,2})\2([0-9]{4})"# + time)
    private static let shortYear = regex(#"^[0-3]?[0-9]([-/])[0-3]?[0-9]\1[0-9]{2}$"#)
    private static let dayName = regex(#"^([0-9]{1,2})([ -])([A-Za-z]{3,9})\2([0-9]{4})$"#)
    private static let nameDay = regex(#"^([A-Za-z]{3,9}) ([0-9]{1,2}),? ([0-9]{4})$"#)

    static func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

    /// The groups of a match, empty for those that took no part.
    static func match(_ regex: NSRegularExpression, _ text: String) -> [String]? {
        guard let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    /// Arabic digits as 0-9, without the marks for the writing direction.
    static func plain(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars where !["\u{200E}", "\u{200F}", "\u{061C}"].contains(scalar) {
            if scalar.properties.generalCategory == .decimalNumber, let digit = scalar.properties.numericValue { out += String(Int(digit)) } else { out.unicodeScalars.append(scalar) }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func date(_ m: [String], dayFirst: Bool = false) -> CellDate? {
        let isYearFirst = m[1].count == 4
        let year = Int(isYearFirst ? m[1] : m[4]) ?? 0, a = Int(isYearFirst ? m[3] : m[1]) ?? 0, b = Int(isYearFirst ? m[4] : m[3]) ?? 0
        var hour = Int(m[5]) ?? 0
        if !m[8].isEmpty {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (m[8].lowercased() == "p" ? 12 : 0)
        }
        return CellDate(year: year, month: dayFirst ? b : a, day: dayFirst ? a : b, hour: hour, minute: Int(m[6]) ?? 0, second: Int(m[7]) ?? 0, hasTime: !m[5].isEmpty)
    }

    private static func named(_ text: String) -> CellDate? {
        let (day, name, year): (String, String, String)
        if let m = match(dayName, text) { (day, name, year) = (m[1], m[3], m[4]) } else if let m = match(nameDay, text) { (day, name, year) = (m[2], m[1], m[3]) } else { return nil }
        guard let month = CellDate.months.firstIndex(where: { $0.lowercased() == name.lowercased() || $0.prefix(3).lowercased() == name.lowercased() }) else { return nil }
        return CellDate(year: Int(year) ?? 0, month: month + 1, day: Int(day) ?? 0)
    }

    /// The order these texts show by themselves.
    private static func shown(_ texts: [String]) -> Order {
        var order = Order.unknown
        for text in texts {
            guard let m = match(yearLast, plain(text)) else { continue }
            let day = date(m, dayFirst: true) != nil, month = date(m) != nil
            if day == month { continue } // both could be, or neither
            let own = day ? Order.dayFirst : .monthFirst
            order = order == .unknown || order == own ? own : .mixed
        }
        return order
    }

    /// The dates among `rows`, and what the model has to know about them. `name` gives a cell its name (row and column from 0);
    /// `there` is the text that is in a column of the sheet already.
    public static func find(in rows: [[String]], name: (Int, Int) -> String, there: (Int) throws -> [String]) rethrows -> (cells: [[CellDate?]], notes: [String]) {
        let width = rows.map(\.count).max() ?? 0
        var cells = rows.map { _ in [CellDate?](repeating: nil, count: width) }
        var notes: [String] = []
        let ofBlock = shown(rows.flatMap { $0 })
        for c in 0..<width {
            var open: [(row: Int, text: String)] = [], bad = open, twoDigits = open
            for r in rows.indices where c < rows[r].count {
                let text = plain(rows[r][c])
                guard (6..<40).contains(text.count) else { continue }
                if let m = match(yearFirst, text) {
                    if let date = date(m) { cells[r][c] = date } else { bad.append((r, text)) }
                } else if let m = match(yearLast, text) {
                    let day = date(m, dayFirst: true), month = date(m)
                    if day == nil, month == nil { if (Int(m[4]) ?? 0) >= 1901 { bad.append((r, text)) } }
                    else if day == nil || month == nil || day == month { cells[r][c] = day ?? month }
                    else { open.append((r, text)) }
                } else if match(shortYear, text) != nil { twoDigits.append((r, text)) }
                else if let date = named(text) { cells[r][c] = date }
            }
            func place(_ some: [(row: Int, text: String)]) -> String {
                name(some[0].row, c) + (some.count == 1 ? "" : some.count == 2 ? " and " + name(some[1].row, c) : " and \(some.count - 1) more below it")
            }
            if let first = bad.first { notes.append("\(place(bad)) left as text: \(first.text) is not a date") }
            if let first = twoDigits.first { notes.append("\(place(twoDigits)) left as text: \(first.text) doesn't say which part is the year. Write dates as yyyy-MM-dd") }
            guard let first = open.first else { continue }
            var order = shown(rows.compactMap { c < $0.count ? $0[c] : nil })
            let isOwn = order != .unknown // it comes from this column, not from a guess
            if !isOwn {
                let before = shown(try there(c))
                if before == .dayFirst || before == .monthFirst { order = before } else if ofBlock != .mixed { order = ofBlock }
            }
            func said(_ dayFirst: Bool) -> String { match(yearLast, first.text).flatMap { date($0, dayFirst: dayFirst) }?.inWords ?? "" }
            if order == .mixed {
                notes.append("\(place(open)) left as text: \(first.text) can be \(said(true)) or \(said(false)), and this column has both orders. Find out which it is and write it again as yyyy-MM-dd")
                continue
            }
            let dayFirst = order != .monthFirst
            for (r, text) in open { cells[r][c] = match(yearLast, text).flatMap { date($0, dayFirst: dayFirst) } }
            if !dayFirst || !isOwn { notes.append("\(place(open)) read as \(dayFirst ? "day/month" : "month/day"): \(first.text) is \(said(dayFirst)). Only if that is wrong, write it again as yyyy-MM-dd") }
        }
        return (cells, notes)
    }

    private static let code = try! NSRegularExpression(pattern: #"^([0-9]{1,4}[ ,]*)?(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[ ,./-]*([0-9]{1,4})?([ ,]+[0-9]{1,4})?$|^[0-9]+e[0-9]+$"#, options: .caseInsensitive)

    /// Whether Excel would make a date or another number of a text that isn't one: 3-4, 1/2, Oct 26, 12E5.
    static func wouldTurn(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let first = text.first else { return false }
        return ("0"..."9").contains(first) && text.contains(where: { $0 == "/" || $0 == "-" }) || match(code, text) != nil
    }

    private static let aside = regex(#""[^"]*"|\[[^\]]*\]|\\."#)
    /// Whether a number format shows a day or a year.
    public static func shows(format: String) -> Bool {
        aside.stringByReplacingMatches(in: format, range: NSRange(format.startIndex..., in: format), withTemplate: "").contains { "yYdD".contains($0) }
    }
}
