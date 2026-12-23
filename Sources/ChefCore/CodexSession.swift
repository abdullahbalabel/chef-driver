import Foundation
#if canImport(os)
import os
#endif

let codexLog = Logger(subsystem: "app.chefdriver", category: "codex")

/// ChatGPT's models through the Codex the user already has (alone, or inside the ChatGPT app), with their own
/// sign-in: the work counts against their ChatGPT plan, and no key is asked for or read. Codex keeps the
/// sign-in; Chef Driver never sees it. Every tool of Codex is off, so the model only writes commands.
public enum CodexCLI {
    /// On Windows the host looks, because the ChatGPT app from the Store can only be found through Windows itself.
    static func candidatePaths(home: String = NSHomeDirectory()) -> [String] {
        #if os(Windows)
        return PlatformProcess.windowsCandidates(command: "codex", home: home)
        #else
        // The app has moved its Codex once already (Contents/Resources/codex before), so both places count.
        let apps = ["/Applications", "\(home)/Applications"].flatMap { folder in ["ChatGPT", "Codex"].map { "\(folder)/\($0).app/Contents/Resources" } }
        return apps.flatMap { ["\($0)/codex-cli/bin/codex", "\($0)/codex"] } + [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(home)/.local/bin/codex",
            "\(home)/.npm-global/bin/codex",
            "\(home)/.bun/bin/codex",
        ] + ClaudeCLI.nvmCandidates(home: home).map { ($0 as NSString).deletingLastPathComponent + "/codex" }
        #endif
    }

    /// The `codex` program: a well-known place, else the PATH.
    public static func find() async throws -> String {
        let found = await Task.detached(priority: .userInitiated) { () -> String? in
            if let path = candidatePaths().first(where: ClaudeCLI.isExecutableFile) { return path }
            return onPath()
        }.value
        guard let found else { throw CodexError.notInstalled }
        return found
    }

    /// What the PATH says. It asks a shell: never on the main thread.
    static func onPath() -> String? {
        #if os(Windows)
        return PlatformProcess.findOnPath("codex")
        #else
        let env = ClaudeLaunchConfig.sanitizedEnvironment(ProcessInfo.processInfo.environment)
        guard let output = ClaudeProcessRunner.run("/bin/zsh", ["-lc", "command -v codex"], environment: env, timeout: 3),
              !output.timedOut, output.status == 0 else { return nil }
        return output.stdout.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { $0.hasPrefix("/") && ClaudeCLI.isExecutableFile($0) }
        #endif
    }

    /// Without any API key or token: with one, Codex would send the user another bill. A Codex from npm is a script that needs the
    /// `node` beside it, which an app that was started from the Finder doesn't have in its PATH.
    static func environment(_ base: [String: String], path: String) -> [String: String] {
        var env = ClaudeLaunchConfig.sanitizedEnvironment(base).filter { !["OPENAI_API_KEY", "CODEX_API_KEY", "CODEX_ACCESS_TOKEN"].contains($0.key.uppercased()) }
        #if !os(Windows)
        env["PATH"] = (path as NSString).deletingLastPathComponent + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        #endif
        return env
    }

    static let features = ["shell_tool", "unified_exec", "apps", "plugins", "hooks", "multi_agent", "multi_agent_v2", "js_repl", "browser_use", "computer_use",
                           "image_generation", "memories", "code_mode", "in_app_browser", "goals", "tool_search", "web_search", "view_image", "sleep_tool", "tool_suggest"]

    /// A conversation that is not saved, with no tools, no folder and none of the user's own Codex set-up: not their instructions,
    /// skills and servers, not the program they have told about every answer (`notify`), and not the faster service, which
    /// uses the plan up sooner.
    /// The setting is shared with Claude and may have been set by hand to something that Codex doesn't know.
    public static func effort(_ chosen: String) -> String { ["low", "medium", "high", "xhigh", "max"].contains(chosen) ? chosen : "high" }

