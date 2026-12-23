import AppKit
import ChefCore
import PDFKit

/// The parts of the short way that need the Mac: the Trash, the text of documents, and cells in Excel.
@MainActor
final class MacDirectFiles: DirectHost {
    private let excel: MacExcel
    /// Says something to the user, once in a task.
    var tellUser: (String) -> Void = { _ in }
    private var isTold = false

    init(excel: MacExcel = MacExcel(desk: ExcelOnThisMac())) { self.excel = excel }

    func taskStarted() {
        isTold = false
        excel.taskStarted()
    }

    func trash(_ path: String) async throws {
        do { try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) }
        catch { throw DirectFailure("the Mac didn't move it to the Trash: \(error.localizedDescription)") }
    }

    func documentText(_ path: String) async throws -> String {
        let url = URL(fileURLWithPath: path)
        switch url.pathExtension.lowercased() {
        case "pdf":
            guard let text = PDFDocument(url: url)?.string else { throw DirectFailure("this PDF can't be read") }
            return text
        case "docx", "doc", "rtf", "odt":
            do { return try NSAttributedString(url: url, options: [:], documentAttributes: nil).string }
            catch { throw DirectFailure("this document can't be read: \(error.localizedDescription)") }
        case "xlsx", "xlsm": return try await Task.detached(priority: .userInitiated) { try WorkbookFile(url).text }.value
        default: throw DirectFailure(".\(url.pathExtension) files can't be read directly on the Mac; open it in its app")
        }
    }

    func readCells(_ path: String, range: String) async throws -> String {
        try await throughExcel { try await self.excel.read(URL(fileURLWithPath: path), range: range) }
    }

    func writeCells(_ path: String, at: String, text: String, onlyCount: Bool) async throws -> (filled: Int, note: String) {
        let file = URL(fileURLWithPath: path)
        return try await throughExcel {
            if onlyCount { return (try await self.excel.filled(file, at: at, text: text), "") }
            return (0, try await self.excel.write(file, at: at, text: text))
        }
    }

    static let notThere = (user: (ar: "مش لاقي Excel على الماك، فهكمّل من غيره.", en: "Excel isn't on this Mac, so I'll go on without it."), model: "Excel isn't installed on this Mac; use another app")
    static let notAllowed = (user: (ar: "الماك مش سامح لي أكلم Excel مباشرة، فهكمّل بالماوس. تقدر تسمح لي من إعدادات النظام ← الخصوصية والأمان ← التشغيل الآلي (Automation).",
                                    en: "The Mac doesn't let me talk to Excel directly, so I'll use the mouse. You can allow it in System Settings › Privacy & Security › Automation."),
                             model: "macOS doesn't allow Excel to be reached directly, and the user was told so; go on in Excel's window with the mouse and keyboard, and don't try excel commands again in this task")

    private func throughExcel<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch let why as MacExcel.Unreachable { throw stopped(why == .notThere ? Self.notThere : Self.notAllowed) }
    }

    private func stopped(_ why: (user: (ar: String, en: String), model: String)) -> DirectFailure {
        if !isTold { tellUser(CalmLook.speaksArabic ? why.user.ar : why.user.en) }
        isTold = true
        return DirectFailure(why.model)
    }
}
