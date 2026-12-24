import AppKit
import ChefCore

/// Options shared by the debug modes (`--bench`, `--dry-run`, `--run-task`, `--list-models`, `--transcribe-bench`).
struct DebugOptions {
    /// The flags that start a debug mode instead of the app. They read the screen, act on it, use saved
    /// keys or write files, so only debug builds accept them (see `AppDelegate`).
    static let modeFlags = ["--bench", "--list-models", "--dry-run", "--run-task", "--team", "--submit", "--show-settings", "--show-setup", "--dump-screen", "--panel-snapshot",
                            "--transcribe-bench", "--hands-look", "--hands-draw", "--hands-rehearse", "--hands-beside"]

    /// `--model <id>`: "haiku" / "sonnet" / "opus" or "<preset>/<model>" (e.g. "openrouter/moonshotai/kimi-k3").
    var modelID: String?
    /// `--base-url <url>`: replaces the provider's base URL for API models.
    var baseURL: URL?
    /// Set when `--base-url` was given but isn't an http(s) URL.
    var problem: String?

    init(arguments: [String]) {
        modelID = Self.value(after: "--model", in: arguments)
        if let raw = Self.value(after: "--base-url", in: arguments) {
            baseURL = AppSettings.parseBaseURL(raw)
            if baseURL == nil { problem = "--base-url needs an http:// or https:// URL, got \(raw)" }
        }
    }

    /// The argument after `flag`, unless it is missing or another flag.
    static func value(after flag: String, in arguments: [String]) -> String? {
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
        let value = arguments[i + 1]
        return value.hasPrefix("--") ? nil : value
    }

    /// The key to use for a provider: the environment override, else the Keychain. With `--base-url` only the
    /// environment variable counts: a saved key is never sent to a server named on the command line.
    @MainActor
    static func apiKey(for preset: ModelPreset, baseURL: URL?) -> String {
        let keys = APIKeyStore.shared
        if let env = keys.environmentKey(for: preset.id) { return env }
        return baseURL == nil ? keys.key(for: preset.id) : ""
    }

    /// The configuration for an API model id with its key (see `apiKey(for:baseURL:)`), or an
    /// explanation of what is missing. nil config and nil problem = a Claude Code model.
    @MainActor
    static func apiConfig(for modelID: String, baseURL: URL?, settings: AppSettings) -> (config: HTTPModelConfig?, problem: String?) {
        guard let preset = ModelChoice.apiPreset(for: modelID) else {
            if modelID.contains("/") {
                let known = ModelPreset.all.map(\.id).joined(separator: ", ")
                return (nil, "unknown provider in \(modelID). Use <provider>/<model> with one of: \(known)")
            }
            return (nil, nil)
        }
        guard let config = settings.apiModelConfig(for: modelID, apiKey: apiKey(for: preset, baseURL: baseURL),
                                                   baseURLOverride: baseURL) else {
            return (nil, "no configuration for \(modelID)")
        }
        if baseURL == nil, settings.needsBaseURL(preset) {
            return (nil, "\(preset.title) needs a base URL: save it in Settings or pass --base-url <url>")
        }
        if config.requiresAPIKey, config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let variable = APIKeyStore.environmentVariable(for: preset.id)
            if baseURL != nil {
                return (nil, "--base-url never uses a saved key: set \(variable) for this run")
            }
            return (nil, "no \(preset.title) API key (save it in Settings, or set \(variable))")
        }
        if let problem = config.validationError() {
            return (nil, problem.errorDescription ?? "invalid configuration")
        }
        return (config, nil)
    }
}