    static func threadParams(model: String, prompt: String, effort: String, servers: [String], folder: String) -> [String: Any] {
        ["model": model, "modelProvider": "openai", "serviceTier": "default", "isolatedDynamicTools": true, "cwd": folder, "ephemeral": true, "sandbox": "read-only", "approvalPolicy": "never", "environments": [Any](), "dynamicTools": [Any](),
         "baseInstructions": "You are the brain of Chef Driver. Answer only with its commands, one on each line.", "developerInstructions": prompt, // the first of them is sent twice
         "config": ["notify": [Any](), "skills": ["include_instructions": false], "model_reasoning_effort": effort, "web_search": "disabled", "include_environment_context": false, "include_permissions_instructions": false,
                    "features": Dictionary(uniqueKeysWithValues: features.map { ($0, false) }),
                    "mcp_servers": Dictionary(uniqueKeysWithValues: servers.map { ($0, ["enabled": false]) })] as [String: Any]]
    }

    /// Whether it is there and signed in with ChatGPT, for Settings. Costs nothing: no model is asked.
    @MainActor
    public static func check(path: () async throws -> String = find) async -> ModelConnectionTest {
        let started = ContinuousClock.now
        var problem: String?
        do {
            let client = try await CodexClient.open(path: try await path())
            defer { client.stop() }
            // One that is too old says so only here. No model is asked.
            let made = try await client.ask("thread/start", threadParams(model: ModelPreset.chatgpt.defaultModel, prompt: "", effort: "low", servers: [], folder: FileManager.default.temporaryDirectory.path))
            guard made["isolatedDynamicTools"] as? Bool == true else { throw CodexError.tooOld }
        } catch { problem = CodexError.words(error) }
        let ms = HTTPModelSession.milliseconds(started.duration(to: .now))
        return ModelConnectionTest(ok: problem == nil, firstTokenMs: nil, totalMs: ms, message: problem ?? "Codex is signed in with ChatGPT.")
    }

    /// The models that the user's plan offers in Codex.
    @MainActor
    public static func listModels(path: () async throws -> String = find) async throws -> [String] {
        let client = try await CodexClient.open(path: try await path())
        defer { client.stop() }
        return names(try await client.ask("model/list", [:]))
    }

    static func whole(_ value: Any?) -> Int? { value as? Int ?? (value as? Double).map { Int($0) } ?? (value as? NSNumber)?.intValue }

    static func names(_ list: [String: Any]) -> [String] {
        (list["data"] as? [[String: Any]] ?? []).filter { $0["hidden"] as? Bool != true }.compactMap { $0["model"] as? String ?? $0["id"] as? String }
    }
}

public enum CodexError: Error, LocalizedError, Equatable, Sendable {
    case notInstalled, tooOld, notSignedIn, limit, offline, noAnswer, ended
    case noModel(String)
    case tooLong
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled: return "Codex isn't on this computer. Install the ChatGPT app or Codex from OpenAI, sign in, then try again."
        case .tooOld: return "This Codex is too old. Update the ChatGPT app or Codex, then try again."
        case .notSignedIn: return "Codex isn't signed in with ChatGPT. Open the ChatGPT app or Codex, sign in there, then try again."
        case .limit: return "The Codex usage limit of your ChatGPT plan is reached for now. Try again later, or pick Claude in Chef Driver Settings."
        case .offline: return "Codex can't reach OpenAI. Check the internet connection, then try again."
        case .noAnswer: return "Codex didn't respond. Try again."
        case .ended: return "Codex stopped unexpectedly. Try again."
        case .noModel(let name): return "Your ChatGPT plan has no \(name) in Codex. Pick another model in Chef Driver Settings."
        case .tooLong: return "The task got too long for this model. Start it again in smaller parts."
        case .failed(let text): return "Codex: \(text)"
        }
    }

    static func words(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }

    /// What an error of Codex means. `info`: its own name for it, when it gives one.
    static func meaning(_ text: String, info: Any? = nil, model: String = "") -> CodexError {
        let kind = info as? String ?? (info as? [String: Any])?.keys.first ?? ""
        let status = ((info as? [String: Any])?.values.first as? [String: Any]).flatMap { CodexCLI.whole($0["httpStatusCode"]) }
        switch kind {
        case "usageLimitExceeded", "rateLimitExceeded", "sessionBudgetExceeded": return .limit
        case "unauthorized": return .notSignedIn
        case "modelNotFound": return .noModel(model)
        case "contextWindowExceeded": return .tooLong
        default: break
        }
        if status == 401 { return .notSignedIn }
        if status == 429 { return .limit }
        let low = text.lowercased()
        func has(_ parts: String...) -> Bool { parts.contains { low.contains($0) } }
        if has("usage limit", "rate limit", "limit reached", "quota") { return .limit }
        if has("unauthorized", "not signed in", "sign in", "log in", "refresh token") { return .notSignedIn }
        if has("not supported when using codex", "model not found", "model_not_found") { return .noModel(model) }
        if ["httpConnectionFailed", "responseStreamConnectionFailed", "responseStreamDisconnected"].contains(kind) || has("dns", "network", "error sending request", "stream disconnected") { return .offline }
        return .failed(text.isEmpty ? "the request failed." : String(text.prefix(300)))
    }
}

