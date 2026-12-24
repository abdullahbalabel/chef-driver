@testable import ChefCore
@testable import ChefEngineKit
import Foundation
import XCTest

@MainActor
private final class FakeHost: DesktopHost {
    var calls: [(method: String, params: [String: Any])] = []
    var answers: [String: ([String: Any]) -> [String: Any]] = [:]

    func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        calls.append((method, params))
        return answers[method]?(params) ?? [:]
    }
    var told: [(event: String, params: [String: Any])] = []
    func notify(_ event: String, _ params: [String: Any]) { told.append((event, params)) }
    var methods: [String] { calls.map(\.method) }
    var typed: [String] { calls.filter { $0.method == "type" }.compactMap { $0.params["text"] as? String } }
}

@MainActor
private final class Asker: ActionExecutorDelegate {
    var questions: [String] = []
    var answer = true
    func executorWillPerform(_ action: Action, description: String) {}
    func executorDidSay(_ text: String) {}
    func executorDidFail(_ action: Action, error: String) {}
    func executorNeedsConfirmation(_ message: String) async -> Bool {
        questions.append(message)
        return answer
    }
}

@MainActor
final class EngineTests: XCTestCase {
    private var host: FakeHost!
    private var perception: HostPerception!
    private var executor: HostExecutor!
    private var asker: Asker!

    override func setUp() async throws {
        HostPlatform.current = .windows
        host = FakeHost()
        host.answers["observe"] = { _ in
            ["app": "Shop", "bundle": "win.shop", "pid": 5, "title": "Checkout", "display": [0, 0, 1920, 1080], "elements": [
                ["id": 1, "role": "AXButton", "label": "Next", "frame": [100, 100, 80, 30]],
                ["id": 2, "role": "AXTextField", "label": "User", "frame": [100, 200, 200, 30]],
                ["id": 3, "role": "AXTextField", "subrole": "AXSecureTextField", "label": "Password", "frame": [100, 240, 200, 30]],
            ]]
        }
        resolve(["found": true, "point": [140, 115], "role": "AXButton", "label": "Next", "enabled": true])
        focus(["role": "AXTextField", "secure": false, "token": "a"])
        perception = HostPerception(host: host)
        executor = HostExecutor(host: host, perception: perception)
        asker = Asker()
        executor.delegate = asker
        _ = await perception.observe(includeScreenshot: false)
        host.calls.removeAll()
    }

    override func tearDown() async throws { HostPlatform.current = .mac }

    private func resolve(_ answer: [String: Any]) { host.answers["resolve"] = { _ in answer } }
    private func focus(_ answer: [String: Any]) { host.answers["focusedField"] = { _ in answer } }

    private func run(_ actions: Action...) async -> String {
        actions.forEach(executor.enqueue)
        await executor.drain()
        return executor.takeFeedback().joined(separator: "\n")
    }

    func testClickSendsTheLivePointAndElement() async {
        let feedback = await run(.click(.element(1), button: .left, count: 1, modifiers: []))
        XCTAssertEqual(feedback, "")
        XCTAssertEqual(host.methods, ["resolve", "click"])
        XCTAssertEqual(host.calls[1].params["x"] as? Double, 140)
        XCTAssertEqual(host.calls[1].params["element"] as? Int, 1)
    }

    func testClickRefusesGoneCoveredAndChangedTargets() async {
        for (answer, expected) in [
            (["found": false], "no longer on screen"),
            (["found": false, "offscreen": true], "off screen"),
            (["found": true, "point": [1, 1], "role": "AXButton", "label": "Next", "enabled": true, "coveredBy": "Alert"], "covered by"),
            (["found": true, "point": [1, 1], "role": "AXButton", "label": "Delete all", "enabled": true], "changed from"),
            (["found": true, "point": [1, 1], "role": "AXLink", "label": "Next", "enabled": true], "different kind"),
        ] as [([String: Any], String)] {
            host.calls.removeAll()
            resolve(answer)
            let feedback = await run(.click(.element(1), button: .left, count: 1, modifiers: []))
            XCTAssertTrue(feedback.contains(expected), "\(expected): \(feedback)")
            XCTAssertFalse(host.methods.contains("click"))
        }
    }

