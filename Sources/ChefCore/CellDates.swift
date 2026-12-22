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
    /// yyyy-MM-dd, which means the same everywhere.
    public var iso: String { String(format: "%04d-%02d-%02d", year, month, day) + (hasTime ? String(format: " %02d:%02d", hour, minute) + (second > 0 ? String(format: ":%02d", second) : "") : "") }
}

/// Dates on their way into cells. Excel reads 05/10/2026 as May 10 on every computer and leaves 13/10/2026 as text, without a word.
/// Here the order never depends on the computer: yyyy-MM-dd is what it says; with the year last, another date there with a day above 12
/// shows which number is the day. How that was read is told to the model, and when nothing shows it, nothing is written.
/// (The same rules as `CellDates.cs`.)
public enum CellDates {
    private enum Order { case unknown, dayFirst, monthFirst, mixed }

    private static let time = #"(?:[ T]+([0-9]{1,2}):([0-9]{2})(?::([0-9]{2}))?(?: ?([AaPp])[Mm])?)?$"#
    private static let yearFirst = regex(#"^([0-9]{4})([-/.])([0-9]{1,2})\2([0-9]{1,2})"# + time)
    private static let yearLast = regex(#"^([0-9]{1,2})([-/.])([0-9]{1,2})\2([0-9]{4})"# + time)
    private static let shortYear = regex(#"^([0-9]{1,2})([-/])([0-9]{1,2})\2([0-9]{2})$"#)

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

    /// "5 October 2026", "Oct 5, 2026", "٥ أكتوبر ٢٠٢٦"
    private static func named(_ text: String) -> CellDate? {
        guard !text.hasPrefix("'"), !text.hasPrefix("="), text.suffix(4).allSatisfy(\.isNumber) else { return nil }
        let words = SpokenWords.of(text)
        guard words.count == 3, words[2].count == 4, let year = Int(words[2]) else { return nil }
        if let day = Int(words[0]), let month = months[words[1]] { return CellDate(year: year, month: month, day: day) }
        if let day = Int(words[1]), let month = months[words[0]] { return CellDate(year: year, month: month, day: day) }
        return nil
    }
    private static let months: [String: Int] = {
        var all: [String: Int] = [:]
        for (i, names) in ["january jan يناير", "february feb فبراير", "march mar مارس", "april apr ابريل", "may مايو", "june jun يونيو يونيه", "july jul يوليو يوليه", "august aug اغسطس",
                           "september sep sept سبتمبر", "october oct اكتوبر", "november nov نوفمبر", "december dec ديسمبر"].enumerated() { for name in names.split(separator: " ") { all[String(name)] = i + 1 } }
        return all
    }()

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
    /// `there` is the text that is in a column of the sheet already; nil when it isn't known here: then a date that nothing else shows the order of is left
    /// to whoever can look into the sheet. Nothing is guessed: a `DirectFailure` says which date can't be known.
    public static func find(in rows: [[String]], name: (Int, Int) -> String, there: (Int) throws -> [String]?) throws -> (cells: [[CellDate?]], notes: [String]) {
        let width = rows.map(\.count).max() ?? 0
        var cells = rows.map { _ in [CellDate?](repeating: nil, count: width) }
        var notes: [String] = []
        for c in 0..<width {
            var open: [(row: Int, text: String)] = [], bad = open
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
                } else if let m = match(shortYear, text), let a = Int(m[1]), let b = Int(m[3]), let last = Int(m[4]),
                          let one = CellDate(year: 2000 + last, month: b, day: a) ?? CellDate(year: 2000 + last, month: a, day: b) ?? CellDate(year: 2000 + a, month: b, day: last) {
                    throw unclear(text, name(r, c), "\(one.inWords) or in another order")
                }
                else if let date = named(text) { cells[r][c] = date }
            }
            func place(_ some: [(row: Int, text: String)]) -> String {
                name(some[0].row, c) + (some.count == 1 ? "" : some.count == 2 ? " and " + name(some[1].row, c) : " and \(some.count - 1) more below it")
            }
            if let first = bad.first { notes.append("\(place(bad)) left as text: \(first.text) is not a date") }
            guard let first = open.first else { continue }
            var order = shown(rows.compactMap { c < $0.count ? $0[c] : nil })
            var proof = "as another date in this column shows"
            var isLeft = false
            if order == .unknown {
                if let texts = try there(c) { (order, proof) = (shown(texts), "as a date that is in this column already shows") } else { isLeft = true }
            }
            func said(_ text: String, _ dayFirst: Bool) -> String { match(yearLast, text).flatMap { date($0, dayFirst: dayFirst) }?.inWords ?? "" }
            guard order == .dayFirst || order == .monthFirst else {
                // "1.2.2026" may as well be a version, and Excel leaves it alone.
                if let sure = open.first(where: { !$0.text.contains(".") }), !isLeft { throw unclear(sure.text, name(sure.row, c), "\(said(sure.text, true)) or as \(said(sure.text, false))") }
                continue
            }
            let dayFirst = order == .dayFirst
            for (r, text) in open { cells[r][c] = match(yearLast, text).flatMap { date($0, dayFirst: dayFirst) } }
            notes.append("\(place(open)) read as \(dayFirst ? "day/month" : "month/day"), \(proof): \(first.text) is \(said(first.text, dayFirst)). Only if that is wrong, write it again as yyyy-MM-dd")
        }
        return (cells, notes)
    }

    private static func unclear(_ text: String, _ place: String, _ ways: String) -> DirectFailure {
        DirectFailure("“\(text)” (\(place)) can be read as \(ways), so nothing was written. Write every date as yyyy-MM-dd. Other dates where it comes from often show which number is the day; "
                      + "when nothing shows it, ask the user. To keep it as plain text, write '\(text)")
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
