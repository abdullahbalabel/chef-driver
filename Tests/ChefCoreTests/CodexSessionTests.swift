import Foundation
import XCTest
@testable import ChefCore

/// ChatGPT's models as Chef's brain, with a pretend Codex: nothing is started and nothing goes to OpenAI.
@MainActor
final class CodexSessionTests: XCTestCase {
    private final class Pretend: CodexPipe {
        var asked: [(method: String, params: [String: Any])] = []
        var refused: [Any] = []
        var onLine: ((String) -> Void)?, onEnd: (() -> Void)?
        var isStopped = false
        var account = "chatgpt"
        var startError: String?
        var threads = 0, turns = 0
        /// Codex stops a turn when it is asked to; a hanging one doesn't.
        var hangs = false
        var answersTurns = true, isIsolated = true, isSilent = false

        func write(_ line: String) {
            let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
            guard let method = message["method"] as? String else { refused.append(message["error"] ?? ""); return }
            let params = message["params"] as? [String: Any] ?? [:]
            asked.append((method, params))
            guard let id = message["id"], !isSilent else { return }
            var result: [String: Any] = [:]
            switch method {
            case "account/read": result = ["account": ["type": account]]
            case "config/read": result = ["config": ["mcp_servers": ["files": ["command": "x"]]]]
            case "thread/start": threads += 1; result = ["thread": ["id": "t\(threads)"], "isolatedDynamicTools": isIsolated]
            case "turn/start":
                turns += 1
                if let startError { return say(["id": id, "error": ["code": -32000, "message": startError]]) }
                guard answersTurns else { return }
                result = ["turn": ["id": "u\(turns)", "status": "inProgress"]]
            case "turn/interrupt":
                if !hangs { say(["id": id, "result": [:]]); return tell("turn/completed", ["turn": ["id": params["turnId"]!, "status": "interrupted"]]) }
            case "model/list": result = ["data": [["model": "gpt-a", "hidden": false], ["model": "gpt-old", "hidden": true], ["id": "gpt-b"]]]
            default: break
            }
            say(["id": id, "result": result])
        }
        func stop() { isStopped = true }
        func say(_ message: [String: Any]) {
            let line = String(decoding: try! JSONSerialization.data(withJSONObject: message), as: UTF8.self)
            Task { @MainActor in self.onLine?(line) }
        }
        func tell(_ method: String, _ params: [String: Any], thread: String? = nil) {
            var params = params
            params["threadId"] = thread ?? "t\(threads)"
            say(["method": method, "params": params])
        }
        func writes(_ parts: String..., item: String = "m1") { for part in parts { tell("item/agentMessage/delta", ["turnId": "u\(turns)", "itemId": item, "delta": part]) } }
        func completes(_ status: String = "completed", error: [String: Any]? = nil) {
            var turn: [String: Any] = ["id": "u\(turns)", "status": status]
            if let error { turn["error"] = error }
            tell("turn/completed", ["turn": turn])
        }
        func texts() -> [String] { asked.filter { $0.method == "turn/start" }.map { ($0.params["input"] as? [[String: Any]])?.last?["text"] as? String ?? "" } }
    }

    private var pipes: [Pretend] = []
    private var events: [ClaudeEvent] = []
    private var model = "gpt-6.1-terra", prompt = "You are Chef."
    private var found: Result<String, CodexError> = .success("codex")
    private var prepare: (Pretend) -> Void = { _ in }

    private func make(patience: Double = 5, silence: Double = 60, primes: Bool = false) -> CodexSession {
        let session = CodexSession(config: { [unowned self] in ModelPreset.chatgpt.makeConfig(model: self.model, systemPrompt: self.prompt) },
                                   path: { [unowned self] in try self.found.get() }, patience: patience, silence: silence, primes: primes) { [unowned self] _, onLine, onEnd in
            let pipe = Pretend()
            (pipe.onLine, pipe.onEnd) = ({ onLine($0) }, { onEnd() })
            self.prepare(pipe)
            self.pipes.append(pipe)
            return pipe
        }
        session.eventHandler = { [unowned self] in self.events.append($0) }
        return session
    }