    func testPasswordFieldAsksAndNoStopsTheRest() async {
        focus(["role": "AXTextField", "secure": true, "token": "p"])
        asker.answer = false
        let feedback = await run(.type("hunter2"), .key([KeyCombo(key: "tab")]))
        XCTAssertEqual(asker.questions, ["Type into a password field?"])
        XCTAssertEqual(host.typed, [])
        XCTAssertFalse(host.methods.contains("press"))
        XCTAssertTrue(feedback.contains("User declined"))
    }

    func testUnknownFocusCountsAsAPossiblePassword() async {
        focus([:])
        _ = await run(.type("hello"))
        XCTAssertEqual(asker.questions, ["Type into a field that may be a password field?"])
        XCTAssertEqual(host.typed, ["hello"])
    }

    func testTabIntoAPasswordFieldAsksBeforeTheSecondPart() async {
        var typedParts = 0
        host.answers["type"] = { _ in typedParts += 1; return [:] }
        host.answers["focusedField"] = { _ in
            typedParts == 0 ? ["role": "AXTextField", "secure": false, "token": "u"] : ["role": "AXTextField", "secure": true, "token": "p"]
        }
        asker.answer = false
        _ = await run(.type("sam\tsecret"))
        XCTAssertEqual(host.typed, ["sam\t"])
        XCTAssertEqual(asker.questions.count, 1)
    }

    func testReturnOnABuyButtonAsks() async {
        host.answers["keyTarget"] = { _ in ["app": "Shop", "focused": ["role": "AXButton", "label": "Buy now", "frame": [0, 0, 10, 10]]] }
        asker.answer = false
        _ = await run(.key([KeyCombo(key: "return")]))
        XCTAssertEqual(asker.questions.count, 1)
        XCTAssertFalse(host.methods.contains("press"))
    }

    func testClosingAndLockingShortcutsAsk() async {
        asker.answer = false
        for combo in [KeyCombo(modifiers: [.option], key: "f4"), KeyCombo(modifiers: [.command], key: "l")] { _ = await run(.key([combo])) }
        XCTAssertEqual(asker.questions.count, 2)
        XCTAssertFalse(host.methods.contains("press"))
    }

