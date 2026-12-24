import AppKit
import AVFoundation
import Combine
import ChefCore
import os

/// Wires the components together. Owns every long-lived object.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "app.chefdriver", category: "app")
    let settings = AppSettings.shared

    private var permissions: PermissionsManager!
    private(set) var perception: PerceptionEngine!
    private(set) var overlay: OverlayController!
    private var executor: ActionExecutor!
    private(set) var panel: CommandPanelController!
    /// The voice of this Mac, and the live voice of ChatGPT beside it.
    private(set) var speaker: LiveTalk!
    private var liveWatch: Timer?
    static let liveFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ChefDriver", isDirectory: true)
    private(set) var uiFanout: AgentUIFanout!
    private var session: ModelSessionRouter!
    private let apiKeys = APIKeyStore.shared
    private(set) var agent: AgentController!
    private var speech: SpeechListener!
    private(set) var conversation: Conversation!
    private var activity: UserActivityMonitor!
    private var hotKey: GlobalHotKey?
    private var statusItem: StatusItemController!
    private var hands: Hands?
    private var settingsWindow: SettingsWindowController!
    private(set) var onboarding: OnboardingWindowController?
    /// The screen is locked: nothing starts by itself.
    private(set) var isLocked = false

    private var cancellables = Set<AnyCancellable>()
    private var annotationFadeTask: Task<Void, Never>?

    /// The auto-detected `claude` binary. Detection can ask a login shell (up to several seconds),
    /// so it only runs off the main thread; the session's launch config just reads the result.
    private var detectedClaudePath: String?
    private var claudeLookup: Task<Void, Never>?

    /// The API model the HTTP backend's conversation started with (and its provider), so a model picked
    /// in the middle of a task applies to the next task instead of the rest of this one.
    private var launchedAPI: (presetID: String, config: HTTPModelConfig)?
    /// Whether the panel shows a setup hint, and when it was last re-checked because the panel opened
    /// or a task ended.
    private var showsSetupHint = false
    private var lastHintRefresh: ContinuousClock.Instant?

    // MARK: Launch

    /// The user's own app notes: ~/Library/Application Support/ChefDriver/AppNotes.json, `{"bundle.id": "note"}`.
    private static func loadAppNotes() {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let url = support.appendingPathComponent("ChefDriver/AppNotes.json")
        guard let data = try? Data(contentsOf: url) else { return }
        AppNotes.custom = AppNotes.parse(data)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        Self.loadAppNotes()

        // An agent of a team: only this app starts those.
        if arguments.contains("--team-member"), !TeamRun.isChildOfItself() { exit(2) }

        #if !DEBUG
        // The debug modes act with the app's own Accessibility and Screen Recording permissions and use the
        // saved keys, so a release build never runs them: any process could otherwise launch the app with
        // flags to read the screen, operate the Mac or send a key elsewhere. Build with `swift run` to use them.
        if let flag = DebugOptions.modeFlags.first(where: arguments.contains) {
            FileHandle.standardError.write(Data("\(flag) is only available in debug builds: swift run ChefDriver \(flag) …\n".utf8))
            exit(2)
        }
        #endif

        #if DEBUG
        if HandChecks.flags.contains(where: arguments.contains) { return HandChecks.run(arguments) }
        #endif
        if arguments.contains("--bench") {
            Task { [settings] in
                let code = await LatencyBench.run(arguments: arguments, settings: settings)
                exit(code)
            }
            return
        }
        if arguments.contains("--transcribe-bench") {
            Task { exit(await TranscribeBench.run(arguments: arguments)) }
            return
        }
        if arguments.contains("--mcp-stdio") {
            Task { exit(await ConnectorMCP.run()) }
            return
        }
        if arguments.contains("--list-models") {
            Task { [settings] in exit(await ModelListing.run(arguments: arguments, settings: settings)) }
            return
        }
        // The snapshot must never touch the Keychain (it could show a password prompt nobody answers).
        if arguments.contains("--panel-snapshot") { apiKeys.usesKeychain = false }

        permissions = PermissionsManager()
        perception = PerceptionEngine(settings: settings)
        overlay = OverlayController()
        overlay.setAgentName(DebugOptions.value(after: "--agent-name", in: arguments) ?? ProcessInfo.processInfo.environment["CHEF_AGENT_NAME"],
                              skinPath: DebugOptions.value(after: "--skin", in: arguments) ?? ProcessInfo.processInfo.environment["CHEF_SKIN"])
        BackgroundMode.enabled = AgentOptions.backgroundMode
            && !(arguments.contains("--foreground") || ProcessInfo.processInfo.environment["CHEF_FOREGROUND"] == "1")
        TargetApp.query = DebugOptions.value(after: "--app", in: arguments) ?? ProcessInfo.processInfo.environment["CHEF_APP"]
        AgentRegion.applyEnvironment()
        if let folder = DebugOptions.value(after: "--team-member", in: arguments) {
            guard let link = TeamLink(folder: folder, name: AgentIdentity.name) else { exit(2) }
            link.overlay = overlay
            TeamLink.shared = link
            overlay.setWorking(true)
            Task { await link.agree() } // on screen, while the model already thinks about the first step
        }
        executor = ActionExecutor(resolver: perception, overlay: overlay, settings: settings)

        // Debug modes that run the agent without the panel (so they never read other providers' keys).
        if arguments.contains("--dry-run") {
            let task = DebugOptions.value(after: "--dry-run", in: arguments) ?? "What's on my screen?"
            let options = DebugOptions(arguments: arguments)
            perception.start()
            Task { [settings, perception] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let perception else { exit(1) }
                exit(await DryRun.run(task: task, options: options, settings: settings, perception: perception))
            }
            return
        }
        if arguments.contains("--demo-fly") {
            // Shows the agent cursor, then lets it fly into the command bar (no model needed).
            overlay.setWorking(true)
            let demoBar = CommandPanelController(settings: settings)
            demoBar.show()
            demoBar.resignKeyFocus()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                _ = demoBar
                overlay.moveAgentCursor(to: CGPoint(x: 600, y: 520), duration: 0)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                overlay.hideAgentCursor()
                try? await Task.sleep(nanoseconds: 6_500_000_000)
                exit(0)
            }
            return
        }
        if let page = DebugOptions.value(after: "--show-settings", in: arguments) ?? DebugOptions.value(after: "--show-setup", in: arguments) {
            // Only that window, for looking at it: no agent, and (with --demo-permissions) nothing allowed yet.
            let demo = arguments.contains("--demo-permissions")
            let shown: PermissionsProviding = demo ? DemoPermissions() : permissions
            let status: () async -> ClaudeStatus = { [settings] in await ClaudeCLI.status(override: settings.claudePath) }
            NSApp.setActivationPolicy(.regular)
            if arguments.contains("--show-setup") {
                onboarding = OnboardingWindowController(settings: settings, claudeStatus: status, permissions: shown, step: Int(page))
                onboarding?.onFinish = { exit(0) }
                onboarding?.show()
            } else {
                settingsWindow = SettingsWindowController(settings: settings, claudeStatus: status, permissions: shown, autosavesFrame: false, tab: SettingsTab(rawValue: page))
                settingsWindow.show()
            }
            return
        }
        if let folder = DebugOptions.value(after: "--chef-sheet", in: arguments) {
            exit(ChefSheet.write(to: URL(fileURLWithPath: folder, isDirectory: true)) ? 0 : 1)
        }
        if arguments.contains("--demo-3d") {
            // Flights, presses and a speech bubble on the main screen (no model, no real pointer or keys).
            overlay.setWorking(true)
            let frame = NSScreen.screens.first.map(ScreenGeometry.quartzFrame(of:)) ?? CGRect(x: 0, y: 0, width: 1400, height: 900)
            let bar = CommandPanelController(settings: settings)
            Task { @MainActor in
                @MainActor func fly(_ x: Double, _ y: Double, _ duration: Double, press: Bool = true) async {
                    let point = CGPoint(x: frame.minX + frame.width * x, y: frame.minY + frame.height * y)
                    overlay.moveAgentCursor(to: point, duration: duration)
                    try? await Task.sleep(for: .seconds(duration + 0.02))
                    if press { overlay.showClickRipple(at: point) }
                    try? await Task.sleep(for: .seconds(0.85))
                }
                try? await Task.sleep(for: .seconds(0.4))
                bar.show()
                try? await Task.sleep(for: .seconds(0.8))
                bar.debugSetHovered(true) // the bubble unfolds from the icon, asks something, and folds back
                try? await Task.sleep(for: .seconds(1.6))
                ChefFeelings.feel(.asking)
                let question = Task { await bar.agentConfirm("Send the email to Sam?") }
                try? await Task.sleep(for: .seconds(1.8))
                bar.debugDeclineConfirmation()
                _ = await question.value
                bar.agentPhaseChanged(.idle)
                ChefFeelings.feel(.happy)
                bar.debugSetHovered(false)
                try? await Task.sleep(for: .seconds(1.4))
                await fly(0.2, 0.3, 0, press: false)
                ChefFeelings.feel(.thinking)
                try? await Task.sleep(for: .seconds(1.3))
                ChefFeelings.feel(.focused)
                await fly(0.7, 0.35, 0.55)
                await fly(0.35, 0.65, 0.55)
                await fly(0.42, 0.25, 0.45)
                ChefFeelings.feel(.sorry)
                overlay.showAgentSpeech("Oops, that didn't work.")
                try? await Task.sleep(for: .seconds(2))
                ChefFeelings.feel(.focused)
                await fly(0.6, 0.4, 0.45)
                ChefFeelings.feel(.proud)
                overlay.showAgentSpeech("Done! What next?")
                try? await Task.sleep(for: .seconds(3))
                overlay.setWorking(false)
                overlay.hideAgentCursor()
                try? await Task.sleep(for: .seconds(3))
                exit(0)
            }
            return
        }
        if let demo = DebugOptions.value(after: "--demo-speech", in: arguments) {
            // Shows the agent cursor with a speech capsule for a few seconds (no model needed).
            overlay.setWorking(true)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                overlay.moveAgentCursor(to: CGPoint(x: 500, y: 300), duration: 0)
                overlay.showAgentSpeech(demo)
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                exit(0)
            }
            return
        }
        if arguments.contains("--live-check") {
            Task { [settings] in exit(await LiveCheck.run(arguments, settings: settings)) }
            return
        }
        if let task = DebugOptions.value(after: "--team", in: arguments) {
            Task { [settings, overlay] in
                guard let overlay else { exit(1) }
                exit(await TeamCommand.run(task, arguments: arguments, settings: settings, overlay: overlay))
            }
            return
        }
        if arguments.contains("--run-task") || TeamLink.shared != nil {
            perception.start()
            Task { [settings, perception, executor, permissions] in
                try? await Task.sleep(nanoseconds: TeamLink.shared == nil ? 300_000_000 : 50_000_000)
                guard let perception, let executor, let permissions else { exit(1) }
                exit(await TaskRunner.run(arguments: arguments, settings: settings, perception: perception,
                                          executor: executor, permissions: permissions,
                                          overlay: overlay))
            }
            return
        }

        panel = CommandPanelController(settings: settings)
        speaker = makeSpeaker()
        speech = SpeechListener(settings: settings, voiceModel: VoiceModelStore.shared)
        conversation = Conversation(speaker: speaker)
        uiFanout = AgentUIFanout(panel: panel, speaker: speaker, conversation: conversation)
        uiFanout.overlay = overlay

        let settings = self.settings
        // Runs on the main actor at launch and on every hotkey press, so it must never block.
        session = ModelSessionRouter(
            wantsAPI: { settings.apiPreset != nil },
            makeClaude: { [weak self] in ClaudeSession(configProvider: { [weak self] in self?.claudeLaunchConfig() }) },
            makeHTTP: { [weak self] in HTTPModelSession(configProvider: { [weak self] in self?.httpSessionConfig() }) },
            wantsOpenCode: { settings.apiPreset?.backend == .openCode },
            makeOpenCode: { [weak self] in OpenCodeSession(configProvider: { [weak self] in self?.httpSessionConfig() }) },
            wantsCodex: { settings.apiPreset?.backend == .codex },
            makeCodex: { [weak self] in CodexSession(configProvider: { [weak self] in self?.httpSessionConfig() }, primes: true) })
        agent = AgentController(session: session, perception: perception, executor: executor, ui: uiFanout,
                                settings: { settings.agentSettings })
        agent.memory = { AgentOptions.memory }
        agent.problemsInArabic = { CalmLook.isArabic }
        // Instant shortcuts go to the app in front. When that is Chef Driver itself (after Settings), the
        // keys would land here: nil sends the request to the model, which hands activation back first.
        agent.frontmostBundleID = {
            guard let app = NSWorkspace.shared.frontmostApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
            return app.bundleIdentifier
        }
        // nil above also means "unknown", which still lets global shortcuts run: tell Chef Driver apart.
        agent.frontmostIsSelf = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        }

        perception.start()

        if arguments.contains("--dump-screen") {
            dumpScreenAndExit()
            return
        }
        if let base = DebugOptions.value(after: "--panel-snapshot", in: arguments) {
            Task { await self.runSnapshots(base: base) }
            return
        }
        CalmLook.settleLanguage()
        NotificationCenter.default.publisher(for: CalmLook.languageChanged)
            .sink { [weak self] _ in MainActor.assumeIsolated { if let self { self.statusItem?.updateHotKeyName(self.settings.hotKey.displayName) } } }
            .store(in: &cancellables)
        // Finding the binary can mean asking a login shell (seconds): do it off the main thread now.
        locateClaudeInBackground()

        panel.delegate = self
        panel.setModel(settings.model)

        agent.onPhaseChange = { [weak self] phase in
            ChefFeelings.phaseChanged(phase)
            self?.agentPhaseChanged(phase)
        }
        uiFanout.onTaskStarted = { [weak self] in self?.taskStarted() }

        wireSpeech()
        wireActivityMonitor()
        registerHotKey()
        observeSettings()
        startConnector()

        statusItem = StatusItemController(
            hotKeyName: settings.hotKey.displayName,
            onShowPanel: { [weak self] in self?.showPanel() },
            onStopTask: { [weak self] in self?.stopTask() },
            onNewConversation: { [weak self] in self?.newConversation() },
            onClearScreen: { [weak self] in self?.clearScreen() },
            onListen: { AgentOptions.store.set(!AgentOptions.alwaysListen, forKey: AgentOptions.Key.alwaysListen) },
            onHands: { [weak self] in self?.hands?.toggle() },
            onSettings: { [weak self] in self?.settingsWindow.show() },
            onSetup: { [weak self] in self?.showOnboarding() },
            onQuit: { NSApp.terminate(nil) }
        )

        settingsWindow = SettingsWindowController(
            settings: settings,
            claudeStatus: { await ClaudeCLI.status(override: settings.claudePath) },
            permissions: permissions
        )

        if arguments.contains("--open-settings") { settingsWindow.show() }

        let needsSetup = !settings.hasCompletedOnboarding
            || PermissionKind.allCases.contains { $0.isRequired && permissions.state($0) != .granted }
        if needsSetup {
            showOnboarding()
        } else {
            showPanel(focus: !Island.enabled)
        }

        Task { await refreshClaudeStatus() }
        Task { await settings.refreshClaudeModels() }

        // Spawn the Claude Code process now so the first instruction doesn't pay its startup cost
        // (or as soon as the background lookup finds the binary). This sends nothing to the model
        // and uses no tokens.
        agent.prewarm()
        wireAbilities()
        if AgentOptions.alwaysListen { startVoice() }
        if let text = DebugOptions.value(after: "--submit", in: arguments) { submitToAgent(text, source: .typed) } // the whole app, as if it was typed in the bar
    }

    /// The user's own ChatGPT voice goes back before he quits.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let live = speaker?.live, live.state != .off || live.use.voiceBefore != nil else { return .terminateNow }
        Task {
            await live.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        ActuationKeyboardLayout.shared.restoreKeyboard()
        if agent?.placeFile() != nil { agent.quit() } // what he is at can go on the next time
        speech?.stop()
        speaker?.stop()
        activity?.stop()
        hands?.quit()
        perception?.stop()
        session?.shutdown()
        hotKey?.unregister()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    // MARK: Panel

    private func showPanel(focus: Bool = true) {
        if focus { panel.focusInput() } else { panel.showIcon() }
        agent.prewarm()
        session.warmUp()
        refreshSetupHintIfStale()
    }

    /// The global shortcut. Hides the panel only when it already has the keyboard; when it is on
    /// screen but unfocused (the agent or the user clicked into another app), the user wants to type.
    /// A pending confirmation is never hidden this way (hiding declines it): the bar is focused instead.
    private func togglePanel() {
        if panel.isVisible && panelIsKey && !panel.hasPendingConfirmation {
            panel.hide()
        } else {
            showPanel()
        }
    }

    /// Every stop (the bar's Stop, Esc twice anywhere, the menu's Stop Task) goes through here. The bar stays open.
    /// `said`: aloud. Then what was said after it, and is still being weighed, is a new wish.
    private func stopTask(said: Bool = false) {
        ChefFeelings.stopped()
        if !said { conversation.understanding.stopped() }
        speaker.wasNoWish("", everything: true)
        speaker.stop()
        panel.noteStopRequested()
        panel.dropQuestion()
        if let team {
            team.stop()
            self.team = nil
            conversation.busy(agent.phase.isBusy)
            agent.teamLeft(.stopped)
            statusItem?.setBusy(false)
            overlay.hideAgentCursor()
            panel.agentPhaseChanged(.idle)
        }
        agent.stop()
    }

    /// Whether the command panel is the key window. CommandPanelController keeps its window private;
    /// it is the app's only non-activating panel.
    private var panelIsKey: Bool {
        NSApp.windows.contains { $0.isKeyWindow && $0.styleMask.contains(.nonactivatingPanel) }
    }

    /// Takes the answer card and the drawings off the screen.
    private func clearScreen() {
        overlay.clearAnnotations()
        panel.answer.close()
    }

    private func newConversation() {
        agent.newConversation()
        overlay.clearAnnotations()
        overlay.hideAgentCursor()
        panel.setLiveTranscript(nil)
    }

    private func showOnboarding() {
        let controller = OnboardingWindowController(
            settings: settings,
            claudeStatus: { [settings] in await ClaudeCLI.status(override: settings.claudePath) },
            permissions: permissions
        )
        controller.onFinish = { [weak self] in
            guard let self else { return }
            self.onboarding = nil
            // Screen Recording may have just been granted: restart capture.
            self.perception.stop()
            self.perception.start()
            Task { await self.refreshClaudeStatus() }
            self.showPanel(focus: !Island.enabled)
        }
        onboarding = controller
        controller.show()
    }

    private func refreshClaudeStatus() async {
        if let preset = settings.apiPreset {
            if let problem = settings.apiSetupProblem(keys: apiKeys) {
                setSetupHint(problem.replacingOccurrences(of: L("in Chef Driver Settings.", "من إعدادات شيف درايفر."),
                                                          with: L("in Chef Driver Settings (menu bar icon → Settings).", "من إعدادات شيف درايفر (علامته فوق الشاشة، ثم الإعدادات).")))
                return
            }
            setSetupHint(nil)
            if preset.backend == .codex {
                let model = settings.model
                if (try? await CodexCLI.find()) == nil, settings.model == model { setSetupHint(CodexError.notInstalled.errorDescription) }
                return
            }
            if preset.backend == .openCode {
                let model = settings.model
                if await OpenCodeCLI.resolve() == nil, settings.model == model {
                    setSetupHint(L("OpenCode isn't installed. Get it from opencode.ai, or pick another provider in Chef Driver Settings.", "OpenCode مش موجود على الجهاز. نزّله من opencode.ai، أو اختار خدمة تانية من إعدادات شيف درايفر."))
                } else if settings.model == model {
                    session.warmUp() // Start OpenCode now: its first launch takes a moment.
                }
                return
            }
            if preset.isLocal { await checkLocalServer(preset) }
            return
        }
        let model = settings.model
        let status = await ClaudeCLI.status(override: settings.claudePath)
        // The lookup can take seconds; a provider picked meanwhile has its own hint.
        guard settings.model == model else { return }
        if !status.isInstalled {
            setSetupHint(L("Claude Code isn't installed. Install it from claude.com/claude-code, then run claude in Terminal once to sign in.", "برنامج Claude Code مش موجود على الجهاز. نزّله من claude.com/claude-code، وبعدها شغّل claude مرة في Terminal وسجّل دخولك."))
        } else if !status.loggedIn {
            setSetupHint("Claude Code isn't signed in. Run claude in Terminal once and sign in there.")
        } else {
            setSetupHint(nil)
        }
    }

    private func setSetupHint(_ hint: String?) {
        showsSetupHint = hint != nil
        panel.setSetupHint(hint)
    }

    /// While a setup hint is shown, re-checks it (at most every few seconds) when the panel opens or a task
    /// ends, so a hint like "Ollama isn't reachable" goes away once the server runs, without waiting for a
    /// settings change.
    private func refreshSetupHintIfStale() {
        guard showsSetupHint else { return }
        let now = ContinuousClock.now
        if let last = lastHintRefresh, last.duration(to: now) < .seconds(5) { return }
        lastHintRefresh = now
        Task { await refreshClaudeStatus() }
    }

    // MARK: API models

    /// Configuration for the selected API model (any provider preset, with the user's base URL and
    /// screenshot choice), or nil when a Claude Code model is selected. The key comes from the Keychain
    /// (cached in memory).
    private func apiModelConfig() -> HTTPModelConfig? {
        settings.selectedAPIConfig(keys: apiKeys)
    }

    /// The HTTP backend's configuration. A new conversation (the router starting or restarting the backend)
    /// takes the selected model. Turns of a running task keep the provider and model the conversation
    /// started with, even if another one was picked meanwhile: AgentController switches backends only
    /// between tasks, and the history (screenshots included) belongs to the old model. Only the key is
    /// read again, so a replaced key still applies.
    private func httpSessionConfig() -> HTTPModelConfig? {
        let current = apiModelConfig()
        let currentPresetID = settings.apiPreset?.id
        if !session.isLaunchingAPI, agent.phase.isBusy, let launched = launchedAPI,
           currentPresetID != launched.presetID || current?.model != launched.config.model
            || current?.baseURL != launched.config.baseURL {
            var pinned = launched.config
            pinned.apiKey = apiKeys.key(for: launched.presetID)
            return pinned
        }
        launchedAPI = current.flatMap { config in currentPresetID.map { ($0, config) } }
        return current
    }

    /// A local server (Ollama, LM Studio) that isn't running gets a hint now rather than an error on the
    /// first task. Only asks this Mac (or the user's own server); the hint is dropped if the model changed.
    private func checkLocalServer(_ preset: ModelPreset) async {
        guard let config = apiModelConfig() else { return }
        let model = settings.model
        do {
            _ = try await HTTPModelSession.listModels(config)
        } catch {
            guard settings.model == model else { return }
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            setSetupHint(L("\(preset.title) isn't reachable: \(message)", "مش عارف أوصل لـ \(preset.shownTitle). \(shownProblem(message))"))
        }
    }

    // MARK: Claude binary

    /// The session's launch configuration. Never blocks: it uses the path override or the binary
    /// already found. Otherwise it starts a background lookup and returns nil; the lookup pre-warms
    /// the agent once it finds Claude Code.
    private func claudeLaunchConfig() -> ClaudeLaunchConfig? {
        var agentSettings = settings.agentSettings
        guard let path = knownClaudePath(override: agentSettings.claudePath) else {
            locateClaudeInBackground()
            return nil
        }
        // An executable override makes ClaudeCLI skip auto-detection.
        agentSettings.claudePath = path
        return ClaudeCLI.makeLaunchConfig(settings: agentSettings)
    }

    /// The override when it names an executable file, else the detected binary (only `stat` calls).
    private func knownClaudePath(override: String) -> String? {
        let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let path = (trimmed as NSString).expandingTildeInPath
            if Self.isExecutableFile(path) { return path }
        }
        guard let detected = detectedClaudePath else { return nil }
        if Self.isExecutableFile(detected) { return detected }
        detectedClaudePath = nil // Moved or uninstalled: look again.
        return nil
    }

    private static func isExecutableFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }

    /// Auto-detects Claude Code off the main thread (one lookup at a time), then pre-warms the agent.
    private func locateClaudeInBackground() {
        guard claudeLookup == nil else { return }
        claudeLookup = Task { [weak self] in
            let path = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: ClaudeCLI.locate(override: ""))
                }
            }
            guard let self else { return }
            self.claudeLookup = nil
            self.detectedClaudePath = path
            if path != nil { self.agent.prewarm() }
        }
    }

    /// Sends an instruction to the agent. If Claude Code is still being located (just after launch)
    /// and is needed to start, waits for that first so the task doesn't fail with "not found".
    private func submitToAgent(_ text: String, source: InputSource) {
        if source == .typed { speaker.wrote() }
        CalmLook.wrote(text)
        // Written while he, or his team, works: the same orders as said aloud.
        if source == .typed, team != nil || agent.phase.isBusy, let order = SpokenOrder.written(text) {
            switch order {
            case .stop: return stopTask()
            case .wait: return conversation.waits()
            case .goOn: return conversation.goesOn()
            default: break
            }
        }
        // "How far are you?" is answered from what he knows; the work isn't disturbed, not even a team's.
        if let said = agent.progress(askedWith: text) {
            uiFanout.agentSaid(said)
            conversation.wrote()
            agent.release()
            team?.release()
            return
        }
        conversation.wrote()
        if routed(text, source: source) { team?.release(); return }
        var text = text, asTeam = false
        if let team { // a new wish while a team works: that one starts over with it
            team.stop()
            self.team = nil
            agent.teamLeft(.stopped)
            // Still the same breath: the words belong to the task the team was given.
            if source == .voice, Date().timeIntervalSince(teamWords.at) < 15 { (text, asTeam) = ("\(teamWords.text) \(text)", true) }
            // "No, for Jeddah" means nothing without what they were at.
            else { AgentOptions.memory?.finished(teamWords.text, result: "not finished: the user stopped it to say what comes next") }
        }
        // One agent, unless a team was asked for in words, or is switched on (the button in the bar, the switch in Settings).
        let asked = asTeam || TeamPlan.isWanted(text)
        if !agent.phase.isBusy, asked || AgentOptions.splitsAlone, InstantCommands.actions(for: text, frontmostBundleID: nil) == nil {
            startTeam(text, source: source, asked: asked)
            return
        }
        submitToOne(text, source: source)
    }

    private(set) var team: TeamRun?
    private var teamWords = (text: "", at: Date.distantPast)

    /// Splits the task between several agents; when one is enough, it goes the usual way.
    /// `after`: where the team was before a break, to go on from there.
    func startTeam(_ text: String, source: InputSource, after: TaskPlace? = nil, asked: Bool = false) {
        guard team == nil else { return }
        agent.settleResult()
        let run = TeamRun(task: text, modelID: settings.model, settings: settings, overlay: overlay, keeper: agent, after: after, asked: asked)
        team = run
        conversation.busy(true)
        teamWords = (text, source == .voice ? Date() : .distantPast)
        uiFanout.agentTaskStarted(text)
        panel.agentPhaseChanged(.thinking)
        panel.agentActivity(after == nil ? "Putting a team together" : "Getting the team back together")
        statusItem?.setBusy(true)
        if CommandLine.arguments.contains("--verbose") { setvbuf(stdout, nil, _IOLBF, 0); run.onOutput = { print("[\($0)] \($1)") } }
        run.onEvent = { [weak self] event in
            guard let self, self.team === run else { return }
            self.panel.agentPhaseChanged(.acting)
            self.panel.agentActivity(event)
        }
        run.onCrew = { [weak self] crew, planning in
            guard let self, self.team === run else { return }
            self.panel.setTeam(crew, planning: planning)
        }
        run.confirm = { [weak self] question in
            guard let self, self.team === run else { return false }
            self.panel.agentPhaseChanged(.confirming)
            defer { self.panel.agentPhaseChanged(.acting) }
            return await self.uiFanout.agentConfirm(question)
        }
        Task { [weak self] in
            let outcome = await run.run()
            guard let self, self.team === run else { return }
            self.team = nil
            self.conversation.busy(self.agent.phase.isBusy)
            self.statusItem?.setBusy(false)
            self.panel.setTeam([], planning: false)
            switch outcome {
            case .solo: self.submitToOne(text, source: source)
            case let .finished(result):
                self.agent.teamOver(text, result: result)
                AgentOptions.memory?.finished(text, result: result)
                self.desk.finishedByTeam(text, result)
                self.uiFanout.agentSaid(CalmLook.isArabic ? InArabic.named(result) : result)
                self.agent.showResult(result, of: text)
                self.panel.agentPhaseChanged(.idle)
            case let .failed(problem):
                AgentOptions.memory?.finished(text, result: "failed: \(problem)")
                self.uiFanout.agentError(problem)
                self.panel.agentPhaseChanged(.error(problem))
                self.agent.teamNotPlanned(text, problem: problem)
            case let .broken(problem, why):
                AgentOptions.memory?.finished(text, result: "interrupted: \(problem)")
                self.uiFanout.agentError(problem)
                self.panel.agentPhaseChanged(.error(problem))
                self.agent.teamLeft(why, problem: problem)
            case .stopped: self.panel.agentPhaseChanged(.idle)
            }
        }
    }

    /// The computer goes to sleep: the team keeps where it is.
    func breakTeam(_ why: TaskPlace.Interruption) {
        guard let team else { return }
        team.stop()
        self.team = nil
        conversation.busy(agent.phase.isBusy)
        agent.teamLeft(why)
        statusItem?.setBusy(false)
        overlay.hideAgentCursor()
        panel.setTeam([], planning: false)
        panel.agentPhaseChanged(.idle)
    }

    private func submitToOne(_ text: String, source: InputSource) {
        guard settings.apiPreset == nil, let lookup = claudeLookup, !session.isRunning,
              knownClaudePath(override: settings.claudePath) == nil
        else {
            agent.submit(text, source: source)
            return
        }
        Task { [weak self] in
            await lookup.value
            self?.agent.submit(text, source: source)
        }
    }

    // MARK: Connector (other apps send tasks)

    private var connector: ConnectorServer?
    private var connectorTaskID = 0
    private var connectorTask: String?
    private var connectorReply: String?
    private var connectorError: String?
    private var connectorSettingsKey = ""

    private func startConnector() {
        uiFanout.onReply = { [weak self] text in self?.connectorReply = text }
        uiFanout.onError = { [weak self] text in self?.connectorError = text }
        let handlers = ConnectorHandlers(
            submit: { [weak self] task in
                guard let self, !self.agent.phase.isBusy, self.team == nil else { return nil }
                self.connectorTaskID += 1
                self.connectorTask = task
                self.connectorReply = nil
                self.connectorError = nil
                self.submitToAgent(task, source: .typed)
                return self.connectorTaskID
            },
            stop: { [weak self] in self?.stopTask() },
            status: { [weak self] in
                guard let self else { return [:] }
                var state = self.team == nil ? "idle" : "acting", error = self.connectorError
                switch self.agent.phase {
                case .idle: break
                case .starting: state = "starting"
                case .thinking: state = "thinking"
                case .acting: state = "acting"
                case .confirming: state = "confirming"
                case .paused: state = "paused"
                case let .error(message): state = "error"; error = error ?? message
                }
                var result: [String: Any] = ["state": state, "busy": self.agent.phase.isBusy || self.team != nil, "task_id": self.connectorTaskID]
                if let task = self.connectorTask { result["task"] = task }
                if let reply = self.connectorReply { result["reply"] = reply }
                if let error { result["error"] = error }
                if let asks = self.panel.asks { result["asks"] = asks; if let id = self.panel.askID { result["ask_id"] = id } }
                if let now = self.agent.taskNow { result["now"] = now }
                if self.speech.isListening { result["listens"] = self.conversation.isAwake ? "awake" : "name" }
                return result
            },
            answer: { [weak self] yes, id in self?.panel.answerPlan(yes, id: id) ?? false },
            listen: { [weak self] in self?.listensForAWhile() ?? false },
            closeCard: { [weak self] in
                guard let self, self.panel.answer.isOpen else { return false }
                self.panel.answer.close()
                return true
            })
        connector = ConnectorServer(handlers: handlers)
        hands = Hands(link: HandLink(chef: handlers, speaks: { [weak self] in self?.speaker.saying != nil }, hearsHimself: { [weak self] in self?.speech.isListening == true }, showSettings: { [weak self] in self?.settingsWindow.show() }))
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyConnectorSettings() }
        }
        applyConnectorSettings()
    }

    /// Starts, restarts (new port) or stops the connector so it matches Settings > Connections.
    private func applyConnectorSettings() {
        let key = AgentOptions.connectorEnabled ? "on:\(AgentOptions.connectorPort)" : "off"
        guard key != connectorSettingsKey else { return }
        connectorSettingsKey = key
        if AgentOptions.connectorEnabled { connector?.start(port: AgentOptions.connectorPort) } else { connector?.stop() }
    }

    // MARK: Agent state

    private func agentPhaseChanged(_ phase: AgentPhase) {
        conversation.busy(phase.isBusy || team != nil)
        activity.agentActive = phase.isBusy
        statusItem?.setBusy(phase.isBusy)
        overlay.setWorking(phase.isBusy && phase != .paused)
        switch phase {
        case .idle:
            overlay.hideAgentCursor()
            scheduleAnnotationFadeIfNeeded()
            refreshSetupHintIfStale()
        case .error:
            overlay.hideAgentCursor()
            Task { await refreshClaudeStatus() }
        default:
            annotationFadeTask?.cancel()
        }
    }

    private func taskStarted() {
        executor.taskStarted()
        annotationFadeTask?.cancel()
        overlay.clearAnnotations()
    }

    /// Drawings go some time after the task, as chosen, or stay until they are cleared or another task begins.
    private func scheduleAnnotationFadeIfNeeded() {
        annotationFadeTask?.cancel()
        let stay = AgentOptions.drawingsStay
        guard stay > 0 else { return }
        annotationFadeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(stay))
            guard !Task.isCancelled else { return }
            self?.overlay.clearAnnotations()
        }
    }

    // MARK: Voice

    private var serverVoice: ServerVoice?
    private weak var macVoice: ReplySpeaker?

    private func makeSpeaker() -> LiveTalk {
        let settings = self.settings, here = ReplySpeaker(settings: settings)
        let live = LiveVoice(settings: LiveSettings(isChosen: { settings.liveVoice }, voiceName: { settings.liveVoiceName }, minutes: { settings.liveMinutes }, usesCredits: { settings.liveCredits }),
                             use: LiveUse(folder: Self.liveFolder), makeSound: { WebLiveSound() })
        let server = ServerVoice(server: { settings.speechServer }, sound: ServerSound().sound)
        let talk = LiveTalk(live: live, here: .init(say: { SpeechServerRows.trial?.stop(); if !settings.saysWithServer { here.speak($0, afterwards: $1) } else if settings.speaks != .never { server.speak($0, afterwards: $1) } },
                                                    saying: { server.saying ?? SpeechServerRows.trial?.saying ?? here.saying }, stop: { server.stop(); SpeechServerRows.trial?.stop(); here.stop() },
                                                    isBusy: { server.isBusy || SpeechServerRows.trial?.isBusy == true || here.saying != nil || here.isWaiting }))
        SpeechServerRows.quiet = { [weak talk] in talk?.stop() }
        server.sounds = { [weak talk] in talk?.serverSounds() }
        // His own words in the microphone are no reason to be quiet.
        let isSpokenTo = { [weak talk, weak self] in talk?.isSpokenTo == true && self?.speech.hearsSomebody == true }
        (server.waits, here.waits) = (isSpokenTo, isSpokenTo)
        server.failed = { [weak talk] in talk?.serverFailed($0) }
        talk.state.usesServer = { settings.saysWithServer }
        (serverVoice, macVoice) = (server, here)
        // Turning the voice off, or choosing another one, silences what is already playing.
        let who = { [settings.liveVoice, settings.usesSpeechServer, settings.speechServerHelps] }
        var before = who()
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak server, weak here] in
                let now = who()
                if settings.speaks == .never || now != before { server?.stop(); here?.stop() }
                before = now
            }.store(in: &cancellables)
        return talk
    }

    /// The live voice beside the conversation: when it may hear, and whose words count.
    private func wireLiveVoice() {
        guard let speaker, let conversation, let speech else { return }
        speaker.state.isListening = { [weak self] in self?.speech.isListening == true && self?.conversation.isAwake == true }
        speaker.state.isHearing = { [weak self] in self?.speech.isHearing == true }
        speaker.state.asksSomething = { [weak self] in self?.conversation.talk.approval != nil || self?.conversation.talk.wantsValue == true }
        speaker.state.isBusy = { [weak self] in self?.agent.phase.isBusy == true || self?.team != nil }
        speaker.state.isLocked = { [weak self] in self?.isLocked == true }
        speaker.state.isArabic = { CalmLook.speaksArabic }
        // An agent of a team works beside others: only the one who leads tells the user about it.
        speaker.state.speaks = { [settings] in TeamLink.shared == nil ? settings.speaks : .never }
        speaker.state.localHelps = { AgentOptions.localHelps }
        speaker.onWish = { [weak self] text in
            CalmLook.wrote(text)
            self?.panel.voiceCommitted(text)
            self?.submitToAgent(text, source: .voice)
        }
        speaker.understand = { [weak self] in self?.lastWords = Date(); self?.conversation.heardLive($0) { if let self { self.speaker.isWish($0, thenWaits: self.conversation.talk.waits) } } }
        speaker.onWait = { [weak self] in self?.conversation.waits() }
        speaker.state.startsEarly = { AgentOptions.startEarly }
        speaker.state.isWeighing = { [weak self] in self?.conversation.isWeighing == true }
        speaker.onTrouble = { [weak self] in self?.panel.agentSaid($0, inBubble: false) }
        speaker.onOpened = { [weak self] in self?.conversation.wakes(for: 8) }
        speaker.log = { [log, weak self] in
            log.info("Live voice: \($0, privacy: .private)")
            self?.speaker?.live.use.note($0)
        }
        let taker = SoundTaker { [weak self] sound in MainActor.assumeIsolated { self?.speaker?.feed(sound) } }
        speech.taker = taker
        speaker.onChange = { [weak self] in
            guard let self, let live = self.speaker?.live else { return }
            taker.isOn = live.hears
            // That his voice leaves this Mac comes before everything else.
            let silence = live.hears ? nil : self.speaker.silence.map { LiveSign($0) }
            self.panel.setLive(silence ?? LiveSign(live.state, hears: live.hears, used: live.use.minutes, limit: self.settings.liveMinutes))
        }
        conversation.onCalled = { [weak self] in if $0 { self?.speaker.called() } else { self?.speaker.calledByNobody() } }
        conversation.onNoWish = { [weak self] in self?.speaker.wasNoWish($0, everything: $1) }
        conversation.onTold = { [weak self] in self?.speaker.told($0, waits: $1) }
        conversation.orderOver = { [weak self] in self?.speaker.order($0, over: $1) }
        conversation.onQuestion = { [weak self] in if $0 { self?.speaker.questionIsOpen() } else { self?.speaker.beforeQuestion() } }
        conversation.onQuiet = { [weak self] in self?.speaker.answerIsNext() }
        conversation.saysMore = { [weak self] in self?.speaker?.live.isBusy == true || self?.serverVoice?.isBusy == true || self?.macVoice?.isWaiting == true }
        conversation.staysAwake = { [weak self] in self?.speaker?.isOpening == true }
        liveWatch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.speaker?.tick() }
        }
        // What went wrong before may be right now.
        for changed in [settings.$liveVoice.map { _ in }.eraseToAnyPublisher(), settings.$liveMinutes.map { _ in }.eraseToAnyPublisher(), settings.$liveCredits.map { _ in }.eraseToAnyPublisher(), settings.$liveVoiceName.map { _ in }.eraseToAnyPublisher()] {
            changed.dropFirst().sink { [weak self] in self?.speaker?.live.tryAgain() }.store(in: &cancellables)
        }
        // Chef ended, last time, while ChatGPT had another voice than its own.
        if speaker.live.use.voiceBefore != nil { speaker.live.repair() }
    }

    /// For what heard words are for: the one that is quick and good at it, whatever does the work.
    private var quickModel: String {
        guard let preset = ModelChoice.apiPreset(for: settings.model) else { return Understanding.claudeModel }
        return preset.backend == .codex ? ModelChoice.apiID(preset: preset, model: Understanding.chatGPTModel) : settings.model
    }

    private func wireSpeech() {
        wireLiveVoice()
        speech.onPartial = { [weak self] text in
            if !text.isEmpty { self?.speaker.words() }
            guard let self else { return }
            self.conversation.partial(text, own: self.speech.meanwhile)
        }
        speech.goesOn = { [weak self] in self?.conversation.isTellingMore == true }
        speech.own = { [weak self] in self?.conversation.ownWords() ?? OwnWords() }
        speech.onUtterance = { [weak self] text in
            guard let self else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            self.conversation.finished(trimmed, gap: self.speech.gap, whileLive: self.speaker.wordsOver(), own: self.speech.during)
        }
        speech.onLevel = { [weak self] level in self?.panel.setVoiceLevel(level) }
        speech.onError = { [weak self] message in
            guard let self else { return }
            self.conversation.microphone(on: false)
            self.earsFell()
            self.panel.agentError(message)
        }
        conversation.isBusy = { [weak self] in self?.agent.phase.isBusy == true || self?.team != nil }
        conversation.isTeam = { [weak self] in self?.team != nil }
        conversation.planIsArabic = { [weak self] in (self?.agent.place?.steps.first?.text).map(CalmWords.isArabic) ?? false }
        // With Claude always the model that is quick and good at it, whatever does the work.
        conversation.understanding.makeSession = { [weak self] system in
            guard let self else { return nil }
            return TeamRun.bareSession(system: system, modelID: self.quickModel, settings: self.settings, effort: "low")
        }
        agent.designer = ResultDesigner { [weak self] system in
            guard let self else { return nil }
            return TeamRun.bareSession(system: system, modelID: self.quickModel, settings: self.settings, effort: "low")
        }
        conversation.understanding.moment = { [weak self] in self.map { $0.agent.heardMoment(routines: $0.desk.book?.routines ?? []) } ?? HeardMoment() }
        uiFanout.onSaid = { [weak self] in self?.conversation.understanding.said($0) }
        conversation.understanding.onRequest = { [weak self] in self?.agent.understood = ($0, $1) }
        conversation.onLiveWords = { [weak self] in if $0?.isEmpty == false { self?.lastWords = Date() }; self?.panel.setLiveTranscript($0) }
        // Told to wait while it was still being weighed: then it goes on at once, and the wait comes after it.
        conversation.onAsk = { [weak self] in
            guard let self else { return }
            self.speaker.heardHere($0, heardLive: self.conversation.askedLive, atOnce: self.conversation.talk.waits)
        }
        conversation.onStop = { [weak self] in self?.speaker.stop(); self?.stopTask(said: true) }
        conversation.onHold = { [weak self] in
            guard let self else { return }
            if let team = self.team { team.hold() } else { self.agent.hold() }
            self.panel.agentActivity("Listening to you…")
        }
        conversation.onRelease = { [weak self] in self?.team?.release(); self?.agent.release() }
        conversation.onAnswer = { [weak self] in self?.panel.answer($0) }
        conversation.onWrongWord = { [weak self] clickOnly, heard in
            guard let self, let word = self.conversation.talk.approval?.word else { return }
            self.panel.setVoiceAnswer(clickOnly ? VoiceAnswerHint(text: "That wasn't the word. Click Continue or Cancel.")
                                      : VoiceAnswerHint.heardInstead(heard, word: VoiceAnswerHint.shown(word)))
        }
        conversation.onUnclear = { [weak self] in
            guard let self else { return }
            if self.panel.asksValue { return self.panel.setVoiceAnswer(.unclear(word: nil, plan: false, value: true)) }
            guard let approval = self.conversation.talk.approval else { return }
            self.panel.setVoiceAnswer(VoiceAnswerHint.unclear(word: approval.word.map(VoiceAnswerHint.shown), plan: self.conversation.talk.asksAboutPlan))
        }
        conversation.onExpect = { [weak self] in self?.speech.expect($0, answer: $1) }
        speech.wantsWord = { [weak self] in self?.conversation.wantsWord ?? false }
        conversation.onHearing = { [weak self] hearing in
            self?.panel.setListening(hearing == .listening)
            self?.panel.setWaitingForName(hearing == .waiting)
        }
        // While the screen is locked he hears nothing.
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isLocked = locked
                    if locked { self.speech.stop(); self.conversation.microphone(on: false) } else if AgentOptions.alwaysListen { self.startVoice() }
                }
            }
        }
        listensAlways = AgentOptions.alwaysListen
        // While he is to listen for his name, he does: whatever turned the microphone off, it comes back.
        earsWatch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, AgentOptions.alwaysListen, !self.speech.isListening, !self.isLocked, !self.earsStart, Date() > self.earsAgain else { return }
                self.startVoice()
            }
        }
        listensIn = listens
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyListening(); self?.applyLanguage(); self?.panel.answer.dress() }
        }
    }

    private var listensAlways = false
    private var earsWatch: Timer?
    private var earsAgain = Date.distantPast, earsFailed = 0, earsStart = false
    /// He says so, and tries again by himself: soon at first, then rarely.
    private func earsFell() { earsFailed += 1; earsAgain = Date() + (earsFailed < 3 ? 20 : 600) }

    /// Settings or the menu turned listening for his name on or off.
    private func applyListening() {
        conversation.understanding.use(conversation.microphoneIsOn && AgentOptions.understands)
        guard listensAlways != AgentOptions.alwaysListen else { return }
        (earsAgain, earsFailed) = (.distantPast, 0)
        closesItself?.cancel()
        listensAlways = AgentOptions.alwaysListen
        statusItem?.setListensAlways(listensAlways)
        speech.stop()
        conversation.microphone(on: false)
        if listensAlways { startVoice() }
    }

    private var listensIn = ""
    /// The language, and what reads it.
    private var listens: String { settings.speechLocale.identifier + " " + settings.voiceAccuracy.rawValue }

    /// The user speaks, or chose, another language than he listens in, or another model: it counts from the next words on.
    private func applyLanguage() {
        let wanted = listens
        guard wanted != listensIn else { return }
        listensIn = wanted
        Task { [weak self] in
            while let self, self.speech.isListening, self.speech.isHearing { try? await Task.sleep(for: .milliseconds(200)) }
            guard let self, self.speech.isListening, self.listensIn == wanted else { return }
            self.speech.stop()
            self.startVoice()
        }
    }

    private func toggleVoice() {
        closesItself?.cancel()
        if !speech.isListening {
            speaker.stop()
            startVoice(clicked: true)
        } else if AgentOptions.alwaysListen {
            conversation.toggleAwake()
        } else {
            // Send what was heard but not yet committed (the user may click off right after speaking).
            speech.stopAndCommit()
            conversation.microphone(on: false)
            panel.setLiveTranscript(nil)
        }
    }

    /// When words were last seen coming in.
    private var lastWords = Date.distantPast
    /// Closes the microphone that a gesture opened. Whatever the user does with it himself ends this.
    private var closesItself: Task<Void, Never>?
    /// Asked for by another app (a hand at the ear). Nobody clicked, so nobody would think of closing it again: it closes by itself.
    private func listensForAWhile() -> Bool {
        guard (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool != true else { return false }
        lastWords = Date()
        if speech.isListening {
            if AgentOptions.alwaysListen, !conversation.isAwake { conversation.toggleAwake() } else { conversation.clicked() }
            return true
        }
        speaker.stop()
        startVoice(clicked: true)
        guard !AgentOptions.alwaysListen else { return true }
        closesItself?.cancel()
        closesItself = Task { [weak self] in
            var off = 0, lastVoice = Date()
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                // Not on yet, or off for a moment for another language. Off for longer: somebody closed it.
                if !self.speech.isListening { off += 1; if off > 12 { return }; continue }
                off = 0
                // Work and his own words are no silence: the time begins after them. A voice that has no text yet neither, but a noise in the room not for ever.
                if self.agent.phase.isBusy || self.team != nil || self.speaker.saying != nil || self.speech.isHearing { self.lastWords = Date() }
                if self.speech.isHearingSpeech { lastVoice = Date() }
                let quiet = Date().timeIntervalSince(self.lastWords)
                if quiet >= 45 || min(quiet, Date().timeIntervalSince(lastVoice)) >= 15 { return self.toggleVoice() }
            }
        }
        return true
    }

    private func startVoice(clicked: Bool = false) {
        Task { [weak self] in
            guard let self, !self.earsStart else { return }
            self.earsStart = true
            defer { self.earsStart = false }
            do {
                try await self.speech.start()
                guard self.speech.isListening else { return } // turned off again in the meantime
                self.earsFailed = 0
                self.conversation.microphone(on: true)
                if clicked { self.conversation.clicked() }
                self.agent.prewarm()
                self.session.warmUp() // The session may already be running: still open the API connection.
            } catch {
                self.conversation.microphone(on: false)
                self.earsFell()
                // Once: when it doesn't work by itself (no permission, say) he goes on trying without a word.
                if self.earsFailed == 1 || !AgentOptions.alwaysListen { self.panel.agentError(error.localizedDescription) }
            }
        }
    }

    // MARK: User activity

    private func wireActivityMonitor() {
        activity = UserActivityMonitor()
        activity.onUserTakeover = { [weak self] in
            guard let self, self.settings.pauseOnUserInput else { return }
            self.agent.userTookOver()
        }
        activity.onUserIdle = { [weak self] in
            self?.agent.userResumed() // also while a question is open: after the click on Continue he waits for the hands
        }
        activity.onDoubleEscape = { [weak self] in
            guard let self, self.agent.phase.isBusy || self.team != nil else { return }
            self.stopTask()
        }
        activity.start()
    }

    // MARK: Hotkey & settings

    private func registerHotKey() {
        hotKey?.unregister()
        hotKey = GlobalHotKey(preset: settings.hotKey) { [weak self] in self?.togglePanel() }
        if hotKey == nil {
            log.error("Could not register global shortcut \(self.settings.hotKey.displayName, privacy: .public)")
            panel.agentError("The shortcut \(settings.hotKey.displayName) is used by another app. Pick another one in Settings.")
        }
    }

    private func observeSettings() {
        // Anything that changes how the Claude process is launched restarts it (between tasks).
        // API models read their configuration (base URL, screenshots) at the start of every turn; a provider
        // or model switch restarts the session so the next task uses the new backend.
        Publishers.MergeMany(
            settings.$model.map { _ in () }.eraseToAnyPublisher(),
            settings.$effort.map { _ in () }.eraseToAnyPublisher(),
            settings.$customInstructions.map { _ in () }.eraseToAnyPublisher(),
            settings.$claudePath.map { _ in () }.eraseToAnyPublisher(),
            settings.$providerBaseURLs.map { _ in () }.eraseToAnyPublisher(),
            settings.$providerImageModes.map { _ in () }.eraseToAnyPublisher()
        )
        .dropFirst(6)
        .debounce(for: .milliseconds(600), scheduler: RunLoop.main)
        .sink { [weak self] in
            guard let self else { return }
            self.panel.setModel(self.settings.model)
            self.agent.settingsChanged()
            self.conversation.understanding.renew()
            Task { await self.refreshClaudeStatus() }
        }
        .store(in: &cancellables)

        // A saved or removed API key changes the setup hint (each request reads the key itself).
        apiKeys.$revision
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                DispatchQueue.main.async { Task { await self.refreshClaudeStatus() } }
            }
            .store(in: &cancellables)

        settings.$hotKey
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] preset in
                guard let self else { return }
                // @Published fires before the stored value changes; register on the next tick.
                DispatchQueue.main.async {
                    self.registerHotKey()
                    self.statusItem?.updateHotKeyName(preset.displayName)
                }
            }
            .store(in: &cancellables)

    }

    // MARK: Debug

    /// `ChefDriver --panel-snapshot <prefix>`: renders the command bar in every state, in light and dark
    /// appearance, to <prefix>-<state>-<light|dark>.png, then Settings and onboarding with API providers
    /// selected, to <prefix>-<state>.png, and quits. Settings and onboarding use a throwaway defaults domain
    /// (the user's settings are never changed) and no Keychain access. Nothing here reads the screen or
    /// calls the agent or speech: the panel is driven through its AgentUI methods, and the confirmation
    /// is always declined.
    private func runSnapshots(base: String) async {
        func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        func save(_ name: String, _ render: (URL) -> String) {
            print(name + ": " + render(URL(fileURLWithPath: base + "-" + name + ".png")))
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        let settle = 0.7
        if CommandLine.arguments.contains("--hand-on") { HandModel.shared.isOn = true }
        // Neither read nor write what the user chose. `--arabic`: the Arabic interface, else the English one.
        let bare = [CalmLook.Key.language: CommandLine.arguments.contains("--arabic") ? "ar" : "en"]
        CalmLook.preview = bare
        if CommandLine.arguments.contains("--looks-only") {
            await lookPictures(save)
            exit(0)
        }
        // Only the cards with an answer; nothing comes up on the screen.
        if CommandLine.arguments.contains("--answers-only") {
            for (tone, arabic) in [("dark", true), ("light", false)] {
                CalmLook.preview = ["look": "calm", CalmLook.Key.tone: tone, CalmLook.Key.language: arabic ? "ar" : "en"]
                NSApp.appearance = CalmLook.appearance
                for (i, answer) in Self.demoAnswers(arabic).enumerated() {
                    panel.answer.show(answer, on: nil, arabic: arabic, visibly: false)
                    save("answer-\(tone)-\(i)") { url in do { try panel.answer.write(to: url); return "saved" } catch { return "\(error)" } }
                }
            }
            exit(0)
        }
        for (appearanceName, appearance) in CommandLine.arguments.contains("--calm-only") ? [] : [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            func shot(_ state: String) { save("\(state)-\(appearanceName)") { panel.debugSnapshot(to: $0) } }

            panel.debugReset()
            panel.setModel(settings.model)
            panel.show()
            panel.resignKeyFocus()
            await pause(settle)
            shot("resting")

            panel.focusInput()
            await pause(settle)
            shot("typing-empty")

            panel.debugSetInput("open my calendar and find a free hour")
            await pause(settle)
            shot("typing-draft")
            // A draft keeps the typing layout after focus leaves.
            panel.resignKeyFocus()
            await pause(settle)
            shot("typing-draft-unfocused")
            panel.focusInput()

            panel.debugSetInput("")
            panel.setSetupHint("Claude Code isn't signed in. Run `claude` in Terminal once and sign in there.")
            await pause(settle)
            shot("typing-hint")
            panel.setSetupHint(nil)

            panel.setListening(true)
            for index in 0..<20 { panel.setVoiceLevel(Float(0.2 + 0.6 * Double(index) / 19)) }
            panel.setLiveTranscript("open my calendar and")
            await pause(settle)
            shot("listening")
            panel.setListening(false)
            panel.setLiveTranscript(nil)

            panel.resignKeyFocus()
            panel.voiceCommitted("open my calendar and add lunch with Sam on Friday")
            await pause(settle)
            shot("transcribing")

            panel.agentTaskStarted("open Messages and tell Alex I'll be there at 6")
            panel.agentPhaseChanged(.acting)
            panel.agentActivity("Click #12 “Send”")
            await pause(settle)
            shot("working")

            panel.agentActivity(nil)
            panel.agentPhaseChanged(.thinking)
            await pause(settle)
            shot("working-thinking")

            panel.agentPhaseChanged(.acting)
            panel.agentActivity("Type #8 “See you at 6”")
            panel.focusInput()
            await pause(settle)
            shot("steering")
            panel.resignKeyFocus()

            panel.agentSaid("I found your conversation with Alex in Messages and I'm typing your reply now. I'll ask before sending it.")
            await pause(settle)
            shot("working-reply")

            panel.agentPhaseChanged(.paused)
            await pause(settle)
            shot("paused")

            panel.agentPhaseChanged(.confirming)
            let confirmation = Task { await self.panel.agentConfirm("Send “See you at 6” to Alex in Messages?") }
            await pause(settle)
            shot("confirm")
            panel.focusInput()
            await pause(settle)
            shot("confirm-key")
            panel.debugDeclineConfirmation()
            print("confirm answered: \(await confirmation.value)")
            panel.resignKeyFocus()

            // The state from a failed OpenCode task: the instruction, then an error that must be readable.
            panel.agentTaskStarted("open Safari and search for the weather")
            panel.setModel("opencode/deepseek-v4.1-flash-free")
            panel.agentError("OpenCode's free usage limit is reached for now. Try again later, pick another provider in Chef Driver Settings, or subscribe to OpenCode Go.")
            panel.agentPhaseChanged(.error("limit"))
            await pause(settle)
            shot("error")
            // Focused: the field takes the top row and the red glyph stays in the glyph column.
            panel.focusInput()
            await pause(settle)
            shot("error-key")
            panel.resignKeyFocus()

            panel.debugReset()
            panel.agentError("The shortcut ⌃⌥Space is used by another app. Pick another one in Settings.")
            await pause(settle)
            shot("error-idle")

            panel.debugReset()
            panel.agentTaskStarted("what's the weather in Lisbon this weekend?")
            panel.agentPhaseChanged(.thinking)
            panel.agentSaid("Sunny on Saturday, around 24°C. Sunday turns cloudy in the afternoon, with a chance of light rain in the evening.")
            panel.agentMetrics(TurnMetrics(firstTokenMs: 640, firstActionMs: 1240, turnMs: 3100))
            panel.agentPhaseChanged(.idle)
            await pause(settle)
            shot("finished")

            panel.agentTaskStarted("clean up my desktop")
            panel.agentPhaseChanged(.acting)
            panel.noteStopRequested()
            panel.agentPhaseChanged(.idle)
            await pause(settle)
            shot("stopped")

            // A long conversation: grows to its limit, then scrolls with the newest message visible.
            panel.agentTaskStarted("find the cheapest flight to Lisbon next Friday and show me the options")
            panel.agentPhaseChanged(.thinking)
            panel.agentSaid("Opening Google Flights and searching for flights to Lisbon on Friday.")
            panel.agentSaid("The cheapest is TAP at €142, leaving 07:05 with one stop in Porto.")
            panel.voiceCommitted("only direct flights please")
            panel.agentSaid("Filtering to nonstop flights now.")
            panel.agentSaid("Nonstop options: easyJet €168 at 09:40, TAP €189 at 13:15 and Ryanair €174 at 18:50.")
            panel.agentSaid("The easyJet flight is the cheapest nonstop. Its fare includes one small bag only.")
            panel.agentSaid("I left the results open in Safari, sorted by price.")
            panel.agentPhaseChanged(.idle)
            panel.focusInput()
            await pause(settle)
            shot("conversation")

            panel.debugReset()
            panel.resignKeyFocus()
            panel.agentTaskStarted("open Messages and tell Alex I'll be there at 6")
            panel.agentPhaseChanged(.acting)
            panel.agentActivity("Click #12 “Send”")
            await pause(0.3)
            panel.debugSetHovered(true)
            await pause(settle)
            shot("hover")
            panel.debugSetHovered(false)

            panel.debugReset()
            panel.resignKeyFocus()
            await pause(settle)
            panel.debugSetAnchor(.leading)
            await pause(settle)
            shot("anchored-leading")
            panel.debugSetAnchor(.trailing)
            await pause(settle)
            shot("anchored-trailing")
            panel.debugReset()
            panel.hide()
            await pause(0.3)

            // A note and a circle as the overlay draws them, rendered offscreen (nothing goes on screen).
            let note = ResolvedAnnotation(kind: .note, rect: CGRect(x: 420, y: 300, width: 120, height: 36), points: [],
                                          label: "This is the Send button. Click it when you're ready, or ask me to send it for you.",
                                          color: nil)
            let circle = ResolvedAnnotation(kind: .circle, rect: CGRect(x: 420, y: 300, width: 120, height: 36), points: [],
                                            label: nil, color: nil)
            save("overlay-note-\(appearanceName)") { url in
                OverlayDrawing.debugRender([note, circle], over: appearanceName == "dark" ? .darkGray : .lightGray, to: url)
            }
        }
        NSApp.appearance = nil

        // The calm look: dark in Arabic, light in English.
        for (tone, arabic) in [("dark", true), ("light", false)] {
            CalmLook.preview = ["look": "classic", CalmLook.Key.tone: tone, CalmLook.Key.language: arabic ? "ar" : "en"]
            panel.debugReset()
            panel.applyLook()
            panel.show()
            await longerTasks(arabic) { state in await pause(0.9); save("classic-\(tone)-\(state)") { panel.debugSnapshot(to: $0) } }
            CalmLook.preview = ["look": "calm", CalmLook.Key.tone: tone, CalmLook.Key.language: arabic ? "ar" : "en"]
            NSApp.appearance = CalmLook.appearance
            func shot(_ state: String) async { await pause(0.9); save("calm-\(tone)-\(state)") { panel.debugSnapshot(to: $0) } }
            func speak(_ text: String?) { panel.setListening(true); for i in 0..<20 { panel.setVoiceLevel(Float(0.2 + 0.03 * Double(i))) }; panel.setLiveTranscript(text) }
            panel.debugReset()
            panel.applyLook()
            panel.show()
            panel.setWaitingForName(arabic)
            await shot("rest")
            panel.setLive(LiveSign(.on, hears: false, used: 3, limit: 60))
            await shot("live-rest")
            panel.setLive(nil)
            speak(nil)
            await shot("listening")
            speak(arabic ? "هات فواتير ديسمبر من الإيميل، اجمعها في جدول" : "get the December invoices from my mail and put them in a table")
            await shot("words")
            panel.setLive(LiveSign(.on, hears: true, used: 3, limit: 60))
            await shot("live-words")
            panel.setLive(nil)
            panel.setListening(false)
            panel.setLiveTranscript(nil)
            panel.agentTaskStarted(arabic ? "هات فواتير ديسمبر" : "Get the December invoices")
            panel.agentPhaseChanged(.acting)
            panel.agentActivity("Click #12 “Attachments”")
            await shot("working")
            panel.setLive(LiveSign(.on, hears: false, used: 3, limit: 60))
            await shot("live-working")
            panel.setLive(nil)
            speak(arabic ? "رتّبهم من الكبير للصغير" : "largest first")
            await shot("interrupted")
            panel.setListening(false)
            panel.setLiveTranscript(nil)
            var crew = [CalmTeammate(name: "Basil", hue: 212, job: arabic ? "يجمع الفواتير في جدول" : "Put the invoices in a table"), CalmTeammate(name: "Pepper", hue: 30, job: arabic ? "يكتب الرسالة للحسابات" : "Write the mail to accounting")]
            panel.setTeam(crew, planning: true)
            await shot("plan")
            (crew[0].doing, crew[1].isOver) = ("Open Numbers", true)
            panel.setTeam(crew, planning: false)
            await shot("team")
            panel.setTeam([], planning: false)
            panel.agentPhaseChanged(.confirming)
            let asked = Task { await self.panel.agentConfirm("Delete “old.zip” from ~/Downloads? It goes to the Trash.") }
            await pause(0.2)
            panel.setVoiceAnswer(VoiceAnswerHint(text: "To approve by voice, say this word:", word: L("orange", "برتقال")))
            await shot("asking")
            panel.debugDeclineConfirmation()
            _ = await asked.value
            panel.agentPhaseChanged(.acting)
            panel.agentSaid(arabic ? "جمعت 6 فواتير في الجدول، والإجمالي 18,220." : "Six invoices are in the table. The total is 18,220.")
            panel.agentPhaseChanged(.idle)
            await shot("done")
            panel.focusInput()
            await shot("typing")
            panel.resignKeyFocus()
            panel.agentTaskStarted("x")
            panel.setLive(LiveSign(LiveSilence(why: .planLimit, backAt: Date().addingTimeInterval(3600))))
            await shot("live-silent")
            panel.setLive(nil)
            panel.agentError("The free usage limit is reached for now. Try again later, or pick another provider in Settings.")
            panel.agentPhaseChanged(.error("limit"))
            await shot("trouble")
            Island.noNotch = true
            panel.debugReset()
            panel.agentTaskStarted("x")
            panel.agentPhaseChanged(.acting)
            panel.agentActivity("Open Numbers")
            await shot("working-no-notch")
            panel.debugReset()
            await shot("rest-no-notch")
            Island.noNotch = false
            await longerTasks(arabic, shot)
            for (i, answer) in Self.demoAnswers(arabic).enumerated() {
                panel.answer.show(answer, on: nil, arabic: arabic, visibly: false)
                save("answer-\(tone)-\(i)") { url in do { try panel.answer.write(to: url); return "saved" } catch { return "\(error)" } }
            }
            for form in ["ring", "arrow"] {
                CalmLook.preview?[CalmLook.Key.form] = form
                save("calm-\(tone)-agent-\(form)") { OverlayController.debugCursor(name: "Basil", hue: 212, to: $0) }
            }
        }
        CalmLook.preview = bare
        NSApp.appearance = nil
        panel.debugReset()
        panel.applyLook()

        let suite = "app.chefdriver.snapshot"
        guard let defaults = UserDefaults(suiteName: suite) else { exit(1) }
        defaults.removePersistentDomain(forName: suite)
        let scratch = AppSettings(defaults: defaults)
        let status: () async -> ClaudeStatus = { [settings] in await ClaudeCLI.status(override: settings.claudePath) }
        let looks = SettingsWindowController(settings: scratch, claudeStatus: status, permissions: permissions, autosavesFrame: false, tab: .look)
        looks.show()
        await pause(1.2)
        save("settings-look") { looks.debugSnapshot(to: $0) }
        looks.close()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chef-snapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        RoutineStore.shared.use(folder)
        for name in ["empty", "routines"] {
            if name == "routines" { Self.demoRoutines(); }
            let page = SettingsWindowController(settings: scratch, claudeStatus: status, permissions: permissions, autosavesFrame: false, tab: .routines)
            page.debugHeight(name == "empty" ? 720 : 1500)
            page.show()
            await pause(1.4)
            save("settings-\(name)") { page.debugSnapshot(to: $0) }
            page.close()
        }
        try? FileManager.default.removeItem(at: folder)
        let pick = OnboardingWindowController(settings: scratch, claudeStatus: status, permissions: permissions, step: SetupStep.look.rawValue)
        pick.show()
        await pause(1.2)
        save("setup-look") { pick.debugSnapshot(to: $0) }
        if CommandLine.arguments.contains("--calm-only") {
            defaults.removePersistentDomain(forName: suite)
            exit(0)
        }
        let cases: [(name: String, model: String, onboarding: Bool)] = [
            ("settings", "openrouter/deepseek/deepseek-v4.1-flash", false),
            ("settings-custom", "custom-openai/", false),
            ("settings-local", "lmstudio/", false),
            ("settings-claude", "haiku", false),
            ("settings-opencode", "opencode/deepseek-v4.1-flash-free", false),
            ("onboarding", "kimi/kimi-k2.7-code-highspeed", true),
        ]
        for item in cases {
            scratch.model = item.model
            // The command bar's menu for this state (providers with a key in the environment are listed).
            let menu = scratch.modelMenuSections(keys: apiKeys)
                .map { "\($0.title) [\($0.choices.map(\.menuTitle).joined(separator: ", "))]" }
            print("\(item.name) menu: " + menu.joined(separator: " | ") + "; pill: \(ModelChoice.named(scratch.model).name)")
            if item.onboarding {
                let window = OnboardingWindowController(settings: scratch, claudeStatus: status,
                                                        permissions: permissions)
                window.show()
                await pause(1.2)
                save(item.name) { window.debugSnapshot(to: $0) }
            } else {
                let window = SettingsWindowController(settings: scratch, claudeStatus: status, permissions: permissions,
                                                      autosavesFrame: false)
                window.show()
                await pause(1.2)
                save(item.name) { window.debugSnapshot(to: $0) }
                window.close()
            }
        }
        defaults.removePersistentDomain(forName: suite)
        exit(0)
    }

    /// `--panel-snapshot <prefix> --looks-only`: every step of Setup and page of Settings in every look, and one Setup window
    /// that changes its look while it is open. Nobody sees the windows. CHEF_DATA_DIR has to name an empty folder: the user's own
    /// notes and routines are not for pictures.
    private func lookPictures(_ save: (String, (URL) -> String) -> Void) async {
        guard ProcessInfo.processInfo.environment["CHEF_DATA_DIR"] != nil else { print("Set CHEF_DATA_DIR to an empty folder."); exit(1) }
        Self.demoRoutines()
        let suite = "app.chefdriver.snapshot.looks"
        guard let defaults = UserDefaults(suiteName: suite) else { exit(1) }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let scratch = AppSettings(defaults: defaults), shown = DemoPermissions()
        let status: () async -> ClaudeStatus = { [settings] in await ClaudeCLI.status(override: settings.claudePath) }
        func setup(_ step: SetupStep) -> OnboardingWindowController {
            let window = OnboardingWindowController(settings: scratch, claudeStatus: status, permissions: shown, step: step.rawValue)
            window.debugShowUnseen()
            return window
        }
        let language = CalmLook.isArabic ? "ar" : "en"
        func wear(_ look: String, _ tone: String, _ form: String = "ring", _ words: String? = nil) { CalmLook.preview = [CalmLook.Key.style: look, CalmLook.Key.tone: tone, CalmLook.Key.form: form, CalmLook.Key.language: words ?? language] }
        for (name, look, tone) in [("classic", "classic", "dark"), ("classic-light", "classic", "light"), ("calm-dark", "calm", "dark"), ("calm-light", "calm", "light")] {
            NSApp.appearance = NSAppearance(named: tone == "dark" ? .darkAqua : .aqua)
            wear(look, tone)
            for step in SetupStep.allCases where name != "classic-light" {
                let window = setup(step)
                try? await Task.sleep(for: .seconds(step == .brain ? 1.6 : 0.7))
                save("setup-\(name)-\(step)") { window.debugSnapshot(to: $0) }
                window.close()
            }
            // With another provider: its key, its buttons and its links.
            scratch.model = "kimi/kimi-k2.7-code-highspeed"
            let own = setup(.brain), general = SettingsWindowController(settings: scratch, claudeStatus: status, permissions: shown, autosavesFrame: false, tab: .general)
            general.debugHeight(1100)
            general.debugShowUnseen()
            try? await Task.sleep(for: .seconds(1.2))
            if name != "classic-light" { save("setup-\(name)-brain-key") { own.debugSnapshot(to: $0) } }
            save("settings-\(name)-general-key") { general.debugSnapshot(to: $0) }
            own.close()
            general.close()
            scratch.model = "haiku"
            for tab in SettingsTab.allCases {
                SettingsStagger.reset()
                let window = SettingsWindowController(settings: scratch, claudeStatus: status, permissions: shown, autosavesFrame: false, tab: tab)
                window.debugHeight(tab == .hands ? 2050 : tab == .behavior || tab == .routines ? 1500 : tab == .look || tab == .permissions ? 720 : 1000)
                window.debugShowUnseen()
                try? await Task.sleep(for: .seconds(1.2))
                save("settings-\(name)-\(tab.rawValue)") { window.debugSnapshot(to: $0) }
                window.close()
            }
        }
        NSApp.appearance = nil
        wear("classic", "dark")
        let window = setup(.look)
        for (i, (look, tone, form)) in [("classic", "dark", "ring"), ("calm", "dark", "ring"), ("calm", "light", "arrow"), ("classic", "light", "arrow"), ("calm", "dark", "chef"), ("calm", "light", "ring"), ("classic", "dark", "ring"), ("calm", "dark", "ring")].enumerated() {
            wear(look, tone, form)
            try? await Task.sleep(for: .seconds(0.7))
            save("switch-\(i)-\(look)-\(tone)-\(form)") { window.debugSnapshot(to: $0) }
        }
        // Another language while a window is open: the same page, written again.
        let page = SettingsWindowController(settings: scratch, claudeStatus: status, permissions: shown, autosavesFrame: false, tab: .look)
        page.debugShowUnseen()
        for words in ["en", "ar", "en"] {
            wear("calm", "dark", "ring", words)
            try? await Task.sleep(for: .seconds(1))
            save("switch-to-\(words)") { window.debugSnapshot(to: $0) }
            save("switch-page-to-\(words)") { page.debugSnapshot(to: $0) }
        }
        page.close()
        window.close()
    }

    /// For the pictures: a longer task from its plan to its end, in the look that is on.
    private func longerTasks(_ arabic: Bool, _ shot: (String) async -> Void) async {
        panel.debugReset()
        var place = TaskPlace(task: arabic ? "جهز تقرير المصاريف" : "Make the expense report")
        place.plan(arabic ? ["أجمع الفواتير من الإيميل", "أحطها في جدول", "أكتب ملخص للحسابات"] : ["Get the invoices from the mail", "Put them in one table", "Write accounting a summary"])
        panel.agentTaskStarted(place.task)
        panel.agentPhaseChanged(.thinking)
        panel.agentPlace(place, aloud: place.planAloud, goesOn: false)
        panel.agentPhaseChanged(.confirming)
        let asked = Task { await self.panel.agentConfirm(AgentController.planQuestion) }
        try? await Task.sleep(for: .seconds(0.2))
        panel.setVoiceAnswer(VoiceAnswerHint(text: "Say yes or no."))
        await shot("steps-asked")
        panel.debugDeclineConfirmation()
        _ = await asked.value
        panel.agentPhaseChanged(.acting)
        place.finish(1, note: "6")
        panel.agentPlace(place, aloud: "", goesOn: false)
        panel.agentActivity("Open Numbers")
        await shot("steps-working")
        place.interrupted = .connection
        panel.agentError("The connection was lost.")
        panel.agentPhaseChanged(.error("lost"))
        panel.agentPlace(place, aloud: "", goesOn: false)
        await shot("steps-broken")
        panel.agentPlace(nil, aloud: "", goesOn: false)
        panel.debugReset()
        let value = Task { await self.panel.askValue(arabic ? "أنهي شهر؟" : "Which month?", guess: arabic ? "ديسمبر 2026" : "December 2026") }
        await shot("value")
        panel.giveValue(nil)
        _ = await value.value
        panel.agentTaskStarted(place.task)
        panel.agentPhaseChanged(.acting)
        panel.agentActivity("Open Numbers")
        panel.agentSaid(arabic ? "التقرير جاهز، والإجمالي 48,140." : "The report is ready. The total is 48,140.")
        panel.offerToKeep(true)
        panel.agentPhaseChanged(.idle)
        panel.offerToKeep(true)
        await shot("done-keep")
        panel.debugReset()
    }

    private static func demoAnswers(_ arabic: Bool) -> [AnswerPanel] {
        var known = KnownFacts()
        known.add("costs.xlsx 12400 15240 20500 5216 4050 3890 62 38 26 12 6")
        let texts = arabic ? [
            #"{"title":"المصاريف في 3 شهور","parts":[{"kind":"bars","unit":"ر.س","labels":["أكتوبر","نوفمبر","ديسمبر"],"series":[{"name":"المصاريف","values":[12400,15240,20500]}]},{"kind":"cards","cards":[{"label":"الإجمالي","value":{"sum":[12400,15240,20500]}},{"label":"المتوسط","value":{"average":[12400,15240,20500]}}]}],"sources":[{"text":"costs.xlsx"}]}"#,
            #"{"title":"أسعار الفنادق","parts":[{"kind":"table","columns":["الفندق","السعر"],"rows":[["ديوان","5216"],["روح","4050"],["Hilton","3890"]]},{"kind":"steps","steps":["افتح الإعدادات","اختار الصوت","زوّد السماعة"],"at":2}],"sources":[{"text":"costs.xlsx","url":"https://example.com"}]}"#,
        ] : [
            #"{"title":"Costs over 3 months","parts":[{"kind":"line","unit":"SAR","labels":["Oct","Nov","Dec"],"series":[{"name":"Costs","values":[12400,15240,20500]}]},{"kind":"pie","unit":"%","labels":["Travel","Office"],"series":[{"values":[62,38]}]}],"sources":[{"text":"costs.xlsx"}]}"#,
            #"{"title":"The new office","parts":[{"kind":"drawing","shapes":[{"kind":"box","x":5,"y":8,"w":30,"h":20,"text":"Meeting","color":0},{"kind":"circle","x":62,"y":8,"w":26,"h":20,"text":"Kitchen","color":2},{"kind":"arrow","x":36,"y":18,"w":60,"h":18},{"kind":"text","x":40,"y":45,"text":"Door"}]},{"kind":"cards","cards":[{"label":"Rooms","value":"12"},{"label":"Desks","value":"26","note":"6 free"},{"label":"Rent","value":"4050"}]}],"sources":[{"text":"costs.xlsx"}]}"#,
        ]
        return texts.compactMap { text in do { return try AnswerPanel.read(text, known: known) } catch { print("demo answer: \(error)"); return nil } }
            + [AnswerPanel.result(arabic ? "Basil: لقيت شقتين: الأولى بـ 1,580 ريال للعشر ليالي وتقييمها 5 من 5 (https://example.com/rooms/1)، والتانية بـ 1,740 ريال https://example.com/rooms/2\nPepper: الاتنين في حي هادي، والأولى أقرب."
                                                : "Two flats: 1,580 SAR for ten nights, rated 5 of 5 (https://example.com/rooms/1), and 1,740 SAR https://example.com/rooms/2. Both are in a quiet street.",
                                  of: arabic ? "دوّر لي على شقة لأربع أفراد في مكان هادي" : "Find a flat for four in a quiet place"),
               demoResult(arabic)].compactMap { $0 }
    }

    /// The same kind of result, as the model lays it out (`ResultDesigner`).
    private static func demoResult(_ arabic: Bool) -> AnswerPanel? {
        let said = "1580 5 https://example.com/rooms/1 1740 4.8 https://example.com/rooms/2 2100 10"
        let json = arabic ? #"{"title":"القبلتين أفضل 3 شقق","parts":[{"kind":"note","tone":"good","text":"القبلتين هي الترشيح: الأرخص والأعلى تقييم."},{"kind":"list","items":[{"title":"القبلتين","detail":"1580 ريال لـ 10 ليالي، شارع هادي","tag":"5/5","url":"https://example.com/rooms/1","best":true},{"title":"العزيزية","detail":"1740 ريال لـ 10 ليالي","tag":"4.8","url":"https://example.com/rooms/2"},{"title":"Quba House","detail":"2100 ريال لـ 10 ليالي"}]},{"kind":"note","tone":"warn","text":"شمول الضرائب في الأسعار مش مؤكد."}]}"#
            : #"{"title":"Al Qiblatain is the best of 3 flats","parts":[{"kind":"note","tone":"info","text":"All prices are for 10 nights."},{"kind":"table","columns":["Flat","Price","Rating"],"rows":[["Al Qiblatain","1580 SAR","5"],["Al Aziziya","1740 SAR","4.8"],["Quba House","2100 SAR","4.8"]]},{"kind":"cards","cards":[{"label":"Cheapest","value":"1580 SAR"},{"label":"Best rating","value":"5"}]}]}"#
        var known = KnownFacts()
        known.add(said + " 3 5/5")
        do { return try AnswerPanel.result(said, of: arabic ? "دوّر لي على شقة لأربع أفراد" : "Find a flat for four")?.laidOut(as: AnswerPanel.read(json, known: known, asResult: true), from: said) } catch { print("demo result: \(error)"); return nil }
    }

    private static func demoRoutines() {
        let desk = RoutineStore.shared.desk
        var routine = Routine(name: "فواتير الشهر", task: "هات فواتير {month} من الإيميل وحطها في جدول", steps: ["أجمع الفواتير", "أحطها في جدول", "أبعت الملخص للحسابات"], asks: [.init(name: "month", question: "أنهي شهر؟", last: "نوفمبر 2026", rule: .lastMonth)])
        routine.schedule = .init(every: .month, hour: 9, minute: 30, day: 1)
        (routine.approval, routine.recipients, routine.maxAmount, routine.currency) = (.limits, ["accounts@company.com"], 500, "SAR")
        desk.book?.save(routine)
        var run = RoutineRun(routine: routine.id, at: Date().addingTimeInterval(-86400))
        (run.ended, run.end, run.result, run.values, run.bySchedule) = (Date(), .done, "جمعت 6 فواتير، والإجمالي 18,220.", ["month": "نوفمبر 2026"], true)
        run.steps = ["أجمع الفواتير: 6 فواتير", "أحطها في جدول: invoices.xlsx"]
        run.approved = [.init(question: "Send the summary to accounts@company.com?", inAdvance: true)]
        desk.book?.save(run)
        RoutineStore.shared.load()
    }

    /// `ChefDriver --dump-screen`: print what the model would see for the frontmost app, then quit.
    private func dumpScreenAndExit() {
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            let text = await perception.debugDump()
            FileHandle.standardOutput.write(Data((text + "\n").utf8))
            exit(0)
        }
    }
}