/// One running `codex app-server`: a line of JSON in, a line of JSON out.
protocol CodexPipe: AnyObject {
    func write(_ line: String)
    func stop()
}

typealias CodexLaunch = @MainActor (_ path: String, _ onLine: @escaping @MainActor @Sendable (String) -> Void, _ onEnd: @escaping @MainActor @Sendable () -> Void) throws -> CodexPipe

final class CodexProcess: CodexPipe, @unchecked Sendable {
    private let process: Process
    private let input: FileHandle
    private let writing = DispatchQueue(label: "app.chefdriver.codex.stdin", qos: .userInitiated)
    /// Only touched on `writing`, or in `deinit`.
    private var closed = false

    private init(process: Process, input: FileHandle) { (self.process, self.input) = (process, input) }

    deinit { if !closed { try? input.close() } }

    static func launch(_ path: String, onLine: @escaping @MainActor @Sendable (String) -> Void, onEnd: @escaping @MainActor @Sendable () -> Void) throws -> CodexPipe {
        _ = PlatformProcess.ignoreBrokenPipes
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["app-server"]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.environment = CodexCLI.environment(ProcessInfo.processInfo.environment, path: path)
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
        do { try process.run() } catch { throw CodexError.failed("it didn't start: \(error.localizedDescription)") }
        let handle = output.fileHandleForReading
        let reader = Thread {
            var splitter = ClaudeLineSplitter()
            func tell(_ lines: [String]) { if !lines.isEmpty { DispatchQueue.main.async { MainActor.assumeIsolated { lines.forEach(onLine) } } } }
            ClaudePipeReading.readUntilEOF(handle) { tell(splitter.append($0)) }
            if let last = splitter.finish() { tell([last]) }
            try? handle.close()
            DispatchQueue.main.async { MainActor.assumeIsolated { onEnd() } }
        }
        reader.name = "app.chefdriver.codex.stdout"
        reader.start()
        return CodexProcess(process: process, input: input.fileHandleForWriting)
    }

    func write(_ line: String) {
        writing.async { [self] in
            guard !closed else { return }
            do { try input.write(contentsOf: Data((line + "\n").utf8)) } catch { close() }
        }
    }

    /// Codex ends by itself when its input closes; what is left a second later is ended.
    func stop() {
        writing.async { [self] in close() }
        let process = self.process
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) { PlatformProcess.forceKill(process) }
    }

    private func close() {
        guard !closed else { return }
        closed = true
        try? input.close()
    }
}

/// Questions to Codex and their answers.
@MainActor
final class CodexClient {
    var heard: ((_ method: String, _ params: [String: Any]) -> Void)?
    var ended: (() -> Void)?
    /// What the words of an error mean to whoever asks here.
    var understand: (String) -> Error = { CodexError.meaning($0) }
    private var pipe: CodexPipe?
    private var last = 0
    private var asked: [Int: CheckedContinuation<[String: Any], Error>] = [:]