    func testOpeningAProgramAsksButAFolderDoesNot() async {
        asker.answer = false
        _ = await run(.open(#"C:\Users\me\Downloads\setup.exe"#))
        XCTAssertFalse(host.methods.contains("open"))
        _ = await run(.open(#"C:\Users\me\Downloads"#))
        XCTAssertEqual(asker.questions.count, 1)
        XCTAssertEqual(host.calls.last?.params["kind"] as? String, "path")
    }

    func testKeysWaitForTheOpenedApp() async {
        host.answers["open"] = { _ in ["message": "opened Notepad", "front": false, "pid": 77, "app": "Notepad"] }
        host.answers["frontApp"] = { _ in ["app": "Shop", "bundle": "win.shop", "pid": 5] }
        let feedback = await run(.open("Notepad"), .type("hi"))
        XCTAssertEqual(host.typed, [])
        XCTAssertTrue(feedback.contains("Notepad"), feedback)
    }

    func testOpenTargets() {
        XCTAssertEqual(OpenTarget.parse("example.com/a"), .web(URL(string: "https://example.com/a")!))
        XCTAssertEqual(OpenTarget.parse("Notepad"), .app("Notepad"))
        XCTAssertEqual(OpenTarget.parse("ms-settings:display"), .scheme("ms-settings:display"))
        XCTAssertNil(OpenTarget.parse("ms-settings:display").question)
        for risky in [#"C:\a\x.exe"#, #"C:\a\x.exe. "#, #"C:\a\x.exe::$DATA"#, #"C:\a\invoice.pdf.lnk"#, #"\\server\share\a.txt"#, "powershell.exe", "search-ms:query=a"] {
            XCTAssertNotNil(OpenTarget.parse(risky).question, risky)
        }
        for harmless in [#"C:\a\report.pdf"#, "https://example.com/setup.exe", "Word"] { XCTAssertNil(OpenTarget.parse(harmless).question, harmless) }
    }

    func testPromptSpeaksWindows() {
        let prompt = SystemPrompt.build()
        for word in ["cmd+", "Mac ", "Dock", "Safari", "Mail is"] { XCTAssertFalse(prompt.contains(word), word) }
        XCTAssertTrue(prompt.contains("ctrl+t"))
        XCTAssertTrue(prompt.contains("# Safety"))
    }

    func testWindowsShellCommandsAreRisky() {
        XCTAssertNotNil(RiskGate.dangerousShellText(#"Remove-Item C:\work -Recurse -Force"#))
        XCTAssertNotNil(RiskGate.dangerousShellText(#"del /s /q C:\work"#))
        XCTAssertNil(RiskGate.dangerousShellText("dir C:\\work"))
    }

    // MARK: Delete

    private func selection(_ names: [String], bundle: String = "win.explorer", role: String = "AXRow") {
        host.answers["keyTarget"] = { _ in ["app": "File Explorer", "bundle": bundle, "selected": names,
                                            "focused": ["role": role, "label": names.first ?? "", "frame": [0, 0, 10, 10]]] }
    }
    private func keys(_ text: String) -> Action { .key(text.split(separator: " ").compactMap { KeyCodes.parseCombo(String($0)) }) }

    func testDeleteIsTheDeleteKeyAndBackspaceIsBackspace() {
        XCTAssertEqual(KeyCodes.parseCombo("delete")?.key, "forwarddelete")
        XCTAssertEqual(KeyCodes.parseCombo("backspace")?.key, "delete")
        XCTAssertEqual(KeyCodes.parseCombo("delete")?.displayName, "Delete")
        XCTAssertEqual(KeyCodes.parseCombo("backspace")?.displayName, "Backspace")
    }

    func testCellsAreWrittenInTheNameOfTheTask() async {
        let file = "Documents/chef-\(UUID().uuidString).xlsx" // never made: the host only pretends
        func tasks() -> Set<String> { Set(host.calls.filter { $0.method == "writeCells" }.compactMap { $0.params["task"] as? String }) }
        _ = await run(.direct(.writeCells(file, at: "A1", text: "x")), .direct(.writeCells(file, at: "A1", text: "y")))
        XCTAssertEqual(host.methods, ["writeCells", "writeCells", "writeCells", "writeCells"])
        executor.taskStarted() // a task that was left goes on
        XCTAssertEqual(tasks().count, 1)
        executor.beginTask()
        _ = await run(.direct(.writeCells(file, at: "A1", text: "z")))
        XCTAssertEqual(tasks().count, 2)
        host.answers["writeCells"] = { _ in ["filled": 2] }
        _ = await run(.direct(.writeCells(file, at: "A1", text: "z")))
        XCTAssertEqual(asker.questions.count, 1)
    }

    func testDeletingAFileAsksOnceAndNamesIt() async {
        selection(["old.txt"])
        for key in ["delete", "ctrl+d"] {
            asker.questions = []
            _ = await run(keys(key))
            XCTAssertEqual(asker.questions, ["Move “old.txt” to the Recycle Bin?"], key)
            XCTAssertEqual(host.methods.last, "press")
        }
    }

    func testANoKeepsTheFile() async {
        selection(["old.txt"])
        asker.answer = false
        _ = await run(keys("delete"))
        XCTAssertEqual(asker.questions.count, 1)
        XCTAssertFalse(host.methods.contains("press"))
    }

    func testAnApprovedConfirmCoversOnlyTheFilesItNames() async {
        selection(["old.txt"])
        _ = await run(.confirm("Delete old.txt?"), keys("delete"))
        XCTAssertEqual(asker.questions, ["Delete old.txt?"])
        asker.questions = []
        selection(["old.txt", "taxes.pdf"])
        _ = await run(.confirm("Delete old.txt?"), keys("delete"))
        XCTAssertEqual(asker.questions, ["Delete old.txt?", "Move 2 items to the Recycle Bin: “old.txt”, “taxes.pdf”?"])
    }

    /// The app shows one language only: whatever goes wrong comes in both.
    func testTroubleIsToldInBothLanguages() {
        let host = FakeHost()
        Engine(host: host).agentError("Claude Code isn't signed in.")
        let told = host.told.last { $0.event == "error" }?.params
        XCTAssertEqual(told?["text"] as? String, "Claude Code isn't signed in.")
        let arabic = told?["arabic"] as? String ?? ""
        XCTAssertTrue(arabic.unicodeScalars.contains { (0x600...0x6FF).contains($0.value) }, arabic)
    }

    func testDeleteInTextDoesNotAsk() async {
        selection([], role: "AXTextField")
        _ = await run(keys("delete"))
        selection([], bundle: "win.excel")
        _ = await run(keys("delete"))
        XCTAssertEqual(asker.questions, [])
    }
}
