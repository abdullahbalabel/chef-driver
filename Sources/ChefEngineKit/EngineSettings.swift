import ChefCore
import Foundation

/// What the host sends in `configure`. The API key arrives over the private pipe, stays in memory, and is never
/// written or logged; the host keeps it in the Windows Credential Manager.
public struct EngineSettings: Equatable, Sendable {
    /// "claude", or a `ModelPreset` id ("deepseek", "opencode", "ollama", …).
    public var provider = "claude"
    public var model = ""
    public var baseURL: URL?
    public var apiKey = ""
    public var effort = "low"
    public var maxSteps = 40
    public var screenshots = ScreenshotPolicy.auto
    public var customInstructions = ""
    public var claudePath = ""
    public var instantCommands = true
    /// What is said while he listens goes to the model, which decides what it is for (`Understanding`).
    public var understands = false
    /// Set for an agent of a team: who else works, and how to talk to them (`TeamPlan.rules`).
    public var teamRules = ""
    /// Its name.
    public var teamName = ""
    /// Files and Excel directly, without the mouse (`DirectWork`).
    public var shortWay = true
    /// Each agent of a team has a part of the screen.
    public var splitScreen = true
    /// The longer edge of what the model sees, in pixels.
    public var screenshotWidth = 1280

    /// Longer tasks go on alone after the plan and after an interruption; otherwise he asks first.
    public var goesOnAlone = false
    /// Answers may come as a panel.
    public var visualAnswers = true
    /// What a task came to is shown in a card, also a small one.
    public var showsResults = false, showsSmallResults = true
    /// Where the place in a longer task is kept, and the folder with the routines; empty for neither.
    public var placeFile = "", routinesFolder = ""

    /// The file with what is kept between tasks; empty when the user turned it off.
    public var memoryFile = ""

    public init() {}

