import AppKit
import ChefCore

/// The Excel on this Mac, as the work below needs it. The tests put a pretend one in its place: a real event from a test would ask
/// the owner of the Mac for permission.
protocol ExcelDesk: Sendable {
    var isInstalled: Bool { get }
    var isRunning: Bool { get }
    /// Starts Excel without bringing it to the front.
    func start() throws
    /// Whether macOS lets this app tell Excel what to do. The first time, macOS asks the user, and this waits for the answer.
    func mayControl() -> Bool
    /// Opens a file the way the Finder does, so Excel may use it without asking, behind the user's windows.
    func open(_ file: URL) throws
    func send(_ event: NSAppleEventDescriptor, _ timeout: TimeInterval) throws -> NSAppleEventDescriptor
    /// Ends the Excel that `start` started, unless the user looks at it now.
    func leave()
    func wait(_ seconds: TimeInterval)
}

/// Reads and fills in cells through Excel itself, with Apple Events: no window comes to the front and the mouse stays where it is.
/// The same rules as on Windows (`DirectFiles.cs`). What is only on the disk is read without Excel.
final class MacExcel: @unchecked Sendable {
    static let bundle = "com.microsoft.Excel"
    @MainActor static var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil }

    /// macOS doesn't let us, or Excel isn't there: the work goes on in its window, and the user hears why.
    enum Unreachable: Error { case notThere, notAllowed }

    private let desk: ExcelDesk
    private let events: ExcelEvents
    /// One job at a time, away from the main thread: Excel may take seconds.
    private let queue = DispatchQueue(label: "chef.excel", qos: .userInitiated)
    private var own = OwnCells() // only on the queue
    static let mostCells = 50_000, longestOpening: TimeInterval = 30

    init(desk: ExcelDesk) {
        self.desk = desk
        events = ExcelEvents(send: desk.send, target: NSAppleEventDescriptor(bundleIdentifier: Self.bundle))
    }

    func taskStarted() { queue.async { self.own.taskStarted() } }

    private func away<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            queue.async { done.resume(with: Result { try Self.explained(work) }) }
        }
    }

    /// Excel's own errors in words the model can use.
    private static func explained<T>(_ work: () throws -> T) throws -> T {
        do { return try work() } catch let problem as ExcelEvents.Problem {
            switch problem.code {
            case ExcelEvents.Problem.notAllowed: throw Unreachable.notAllowed
            case ExcelEvents.Problem.noAnswer: throw DirectFailure("Excel didn't answer; it may be asking something, or a cell is being edited. Look at its window")
            case ExcelEvents.Problem.notRunning, ExcelEvents.Problem.connectionGone: throw DirectFailure("Excel was closed in the middle of it; look at the file before you write again")
            default: throw DirectFailure("Excel says: \(problem.message)")
            }
        }
    }

    // MARK: Which workbook

    /// The workbook as it is open in Excel right now.
    private func openNow(_ path: String) throws -> ExcelEvents.Thing? {
        for i in 0..<(try events.count(.workbook, in: .app)) {
            let book = ExcelEvents.Thing.app.at(.workbook, i + 1)
            // By its name from here on: the order changes when a window comes to the front.
            if Self.isSame(try events.text(book, .fullName), path) { return .app.named(.workbook, try events.text(book, .name)) }
        }
        return nil
    }

    /// Whether Excel's name for an open workbook means this file: a path, an old one with colons, or an address on the web for a folder that OneDrive keeps.
    static func isSame(_ name: String, _ path: String) -> Bool {
        func plain(_ text: String) -> String { text.precomposedStringWithCanonicalMapping.lowercased() }
        if plain(name) == plain(path) { return true }
        if name.lowercased().hasPrefix("https://") {
            // …/Library/CloudStorage/OneDrive-Personal/Desktop/a.xlsx is https://d.docs.live.net/12ab/Desktop/a.xlsx
            let parts = path.split(separator: "/").map(String.init)
            guard let cloud = parts.firstIndex(where: { $0.hasPrefix("OneDrive") }), cloud + 1 < parts.count, let web = name.removingPercentEncoding else { return false }
            return plain(web).hasSuffix("/" + plain(parts[(cloud + 1)...].joined(separator: "/")))
        }
        // "Macintosh HD:Users:me:a.xlsx": the disk first, and a "/" in a name is a ":" here.
        guard !name.hasPrefix("/"), let end = name.firstIndex(of: ":") else { return false }
        let inside = "/" + String(name[name.index(after: end)...].map { $0 == ":" ? "/" : $0 == "/" ? ":" : $0 })
        return plain(path) == plain(inside) || plain(path) == plain("/Volumes/" + name[..<end] + inside)
    }

    private func sheets(of book: ExcelEvents.Thing) throws -> [String] {
        try (0..<(try events.count(.worksheet, in: book))).map { try events.text(book.at(.worksheet, $0 + 1), .name) }
    }

    private func allowed() throws { if !desk.mayControl() { throw Unreachable.notAllowed } }

    // MARK: Reading

    /// What is in the cells: as Excel has it open now, else as it was last saved.
    func read(_ file: URL, range: String) async throws -> String {
        try await away { [self] in
            let area = range.isEmpty ? nil : try CellArea(range)
            // Without permission the saved file is still there to read.
            if desk.isRunning, desk.mayControl(), let book = try openNow(file.path) { return try readOpen(book, area) }
            guard ["xlsx", "xlsm"].contains(file.pathExtension.lowercased()) else { throw DirectFailure("only .xlsx files can be read this way; use file read for csv") }
            let saved = try WorkbookFile(file)
            guard let area else { return try saved.text }
            return Cells.table(try saved.cells(of: area.sheet), from: area.from, to: area.to ?? area.from)
        }
    }

    private func readOpen(_ book: ExcelEvents.Thing, _ area: CellArea?) throws -> String {
        var from = CellPlace(1, 1), to = from
        let page: ExcelEvents.Thing
        if let area {
            let names = try sheets(of: book)
            guard let name = area.sheet.isEmpty ? names.first : names.first(where: { $0.lowercased() == area.sheet.lowercased() }) else { throw DirectFailure("there is no sheet “\(area.sheet)”; there are: \(names.joined(separator: ", "))") }
            page = book.named(.worksheet, name)
            (from, to) = (area.from, area.to ?? area.from)
        } else {
            page = book.named(.worksheet, try events.text(try events.thing(book, .activeSheet) ?? book.at(.worksheet, 1), .name))
            if let used = try events.thing(page, .usedRange), let filled = try? CellArea(try events.address(of: used)) { (from, to) = (filled.from, filled.to ?? filled.from) }
        }
        (from, to) = (CellPlace(min(from.row, to.row), min(from.column, to.column)), CellPlace(max(from.row, to.row), max(from.column, to.column)))
        if (to.row - from.row + 1) * (to.column - from.column + 1) > 40_000 { to = CellPlace(min(to.row, from.row + 399), min(to.column, from.column + 59)) }
        let range = page.named(.range, "\(from.name):\(to.name)"), rows = to.row - from.row + 1, columns = to.column - from.column + 1
        let answer = try events.get(range, .value)
        var cells = ExcelEvents.cells(answer, from: from, rows: rows, columns: columns)
        // Excel gives no value for an error such as #N/A, but shows it.
        for (place, text) in ExcelEvents.cells(try events.get(range, .shownText), from: from, rows: rows, columns: columns) where cells[place] == nil && text.hasPrefix("#") { cells[place] = text }
        return Cells.table(cells)
    }

    // MARK: Writing

    /// How many of the cells `text` goes into hold something this task didn't write.
    func filled(_ file: URL, at: String, text: String) async throws -> Int {
        try await away { [self] in
            let (area, rows, to) = try Self.block(file, at: at, text: text)
            guard desk.isInstalled else { throw Unreachable.notThere }
            if desk.isRunning {
                try allowed()
                if let book = try openNow(file.path) {
                    let sheet = try sheets(of: book).first { area.sheet.isEmpty || $0.lowercased() == area.sheet.lowercased() }
                    _ = try dates(in: rows, area.from, sheet.map { book.named(.worksheet, $0) }) // refused before anybody is asked
                    guard let sheet else { return 0 }
                    return own.ofOthers(try formulas(book.named(.worksheet, sheet), area.from, to, rows), file: file.path, sheet: sheet)
                }
            }
            func known(_ there: (Int) -> [String]) throws { _ = try CellDates.find(in: rows, name: { CellPlace(area.from.row + $0, area.from.column + $1).name }, there: there) }
            guard FileManager.default.fileExists(atPath: file.path) else { try known { _ in [] }; return 0 }
            let saved = try WorkbookFile(file)
            guard let sheet = saved.name(of: area.sheet) else { try known { _ in [] }; return 0 }
            let all = try saved.cells(of: sheet, asWritten: true)
            try known { column in all.filter { $0.key.column == area.from.column + column }.map(\.value) }
            let there = all.filter { (area.from.row...to.row).contains($0.key.row) && (area.from.column...to.column).contains($0.key.column) }
            return own.ofOthers(there, file: file.path, sheet: sheet)
        }
    }

    /// Fills in the cells and says what came of it. A workbook the user has open stays open and unsaved; any other is opened, saved and closed.
    func write(_ file: URL, at: String, text: String) async throws -> String {
        try await away { [self] in
            let (area, rows, to) = try Self.block(file, at: at, text: text)
            let place = "\(area.from.name):\(to.name)"
            guard desk.isInstalled else { throw Unreachable.notThere }
            let isStarted = !desk.isRunning
            if isStarted { try desk.start() }
            defer { if isStarted { desk.leave() } }
            try allowed()
            if let book = try openNow(file.path) {
                let more = try fill(book, area, rows, to, file)
                return "filled in \(place) in the workbook that is open in Excel; it is not saved yet\(more)"
            }

            let isNew = !FileManager.default.fileExists(atPath: file.path), empty = WorkbookFile.empty(sheet: area.sheet.isEmpty ? "Sheet1" : area.sheet)
            if isNew {
                guard area.sheet.isEmpty || CellArea.mayBeNamed(area.sheet) else { throw DirectFailure("“\(area.sheet)” can't be the name of a sheet") }
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try empty.write(to: file, options: .withoutOverwriting)
            } else { _ = try WorkbookFile(file) } // a locked one would ask for its password
            // Nothing was written into the new one: it doesn't stay behind.
            defer { if isNew, (try? Data(contentsOf: file)) == empty { try? FileManager.default.removeItem(at: file) } }

            try desk.open(file)
            let book = try opened(file)
            var isClosed = false
            defer { if !isClosed { try? events.close(book) } }
            if try events.get(book, .readOnly)?.booleanValue == true { throw DirectFailure("that workbook is in use or read-only, so nothing was written") }
            let more = try fill(book, area, rows, to, file)
            try events.save(book)
            try? events.close(book) // what was saved is saved
            isClosed = true
            return "filled in \(place) of \(file.lastPathComponent) and saved it\(more)"
        }
    }

    private static func block(_ file: URL, at: String, text: String) throws -> (CellArea, [[String]], CellPlace) {
        let area = try CellArea(at)
        var lines = text.replacingOccurrences(of: "\r", with: "").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while lines.count > 1, lines.last == "" { lines.removeLast() }
        var rows = lines.map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        let width = rows.map(\.count).max() ?? 1
        guard rows.count * width <= mostCells else { throw DirectFailure("that is too much for one go; write fewer rows at a time") }
        guard ["xlsx", "xlsm"].contains(file.pathExtension.lowercased()) else { throw DirectFailure("only .xlsx files can be filled in this way") }
        for i in rows.indices { rows[i] += [String](repeating: "", count: width - rows[i].count) }
        return (area, rows, CellPlace(area.from.row + rows.count - 1, area.from.column + width - 1))
    }

    /// Waits until Excel has the file open.
    private func opened(_ file: URL) throws -> ExcelEvents.Thing {
        var waited: TimeInterval = 0
        while true {
            // While it starts or loads, Excel doesn't take every event.
            do { if let book = try openNow(file.path) { return book } } catch let problem as ExcelEvents.Problem where problem.code != ExcelEvents.Problem.notAllowed {}
            guard waited < Self.longestOpening else { throw DirectFailure("Excel didn't open “\(file.lastPathComponent)”; it may be asking something. Look at its window") }
            desk.wait(0.25)
            waited += 0.25
        }
    }

    private func formulas(_ page: ExcelEvents.Thing, _ from: CellPlace, _ to: CellPlace, _ rows: [[String]]) throws -> [CellPlace: String] {
        ExcelEvents.cells(try events.get(page.named(.range, "\(from.name):\(to.name)"), .formula), from: from, rows: rows.count, columns: rows[0].count, withEmpty: true)
    }

    private func dates(in rows: [[String]], _ from: CellPlace, _ page: ExcelEvents.Thing?) throws -> (cells: [[CellDate?]], notes: [String]) {
        try CellDates.find(in: rows, name: { CellPlace(from.row + $0, from.column + $1).name }) { column in
            // The text that is in this column already.
            guard let page, let used = try events.thing(page, .usedRange), let filled = try? CellArea(try events.address(of: used)) else { return [] }
            let first = filled.from.row, last = min(filled.to?.row ?? first, first + 19_999), letters = CellPlace.letters(from.column + column)
            return Array(ExcelEvents.cells(try events.get(page.named(.range, "\(letters)\(first):\(letters)\(last)"), .value), from: CellPlace(first, 1), rows: last - first + 1, columns: 1).values)
        }
    }

    /// Gives what the model has to know about the cells, on lines of their own.
    private func fill(_ book: ExcelEvents.Thing, _ area: CellArea, _ rows: [[String]], _ to: CellPlace, _ file: URL) throws -> String {
        let names = try sheets(of: book)
        var sheet = area.sheet.isEmpty ? names.first ?? "" : names.first { $0.lowercased() == area.sheet.lowercased() } ?? ""
        let (dates, notes) = try dates(in: rows, area.from, sheet.isEmpty ? nil : book.named(.worksheet, sheet)) // before anything changes
        if sheet.isEmpty {
            guard CellArea.mayBeNamed(area.sheet), let last = names.last else { throw DirectFailure("“\(area.sheet)” can't be the name of a sheet") }
            guard let added = try events.addSheet(after: book.named(.worksheet, last)) else { throw DirectFailure("Excel didn't add the sheet") }
            try events.set(added, .name, to: area.sheet)
            sheet = area.sheet
        }
        let page = book.named(.worksheet, sheet), from = area.from
        func range(_ first: Int, _ last: Int, _ column: Int, _ kind: ExcelEvents.Kind = .range) -> ExcelEvents.Thing {
            page.named(kind, "\(CellPlace(from.row + first, from.column + column).name):\(CellPlace(from.row + last, from.column + column).name)")
        }

        var typed = rows.map { $0.map(Cells.typed) }
        let runs = Self.runs(dates)
        if !runs.isEmpty {
            let early = try events.get(book, .counts1904)?.booleanValue == true ? 1462.0 : 0
            for run in runs {
                var isShown = true
                // A look for dates that is there already stays.
                func look(_ first: Int, _ last: Int) throws {
                    let answer = try events.get(range(first, last, run.column), .numberFormat)
                    if let answer, !ExcelEvents.isMissing(answer), let format = answer.stringValue {
                        if !CellDates.shows(format: format) { try events.set(range(first, last, run.column), .numberFormat, to: run.hasTime ? "yyyy-mm-dd hh:mm" : "yyyy-mm-dd") }
                    } else if first < last { // different ones
                        let middle = (first + last) / 2
                        try look(first, middle)
                        try look(middle + 1, last)
                    }
                }
                do { try look(run.first, run.last) } catch let problem as ExcelEvents.Problem where problem.code != ExcelEvents.Problem.notAllowed && problem.code != ExcelEvents.Problem.noAnswer { isShown = false } // a protected sheet: Excel gives the look itself
                for r in run.first...run.last {
                    guard let date = dates[r][run.column] else { continue }
                    typed[r][run.column] = isShown ? Cells.text(of: date.serial - early) : String(format: "%04d-%02d-%02d", date.year, date.month, date.day) + (date.hasTime ? String(format: " %02d:%02d", date.hour, date.minute) : "")
                }
            }
        }

        // In pieces: one event holds only so much.
        let most = max(1, 10_000 / typed[0].count)
        for first in stride(from: 0, to: typed.count, by: most) {
            let last = min(first + most, typed.count) - 1
            try events.set(page.named(.range, "\(CellPlace(from.row + first, from.column).name):\(CellPlace(from.row + last, to.column).name)"), .formula, to: ExcelEvents.grid(Array(typed[first...last])))
        }
        // Dates that would only show as ###.
        for run in runs where (try? events.text(range(run.first, run.first, run.column), .shownText))?.hasPrefix("#") == true { try? events.fitColumns(range(run.first, run.last, run.column, .columns)) }
        own.wrote(try formulas(page, from, to, rows), file: file.path, sheet: sheet)
        return notes.prefix(12).map { "\n" + $0 }.joined()
    }

    private static func runs(_ dates: [[CellDate?]]) -> [(column: Int, first: Int, last: Int, hasTime: Bool)] {
        var runs: [(column: Int, first: Int, last: Int, hasTime: Bool)] = []
        for column in 0..<(dates.first?.count ?? 0) {
            for row in dates.indices {
                guard let date = dates[row][column] else { continue }
                if let last = runs.last, last.column == column, last.last == row - 1, last.hasTime == date.hasTime { runs[runs.count - 1].last = row } else { runs.append((column, row, row, date.hasTime)) }
            }
        }
        return runs
    }
}

