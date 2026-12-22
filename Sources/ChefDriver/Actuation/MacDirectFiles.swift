import AppKit
import ChefCore
import PDFKit

/// The parts of the short way that need the Mac: the Trash, and the text of documents. Excel isn't reached directly here yet.
@MainActor
final class MacDirectFiles: DirectHost {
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
        default: throw DirectFailure(".\(url.pathExtension) files can't be read directly on the Mac; open it in its app")
        }
    }

    func readCells(_ path: String, range: String) async throws -> String { throw DirectFailure("Excel can't be reached directly on the Mac yet; use its window") }
    func writeCells(_ path: String, at: String, text: String, onlyCount: Bool) async throws -> (filled: Int, note: String) { throw DirectFailure("Excel can't be reached directly on the Mac yet; use its window") }
}