    var isOpen: Bool { pipe != nil }

    /// Started, greeted, and signed in with ChatGPT. `made`: it can be stopped while it still begins.
    static func open(path: String, launch: CodexLaunch = CodexProcess.launch, made: (CodexClient) -> Void = { _ in }) async throws -> CodexClient {
        let client = CodexClient()
        made(client)
        client.pipe = try launch(path, { [weak client] in client?.read($0) }, { [weak client] in client?.end() })
        do {
            _ = try await client.ask("initialize", ["clientInfo": ["name": "chef_driver", "title": "Chef Driver", "version": "1"],
                                                    "capabilities": ["experimentalApi": true, "requestAttestation": false]])
            client.send(["method": "initialized"])
            let account = try await client.ask("account/read", ["refreshToken": false])["account"] as? [String: Any]
            guard account?["type"] as? String == "chatgpt" else { throw CodexError.notSignedIn }
            return client
        } catch {
            client.stop()
            throw error
        }
    }

    func ask(_ method: String, _ params: [String: Any], seconds: Double = 30) async throws -> [String: Any] {
        guard isOpen else { throw CodexError.ended }
        last += 1
        let id = last
        let limit = Task { [weak self] in
            try await Task.sleep(for: .seconds(seconds))
            self?.answer(id, .failure(CodexError.noAnswer))
        }
        defer { limit.cancel() }
        return try await withCheckedThrowingContinuation { asked[id] = $0; send(["id": id, "method": method, "params": params]) }
    }

    func stop() {
        let old = pipe
        pipe = nil
        old?.stop()
        for id in asked.keys { answer(id, .failure(CodexError.ended)) }
    }

    private func answer(_ id: Int, _ result: Result<[String: Any], Error>) { asked.removeValue(forKey: id)?.resume(with: result) }

    private func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        pipe?.write(String(decoding: data, as: UTF8.self))
    }

    private func read(_ line: String) {
        guard isOpen, let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return }
        if let method = message["method"] as? String {
            // Codex wants something (a tool, a permission): there is nothing here that it may use.
            if let id = message["id"] { send(["id": id, "error": ["code": -32601, "message": "Not available in Chef Driver."] as [String: Any]]) }
            else { heard?(method, message["params"] as? [String: Any] ?? [:]) }
        } else if let id = CodexCLI.whole(message["id"]) {
            if let wrong = message["error"] as? [String: Any] { answer(id, .failure(understand(wrong["message"] as? String ?? ""))) }
            else { answer(id, .success(message["result"] as? [String: Any] ?? [:])) }
        }
    }

    private func end() {
        guard isOpen else { return }
        stop()
        ended?()
    }
}

/// A ChatGPT model as Chef's brain: one conversation in one `codex app-server`. Every `send` ends with exactly one `.result`.
@MainActor
public final class CodexSession: ClaudeSessioning {
    public var eventHandler: ((ClaudeEvent) -> Void)?
    public var terminationHandler: ((String?) -> Void)?
    public private(set) var isRunning = false

    private struct Waiting { let text: String, image: Data? }

    private final class Turn {
        let started = ContinuousClock.now
        var heard = ContinuousClock.now
        let model: String
        var id: String?
        var text = "", item = ""
        var input: Int?, output: Int?, cached: Int?
        var problem: CodexError?
        /// Codex said that it asks the server again, after the pause the server wants.
        var waits = false
        init(model: String) { self.model = model }
        var ms: Int { HTTPModelSession.milliseconds(started.duration(to: .now)) }
    }