/// `ChefDriver --list-models <preset id | model id> [--base-url <url>]`: prints the models the provider
/// offers (the list behind Settings' "Refresh models"), one per line. With `--base-url` only the key from
/// the environment is sent.
@MainActor
enum ModelListing {
    static func run(arguments: [String], settings: AppSettings) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        let options = DebugOptions(arguments: arguments)
        if let problem = options.problem {
            print(problem)
            return 2
        }
        let target = DebugOptions.value(after: "--list-models", in: arguments) ?? settings.model
        let presetID = target.split(separator: "/", maxSplits: 1).first.map(String.init) ?? target
        guard let preset = ModelPreset.preset(id: presetID), preset.backend != .claudeCode else {
            print("Unknown provider \(presetID). Providers: \(ModelPreset.all.map(\.id).joined(separator: ", "))")
            return 2
        }
        let model = target.contains("/") ? ModelChoice.apiModel(for: target) : settings.lastModel(for: preset)
        guard let config = settings.apiModelConfig(for: ModelChoice.apiID(preset: preset, model: model),
                                                   apiKey: DebugOptions.apiKey(for: preset, baseURL: options.baseURL),
                                                   baseURLOverride: options.baseURL) else { return 2 }
        do {
            let names = preset.backend == .openCode
                ? try await OpenCodeCLI.listModels()
                : preset.backend == .codex ? try await CodexCLI.listModels() : try await HTTPModelSession.listModels(config, modelsURL: options.baseURL == nil ? preset.modelsURL : nil)
            print("\(names.count) models from \(config.providerName) (\(config.baseURL.absoluteString)):")
            names.forEach { print($0) }
            return 0
        } catch {
            print("error: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
            return 1
        }
    }
}

/// `ChefDriver --run-task "<instruction>" [--model <id>] [--base-url <url>]`: runs ONE real task end to end
/// with the app's normal wiring (perception, the model, real clicks and typing), prints every action as it
/// runs and everything the agent says, declines every confirmation, and exits once the agent is idle
/// (or after 120 s). Pressing Escape twice, or moving the mouse or typing, stops it (as in the app; key
/// presses need the Accessibility permission for the process running it).
/// Exit codes: 0 = finished, 1 = the agent reported an error, 2 = bad arguments, 3 = timed out,
/// 4 = stopped at a confirmation (declined), 5 = stopped by the user.
@MainActor
enum TaskRunner {
    static let timeoutSeconds = Int(ProcessInfo.processInfo.environment["GLIDE_TASK_TIMEOUT"] ?? "") ?? 120
    static let exitDeclined: Int32 = 4
    static let exitStoppedByUser: Int32 = 5

    static func run(arguments: [String], settings: AppSettings, perception: PerceptionEngine,
                    executor: ActionExecuting, permissions: PermissionsProviding,
                    overlay: OverlayPresenting? = nil) async -> Int32 {
        let code = await runTask(arguments: arguments, settings: settings, perception: perception,
                                 executor: executor, permissions: permissions, overlay: overlay)
        ActuationKeyboardLayout.shared.restoreKeyboard()
        // The last reply streams in letter by letter and stays a few seconds; this process must not exit before it
        // has been read (the real app waits for it too). An async sleep keeps the main thread free so the text
        // keeps streaming. CHEF_QUICK_EXIT=1 skips the wait.
        if let overlay, ProcessInfo.processInfo.environment["CHEF_QUICK_EXIT"] != "1" {
            let wait = min(TeamLink.shared == nil ? 30 : 4, overlay.speechRemaining + 0.4)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        }
        return code
    }

    private static func runTask(arguments: [String], settings: AppSettings, perception: PerceptionEngine,
                    executor: ActionExecuting, permissions: PermissionsProviding,
                    overlay: OverlayPresenting? = nil) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        let options = DebugOptions(arguments: arguments)
        if let problem = options.problem {
            print(problem)
            return 2
        }
        let team = TeamLink.shared
        guard let instruction = (team?.member.job ?? DebugOptions.value(after: "--run-task", in: arguments))?
            .trimmingCharacters(in: .whitespacesAndNewlines), !instruction.isEmpty else {
            print("usage: ChefDriver --run-task \"<instruction>\" [--model <id>] [--base-url <url>]")
            return 2
        }
        overlay?.setWorking(true) // glow and screen place at once, not only after the model and the CLI are ready
        let modelID = options.modelID ?? settings.model
        var agentSettings = settings.agentSettings
        agentSettings.model = modelID
        agentSettings.instantCommands = false // this mode tests the model
        agentSettings.headStart = TargetApp.query == nil
        if let team {
            await team.openApp()
            let own = agentSettings.customInstructions
            agentSettings.customInstructions = (own.isEmpty ? "" : own + "\n\n") + (team.script.after?.teamRules(for: team.name, sharesScreen: AgentOptions.splitScreen) ?? team.script.plan.rules(for: team.name, windowIsReady: OwnWindow.element != nil, sharesScreen: AgentOptions.splitScreen))
        }
        let frozen = agentSettings