    public init(json: [String: Any]) {
        provider = json["provider"] as? String ?? provider
        model = (json["model"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        baseURL = (json["baseURL"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        apiKey = (json["apiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        effort = json["effort"] as? String ?? effort
        maxSteps = min(max(JSON.int(json["maxSteps"]) ?? maxSteps, 1), 200)
        screenshots = (json["screenshots"] as? String).flatMap(ScreenshotPolicy.init(rawValue:)) ?? screenshots
        customInstructions = json["customInstructions"] as? String ?? ""
        claudePath = json["claudePath"] as? String ?? ""
        instantCommands = json["instantCommands"] as? Bool ?? true
        understands = json["understands"] as? Bool ?? false
        teamRules = json["teamRules"] as? String ?? ""
        teamName = json["teamName"] as? String ?? ""
        shortWay = json["shortWay"] as? Bool ?? true
        splitScreen = json["splitScreen"] as? Bool ?? true
        memoryFile = json["memoryFile"] as? String ?? ""
        goesOnAlone = json["goesOnAlone"] as? Bool ?? false
        visualAnswers = json["visualAnswers"] as? Bool ?? true
        showsResults = json["showsResults"] as? Bool ?? false
        showsSmallResults = json["showsSmallResults"] as? Bool ?? true
        placeFile = json["placeFile"] as? String ?? ""
        routinesFolder = json["routinesFolder"] as? String ?? ""
        screenshotWidth = min(max(JSON.int(json["screenshotWidth"]) ?? screenshotWidth, 640), 2048)
    }

    private var allInstructions: String { [customInstructions, usesShortWay ? DirectWork.rules : "", worksAlone ? TaskPlace.rules : "", worksAlone && visualAnswers ? AnswerPanel.rules : "", worksAlone && visualAnswers && showsResults ? AnswerPanel.resultRules : "", teamRules].filter { !$0.isEmpty }.joined(separator: "\n\n") }

    /// Not an agent of a team, who does one part of a task that is kept and shown as a whole.
    var worksAlone: Bool { teamRules.isEmpty }
    var place: TaskPlaceFile? {
        guard !placeFile.isEmpty, worksAlone || !teamName.isEmpty else { return nil }
        let file = TaskPlaceFile(file: URL(fileURLWithPath: placeFile))
        return worksAlone ? file : file.part(teamName)
    }

    /// An agent of a team stays in its own app.
    var usesShortWay: Bool { shortWay && teamRules.isEmpty }

    public var preset: ModelPreset? { provider == "claude" ? nil : ModelPreset.preset(id: provider) }

    /// The settings the agent loop reads. API models are named "<provider>/<model>", so a change of provider
    /// counts as a change of model.
    var agent: AgentSettings {
        let name = preset.map { "\($0.id)/\(model.isEmpty ? $0.defaultModel : model)" } ?? ClaudeModels.launchName(model.isEmpty ? "haiku" : model)
        var agent = AgentSettings(model: name, effort: effort, maxStepsPerTask: maxSteps, screenshotPolicy: screenshots,
                             customInstructions: allInstructions, claudePath: claudePath,
                             instantCommands: instantCommands && teamRules.isEmpty, headStart: instantCommands && teamRules.isEmpty)
        (agent.goesOnAlone, agent.visualAnswers, agent.isInTeam) = (goesOnAlone || !worksAlone, visualAnswers && worksAlone, !worksAlone)
        (agent.showsResults, agent.showsSmallResults) = (showsResults && worksAlone, showsSmallResults)
        return agent
    }

    /// An agent of a team works on its part only; the team's task is kept as a whole.
    var memory: AgentMemory? { memoryFile.isEmpty || !teamRules.isEmpty ? nil : AgentMemory(file: URL(fileURLWithPath: memoryFile)) }

    /// The API request settings, or nil for Claude Code.
    func apiConfig() -> HTTPModelConfig? {
        guard let preset else { return nil }
        var config = preset.makeConfig(model: model.isEmpty ? preset.defaultModel : model, apiKey: apiKey,
                                       systemPrompt: SystemPrompt.build(customInstructions: allInstructions),
                                       baseURL: preset.allowsCustomBaseURL ? baseURL : nil)
        if preset.backend == .codex { config.reasoningEffort = CodexCLI.effort(effort) }
        config.exampleUser = SystemPrompt.exampleUser
        config.exampleReply = SystemPrompt.exampleReply
        return config
    }
}

/// Forwards to the backend of the selected provider; a change takes effect at the next start or restart, which
/// the agent loop triggers when the settings change.
@MainActor
final class SwitchingSession: ClaudeSessioning {
    var eventHandler: ((ClaudeEvent) -> Void)? { didSet { active?.eventHandler = eventHandler } }
    var terminationHandler: ((String?) -> Void)? { didSet { active?.terminationHandler = terminationHandler } }

    private enum Kind { case claude, http, openCode, codex }
    private let settings: @MainActor () -> EngineSettings
    private let codexPath: () async throws -> String
    private var sessions: [Kind: ClaudeSessioning] = [:]
    private var active: ClaudeSessioning?

    init(settings: @escaping @MainActor () -> EngineSettings, codexPath: @escaping () async throws -> String) { (self.settings, self.codexPath) = (settings, codexPath) }

    var isRunning: Bool { active?.isRunning ?? false }
    var keepsEarlierScreens: Bool { active?.keepsEarlierScreens ?? true }
    func start() throws { try select().start() }
    func restart(config: ClaudeLaunchConfig?) throws { try select().restart(config: config) }
    func interrupt() { active?.interrupt() }
    func shutdown() { active?.shutdown() }

    func send(text: String, imageJPEG: Data?, priority: MessagePriority?) throws {
        guard let active else { throw ClaudeSessionError.notRunning }
        try active.send(text: text, imageJPEG: imageJPEG, priority: priority)
    }

    private func select() -> ClaudeSessioning {
        let current = settings()
        let kind: Kind = switch current.preset?.backend { case nil: .claude; case .openCode: .openCode; case .codex: .codex; default: .http }
        let target = sessions[kind] ?? make(kind)
        sessions[kind] = target
        if active !== target {
            active?.eventHandler = nil
            active?.terminationHandler = nil
            active?.shutdown()
            target.eventHandler = eventHandler
            target.terminationHandler = terminationHandler
            active = target
        }
        return target
    }

    private func make(_ kind: Kind) -> ClaudeSessioning {
        let settings = self.settings
        switch kind {
        case .claude: return ClaudeSession(configProvider: { ClaudeCLI.makeLaunchConfig(settings: settings().agent) })
        case .http: return HTTPModelSession(configProvider: { settings().apiConfig() })
        case .openCode: return OpenCodeSession(configProvider: { settings().apiConfig() })
        case .codex: return CodexSession(configProvider: { settings().apiConfig() }, path: codexPath, primes: true)
        }
    }
}
