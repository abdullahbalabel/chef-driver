import Foundation

/// Dates in text for a spreadsheet, rows by line and cells by tab, as year-month-day (see `CellDates`).
public enum SheetDates {
    /// What is typed into a sheet: nobody sees what is in it already, so a date that can be read in two ways isn't typed at all.
    public static func clean(_ text: String) throws -> String { try clear(text, name: { "line \($0 + 1), cell \($1 + 1)" }, there: { _ in [] }).text }

    /// `there` as in `CellDates.find`.
    static func clear(_ text: String, name: (Int, Int) -> String, there: (Int) throws -> [String]?) throws -> (text: String, notes: [String]) {
        var rows = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { $0.components(separatedBy: "\t") }
        let (dates, notes) = try CellDates.find(in: rows, name: name, there: there)
        for r in rows.indices { for c in rows[r].indices { if let date = dates[r][c] { rows[r][c] = date.iso } } }
        return (rows.map { $0.joined(separator: "\t") }.joined(separator: "\n"), notes)
    }

    /// Whether what is typed now goes into a spreadsheet. `opened`: what this reply opened, which is in front by then.
    static func isSheet(app: String?, opened: String?) -> Bool {
        if let opened = opened?.lowercased() { return opened.contains("excel") || opened.contains(".xls") || opened == "numbers" }
        return ["com.microsoft.excel", "win.excel", "com.apple.iwork.numbers", "com.apple.numbers"].contains(app?.lowercased() ?? "")
    }
}
