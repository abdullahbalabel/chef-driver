import AppKit
import SwiftUI
import ChefCore

/// The Settings window: a SwiftUI form bound directly to `AppSettings`.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: UIEditableWindow
    private let permissionMonitor: UIPermissionMonitor
    private let claudeStatus: UIClaudeStatusModel
    private var hasBeenShown = false
    private let autosavesFrame: Bool

    /// `autosavesFrame: false` (debug snapshots) leaves the user's saved window frame alone.
    init(settings: AppSettings, claudeStatus: @escaping () async -> ClaudeStatus, permissions: PermissionsProviding,
         autosavesFrame: Bool = true, tab: SettingsTab? = nil) {
        self.autosavesFrame = autosavesFrame
        permissionMonitor = UIPermissionMonitor(permissions: permissions)
        self.claudeStatus = UIClaudeStatusModel(fetch: claudeStatus)
        window = UIEditableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true)
        super.init()

        window.title = "Chef Driver Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 860, height: 560)
        if autosavesFrame { window.setFrameAutosaveName("ChefDriverSettingsWindowV3") }
        let host = NSHostingView(rootView: SettingsView(
            settings: settings, permissions: permissionMonitor, claude: self.claudeStatus,
            onDone: { [weak window] in window?.close() }, tab: tab ?? .general))
        // Only enforce the minimum size; the user may resize the window freely.
        host.sizingOptions = [.minSize]
        window.contentView = host
        window.delegate = self
    }

    /// Shows the window and activates Chef Driver (it is a normal window).
    func show() {
        if !hasBeenShown {
            hasBeenShown = true
            if !autosavesFrame || !window.setFrameUsingName("ChefDriverSettingsWindowV3") { window.center() }
        }
        keepOnScreen()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        permissionMonitor.setActive(true)
        if !claudeStatus.isChecking { claudeStatus.recheck() }
    }

    /// A saved frame from another display, or one taller than this screen, can put the title bar
    /// (and its close button) out of reach: shrink and move the window into the visible area.
    private func keepOnScreen() {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        if frame != window.frame { window.setFrame(frame, display: false) }
    }

    /// Debug (`--panel-snapshot`): renders the window's content to a PNG.
    func debugSnapshot(to url: URL) -> String {
        window.uiDebugSnapshot(to: url)
    }

    func close() { window.close() }

    /// For pictures of a long page.
    func debugHeight(_ height: CGFloat) { window.setContentSize(NSSize(width: 980, height: height)) }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        permissionMonitor.setActive(false)
        // Don't leave Chef Driver active without a window: typing (the user's and the agent's) would
        // go nowhere instead of to the app they were using.
        if !NSApp.windows.contains(where: { $0 !== window && $0.isVisible && $0.styleMask.contains(.titled) }) {
            UIActivation.yieldToPreviousApp()
        }
    }

    /// Polls permissions only while the window can actually be seen.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        permissionMonitor.setActive(window.isVisible && window.occlusionState.contains(.visible))
    }
}

// MARK: - Form

private struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: UIPermissionMonitor
    @ObservedObject var claude: UIClaudeStatusModel
    @ObservedObject private var keys = APIKeyStore.shared
    @ObservedObject private var voiceModel = VoiceModelStore.shared
    @StateObject private var providerState = UIProviderSetupState()
    /// Closes the window (Done button, Esc).
    var onDone: () -> Void = {}
    @State var tab: SettingsTab
    /// For pictures: every routine is open.
    var opensRoutines = CommandLine.arguments.contains("--panel-snapshot")
    @State private var customModel = ""

    private static let efforts = ["low", "medium", "high"]
    private static let screenshotWidths = [1024, 1280, 1568]
    private static let languages: [(id: String, name: String)] = [
        ("", "System"), ("en-US", "English (US)"), ("en-GB", "English (UK)"), ("es-ES", "Spanish"),
        ("fr-FR", "French"), ("de-DE", "German"), ("it-IT", "Italian"), ("pt-BR", "Portuguese (Brazil)"),
        ("ja-JP", "Japanese"), ("ko-KR", "Korean"), ("zh-CN", "Chinese (Simplified)"), ("hi-IN", "Hindi"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(tab: $tab, mood: tab == .permissions && permissionsReady ? .proud : tab.mood, onDone: onDone)
            form
        }
        .background { Aurora(phase: Double(SettingsTab.allCases.firstIndex(of: tab) ?? 0) / 8, strength: 0.85) }
        .animation(.easeInOut(duration: 1.1), value: tab)
        .toggleStyle(GlowToggleStyle())
        .labeledContentStyle(GlowRowStyle())
        .textFieldStyle(GlowFieldStyle())
        .buttonStyle(GlowButtonStyle(filled: false))
        .tint(Look.mint)
        .frame(minWidth: 860, minHeight: 560)
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
            SettingsPageTitle(tab: tab, shortcut: settings.hotKey.displayName)
            switch tab {
            case .general:
                providerSection
                if settings.apiPreset == nil { claudeSection }
                Section("Shortcut") {
                    GlowChoice(title: "Open Chef Driver", selection: $settings.hotKey, options: HotKeyPreset.allCases.map { ($0, $0.displayName) })
                }
                customInstructionsSection
            case .look:
                SettingsLookTab()
            case .behavior:
                behaviorSection
                longerTasksSection
                SettingsMemorySection()
            case .routines:
                SettingsRoutinesTab(open: opensRoutines ? Set(RoutineStore.shared.routines.map(\.id)) : [])
            case .agents:
                SettingsAgentsTab()
            case .voice:
                voiceSection
            case .connections:
                SettingsConnectionsTab()
            case .permissions:
                permissionsSection
            }
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 28)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
            .id(tab)
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
        }
        .scrollIndicators(.never)
        .onAppear(perform: resetProviderState)
        .task { await settings.refreshClaudeModels() }
        .onChange(of: settings.providerID) { _, _ in resetProviderState() }
    }

    /// Provider picker (Claude Code first, then every API preset) and the chosen provider's setup.
    private var providerSection: some View {
        Section {
            GlowMenu(title: "Provider", selection: Binding(get: { settings.providerID }, set: { settings.selectProvider($0) }),
                     options: [(AppSettings.claudeProviderID, "Claude Code (subscription)")] + ModelPreset.all.map { ($0.id, $0.title) })
            if let preset = settings.apiPreset {
                UIProviderSetup(preset: preset, settings: settings, keys: keys, state: providerState)
            } else {
                GlowMenu(title: "Model", selection: $settings.model, options: claudeChoices.map { ($0.id, $0.menuTitle) })
                LabeledContent("Custom model") {
                    HStack(spacing: 8) {
                        TextField("Custom model", text: $customModel, prompt: Text("Type any Claude model name"))
                            .labelsHidden().multilineTextAlignment(.leading).textFieldStyle(GlowFieldStyle()).onSubmit(useCustomModel)
                        Button("Use", action: useCustomModel).disabled(customModelName.isEmpty)
                    }
                }
                GlowChoice(title: "Effort", selection: $settings.effort, options: efforts.map { ($0, $0.capitalized) })
            }
        } header: {
            Text("AI provider")
        } footer: {
            Text(settings.apiPreset.map { settings.privacyNote(for: $0) }
                 ?? "Uses the Claude Code CLI with your Claude subscription. What Chef Driver sees on screen is sent to Anthropic; password fields never are.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func resetProviderState() {
        if let preset = settings.apiPreset, providerState.presetID != preset.id {
            providerState.reset(for: preset, settings: settings)
        }
    }

    private var behaviorSection: some View {
        Section("While it works") {
            GlowChoice(title: "Mouse speed", selection: $settings.mouseSpeed, options: MouseSpeed.allCases.map { ($0, $0.displayName) })
            GlowChoice(title: "Screenshots", selection: $settings.screenshotPolicy, options: [(.auto, "Auto"), (.always, "Always"), (.never, "Never")])
            GlowChoice(title: "Screenshot width", selection: $settings.screenshotWidth, options: screenshotWidths.map { ($0, "\($0) px") })
            LabeledContent("Max steps per task") {
                Stepper("\(settings.maxStepsPerTask)", value: $settings.maxStepsPerTask, in: 5...200, step: 5).monospacedDigit()
            }
            SettingsToggleRow(title: "Pause when I use the mouse or keyboard",
                              detail: "If you touch the mouse or keyboard while an agent works with the real pointer, it stops so you never fight over it.",
                              isOn: $settings.pauseOnUserInput)
            SettingsToggleRow(title: "Run simple requests instantly",
                              detail: "Requests like “open Safari”, “new tab” or “scroll down” run straight away, without asking the AI model first.",
                              isOn: $settings.instantCommands)
            SettingsToggleRow(title: "Take the short way",
                              detail: "Chef works on files and Excel sheets directly, without opening windows, and uses the mouse only for the rest. Deleting a file or replacing what you have in one always asks you first.",
                              isOn: $shortWay)
            SettingsToggleRow(title: "Say what he is doing",
                              detail: "A line in the bar shows the step Chef is at. Without it, the bar only says that he works. He asks before sending, paying or deleting either way.",
                              isOn: $showSteps)
            SettingsToggleRow(title: "Keep drawings after a task",
                              detail: "The circles and arrows an agent draws on screen stay after the task instead of fading away.",
                              isOn: $settings.keepAnnotations)
        }
    }

    private var longerTasksSection: some View {
        Section("Longer tasks") {
            GlowChoice(title: "The plan, and going on after a break", selection: $goesOnAlone, options: [(false, "Ask me first"), (true, "Go on alone")])
            Text("Chef splits a longer task into steps, tells you the plan and remembers where he is. After a lost connection, sleep or a restart he goes on from the same step, and always looks at the screen first. Sending, paying and deleting ask you either way.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsToggleRow(title: "Tell me by voice how far he is",
                              detail: "With “Speak replies” on, he says the plan and each finished step aloud.",
                              isOn: $tellsSteps)
            SettingsToggleRow(title: "Show answers in a panel",
                              detail: "When an answer is easier to see, Chef shows a chart, a table, cards, steps or a drawing next to his words. Every number says where it is from. “Save it” keeps it, otherwise it goes away.",
                              isOn: $visualAnswers)
        }
    }

    @AppStorage(AgentOptions.Key.goesOnAlone, store: AgentOptions.store) private var goesOnAlone = false
    @AppStorage(AgentOptions.Key.tellsSteps, store: AgentOptions.store) private var tellsSteps = true
    @AppStorage(AgentOptions.Key.visualAnswers, store: AgentOptions.store) private var visualAnswers = true
    @AppStorage(AgentOptions.Key.startEarly, store: AgentOptions.store) private var startEarly = true
    @AppStorage(AgentOptions.Key.alwaysListen, store: AgentOptions.store) private var alwaysListen = false
    @AppStorage(AgentOptions.Key.understands, store: AgentOptions.store) private var understands = true
    @AppStorage(AgentOptions.Key.shortWay, store: AgentOptions.store) private var shortWay = true
    @AppStorage(AgentOptions.Key.showSteps, store: AgentOptions.store) private var showSteps = true

    private var voiceSection: some View {
        Section {
            GlowChoice(title: "Listen", selection: $alwaysListen, options: [(false, "When I click"), (true, "Always, for “Hey Chef”")])
            Text(alwaysListen
                 ? "The microphone stays on and waits for his name, on this Mac only. What is said before his name is not kept and goes nowhere. A small microphone on Chef shows it all the time."
                 : "The microphone is off until you click it. Then everything you say is for Chef.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsToggleRow(title: "Let Claude find out what is meant for Chef",
                              detail: "While Chef listens, after his name or while he waits for an answer, the words said around him go to Claude (or the model you chose), which tells him what is for him and what is only talk. Never what is said before his name, and never your voice.\n"
                                + "وهو صاحي وسامعك، الكلام اللي بيتقال حواليه بيروح لـ Claude عشان يفرّق بين اللي ليه واللي بينكم. لو مش عايز كده اقفله: ساعتها جهازك بس اللي بيقرر، وهيغلط أكتر شوية.",
                              isOn: $understands)
            GlowMenu(title: "Language", selection: $settings.voiceLocale, options: languages.map { ($0.id, $0.name) })
            GlowMenu(title: "Accuracy", selection: $settings.voiceAccuracy, options: VoiceAccuracy.allCases.map { ($0, $0.displayName) })
            if settings.voiceAccuracy == .best {
                UIVoiceModelStatusRow(store: voiceModel, languageSupported: settings.voiceModelLanguage != nil)
            }
            LabeledContent("Send after a pause of") {
                HStack(spacing: 10) {
                    Slider(value: $settings.voiceCommitPause, in: 0.4...1.5, step: 0.05)
                        .frame(maxWidth: 200)
                    Text(String(format: "%.2f s", settings.voiceCommitPause))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .trailing)
                }
            }
            SettingsToggleRow(title: "Start while I'm still talking",
                              detail: "Chef begins at your first short breath, and adds the rest of what you say while he already works.",
                              isOn: $startEarly)
            SettingsToggleRow(title: "Speak replies", detail: "Chef reads his answers out loud.", isOn: $settings.speakReplies)
        } header: {
            Text("Listening and answering")
        } footer: {
            Text(voiceFooter)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var voiceFooter: String {
        switch settings.voiceAccuracy {
        case .best:
            return "Your words appear live from Apple's speech recognition; when you pause, Cohere Transcribe "
                + "rewrites them on your Mac. Audio never leaves your Mac. The model is a one-time download of "
                + "\(VoiceModelStore.approximateDownloadSize)."
        case .appleOnly:
            return "Apple's on-device speech recognition only. No model download."
        }
    }

    private var customInstructionsSection: some View {
        Section {
            TextEditor(text: $settings.customInstructions)
                .font(.system(size: 13))
                .frame(minHeight: 90)
                .scrollContentBackground(.hidden)
                .overlay(alignment: .topLeading) {
                    if settings.customInstructions.isEmpty {
                        Text("e.g. Prefer keyboard shortcuts. My browser is Safari.")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
        } header: {
            Text("Custom instructions")
        } footer: {
            Text("Added to every task.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var claudeSection: some View {
        Section("Claude Code CLI") {
            UIClaudeStatusRows(claude: claude)
            LabeledContent("Location") {
                TextField("CLI path", text: $settings.claudePath, prompt: Text("Found by itself"))
                    .labelsHidden()
                    .font(.system(size: 12, design: .monospaced))
                    .frame(maxWidth: 300)
                    .onSubmit { claude.recheck() }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Chef Driver uses the Claude Code you already use in Terminal, with your subscription. If it isn't signed in, run claude in Terminal once and sign in.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                UICommandSnippet(command: "claude")
            }
        }
    }

    private var permissionsSection: some View {
        Section("On this Mac") {
            ForEach(PermissionKind.allCases) { kind in
                UIPermissionRow(
                    title: kind.displayName,
                    detail: kind.purpose,
                    state: permissions.state(kind),
                    isRequesting: permissions.requesting.contains(kind),
                    onGrant: { permissions.request(kind) },
                    onOpenSettings: { permissions.openSystemSettings(kind) })
            }
        }
    }

    private var permissionsReady: Bool { PermissionKind.allCases.filter(\.isRequired).allSatisfy { permissions.state($0) == .granted } }

    /// One word: a space or a slash would name something else.
    private var customModelName: String {
        let name = customModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.contains(where: { $0.isWhitespace || $0 == "/" }) || name.hasPrefix("-") ? "" : name
    }

    private func useCustomModel() {
        guard !customModelName.isEmpty else { return }
        settings.model = customModelName
        customModel = ""
    }

    private var claudeChoices: [ModelChoice] {
        ModelChoice.claude(including: settings.model)
    }

    private var efforts: [String] {
        Self.efforts.contains(settings.effort) ? Self.efforts : Self.efforts + [settings.effort]
    }

    private var screenshotWidths: [Int] {
        Self.screenshotWidths.contains(settings.screenshotWidth) ? Self.screenshotWidths : Self.screenshotWidths + [settings.screenshotWidth]
    }

    private var languages: [(id: String, name: String)] {
        Self.languages.contains { $0.id == settings.voiceLocale }
            ? Self.languages
            : Self.languages + [(settings.voiceLocale, Locale.current.localizedString(forIdentifier: settings.voiceLocale) ?? settings.voiceLocale)]
    }
}

/// State of the on-device voice model: download progress, preparing, ready, or an error with Retry.
struct UIVoiceModelStatusRow: View {
    @ObservedObject var store: VoiceModelStore
    /// Whether the model covers the speech language (otherwise Apple's text is used).
    let languageSupported: Bool

    var body: some View {
        LabeledContent("Voice model") {
            HStack(spacing: 8) {
                if store.state.isBusy {
                    ProgressView().controlSize(.small)
                }
                Text(languageSupported ? store.state.statusText : "Not used for this language")
                    .foregroundStyle(store.state == .ready ? .primary : .secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                if languageSupported { action }
            }
        }
    }

    @ViewBuilder
    private var action: some View {
        switch store.state {
        case .failed:
            Button("Retry") { store.retry() }
        case .notDownloaded:
            Button("Download") { store.prepare() }
        case .notLoaded:
            Button("Load now") { store.prepare() }
        case .downloading, .preparing, .ready:
            EmptyView()
        }
    }
}

/// Path, version and sign-in state of the local Claude Code CLI, with a Re-check button.
struct UIClaudeStatusRows: View {
    @ObservedObject var claude: UIClaudeStatusModel

    var body: some View {
        LabeledContent("Status") {
            HStack(spacing: 8) {
                if claude.isChecking {
                    ProgressView().controlSize(.small)
                }
                Text(summary).foregroundStyle(claude.isReady ? .primary : .secondary)
                Button("Re-check") { claude.recheck() }
                    .disabled(claude.isChecking)
            }
        }
        if let status = claude.status {
            LabeledContent("Path") {
                Text(status.cliPath ?? "Not found")
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let version = status.version {
                LabeledContent("Version", value: version)
            }
            if let detail = status.detail, !detail.isEmpty, !claude.isReady {
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var summary: String {
        guard let status = claude.status else { return claude.isChecking ? "Checking…" : "Not checked" }
        guard status.isInstalled else { return "Not installed" }
        guard status.loggedIn else { return "Not signed in" }
        if let method = status.authMethod, !method.isEmpty, method != "none" {
            return "Signed in (\(method))"
        }
        return "Signed in"
    }
}