// MARK: - PanelDelegate

extension AppDelegate: PanelDelegate {
    func panelSubmitted(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        submitToAgent(trimmed, source: .typed)
    }

    func panelTyping() { conversation.typing() }

    func panelRequestedStop() {
        stopTask()
    }

    func panelToggledVoice() {
        toggleVoice()
    }

    func panelRequestedClearScreen() { clearScreen() }

    func panelRequestedNewConversation() {
        newConversation()
    }

    func panelRequestedSettings() {
        settingsWindow.show()
    }

    func panelSelectedModel(_ modelID: String) {
        settings.model = modelID
        panel.setModel(modelID)
    }
}

// MARK: - AgentUI fan-out

/// Forwards the agent's UI calls to the panel, speaks replies when enabled, and lets the
/// app react to new tasks.
@MainActor
final class AgentUIFanout: AgentUI {
    private let panel: CommandPanelController
    private let speaker: any Voice
    private let conversation: Conversation
    var onTaskStarted: (() -> Void)?
    /// The connector reads the agent's newest reply and error through these.
    var onReply: ((String) -> Void)?
    var onSaid: (String) -> Void = { _ in }
    var onError: ((String) -> Void)?
    /// A routine's limits, set before, cover this; and what was approved, for its record.
    var allows: (String) async -> Bool = { _ in false }
    var onApproved: (_ question: String, _ inAdvance: Bool) -> Void = { _, _ in }