    private let config: () -> HTTPModelConfig?
    private let path: () async throws -> String
    private let launch: CodexLaunch
    private let patience: Double, silence: Double, primes: Bool
    /// `opened`: the same one, already while it begins.
    private var client: CodexClient?, opened: CodexClient?
    private var opening: Task<Void, Never>?
    /// The conversation, the prompt it was started with, and whether anything was said in it.
    private var thread: (id: String, prompt: String, isUsed: Bool)?
    private var queue: [Waiting] = []
    private var active: Turn?
    /// Interrupted, and not finished at Codex yet: a new message before that would be added to it.
    private var leaving: Turn?
    /// A first word in a new conversation, to which nobody listens: the first answer takes ChatGPT 4 to 20 seconds, every later one 1 to 3.
    /// Said while the user hasn't asked for anything yet.
    private var primer: Turn?
    /// The conversation ended with its Codex, and nobody was told: the next message would come into an empty one.
    private var isLost = false
    /// Codex shortened the conversation, or will soon.
    private var isShortened = false, isNearlyFull = false
    private var outbox: [ClaudeEvent] = []
    private var isTelling = false

    public convenience init(configProvider: @escaping () -> HTTPModelConfig?, path: @escaping () async throws -> String = CodexCLI.find, primes: Bool = false) {
        self.init(config: configProvider, path: path, primes: primes, launch: CodexProcess.launch)
    }

    /// `patience`: seconds until an interrupted Codex has to be quiet. `silence`: how long a turn may go on without a sign of life, and three times as long while Codex waits for the server.
    init(config: @escaping () -> HTTPModelConfig?, path: @escaping () async throws -> String, patience: Double = 5, silence: Double = 60, primes: Bool = false, launch: @escaping CodexLaunch) {
        (self.config, self.path, self.patience, self.silence, self.primes, self.launch) = (config, path, patience, silence, primes, launch)
    }

    public var keepsEarlierScreens: Bool { !isShortened && !isNearlyFull }

    public func start() throws {
        isLost = false
        try begin()
    }

    private func begin() throws {
        _ = try valid()
        isRunning = true
        connect()
    }

    public func send(text: String, imageJPEG: Data?, priority: MessagePriority?) throws {
        if isLost {
            isLost = false
            isRunning = true
            outbox += Self.failure(CodexError.words(CodexError.ended), ms: 0)
            return tellSoon()
        }
        try begin()
        isShortened = false
        if priority == .now, active != nil { interrupt() }
        queue.append(Waiting(text: text, image: imageJPEG))
        next()
    }

    /// The turn that runs, or what still waits for Codex: that is not sent any more.
    public func interrupt() {
        if let turn = active {
            active = nil
            if !turn.text.isEmpty { outbox.append(.messageStop) }
            outbox.append(.result(TurnResult(isError: false, subtype: "interrupted", text: turn.text.isEmpty ? nil : turn.text, durationMs: turn.ms,
                                             inputTokens: turn.input, outputTokens: turn.output, cacheReadTokens: turn.cached, terminalReason: "interrupted")))
            leave(turn)
        } else if !queue.isEmpty {
            queue.removeFirst()
            outbox.append(.result(TurnResult(isError: false, subtype: "interrupted", text: nil, durationMs: 0, terminalReason: "interrupted")))
        } else { return }
        tellSoon()
    }

    /// A new conversation in the same Codex. The `ClaudeLaunchConfig` is for Claude Code only.
    public func restart(config: ClaudeLaunchConfig?) throws {
        drop()
        do { _ = try valid() } catch { shutdown(); throw error }
        isRunning = true
        connect()
    }

    public func shutdown() {
        drop()
        replace()
        isRunning = false
    }

    /// Nothing of this Codex is waited for any more; the next message starts another one.
    private func replace() {
        opening?.cancel()
        opened?.stop()
        client?.stop()
        (opening, opened, client, thread, leaving, primer) = (nil, nil, nil, nil, nil, nil)
    }

    private func valid() throws -> HTTPModelConfig {
        guard let config = config() else { throw HTTPModelSessionError.notConfigured }
        guard !config.model.isEmpty else { throw HTTPModelSessionError.missingModel(provider: "ChatGPT") }
        return config
    }

