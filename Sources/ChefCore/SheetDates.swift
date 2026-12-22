import Foundation

/// Dates on their way into a spreadsheet. Excel reads "05/10/2026" by the computer's region: here 5 October, there 10 May,
/// and says nothing about it. So a date goes in as year-month-day, which means the same everywhere, and one that can be read
/// in two ways doesn't go in at all.
public enum SheetDates {
    /// Rows by line, cells by tab. `note`: how dates were read that needed a second look.
    public static func clean(_ text: String) throws -> (text: String, note: String?) {
        var rows = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { $0.components(separatedBy: "\t") }
        var notes: [String] = []
        for column in 0..<(rows.map(\.count).max() ?? 0) {
            let cells = rows.indices.compactMap { row in column < rows[row].count ? read(rows[row][column]).map { (row, $0) } : nil }
            // Other dates in the same column can show which number is the day: "23/10/2026".
            let dayFirst = cells.first { if case .certain(_, true) = $0.1 { return true } else { return false } }
            let monthFirst = cells.first { if case .certain(_, false) = $0.1 { return true } else { return false } }
            for (row, date) in cells {
                switch date {
                case .clear(let iso), .certain(let iso, _): rows[row][column] = iso
                case let .either(dayIsFirst, monthIsFirst):
                    let cell = rows[row][column].trimmingCharacters(in: .whitespaces)
                    guard let monthIsFirst, let proof = dayFirst ?? monthFirst, dayFirst == nil || monthFirst == nil else {
                        throw DirectFailure("“\(cell)” can be read as \(dayIsFirst)\(monthIsFirst.map { " or as \($0)" } ?? " or in another order"), so nothing was written. Write every date as yyyy-mm-dd. "
                                            + "Other dates where it comes from often show which number is the day; when nothing shows it, ask the user. To keep it as plain text, write '\(cell)")
                    }
                    if notes.count < 2, !notes.contains(where: { $0.contains(proof.1.iso) }) {
                        notes.append("dates like \(cell) were read \(dayFirst != nil ? "day first" : "month first"), as \(proof.1.iso) in the same column shows")
                    }
                    rows[row][column] = dayFirst != nil ? dayIsFirst : monthIsFirst
                }
            }
        }
        return (rows.map { $0.joined(separator: "\t") }.joined(separator: "\n"), notes.isEmpty ? nil : notes.joined(separator: "; "))
    }

    private enum Found {
        /// Year first, or the month as a word.
        case clear(String)
        /// Only one order gives a date.
        case certain(String, dayFirst: Bool)
        /// Both orders do; `monthIsFirst` is nil when even the year isn't sure ("05/10/26").
        case either(String, monthIsFirst: String?)
        var iso: String { switch self { case .clear(let iso), .certain(let iso, _), .either(let iso, _): return iso } }
    }

    private static func read(_ cell: String) -> Found? {
        var text = western(cell.trimmingCharacters(in: .whitespaces)), time = ""
        guard text.count >= 6, text.count <= 40, text.contains(where: \.isNumber), !text.hasPrefix("="), !text.hasPrefix("'") else { return nil }
        if let at = text.range(of: #"[ T]\d{1,2}:\d{2}(:\d{2})?$"#, options: .regularExpression) {
            time = " " + text[at].dropFirst()
            if time.count == 5 || time.count == 8 { time = " 0" + time.dropFirst() }
            text = String(text[..<at.lowerBound])
        }
        func date(_ year: Int, _ month: Int, _ day: Int) -> String? {
            guard (1901...9999).contains(year), (1...12).contains(month), day >= 1,
                  day <= [31, year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1] else { return nil }
            return String(format: "%04d-%02d-%02d", year, month, day) + time
        }
        if text.range(of: #"^\d{1,4}([/.\-])\d{1,2}\1\d{1,4}$"#, options: .regularExpression) != nil {
            let parts = text.split(whereSeparator: { "/.-".contains($0) }).map(String.init), n = parts.compactMap { Int($0) }
            guard n.count == 3 else { return nil }
            if parts[0].count == 4 { return parts[2].count <= 2 ? date(n[0], n[1], n[2]).map(Found.clear) : nil }
            guard parts[0].count <= 2 else { return nil }
            if parts[2].count == 4 {
                switch (date(n[2], n[1], n[0]), date(n[2], n[0], n[1])) {
                case let (a?, b?): return a == b ? .clear(a) : .either(a, monthIsFirst: b)
                case let (a?, nil): return .certain(a, dayFirst: true)
                case let (nil, b?): return .certain(b, dayFirst: false)
                case (nil, nil): return nil
                }
            }
            // "5.10.26" may as well be a version; with a slash or a line Excel makes a date of it.
            guard parts[2].count == 2, !text.contains(".") else { return nil }
            return (date(2000 + n[2], n[1], n[0]) ?? date(2000 + n[2], n[0], n[1]) ?? date(2000 + n[0], n[1], n[2])).map { .either($0, monthIsFirst: nil) }
        }
        // "5 October 2026", "Oct 5, 2026", "٥ أكتوبر ٢٠٢٦"
        let words = SpokenWords.of(text)
        guard words.count == 3, let year = Int(words[2]), words[2].count == 4 else { return nil }
        if let day = Int(words[0]), let month = months[words[1]] { return date(year, month, day).map(Found.clear) }
        if let day = Int(words[1]), let month = months[words[0]] { return date(year, month, day).map(Found.clear) }
        return nil
    }

    private static let months: [String: Int] = {
        var all: [String: Int] = [:]
        for (i, names) in ["january jan يناير", "february feb فبراير", "march mar مارس", "april apr ابريل", "may مايو", "june jun يونيو يونيه", "july jul يوليو يوليه", "august aug اغسطس",
                           "september sep sept سبتمبر", "october oct اكتوبر", "november nov نوفمبر", "december dec ديسمبر"].enumerated() { for name in names.split(separator: " ") { all[String(name)] = i + 1 } }
        return all
    }()

    /// ٠-٩ and ۰-۹ as 0-9.
    private static func western(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { one in
            (0x0660...0x0669).contains(one.value) ? Unicode.Scalar(one.value - 0x0660 + 48)! : (0x06F0...0x06F9).contains(one.value) ? Unicode.Scalar(one.value - 0x06F0 + 48)! : one
        }))
    }

    /// Whether what is typed now goes into a spreadsheet. `opened`: what this reply opened, which is in front by then.
    static func isSheet(app: String?, opened: String?) -> Bool {
        if let opened = opened?.lowercased() { return opened.contains("excel") || opened.contains(".xls") || opened == "numbers" }
        return ["com.microsoft.excel", "win.excel", "com.apple.iwork.numbers", "com.apple.numbers"].contains(app?.lowercased() ?? "")
    }
}
