import ChefCore
import Foundation

/// The agent loop behind a desktop host: takes the host's messages, runs tasks, reports back.
@MainActor
public final class Engine: AgentUI {
    public static let protocolVersion = 1

    let host: DesktopHost
    private let perception: HostPerception
    private let executor: HostExecutor
    private(set) var settings = EngineSettings()
    private var controller: AgentController!
    private let openTalk = OpenTalk()
    /// The model that splits a task, while it thinks.
    var planner: ClaudeSessioning?
    /// The host's front app, from its last `front` message, for instant commands.
    private var frontBundle: String?

    public init(host: DesktopHost, session: ClaudeSessioning? = nil) {
        HostPlatform.current = .windows
        self.host = host
        perception = HostPerception(host: host)
        executor = HostExecutor(host: host, perception: perception)
        let session = session ?? SwitchingSession(settings: { [weak self] in self?.settings ?? EngineSettings() })
        controller = AgentController(session: session, perception: perception, executor: executor, ui: self,
                                     settings: { [weak self] in self?.settings.agent ?? AgentSettings() })
        controller.memory = { [weak self] in self?.settings.memory }
        controller.frontmostBundleID = { [weak self] in self?.frontBundle }
    }

    /// Handles one message from the host.
    public func receive(_ message: [String: Any]) async {
        switch message["type"] as? String {
        case "configure":
            settings = EngineSettings(json: message)
            executor.shortWay = settings.usesShortWay
            perception.canvasLongEdge = settings.screenshotWidth
            controller.settingsChanged()
        case "submit":
            frontBundle = message["frontBundle"] as? String
            controller.submit(message["text"] as? String ?? "", source: message["voice"] as? Bool == true ? .voice : .typed)
        case "stop": controller.stop()
        case "newConversation": controller.newConversation()
        case "prewarm": controller.prewarm()
        case "talk": talk(message)
        case "userTookOver": controller.userTookOver()
        case "userResumed": controller.userResumed()
        case "providers":
            host.notify("providers", ["providers": Self.providers()])
            await refreshClaudeModels()
        case "test": await test(EngineSettings(json: message))
        case "claudeStatus": await claudeStatus(path: message["claudePath"] as? String ?? "")
        case "models": await listModels(EngineSettings(json: message))
        case "plan": await plan(message["text"] as? String ?? "", screen: JSON.rect(message["screen"]) ?? CGRect(x: 0, y: 0, width: 1920, height: 1080))
        case "teamFinished": settings.memory?.finished(message["text"] as? String ?? "", result: message["result"] as? String ?? "")
        case "stopPlanning": planner?.shutdown()
        case "told": executor.told(by: message["from"] as? String ?? "", message["text"] as? String ?? "")
        case "shutdown": controller.stop()
        default: host.notify("log", ["text": "unknown message \(message["type"] as? String ?? "?")"])
        }
    }

    /// The open conversation. The host turns speech into text on this computer and asks here what it means; words that
    /// aren't for Chef end here.
    private func talk(_ message: [String: Any]) {
        let text = message["text"] as? String ?? ""
        switch message["what"] as? String {
        case "mode":
            openTalk.always = message["always"] as? Bool ?? false
            host.notify("hints", ["name": [ChefName.hint(arabic: true), ChefName.hint(arabic: false)], "orders": [SpokenOrder.hint(arabic: true), SpokenOrder.hint(arabic: false)],
                                  "words": [VoiceApproval.hint(arabic: true), VoiceApproval.hint(arabic: false)]])
        case "busy": openTalk.busy = message["busy"] as? Bool ?? false
        // The first second of something said while he sleeps: is it his name?
        case "head":
            let called = openTalk.hears(text, chefSays: message["chefSays"] as? String)
            host.notify("named", ["id": JSON.int(message["id"]) ?? 0, "called": called, "near": !called && ChefName.isNear(text)])
        case "asks":
            var params: [String: Any] = ["id": JSON.int(message["id"]) ?? 0]
            if let word = openTalk.asks(text).word { (params["arabic"], params["english"]) = (word.arabic, word.english) }
            host.notify("approval", params)
        case "called": _ = openTalk.hears("يا شيف") // by a click
        case "answered": openTalk.askedNoMore()
        case "quiet": openTalk.answered()
        case "sleep": openTalk.sleep()
        case "hold": controller.hold()
        case "goOn": controller.release()
        case "heard":
            let order = openTalk.heard(text, called: message["called"] as? Bool ?? false, open: message["open"] as? Bool ?? false, chefSays: message["chefSays"] as? String)
            var params: [String: Any] = [:]
            switch order {
            case .ignore: params["order"] = "ignore"
            case .listen: params["order"] = "listen"
            case .ask(let words): (params["order"], params["text"]) = ("ask", words)
            case .stop: params["order"] = "stop"
            case .goOn: params["order"] = "goOn"
            case .approve: params["order"] = "approve"
            case .decline: params["order"] = "decline"
            case .tryAgain(let clickOnly): (params["order"], params["clickOnly"]) = ("tryAgain", clickOnly)
            }
            params["awake"] = openTalk.isAwake()
            params["awakeFor"] = openTalk.awakeFor()
            if openTalk.waits { params["wait"] = true }
            host.notify("order", params)
        default: break
        }
    }