    private static func prompt(_ config: HTTPModelConfig) -> String {
        OpenCodeCLI.agentPrompt(systemPrompt: config.systemPrompt, exampleUser: config.exampleUser, exampleReply: config.exampleReply)
    }

    /// Forgets the conversation and everything that waits in it.
    private func drop() {
        // In the middle of something, nobody knows when this Codex is free again.
        if active != nil || leaving != nil || opening != nil || primer != nil { replace() }
        if let thread, let client { Task { _ = try? await client.ask("thread/unsubscribe", ["threadId": thread.id]) } }
        (active, thread, isShortened, isNearlyFull, isLost) = (nil, nil, false, false, false)
        queue.removeAll()
        outbox.removeAll()
    }

    // MARK: Codex

    private func connect() {
        guard opening == nil, thread == nil || client?.isOpen != true else { return }
        thread = nil
        opening = Task { [weak self] in
            do { try await self?.open() } catch {
                guard let self, !Task.isCancelled else { return }
                // Asked again, this one would only say the same: also after an update or a new sign-in.
                if [.noAnswer, .tooOld, .notSignedIn].contains(error as? CodexError) { self.replace() }
                (self.opening, self.opened) = (nil, nil)
                self.failAll(CodexError.words(error))
            }
        }
    }

    private func open() async throws {
        let config = try valid()
        if client?.isOpen != true {
            let place = try await path()
            try Task.checkCancellation()
            let made = try await CodexClient.open(path: place, launch: launch) { self.opened = $0 }
            guard !Task.isCancelled else { return made.stop() }
            made.heard = { [weak self] in self?.hear($0, $1) }
            made.ended = { [weak self] in self?.gone() }
            client = made
        }
        guard let client else { return }
        let settings = try await client.ask("config/read", ["includeLayers": false])["config"] as? [String: Any]
        let servers = (settings?["mcp_servers"] as? [String: Any] ?? [:]).keys.sorted()
        guard !Task.isCancelled else { return }
        let prompt = Self.prompt(config)
        let made = try await client.ask("thread/start", CodexCLI.threadParams(model: config.model, prompt: prompt, effort: config.reasoningEffort ?? "low", servers: servers,
                                                                              folder: FileManager.default.temporaryDirectory.path))
        guard !Task.isCancelled else { return }
        guard let id = (made["thread"] as? [String: Any])?["id"] as? String else { throw CodexError.failed("it didn't begin a conversation.") }
        // One that doesn't know how to keep the user's own set-up out would bring its tools along.
        guard made["isolatedDynamicTools"] as? Bool == true else { throw CodexError.tooOld }
        thread = (id, prompt, false)
        (opening, opened) = (nil, nil)
        outbox.append(.initialized(sessionID: id, model: config.model))
        tell()
        next()
        if active == nil { prime(client, id, model: config.model) }
    }

    private func prime(_ client: CodexClient, _ id: String, model: String) {
        guard primes, queue.isEmpty, thread?.id == id else { return }
        let turn = Turn(model: model)
        primer = turn
        Task { [weak self] in
            do {
                let made = try await client.ask("turn/start", ["threadId": id, "input": [["type": "text", "text": Self.firstWord, "text_elements": [Any]()] as [String: Any]], "model": model])
                turn.id = (made["turn"] as? [String: Any])?["id"] as? String
            } catch {
                // Without an answer nobody knows what still comes of it: then it goes, and Codex with it.
                if error as? CodexError == .noAnswer { self?.giveUpPriming(turn) } else { self?.primed(turn) }
            }
        }
        // Whatever becomes of it: what the user wants doesn't wait for it for long.
        Task { [weak self, silence] in
            try? await Task.sleep(for: .seconds(min(silence, 25)))
            self?.giveUpPriming(turn)
        }
    }

    private func giveUpPriming(_ turn: Turn) {
        guard primer === turn else { return }
        replace()
        if !queue.isEmpty { connect() }
    }

    static let firstWord = "Nothing to do yet. Answer only: ok"