    private func until(_ what: String, seconds: Double = 5, _ so: () -> Bool) async {
        let end = Date() + seconds
        while !so(), Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(so(), what)
    }

    private var results: [TurnResult] { events.compactMap { if case let .result(result) = $0 { result } else { nil } } }

    func testAnAnswerArrivesInPiecesAndEndsOnce() async throws {
        let session = make()
        try session.send(text: "<screen>\nUser: افتح النوتباد", imageJPEG: Data([1, 2, 3]), priority: nil)
        await until("asked") { self.pipes.first?.turns == 1 }
        let pipe = pipes[0]
        pipe.tell("turn/started", ["turn": ["id": "u1"]])
        pipe.writes("open ", "Notepad\n")
        pipe.tell("thread/tokenUsage/updated", ["turnId": "u1", "tokenUsage": ["last": ["inputTokens": 6000, "cachedInputTokens": 5900, "outputTokens": 5, "totalTokens": 6005], "modelContextWindow": 272000]])
        pipe.completes()
        await until("answered") { self.results.count == 1 }
        XCTAssertEqual(results[0].text, "open Notepad\n")
        XCTAssertFalse(results[0].isError)
        XCTAssertEqual([results[0].inputTokens, results[0].cacheReadTokens, results[0].outputTokens], [100, 5900, 5])
        XCTAssertEqual(events.compactMap { if case let .textDelta(text) = $0 { text } else { nil } }, ["open ", "Notepad\n"])
        XCTAssertTrue(session.keepsEarlierScreens)
        let input = try XCTUnwrap(pipe.asked.last { $0.method == "turn/start" }?.params["input"] as? [[String: Any]])
        XCTAssertEqual(input.map { $0["type"] as? String }, ["image", "text"])
        XCTAssertEqual(input[0]["url"] as? String, "data:image/jpeg;base64,AQID")
    }

    /// The first answer of a conversation is the slow one: it is asked for before the user wants anything, and nobody hears it.
    func testANewConversationIsWarmedUpWhileNobodyWaits() async throws {
        let session = make(primes: true)
        try session.start()
        await until("warming") { self.pipes.first?.turns == 1 }
        let pipe = pipes[0]
        XCTAssertEqual(pipe.texts(), [CodexSession.firstWord])
        try session.send(text: "open Notepad", imageJPEG: nil, priority: nil)
        pipe.writes("ok")
        pipe.completes()
        await until("asked") { pipe.turns == 2 }
        pipe.writes("done\n")
        pipe.completes()
        await until("answered") { self.results.count == 1 }
        XCTAssertEqual(results[0].text, "done\n")
        XCTAssertEqual(pipe.texts(), [CodexSession.firstWord, "open Notepad"])
        XCTAssertEqual(pipe.threads, 1)
    }

    /// Asked for something at once, nothing goes before it. And a first word that never ends holds nobody up.
    func testWarmingUpIsNeverInTheWay() async throws {
        let session = make(primes: true)
        try session.send(text: "open Notepad", imageJPEG: nil, priority: nil)
        await until("asked") { self.pipes.first?.turns == 1 }
        XCTAssertEqual(pipes[0].texts(), ["open Notepad"])
        let slow = make(silence: 0.3, primes: true)
        try slow.start()
        await until("warming") { self.pipes.count == 2 && self.pipes[1].turns == 1 }
        try slow.send(text: "open Edge", imageJPEG: nil, priority: nil)
        await until("another one") { self.pipes.count == 3 && self.pipes[2].texts() == ["open Edge"] }
        XCTAssertTrue(pipes[1].isStopped)
    }