/// The real one.
final class ExcelOnThisMac: ExcelDesk, @unchecked Sendable {
    /// A test that reached for the real Excel would put a question of macOS in front of the user.
    private static let isTest = NSClassFromString("XCTestCase") != nil
    private var isStartedByUs = false // only on the queue of `MacExcel`

    private var app: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: MacExcel.bundle) }
    var isInstalled: Bool { app != nil }
    private var running: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: MacExcel.bundle).first { !$0.isTerminated } }
    var isRunning: Bool { running != nil }

    private func open(_ files: [URL]) throws {
        guard !Self.isTest, let app else { throw MacExcel.Unreachable.notThere }
        let how = NSWorkspace.OpenConfiguration()
        (how.activates, how.hides, how.addsToRecentItems) = (false, isStartedByUs, false)
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var problem: Error?
        let finish: @Sendable (NSRunningApplication?, Error?) -> Void = { _, error in problem = error; done.signal() }
        if files.isEmpty { NSWorkspace.shared.openApplication(at: app, configuration: how, completionHandler: finish) } else { NSWorkspace.shared.open(files, withApplicationAt: app, configuration: how, completionHandler: finish) }
        guard done.wait(timeout: .now() + 40) == .success else { throw DirectFailure("Excel didn't start") }
        if let problem { throw DirectFailure("Excel didn't open it: \(problem.localizedDescription)") }
    }

    func start() throws { isStartedByUs = true; try open([]) }
    func open(_ file: URL) throws { try open([file]) }

    func mayControl() -> Bool {
        guard !Self.isTest, let target = NSAppleEventDescriptor(bundleIdentifier: MacExcel.bundle).aeDesc else { return false }
        // Right after its start Excel may not be known yet.
        for _ in 0..<20 {
            let answer = AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, true)
            if answer != OSStatus(procNotFound) { return answer == noErr }
            wait(0.25)
        }
        return false
    }

    func send(_ event: NSAppleEventDescriptor, _ timeout: TimeInterval) throws -> NSAppleEventDescriptor {
        guard !Self.isTest else { throw MacExcel.Unreachable.notAllowed }
        do { return try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: timeout) }
        catch let error as NSError { throw ExcelEvents.Problem(code: error.code, message: error.localizedDescription) }
    }

    func leave() {
        guard isStartedByUs else { return }
        isStartedByUs = false
        // Shown or in front: the user works in it now.
        if let app = running, app.isHidden, !app.isActive { app.terminate() }
    }

    func wait(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
}