    private func primed(_ turn: Turn) {
        guard primer === turn else { return }
        primer = nil
        next()
    }

    /// Codex ended by itself. The next message starts it again.
    private func gone() {
        codexLog.error("Codex ended by itself")
        lose(CodexError.ended)
    }

    /// Codex is gone, and the conversation with it.
    private func lose(_ problem: CodexError) {
        isLost = thread?.isUsed == true && active == nil && queue.isEmpty
        replace()
        failAll(CodexError.words(problem))
    }

    // MARK: Turns

    private func next() {
        guard isRunning, active == nil, leaving == nil, opening == nil, primer == nil, !queue.isEmpty else { return }
        guard let config = try? valid() else { return failAll("Check the model in Chef Driver Settings.") }
        // Other instructions count from the next conversation on: in the middle of this one, the task would be forgotten.
        guard let client, client.isOpen, let thread, thread.isUsed || thread.prompt == Self.prompt(config) else { thread = nil; return connect() }
        self.thread?.isUsed = true
        let waiting = queue.removeFirst()
        let turn = Turn(model: config.model)
        active = turn
        var input: [[String: Any]] = []
        if let image = waiting.image, config.sendsImages { input.append(["type": "image", "url": "data:image/jpeg;base64," + image.base64EncodedString()]) }
        input.append(["type": "text", "text": waiting.text, "text_elements": [Any]()])
        watch(turn)
        Task { [weak self] in
            do {
                let made = try await client.ask("turn/start", ["threadId": thread.id, "input": input, "model": config.model])
                self?.name(turn, (made["turn"] as? [String: Any])?["id"] as? String)
            } catch {
                guard let self else { return }
                let problem = error as? CodexError ?? .noAnswer
                if problem == .noAnswer, self.active === turn || self.leaving === turn { self.replace() }
                if self.leaving === turn { self.leaving = nil; self.next() }
                self.fail(turn, problem)
            }
        }
    }

    /// A turn of which nothing is heard any more ends, and Codex with it: a late answer must never be taken for the next one.
    private func watch(_ turn: Turn) {
        Task { [weak self, silence] in
            while true {
                let quiet = Double(HTTPModelSession.milliseconds(turn.heard.duration(to: .now))) / 1000
                let limit = turn.waits ? silence * 3 : silence
                if quiet >= limit { break }
                try? await Task.sleep(for: .seconds(max(min(limit - quiet, silence), 0.01)))
                guard self?.active === turn else { return }
            }
            guard let self, self.active === turn else { return }
            self.replace()
            self.fail(turn, .noAnswer)
        }
    }

    private func name(_ turn: Turn, _ id: String?) {
        guard turn.id == nil, let id else { return }
        turn.id = id
        if leaving === turn { stopAtCodex(turn) }
    }

    private func leave(_ turn: Turn) {
        leaving = turn
        stopAtCodex(turn)
        Task { [weak self, patience] in
            try? await Task.sleep(for: .seconds(patience))
            // It doesn't stop. What waits belongs to a conversation that is lost with it: that is said, not guessed at.
            guard let self, self.leaving === turn else { return }
            self.lose(.noAnswer)
        }
    }

    private func stopAtCodex(_ turn: Turn) {
        guard let id = turn.id, let client, let thread else { return }
        Task { _ = try? await client.ask("turn/interrupt", ["threadId": thread.id, "turnId": id]) }
    }