    /// Whatever it asks for, it gets no tool, and nothing of the user's own Codex set-up comes along.
    func testItHasNoToolsAndNoServers() async throws {
        let session = make()
        try session.start()
        await until("started") { self.pipes.first?.threads == 1 }
        let thread = try XCTUnwrap(pipes[0].asked.first { $0.method == "thread/start" }?.params)
        XCTAssertEqual([thread["sandbox"] as? String, thread["approvalPolicy"] as? String, thread["model"] as? String], ["read-only", "never", "gpt-6.1-terra"])
        XCTAssertEqual(thread["ephemeral"] as? Bool, true)
        XCTAssertEqual(thread["isolatedDynamicTools"] as? Bool, true)
        XCTAssertEqual([thread["serviceTier"] as? String, thread["modelProvider"] as? String], ["default", "openai"])
        XCTAssertTrue((thread["developerInstructions"] as? String ?? "").hasPrefix("You are Chef."))
        let config = try XCTUnwrap(thread["config"] as? [String: Any])
        XCTAssertEqual((config["notify"] as? [Any])?.count, 0, "their program is not told what is on the screen")
        XCTAssertEqual((config["mcp_servers"] as? [String: [String: Bool]])?["files"], ["enabled": false])
        XCTAssertTrue((config["features"] as? [String: Bool] ?? [:]).values.allSatisfy { !$0 })
        pipes[0].say(["id": 77, "method": "item/commandExecution/requestApproval", "params": [:]])
        await until("refused") { self.pipes[0].refused.count == 1 }
        session.shutdown()
        XCTAssertTrue(pipes[0].isStopped)
    }

    func testAnApiKeyIsNeverUsed() async throws {
        let env = CodexCLI.environment(["PATH": "/x", "OPENAI_API_KEY": "k", "Codex_Api_Key": "k", "CODEX_ACCESS_TOKEN": "k"], path: "/nvm/v22/bin/codex")
        XCTAssertEqual(Array(env.keys), ["PATH"])
        #if !os(Windows)
        XCTAssertTrue(env["PATH"]!.hasPrefix("/nvm/v22/bin:") && env["PATH"]!.hasSuffix("/x"))
        #endif
        prepare = { $0.account = "apiKey" }
        let session = make()
        try session.send(text: "hi", imageJPEG: nil, priority: nil)
        await until("refused") { self.results.count == 1 }
        XCTAssertEqual(results[0].text, CodexError.notSignedIn.errorDescription)
        XCTAssertEqual(pipes[0].turns, 0)
    }

    func testInterruptingEndsTheTurnAndTheNextOneWaitsForCodex() async throws {
        let session = make()
        try session.send(text: "one", imageJPEG: nil, priority: nil)
        await until("asked") { self.pipes.first?.turns == 1 }
        pipes[0].writes("look\n")
        await until("began") { self.events.contains { if case .textDelta = $0 { true } else { false } } }
        try session.send(text: "two", imageJPEG: nil, priority: .now)
        await until("ended") { self.results.count == 1 }
        XCTAssertEqual(results[0].subtype, "interrupted")
        await until("next") { self.pipes[0].texts() == ["one", "two"] }
        let order = pipes[0].asked.map(\.method).filter { $0.hasPrefix("turn/") }
        XCTAssertEqual(order, ["turn/start", "turn/interrupt", "turn/start"])
        pipes[0].writes("done\n")
        pipes[0].completes()
        await until("answered") { self.results.count == 2 }
        XCTAssertEqual(results[1].text, "done\n")
    }

    func testACodexThatDoesNotStopIsReplaced() async throws {
        prepare = { $0.hangs = true }
        let session = make(patience: 0.1)
        try session.send(text: "one", imageJPEG: nil, priority: nil)
        await until("asked") { self.pipes.first?.turns == 1 }
        session.interrupt()
        // The next message knows nothing of a new conversation: it is said, not sent into an empty one.
        try session.send(text: "two", imageJPEG: nil, priority: nil)
        await until("said") { self.results.count == 2 }
        XCTAssertEqual(results[1].text, CodexError.noAnswer.errorDescription)
        XCTAssertTrue(pipes[0].isStopped)
        try session.send(text: "three", imageJPEG: nil, priority: nil)
        await until("another") { self.pipes.count == 2 && self.pipes[1].texts() == ["three"] }
    }