        let session: ClaudeSessioning
        let api = DebugOptions.apiConfig(for: modelID, baseURL: options.baseURL, settings: settings)
        if let problem = api.problem {
            print("error: \(problem)")
            return 2
        }
        if var config = api.config {
            // Without this every model but Claude knew nothing of its team: it looked for a teammate among the user's contacts.
            if team != nil { config.systemPrompt = SystemPrompt.build(customInstructions: frozen.customInstructions) }
            session = makeAPISession(config)
            print("model: \(config.model) on \(config.providerName) (\(config.baseURL.absoluteString)), screenshots \(config.sendsImages ? "on" : "off")")
        } else {
            _ = await ClaudeCLI.status(override: settings.claudePath) // finds the CLI off the main thread
            guard ClaudeCLI.makeLaunchConfig(settings: frozen) != nil else {
                print("error: Claude Code CLI not found. Install Claude Code, then run claude in Terminal once to sign in.")
                return 2
            }
            session = ClaudeSession(configProvider: { ClaudeCLI.makeLaunchConfig(settings: frozen) }, prewarmStandby: false)
            print("model: \(modelID) via Claude Code")
        }
        defer { session.shutdown() }

        for kind in [PermissionKind.accessibility, .screenRecording] where permissions.state(kind) != .granted {
            print("warning: \(kind.displayName) isn't granted to this process; actions or screenshots may fail.")
        }

        let ui = TaskRunnerUI()
        ui.overlay = overlay
        ui.team = team
        let proxy = PrintingExecutorProxy(inner: executor)
        let agent = AgentController(session: session, perception: perception, executor: proxy, ui: ui,
                                    settings: { frozen })
        if let team {
            agent.placeFile = { team.placeFile }
            team.onBreak = { [weak agent] in agent?.suspend($0) }
            team.onHold = { [weak agent] in if $0 { agent?.hold() } else { agent?.release() } }
        }

        // The kill switch: this run clicks and types into other apps, so Ctrl-C in the terminal may not
        // reach it. Stopping (not pausing) is the safe choice when nobody is watching the panel.
        let activity = UserActivityMonitor()
        var stoppedBy: String?
        func stopByUser(_ reason: String) {
            guard agent.phase.isBusy, stoppedBy == nil else { return }
            stoppedBy = reason
            agent.stop()
            print("          stopped by \(reason)")
        }
        activity.onDoubleEscape = { stopByUser("double Escape") }
        activity.onUserTakeover = {
            if team == nil { stopByUser("mouse or keyboard input") } else if settings.pauseOnUserInput { agent.userTookOver() }
        }
        activity.onUserIdle = { if team != nil { agent.userResumed() } }
        defer { team?.finish(ui.lastError.isEmpty ? ui.lastSaid : ui.lastError, refused: ui.declined > 0, left: ui.left); activity.stop(); overlay?.setWorking(false); overlay?.hideAgentCursor(); CFRunLoopRunInMode(.defaultMode, 1.0, false) }

        var wasBusy = false
        agent.onPhaseChange = { phase in
            if phase.isBusy { wasBusy = true }
            activity.agentActive = phase.isBusy
            ChefFeelings.phaseChanged(phase)
            overlay?.setWorking(phase.isBusy && phase != .paused) // show the glow in --run-task too (owner request, 21 Dec 2026)
            print("          [\(Self.describe(phase))]")
        }