    private func hear(_ method: String, _ p: [String: Any]) {
        guard let thread, p["threadId"] as? String == thread.id else { return }
        let ended = p["turn"] as? [String: Any]
        let id = p["turnId"] as? String ?? ended?["id"] as? String
        if let turn = primer {
            if method == "turn/completed", turn.id == nil || id == nil || turn.id == id { primed(turn) }
            return
        }
        if method == "turn/started", let turn = active ?? leaving { name(turn, id) }
        if method == "turn/completed", let old = leaving, old.id == nil || old.id == id { leaving = nil; return next() }
        guard let turn = active, turn.id == nil || id == nil || turn.id == id else { return }
        turn.heard = .now
        if method == "error" { turn.waits = p["willRetry"] as? Bool == true } else if method.hasPrefix("item/") || method.hasPrefix("turn/") { turn.waits = false }
        switch method {
        case "item/agentMessage/delta":
            guard var text = p["delta"] as? String, !text.isEmpty else { return }
            let item = p["itemId"] as? String ?? ""
            if turn.text.isEmpty { outbox.append(.messageStart) } else if item != turn.item, !turn.text.hasSuffix("\n") { text = "\n" + text }
            turn.item = item
            turn.text += text
            outbox.append(.textDelta(text))
            tell()
        case "item/started":
            if (p["item"] as? [String: Any])?["type"] as? String == "contextCompaction" { isShortened = true }
        case "thread/tokenUsage/updated":
            guard let usage = p["tokenUsage"] as? [String: Any], let last = usage["last"] as? [String: Any] else { return }
            let cached = CodexCLI.whole(last["cachedInputTokens"]) ?? 0
            (turn.input, turn.output, turn.cached) = ((CodexCLI.whole(last["inputTokens"]) ?? cached) - cached, CodexCLI.whole(last["outputTokens"]), cached)
            if let all = CodexCLI.whole(last["totalTokens"]), let room = CodexCLI.whole(usage["modelContextWindow"]), room > 0 { isNearlyFull = all * 10 > room * 6 }
        case "error":
            // ChatGPT allows so many requests a minute, and a team reaches that quickly: Codex waits until the minute is over. It says the same when the connection broke.
            if turn.waits { outbox.append(.waiting); tell() } else { turn.problem = Self.problem(p["error"], turn) }
        case "turn/completed":
            switch ended?["status"] as? String {
            case "completed" where !turn.text.isEmpty: finish(turn)
            case "completed": fail(turn, turn.problem ?? .failed("\(turn.model) gave an empty answer. Try again, or pick another model in Chef Driver Settings."))
            default: fail(turn, Self.problem(ended?["error"], turn) ?? turn.problem ?? .failed("the answer was stopped."))
            }
        default: break
        }
    }

    private static func problem(_ error: Any?, _ turn: Turn) -> CodexError? {
        (error as? [String: Any]).map { CodexError.meaning($0["message"] as? String ?? "", info: $0["codexErrorInfo"], model: turn.model) }
    }

    private func finish(_ turn: Turn) {
        active = nil
        outbox += [.messageStop, .assistant(text: turn.text, synthetic: false),
                   .result(TurnResult(isError: false, subtype: "success", text: turn.text, durationMs: turn.ms, inputTokens: turn.input, outputTokens: turn.output,
                                      cacheReadTokens: turn.cached, terminalReason: "completed"))]
        tell()
        next()
    }

    private func fail(_ turn: Turn, _ problem: CodexError) {
        guard active === turn else { return }
        active = nil
        if problem == .notSignedIn { replace() }
        outbox += Self.failure(CodexError.words(problem), ms: turn.ms)
        tell()
        next()
    }

    private func failAll(_ text: String) {
        let count = queue.count + (active == nil ? 0 : 1)
        queue.removeAll()
        active = nil
        for _ in 0..<count { outbox += Self.failure(text, ms: 0) }
        tellSoon()
    }

    private static func failure(_ text: String, ms: Int) -> [ClaudeEvent] {
        codexLog.error("Turn failed: \(text, privacy: .public)")
        return [.assistant(text: text, synthetic: true), .result(TurnResult(isError: true, subtype: "error", text: text, durationMs: ms, terminalReason: TurnResult.modelAPIErrorReason))]
    }

    // MARK: Telling

    /// Not from inside a call of the listener.
    private func tellSoon() { Task { [weak self] in self?.tell() } }

    private func tell() {
        guard !isTelling else { return }
        isTelling = true
        defer { isTelling = false }
        while !outbox.isEmpty { eventHandler?(outbox.removeFirst()) }
    }
}