    /// Too many requests this minute: Codex waits longer than it may be silent otherwise. He is told, and the answer still counts.
    func testAPauseThatTheServerWantsIsNoSilence() async throws {
        let session = make(silence: 0.4)
        var waits = 0
        let before = session.eventHandler
        session.eventHandler = { if $0 == .waiting { waits += 1 }; before?($0) }
        try session.send(text: "one", imageJPEG: nil, priority: nil)
        await until("asked") { self.pipes.first?.turns == 1 }
        pipes[0].tell("error", ["turnId": "u1", "willRetry": true, "error": ["message": "exceeded retry limit, last status: 429 Too Many Requests"]])
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertEqual(waits, 1)
        XCTAssertFalse(pipes[0].isStopped)
        XCTAssertTrue(results.isEmpty)
        pipes[0].writes("done\n")
        pipes[0].completes()
        await until("answered") { self.results.count == 1 }
        XCTAssertEqual(results[0].text, "done\n")
        try session.send(text: "two", imageJPEG: nil, priority: nil)
        await until("asked again") { self.pipes[0].turns == 2 }
        await until("silent as ever") { self.results.count == 2 }
        XCTAssertEqual(results[1].text, CodexError.noAnswer.errorDescription)
    }

    /// Nothing is heard of a turn any more, or Codex never even answers: it ends, and another Codex does the next one.
    func testASilentCodexIsReplaced() async throws {
        let session = make(silence: 0.3)
        try session.send(text: "one", imageJPEG: nil, priority: nil)
        await until("asked") { self.pipes.first?.turns == 1 }
        pipes[0].writes("look")
        await until("failed") { self.results.count == 1 }
        XCTAssertEqual(results[0].text, CodexError.noAnswer.errorDescription)
        XCTAssertTrue(pipes[0].isStopped)
        pipes[0].writes("click #1\n") // too late: nobody's answer
        pipes[0].completes()
        prepare = { $0.answersTurns = false }
        try session.send(text: "two", imageJPEG: nil, priority: nil)
        await until("failed again") { self.results.count == 2 }
        XCTAssertTrue(results[1].isError)
        XCTAssertTrue(pipes[1].isStopped)
        prepare = { _ in }
        try session.send(text: "three", imageJPEG: nil, priority: nil)
        await until("asked again") { self.pipes.count == 3 && self.pipes[2].texts() == ["three"] }
        pipes[2].writes("done\n")
        pipes[2].completes()
        await until("works again") { self.results.count == 3 }
        XCTAssertEqual(results[2].text, "done\n")
    }