        activity.start()
        print("To abort: press Escape twice, or move the mouse or type.")
        print("task: \(instruction)")
        let start = DispatchTime.now()
        proxy.start = start
        while team?.isHeld == true { try? await Task.sleep(nanoseconds: 50_000_000) }
        if let team, team.script.after != nil, var left = team.placeFile?.load() { // his part was interrupted: on with it
            left.interrupted = left.interrupted ?? .closed
            agent.start(left.task, place: left)
        } else { agent.submit(instruction, source: .typed) }
        var deadline = start.uptimeNanoseconds + UInt64(team == nil ? timeoutSeconds : 420) * 1_000_000_000
        while DispatchTime.now().uptimeNanoseconds < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if agent.phase == .paused { deadline += 100_000_000 } // the user's time isn't his
            if wasBusy, !agent.phase.isBusy { break }
            if !wasBusy, case .error = agent.phase { break }
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9
        if agent.phase.isBusy {
            if team == nil { agent.stop() } else { agent.suspend(.limit) }
            print(String(format: "timed out after %.0f s; stopped the agent", seconds))
            return 3
        }
        if case let .error(message) = agent.phase {
            print(String(format: "error after %.1f s: ", seconds) + message)
            return 1
        }
        if let reason = stoppedBy {
            print(String(format: "stopped by %@ after %.1f s, %d actions", reason, seconds, proxy.performed))
            return exitStoppedByUser
        }
        if ui.declined > 0 {
            print(String(format: "stopped at a confirmation (declined) after %.1f s, %d actions", seconds, proxy.performed))
            return exitDeclined
        }
        print(String(format: "done in %.1f s, %d actions", seconds, proxy.performed))
        return 0
    }

    private static func describe(_ phase: AgentPhase) -> String {
        switch phase {
        case .idle: return "idle"
        case .starting: return "starting"
        case .thinking: return "thinking"
        case .acting: return "acting"
        case .confirming: return "confirming"
        case .paused: return "paused"
        case .error: return "error"
        }
    }
}

/// Forwards to the real executor and prints each action as it is performed (and failures and `say`).
@MainActor
private final class PrintingExecutorProxy: ActionExecuting, ActionExecutorDelegate {
    private let inner: ActionExecuting
    weak var delegate: ActionExecutorDelegate?
    var start = DispatchTime.now()
    private(set) var performed = 0

    init(inner: ActionExecuting) {
        self.inner = inner
        inner.delegate = self
    }

    var isPaused: Bool {
        get { inner.isPaused }
        set { inner.isPaused = newValue }
    }

    func enqueue(_ action: Action) { inner.enqueue(action) }
    func drain() async { await inner.drain() }
    func cancelAll() { inner.cancelAll() }
    func takeFeedback() -> [String] { inner.takeFeedback() }

