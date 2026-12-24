import ChefCore
import Foundation
import XCTest
@testable import ChefDriver

/// Two whole interfaces, one in Arabic and one in English: nothing of the one stands on a page of the other.
@MainActor
final class LanguageTests: XCTestCase {
    override func tearDown() { MainActor.assumeIsolated { CalmLook.preview = nil } }

    private func speak(_ language: String) { CalmLook.preview = [CalmLook.Key.language: language] }
    private static func isArabic(_ text: String) -> Bool { text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) } }

    /// The names of what can be chosen, and what stands under them.
    private var words: [String] {
        // One after the other: all in one expression is too much for an older compiler.
        var all: [String] = SettingsTab.allCases.flatMap { [$0.title, $0.tagline] }
        all += SetupStep.allCases.flatMap { [$0.title, $0.text] }
        all += PermissionKind.allCases.flatMap { [$0.displayName, $0.purpose] }
        all += MouseSpeed.allCases.map(\.displayName)
        all += ProviderImageMode.allCases.map(\.displayName)
        all += VoiceAccuracy.allCases.map(\.shownName)
        all += HandLesson.allCases.flatMap { [$0.title, $0.how] }
        all += ["low", "medium", "high", "xhigh", "max"].map(AppSettings.effortName)
        all += ModelPreset.all.map(\.shownNote).filter { !$0.isEmpty }
        let states: [VoiceModelState] = [.notDownloaded, .notLoaded, .downloading(0.4), .preparing, .ready]
        all += states.map(\.shownText)
        return all
    }

    func testEveryNameHasBothLanguagesAndNeverBothAtOnce() {
        speak("ar")
        for text in words { XCTAssertTrue(Self.isArabic(text), text) }
        speak("en")
        for text in words { XCTAssertFalse(Self.isArabic(text), text) }
    }

    func testTheWholeAppChangesItsLanguageAtOnce() {
        speak("ar")
        XCTAssertEqual(L("Settings", "الإعدادات"), "الإعدادات")
        XCTAssertEqual(CalmWords.step("Knead the dough", true), "شغال على الخطوة دي", "a step without Arabic isn't shown in English")
        XCTAssertEqual(CalmWords.step("بجمع الفواتير", true), "بجمع الفواتير")
        XCTAssertEqual([1, 2, 5, 12].map { counted($0, "tasks", one: "مهمة", two: "مهمتين", few: "مهام", many: "مهمة") }, ["مهمة", "مهمتين", "5 مهام", "12 مهمة"])
        CalmLook.setLanguage("en")
        XCTAssertEqual(L("Settings", "الإعدادات"), "Settings")
        XCTAssertEqual(CalmWords.step("Knead the dough", false), "Knead the dough")
        XCTAssertEqual(VoiceAnswerHint.shown((arabic: "برتقال", english: "orange")), "orange")
    }

    /// Whoever adds a sentence to a page has to write it in both languages.
    func testNoPageHasASentenceInOneLanguageOnly() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/ChefDriver")
        let shows = try NSRegularExpression(pattern: #"(?:Text|Button|Section|LabeledContent|TextField|SecureField|Toggle|Label|Link|title|detail|help|accessibilityLabel|confirmationDialog|prompt|say|placeholder)(?:\(|: )"(?=[^"]*\p{L}{2})([^"]*)""#)
        let names = ["Claude Code", "http://127.0.0.1:8000/v1", "9:00"]
        for part in ["UI", "Hands"] {
            for file in try FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent(part), includingPropertiesForKeys: nil) where file.pathExtension == "swift" && file.lastPathComponent != "HandChecks.swift" {
                for (i, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !line.contains("StatusMenuItem(") {
                    for match in shows.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                        let text = String(line[Range(match.range(at: 1), in: line)!])
                        XCTAssertTrue(names.contains(text) || !text.replacing(#/\\\([^)]*\)/#, with: "").contains(#/\p{L}{2}/#), "\(file.lastPathComponent):\(i + 1) “\(text)” is no L(…, …)")
                    }
                }
            }
        }
    }
}