    /// Claude Code's own list. The host gets the providers again when it says something new.
    private func refreshClaudeModels() async {
        let models = await ClaudeModels.ask(claudePath: settings.claudePath)
        guard !models.isEmpty, models != ClaudeModels.known else { return }
        ClaudeModels.known = models
        host.notify("providers", ["providers": Self.providers()])
        controller.settingsChanged()
    }

    static func providers() -> [[String: Any]] {
        let choices = ClaudeModels.choices()
        let claude: [String: Any] = [
            "id": "claude", "title": "Claude Code (your Claude subscription)", "defaultModel": "haiku",
            "models": choices.map(\.id), "titles": Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0.title) }), "needsKey": false, "customURL": false, "local": false,
            "note": "Install Claude Code, run claude once in a terminal and sign in. No API key needed.",
        ]
        return [claude] + ModelPreset.all.map { preset in
            var entry: [String: Any] = [
                "id": preset.id, "title": preset.title, "defaultModel": preset.defaultModel, "models": preset.models,
                "needsKey": preset.needsAPIKey, "customURL": preset.allowsCustomBaseURL, "local": preset.isLocal,
                "baseURL": preset.baseURL.absoluteString, "note": preset.setupNote,
            ]
            if let help = preset.keyHelpURL { entry["keyURL"] = help.absoluteString }
            return entry
        }
    }

    private func test(_ settings: EngineSettings) async {
        let ok: Bool
        let text: String
        if let config = settings.apiConfig(), config.backend != .openCode {
            let result = await HTTPModelSession.testConnection(config)
            (ok, text) = (result.ok, result.message)
        } else if settings.preset != nil {
            let path = await OpenCodeCLI.resolve()
            (ok, text) = (path != nil, path == nil ? "OpenCode isn't installed. Get it from opencode.ai." : "OpenCode is installed.")
        } else {
            let status = await ClaudeCLI.status(override: settings.claudePath)
            (ok, text) = (status.isInstalled && status.loggedIn, status.detail ?? (status.loggedIn ? "Signed in" : "Not signed in"))
        }
        host.notify("testResult", ["ok": ok, "text": text])
    }

    /// Whether Claude Code is there and signed in, for Setup and Settings.
    private func claudeStatus(path: String) async {
        let status = await ClaudeCLI.status(override: path)
        var params: [String: Any] = ["installed": status.isInstalled, "signedIn": status.loggedIn]
        if let v = status.cliPath { params["path"] = v }
        if let v = status.version { params["version"] = v }
        if let v = status.detail { params["text"] = v }
        host.notify("claudeStatus", params)
    }

    private func listModels(_ settings: EngineSettings) async {
        do {
            var models = settings.preset == nil ? ClaudeModels.choices().map(\.id) : []
            if let preset = settings.preset, let config = settings.apiConfig(), config.backend != .openCode {
                models = config.backend == .ollama ? await HTTPModelSession.ollamaModels(baseURL: config.baseURL)
                    : try await HTTPModelSession.listModels(config, modelsURL: preset.modelsURL)
            }
            host.notify("models", ["provider": settings.provider, "models": models])
        } catch {
            host.notify("models", ["provider": settings.provider, "models": [String](), "error": error.localizedDescription])
        }
    }

    // MARK: AgentUI

    public func agentPhaseChanged(_ phase: AgentPhase) {
        var params: [String: Any] = ["busy": phase.isBusy]
        switch phase {
        case .idle: params["phase"] = "idle"
        case .starting: params["phase"] = "starting"
        case .thinking: params["phase"] = "thinking"
        case .acting: params["phase"] = "acting"
        case .confirming: params["phase"] = "confirming"
        case .paused: params["phase"] = "paused"
        case .error(let text):
            params["phase"] = "error"
            params["text"] = text
        }
        host.notify("phase", params)
    }

    public func agentActivity(_ text: String?) { host.notify("activity", Self.both(text ?? "")) }
    public func agentSaid(_ text: String) { host.notify("said", ["text": text]) }
    public func agentError(_ text: String) { host.notify("error", ["text": text]) }
    public func agentTaskStarted(_ instruction: String) { host.notify("taskStarted", ["text": instruction]) }

    /// The sentence, and its Arabic when it is one of the app's own.
    private static func both(_ text: String) -> [String: Any] {
        var params: [String: Any] = ["text": text]
        if let arabic = InArabic.of(text) { params["arabic"] = arabic }
        return params
    }

    /// Anything but a clear yes from the host counts as no.
    public func agentConfirm(_ question: String) async -> Bool {
        let answer = try? await host.call("confirm", Self.both(question))
        return answer?["approved"] as? Bool == true
    }

    public func agentMetrics(_ m: TurnMetrics) {
        var params: [String: Any] = [:]
        if let v = m.firstTokenMs { params["firstTokenMs"] = v }
        if let v = m.firstActionMs { params["firstActionMs"] = v }
        if let v = m.turnMs { params["turnMs"] = v }
        if let v = m.perceptionMs { params["perceptionMs"] = v }
        host.notify("metrics", params)
    }
}