    private var elapsed: String {
        String(format: "%6d ms  ", (DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
    }

    func executorWillPerform(_ action: Action, description: String) {
        performed += 1
        print(elapsed + action.shortDescription + (description == action.shortDescription ? "" : "  (\(description))"))
        delegate?.executorWillPerform(action, description: description)
    }

    func executorDidFail(_ action: Action, error: String) {
        print(elapsed + "FAILED \(action.shortDescription): \(error)")
        delegate?.executorDidFail(action, error: error)
    }

    func executorNeedsConfirmation(_ message: String) async -> Bool {
        await delegate?.executorNeedsConfirmation(message) ?? false
    }

    func executorDidSay(_ text: String) {
        delegate?.executorDidSay(text)
    }
}

/// Prints what the panel would show. Every confirmation is declined (and counted).
@MainActor
private final class TaskRunnerUI: AgentUI {
    private(set) var declined = 0
    var overlay: OverlayPresenting?
    var team: TeamLink?
    private(set) var lastSaid = "", lastError = ""
    /// Why he stopped before the end.
    private(set) var left: TaskPlace.Interruption?

    /// It thought since it last said something: what comes now is a new answer.
    private var thought = true
    func agentPhaseChanged(_ phase: AgentPhase) { if phase == .thinking { thought = true } }
    func agentActivity(_ text: String?) {}
    func agentSaid(_ text: String) {
        print("          say: \(text)")
        // An answer can be several sentences in a row: all of them are its result, not only the last.
        (lastSaid, thought) = (thought || lastSaid.isEmpty ? text : lastSaid + " " + text, false)
        overlay?.showAgentReply(text)
    }
    func agentError(_ text: String) { lastError = text; print("          error: \(text)") }
    func agentConfirm(_ question: String) async -> Bool {
        if let team {
            let approved = await team.ask(question)
            if !approved { declined += 1 }
            print("          confirm: \(question) → \(approved ? "approved" : "declined") by the user")
            return approved
        }
        if question == AgentController.planQuestion { return true } // nothing risky happens by agreeing to a plan
        // Opt-in for supervised tests only (owner request, 18 Dec 2026): GLIDE_AUTO_APPROVE=1 approves.
        if ProcessInfo.processInfo.environment["GLIDE_AUTO_APPROVE"] == "1" {
            print("          confirm: \(question) → APPROVED (GLIDE_AUTO_APPROVE=1)")
            return true
        }
        declined += 1
        print("          confirm: \(question) → declined (--run-task declines every confirmation)")
        return false
    }
    func agentMetrics(_ metrics: TurnMetrics) {
        let parts = [("first token", metrics.firstTokenMs), ("first action", metrics.firstActionMs), ("turn", metrics.turnMs), ("look", metrics.perceptionMs), ("waited for the screen", metrics.settleMs)]
            .compactMap { name, ms in ms.map { "\(name) \($0) ms" } }
        if !parts.isEmpty { print("          metrics: " + parts.joined(separator: ", ")) }
    }
    func agentTaskStarted(_ instruction: String) {}
    func agentPlace(_ place: TaskPlace?, aloud: String, goesOn: Bool) {
        left = place?.interrupted
        guard let place else { return }
        print("          steps: " + place.steps.map { ($0.done ? "[x] " : "[ ] ") + $0.text }.joined(separator: " | ") + (place.interrupted.map { " (interrupted: \($0.rawValue))" } ?? ""))
    }
    func agentPanel(_ panel: AnswerPanel?) { panel.map { print("          panel: \($0.title): \($0.parts.map(\.kind.rawValue).joined(separator: ", "))") } }
}

/// `ChefDriver --team "<task>" [--model <id>]`: splits a task between agents that work at the same time and prints
/// what they do. Declines every confirmation. Exit codes: 0 done, 1 failed, 6 one agent is enough.
@MainActor
enum TeamCommand {
    static func run(_ task: String, arguments: [String], settings: AppSettings, overlay: OverlayController) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        let start = Date()
        func log(_ text: String) { print(String(format: "%6.1f s  ", Date().timeIntervalSince(start)) + text) }
        let team = TeamRun(task: task, modelID: DebugOptions(arguments: arguments).modelID ?? settings.model, settings: settings, overlay: overlay)
        team.onEvent = log
        if arguments.contains("--verbose") { team.onOutput = { log("[\($0)] \($1)") } }
        team.confirm = { log("confirm: \($0) → declined"); return false }
        let outcome = await team.run()
        log("\(outcome)")
        if case let .finished(text) = outcome, ProcessInfo.processInfo.environment["CHEF_QUICK_EXIT"] != "1" {
            overlay.showAgentReply(text)
            try? await Task.sleep(for: .seconds(min(9, overlay.speechRemaining + 0.4)))
        }
        switch outcome {
        case .finished: return 0
        case .solo: return 6
        case .failed, .stopped, .broken: return 1
        }
    }
}

/// Nothing is allowed until it is asked for, then it is a moment later (`--demo-permissions`): shows Setup as a new user sees it.
@MainActor
final class DemoPermissions: PermissionsProviding {
    private var allowed: Set<PermissionKind> = []
    func state(_ kind: PermissionKind) -> PermissionState { allowed.contains(kind) ? .granted : .notDetermined }
    func request(_ kind: PermissionKind) async -> PermissionState {
        try? await Task.sleep(for: .seconds(1.2))
        allowed.insert(kind)
        return .granted
    }
    func openSystemSettings(_ kind: PermissionKind) {}
}