    init(panel: CommandPanelController, speaker: any Voice, conversation: Conversation) {
        self.panel = panel
        self.speaker = speaker
        self.conversation = conversation
    }

    func agentPhaseChanged(_ phase: AgentPhase) { panel.agentPhaseChanged(phase) }
    func agentActivity(_ text: String?) { panel.agentActivity(text) }

    var overlay: OverlayPresenting?

    func agentSaid(_ text: String) {
        onReply?(text)
        onSaid(text)
        // With speech bubbles on, the reply is shown in the bubble on the agent's picture, not in the bar.
        panel.agentSaid(text, inBubble: AgentOptions.speechBubbles && overlay != nil)
        overlay?.showAgentReply(text)
        speaker.speak(AgentOptions.saysShort ? LiveWords.short(LiveWords.aloud(text, arabic: InArabic.isArabic(text)), arabic: InArabic.isArabic(text)) : text) // `Conversation` knows his own voice when the microphone hears it
    }

    func agentError(_ text: String) {
        onError?(text)
        panel.agentError(text)
    }
    func agentPlace(_ place: TaskPlace?, aloud: String, goesOn: Bool) {
        panel.agentPlace(place, aloud: aloud, goesOn: goesOn)
        if !aloud.isEmpty, AgentOptions.tellsSteps { speaker.speak(aloud) }
    }
    func agentPanel(_ answer: AnswerPanel?) {
        panel.agentPanel(answer)
        // The card says it all: the same words don't stand twice on the screen.
        if answer?.isResult == true, !AgentOptions.resultsInBubble { overlay?.endAgentReply() }
    }

    func agentConfirm(_ question: String) async -> Bool {
        if await allows(question) { onApproved(question, true); return true }
        let voice = conversation.asks(question)
        defer { conversation.answered() }
        async let answer = panel.agentConfirm(question)
        if let voice {
            await Task.yield() // the card is up now
            panel.setVoiceAnswer(voice.word.map { VoiceAnswerHint(text: "To approve by voice, say this word:", word: VoiceAnswerHint.shown($0)) }
                                 ?? VoiceAnswerHint(text: "Say yes or no."))
        }
        let approved = await answer
        if approved { onApproved(question, false) }
        return approved
    }
    func agentMetrics(_ metrics: TurnMetrics) { panel.agentMetrics(metrics) }

    func agentTaskStarted(_ instruction: String) {
        speaker.stop()
        onTaskStarted?()
        panel.agentTaskStarted(instruction)
    }
}