    func testStoppedWhileCodexOpensNothingIsSent() async throws {
        let session = make()
        try session.send(text: "one", imageJPEG: nil, priority: nil)
        session.interrupt()
        await until("ended") { self.results.count == 1 }
        XCTAssertEqual(results[0].subtype, "interrupted")
        await until("open") { self.pipes.first?.threads == 1 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(pipes[0].turns, 0)
        // And nothing stays behind when he is closed while it opens.
        session.shutdown()
        prepare = { $0.isSilent = true }
        try session.start()
        await until("opening") { self.pipes.count == 2 }
        session.shutdown()
        XCTAssertTrue(pipes[1].isStopped)
    }

    func testACodexThatBringsItsToolsAlongIsNotUsed() async throws {
        prepare = { $0.isIsolated = false }
        let session = make()
        try session.send(text: "one", imageJPEG: nil, priority: nil)
        await until("refused") { self.results.count == 1 }
        XCTAssertEqual(results[0].text, CodexError.tooOld.errorDescription)
        XCTAssertEqual(pipes[0].turns, 0)
        // Updated meanwhile: the next task gets the new one.
        prepare = { _ in }
        try session.send(text: "two", imageJPEG: nil, priority: nil)
        await until("asked") { self.pipes.count == 2 && self.pipes[1].texts() == ["two"] }
    }

    /// Codex ends while Chef carries commands out: what comes next is only a screen, and means nothing in an empty conversation.
    func testAConversationThatWasLostBetweenTwoTurnsIsSaid() async throws {
        let session = make()
        try session.send(text: "the task", imageJPEG: nil, priority: nil)
        await until("asked") { self.pipes.first?.turns == 1 }
        pipes[0].writes("click #1\n")
        pipes[0].completes()
        await until("answered") { self.results.count == 1 }
        pipes[0].onEnd?()
        try session.send(text: "only a screen", imageJPEG: nil, priority: nil)
        await until("said") { self.results.count == 2 }
        XCTAssertEqual(results[1].text, CodexError.ended.errorDescription)
        XCTAssertEqual(pipes.count, 1)
        try session.restart(config: nil)
        try session.send(text: "another task", imageJPEG: nil, priority: nil)
        await until("works") { self.pipes.count == 2 && self.pipes[1].texts() == ["another task"] }
    }

    func testRestartForgetsTheConversationButKeepsAnIdleCodex() async throws {
        let session = make()
        func one(_ text: String, results count: Int) async throws {
            try session.send(text: text, imageJPEG: nil, priority: nil)
            await until("asked") { self.pipes.last?.texts().last == text }
            pipes.last!.writes("ok\n")
            pipes.last!.completes()
            await until("answered") { self.results.count == count }
        }
        try await one("one", results: 1)
        // Other instructions: from the next conversation on.
        prompt = "You are Chef. Be brief."
        try await one("two", results: 2)
        XCTAssertEqual(pipes[0].threads, 1)
        try session.restart(config: nil)
        try await one("three", results: 3)
        XCTAssertEqual([pipes.count, pipes[0].threads], [1, 2])
        XCTAssertTrue((pipes[0].asked.last { $0.method == "thread/start" }?.params["developerInstructions"] as? String ?? "").contains("Be brief."))
        // In the middle of something: another Codex, and nothing of the old conversation is heard.
        try session.send(text: "four", imageJPEG: nil, priority: nil)
        await until("asked") { self.pipes[0].turns == 4 }
        try session.restart(config: nil)
        XCTAssertTrue(pipes[0].isStopped)
        pipes[0].writes("late")
        try session.send(text: "five", imageJPEG: nil, priority: nil)
        await until("again") { self.pipes.count == 2 && self.pipes[1].texts() == ["five"] }
        XCTAssertEqual(results.count, 3)
    }

    /// Whoever lets him go on alone comes back to the task when the limit or the connection is back.
    func testWhatPassesIsKnownAsPassing() {
        for problem in [CodexError.limit, .noAnswer, .offline, .ended] { XCTAssertTrue(AgentController.passes(problem.errorDescription!), "\(problem)") }
        for problem in [CodexError.notSignedIn, .notInstalled, .tooOld] { XCTAssertFalse(AgentController.passes(problem.errorDescription!), "\(problem)") }
    }

    func testWhatGoesWrongIsSaidPlainlyAndTheNextTurnWorks() async throws {
        let session = make()
        func fails(_ error: [String: Any]) async throws -> String? {
            let before = results.count
            try session.send(text: "x", imageJPEG: nil, priority: nil)
            await until("asked") { self.pipes.reduce(0) { $0 + $1.turns } == before + 1 }
            pipes.last!.completes("failed", error: error)
            await until("failed") { self.results.count == before + 1 }
            XCTAssertTrue(results.last!.isError)
            return results.last!.text
        }
        var said = try await fails(["message": "You've hit your usage limit.", "codexErrorInfo": "usageLimitExceeded"])
        XCTAssertEqual(said, CodexError.limit.errorDescription)
        said = try await fails(["message": "boom", "codexErrorInfo": ["httpConnectionFailed": ["httpStatusCode": 401]]])
        XCTAssertEqual(said, CodexError.notSignedIn.errorDescription)
        said = try await fails(["message": "stream disconnected before completion", "codexErrorInfo": NSNull()])
        XCTAssertEqual(said, CodexError.offline.errorDescription)
        said = try await fails(["message": "The 'gpt-6.1-terra' model is not supported when using Codex with a ChatGPT account."])
        XCTAssertEqual(said, CodexError.noModel("gpt-6.1-terra").errorDescription)
        // Codex itself ends in the middle: the turn fails, and the next one starts it again.
        try session.send(text: "x", imageJPEG: nil, priority: nil)
        await until("asked") { self.pipes.reduce(0) { $0 + $1.turns } == 5 }
        XCTAssertEqual(pipes.count, 2, "after a new sign-in only another one knows of it")
        pipes.last!.onEnd?()
        await until("ended") { self.results.count == 5 }
        XCTAssertEqual(results.last?.text, CodexError.ended.errorDescription)
        let used = pipes.count
        try session.send(text: "again", imageJPEG: nil, priority: nil)
        await until("back") { self.pipes.count == used + 1 && self.pipes.last!.texts() == ["again"] }
    }

    func testWithoutCodexItSaysWhatIsNeeded() async throws {
        found = .failure(.notInstalled)
        let session = make()
        try session.send(text: "x", imageJPEG: nil, priority: nil)
        await until("failed") { self.results.count == 1 }
        XCTAssertEqual(results[0].text, CodexError.notInstalled.errorDescription)
        XCTAssertTrue(pipes.isEmpty)
        found = .success("codex")
        try session.send(text: "x", imageJPEG: nil, priority: nil)
        await until("there now") { self.pipes.first?.turns == 1 }
    }

    /// A long conversation: whole screens again before and after Codex shortens it.
    func testALongConversationSendsWholeScreens() async throws {
        let session = make()
        try session.send(text: "x", imageJPEG: nil, priority: nil)
        await until("asked") { self.pipes.first?.turns == 1 }
        pipes[0].tell("thread/tokenUsage/updated", ["turnId": "u1", "tokenUsage": ["last": ["inputTokens": 180000, "outputTokens": 5, "totalTokens": 180005], "modelContextWindow": 272000]])
        await until("nearly full") { !session.keepsEarlierScreens }
        pipes[0].tell("item/started", ["turnId": "u1", "item": ["type": "contextCompaction", "id": "c"]])
        pipes[0].tell("thread/tokenUsage/updated", ["turnId": "u1", "tokenUsage": ["last": ["inputTokens": 9000, "outputTokens": 5, "totalTokens": 9005], "modelContextWindow": 272000]])
        pipes[0].writes("ok\n")
        pipes[0].completes()
        await until("answered") { self.results.count == 1 }
        XCTAssertFalse(session.keepsEarlierScreens, "the last whole screen may be gone")
        try session.send(text: "whole screen", imageJPEG: nil, priority: nil)
        XCTAssertTrue(session.keepsEarlierScreens)
    }

    func testTheModelsOfThePlanAreListed() {
        XCTAssertEqual(CodexCLI.names(["data": [["model": "gpt-a", "hidden": false], ["model": "gpt-old", "hidden": true], ["id": "gpt-b"]]]), ["gpt-a", "gpt-b"])
        XCTAssertEqual(CodexCLI.names([:]), [])
    }

    #if !os(Windows)
    func testCodexIsFoundWhereTheChatGPTAppKeepsItNowAndBefore() {
        let paths = CodexCLI.candidatePaths(home: "/Users/me")
        for path in ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex", "/Applications/ChatGPT.app/Contents/Resources/codex",
                     "/Users/me/Applications/Codex.app/Contents/Resources/codex", "/opt/homebrew/bin/codex"] { XCTAssertTrue(paths.contains(path), path) }
    }
    #endif

    func testClaudeStaysTheDefaultAndChatGPTNeedsNoKey() {
        XCTAssertFalse(ModelPreset.chatgpt.needsAPIKey)
        XCTAssertNotEqual(ModelPreset.all.first, .chatgpt)
        XCTAssertFalse(ModelPreset.chatgpt.makeConfig(systemPrompt: "S").requiresAPIKey)
        XCTAssertEqual(ModelPreset.chatgpt.makeConfig(systemPrompt: "S").providerName, "ChatGPT")
    }
}
