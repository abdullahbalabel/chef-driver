import Foundation
import ChefCore

extension ModelPreset {
    /// The configuration Chef Driver's agent uses for an API model: the Chef Driver system prompt and
    /// the example exchange that keeps models in the command format. `baseURL` replaces the preset's
    /// (custom endpoints, a remote Ollama, …).
    func agentConfig(model: String, apiKey: String, customInstructions: String, baseURL: URL? = nil) -> HTTPModelConfig {
        var config = makeConfig(model: model, apiKey: apiKey,
                                systemPrompt: SystemPrompt.build(customInstructions: customInstructions),
                                baseURL: baseURL)
        config.exampleUser = SystemPrompt.exampleUser
        config.exampleReply = SystemPrompt.exampleReply
        return config
    }
}

/// The session for an API model config: OpenCode's and Codex's own backends for their presets, else HTTP.
@MainActor
func makeAPISession(_ config: HTTPModelConfig) -> ClaudeSessioning {
    switch config.backend {
    case .openCode: OpenCodeSession(configProvider: { config })
    case .codex: CodexSession(configProvider: { config })
    default: HTTPModelSession(configProvider: { config })
    }
}

/// The one session AgentController talks to. It forwards to the backend of the selected model:
/// the Claude Code CLI for Claude models, OpenCodeSession for OpenCode models, CodexSession for ChatGPT's, or HTTPModelSession for API models (any `ModelPreset`:
/// MiniMax, DeepSeek, Kimi, OpenRouter, OpenAI, Gemini, Groq, Ollama, LM Studio, …). A model change takes effect at the next start or restart, which AgentController
/// triggers when the launch settings change; only the backend in use is ever created or running.
@MainActor
final class ModelSessionRouter: ClaudeSessioning {
    var eventHandler: ((ClaudeEvent) -> Void)? { didSet { active?.eventHandler = eventHandler } }
    var terminationHandler: ((String?) -> Void)? { didSet { active?.terminationHandler = terminationHandler } }

    private let wantsAPI: @MainActor () -> Bool
    private let makeClaude: @MainActor () -> ClaudeSessioning
    private let makeHTTP: @MainActor () -> HTTPModelSession
    private let wantsOpenCode: @MainActor () -> Bool
    private let makeOpenCode: @MainActor () -> OpenCodeSession
    private let wantsCodex: @MainActor () -> Bool
    private let makeCodex: @MainActor () -> CodexSession
    private var claude: ClaudeSessioning?
    private var http: HTTPModelSession?
    private var openCode: OpenCodeSession?
    private var codex: CodexSession?
    private var active: ClaudeSessioning?

    /// True while the API backend starts or restarts a conversation (it reads its configuration then).
    /// The app's config provider uses it to tell a new conversation, which takes the selected model,
    /// from a turn of the running one, which keeps the model it started with.
    private(set) var isLaunchingAPI = false

    init(wantsAPI: @escaping @MainActor () -> Bool,
         makeClaude: @escaping @MainActor () -> ClaudeSessioning,
         makeHTTP: @escaping @MainActor () -> HTTPModelSession,
         wantsOpenCode: @escaping @MainActor () -> Bool = { false },
         makeOpenCode: @escaping @MainActor () -> OpenCodeSession = { OpenCodeSession(configProvider: { nil }) },
         wantsCodex: @escaping @MainActor () -> Bool = { false },
         makeCodex: @escaping @MainActor () -> CodexSession = { CodexSession(configProvider: { nil }) }) {
        self.wantsAPI = wantsAPI
        self.makeClaude = makeClaude
        self.makeHTTP = makeHTTP
        self.wantsOpenCode = wantsOpenCode
        self.makeOpenCode = makeOpenCode
        self.wantsCodex = wantsCodex
        self.makeCodex = makeCodex
    }

    var isRunning: Bool { active?.isRunning ?? false }

    func start() throws { try launch { try $0.start() } }

    func send(text: String, imageJPEG: Data?, priority: MessagePriority?) throws {
        guard let active else { throw ClaudeSessionError.notRunning }
        try active.send(text: text, imageJPEG: imageJPEG, priority: priority)
    }

    func interrupt() { active?.interrupt() }

    func restart(config: ClaudeLaunchConfig?) throws { try launch { try $0.restart(config: config) } }

    func shutdown() { active?.shutdown() }

    var keepsEarlierScreens: Bool { active?.keepsEarlierScreens ?? true }

    /// Opens (or keeps open) the API connection so the next instruction skips the TLS handshake.
    /// Cheap and rate-limited; does nothing for Claude Code, which keeps its own warm process.
    func warmUp() {
        if wantsOpenCode() {
            if let openCode, active === openCode { openCode.warmUp() }
            return
        }
        guard wantsAPI(), let http, active === http, http.isRunning else { return }
        http.warmUp()
    }

    /// Runs `body` on the selected backend, flagging `isLaunchingAPI` when that is the API backend.
    private func launch(_ body: (ClaudeSessioning) throws -> Void) throws {
        let target = select()
        isLaunchingAPI = target === http || target === openCode || target === codex
        defer { isLaunchingAPI = false }
        try body(target)
    }

    private func select() -> ClaudeSessioning {
        let target: ClaudeSessioning
        if wantsOpenCode() {
            let session = openCode ?? makeOpenCode()
            openCode = session
            target = session
        } else if wantsCodex() {
            let session = codex ?? makeCodex()
            codex = session
            target = session
        } else if wantsAPI() {
            let session = http ?? makeHTTP()
            http = session
            target = session
        } else {
            let session = claude ?? makeClaude()
            claude = session
            target = session
        }
        if active !== target {
            if let old = active {
                old.eventHandler = nil
                old.terminationHandler = nil
                old.shutdown()
            }
            target.eventHandler = eventHandler
            target.terminationHandler = terminationHandler
            active = target
        }
        return target
    }
}
