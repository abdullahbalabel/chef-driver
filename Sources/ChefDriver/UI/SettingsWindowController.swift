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
    private let place: Place<SettingsTab>

    /// `autosavesFrame: false` (debug snapshots) leaves the user's saved window frame alone.
    init(settings: AppSettings, claudeStatus: @escaping () async -> ClaudeStatus, permissions: PermissionsProviding,
         autosavesFrame: Bool = true, tab: SettingsTab? = nil) {
        self.autosavesFrame = autosavesFrame
        place = Place(tab ?? .general)
        permissionMonitor = UIPermissionMonitor(permissions: permissions)
        self.claudeStatus = UIClaudeStatusModel(fetch: claudeStatus)
        window = UIEditableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true)
        super.init()

        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 860, height: 560)
        if autosavesFrame { window.setFrameAutosaveName("ChefDriverSettingsWindowV3") }
        let host = NSHostingView(rootView: Dressed { SettingsView(
            settings: settings, permissions: permissionMonitor, claude: self.claudeStatus, providerState: UIProviderSetupState(),
            onDone: { [weak window] in window?.close() }, place: place) })
        // Only enforce the minimum size; the user may resize the window freely.
        host.sizingOptions = [.minSize]
        window.contentView = host
        window.delegate = self
        nameWindow()
        NotificationCenter.default.addObserver(self, selector: #selector(nameWindow), name: CalmLook.languageChanged, object: nil)
    }

    /// Shows the window and activates Chef Driver (it is a normal window).
    func show() {
        if !hasBeenShown {
            hasBeenShown = true
            if !autosavesFrame || !window.setFrameUsingName("ChefDriverSettingsWindowV3") { window.center() }
        }
        nameWindow()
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

    @objc private func nameWindow() { window.title = L("Chef Driver Settings", "إعدادات شيف درايفر") }

    func close() { window.close() }

    /// For pictures: laid out and drawn, but nobody sees it.
    func debugShowUnseen() { window.uiShowUnseen(); claudeStatus.recheck() }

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
    private let hands = HandModel.shared
    /// Kept outside, like the page: a key that was only typed stays when the language changes.
    @ObservedObject var providerState: UIProviderSetupState
    /// Closes the window (Done button, Esc).
    var onDone: () -> Void = {}
    @ObservedObject var place: Place<SettingsTab>
    private var tab: SettingsTab { place.page }
    /// For pictures: every routine is open.
    var opensRoutines = CommandLine.arguments.contains("--panel-snapshot")
    @State private var customModel = ""

    private static let screenshotWidths = [1024, 1280, 1568]
    private static var languages: [(id: String, name: String)] { [
        ("", L("System", "لغة الجهاز")), ("en-US", L("English (US)", "إنجليزي (أمريكا)")), ("en-GB", L("English (UK)", "إنجليزي (بريطانيا)")), ("es-ES", L("Spanish", "إسباني")),
        ("fr-FR", L("French", "فرنساوي")), ("de-DE", L("German", "ألماني")), ("it-IT", L("Italian", "إيطالي")), ("pt-BR", L("Portuguese (Brazil)", "برتغالي (البرازيل)")),
        ("ja-JP", L("Japanese", "ياباني")), ("ko-KR", L("Korean", "كوري")), ("zh-CN", L("Chinese (Simplified)", "صيني مبسط")), ("hi-IN", L("Hindi", "هندي")),
    ] }

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(tab: $place.page, mood: tab == .permissions && permissionsReady ? .proud : tab.mood, onDone: onDone)
            form
        }
        .background { Backdrop(phase: Double(SettingsTab.allCases.firstIndex(of: tab) ?? 0) / 8, strength: 0.85) }
        .animation(.easeInOut(duration: 1.1), value: tab)
        .toggleStyle(GlowToggleStyle())
        .labeledContentStyle(GlowRowStyle())
        .textFieldStyle(GlowFieldStyle())
        .buttonStyle(GlowButtonStyle(filled: false))
        .frame(minWidth: 860, minHeight: 560)
        .onReceive(hands.$wantsPage) { wants in if wants { place.page = .hands; DispatchQueue.main.async { hands.wantsPage = false } } }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
            SettingsPageTitle(tab: tab, shortcut: settings.hotKey.displayName)
            switch tab {
            case .general:
                providerSection
                if settings.apiPreset == nil { claudeSection }
                Section(L("Shortcut", "الاختصار")) {
                    GlowChoice(title: L("Open Chef Driver", "افتح شيف درايفر"), selection: $settings.hotKey, options: HotKeyPreset.allCases.map { ($0, $0.displayName) })
                }
                customInstructionsSection
            case .look:
                SettingsLookTab()
            case .behavior:
                behaviorSection
                longerTasksSection
                SettingsCardSection()
                SettingsMemorySection()
            case .hands:
                HandPage()
            case .routines:
                SettingsRoutinesTab(open: opensRoutines ? Set(RoutineStore.shared.routines.map(\.id)) : [])
            case .agents:
                SettingsAgentsTab()
            case .voice:
                LiveVoiceCard(settings: settings)
                SpokenAnswersCard(settings: settings)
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
            GlowMenu(title: L("Provider", "مقدّم الخدمة"), selection: Binding(get: { settings.providerID }, set: { settings.selectProvider($0) }),
                     options: [(AppSettings.claudeProviderID, L("Claude Code (subscription)", "Claude Code (بالاشتراك)"))] + ModelPreset.all.map { ($0.id, $0.shownTitle) })
            if let preset = settings.apiPreset {
                UIProviderSetup(preset: preset, settings: settings, keys: keys, state: providerState)
            } else {
                GlowMenu(title: L("Model", "الموديل"), selection: $settings.model, options: claudeChoices.map { ($0.id, $0.menuTitle) })
                LabeledContent(L("Custom model", "موديل تاني")) {
                    HStack(spacing: 8) {
                        TextField(L("Custom model", "موديل تاني"), text: $customModel, prompt: Text(L("Type any Claude model name", "اكتب اسم أي موديل من Claude")))
                            .labelsHidden().multilineTextAlignment(.leading).textFieldStyle(GlowFieldStyle()).onSubmit(useCustomModel)
                        Button(L("Use", "استخدمه"), action: useCustomModel).disabled(customModelName.isEmpty)
                    }
                }
                GlowChoice(title: L("Thinking", "التفكير"), selection: $settings.effort, options: efforts.map { ($0, AppSettings.effortName($0)) })
            }
        } header: {
            Text(L("AI provider", "الذكاء الاصطناعي"))
        } footer: {
            Text(settings.apiPreset.map { settings.privacyNote(for: $0) }
                 ?? L("Uses the Claude Code CLI with your Claude subscription. What Chef Driver sees on screen is sent to Anthropic; password fields never are.", "بيشتغل ببرنامج Claude Code وباشتراكك في Claude. اللي شيف درايفر بيشوفه على الشاشة بيتبعت لشركة Anthropic، وخانات كلمة السر عمرها ما بتتبعت."))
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
        Section(L("While it works", "وهو شغال")) {
            GlowChoice(title: L("Mouse speed", "سرعة الماوس"), selection: $settings.mouseSpeed, options: MouseSpeed.allCases.map { ($0, $0.displayName) })
            GlowChoice(title: L("Screenshots", "صور الشاشة"), selection: $settings.screenshotPolicy, options: [(.auto, L("Auto", "لوحده")), (.always, L("Always", "دايمًا")), (.never, L("Never", "أبدًا"))])
            GlowChoice(title: L("Screenshot width", "عرض صورة الشاشة"), selection: $settings.screenshotWidth, options: screenshotWidths.map { ($0, L("\($0) px", "\($0) بكسل")) })
            LabeledContent(L("Max steps per task", "أقصى خطوات للمهمة")) {
                Stepper("\(settings.maxStepsPerTask)", value: $settings.maxStepsPerTask, in: 5...200, step: 5).monospacedDigit()
            }
            SettingsToggleRow(title: L("Pause when I use the mouse or keyboard", "استنى لما أستخدم الماوس أو الكيبورد"),
                              detail: L("Whenever you touch the mouse or keyboard while Chef or his team works, everybody stands still, and goes on a moment after you let go. Turn it off to go on in another app while he works in the background.", "أول ما تلمس الماوس أو الكيبورد وشيف أو فريقه شغالين، الكل بيقف، وبيكمّلوا بعد ما تسيبه بلحظة. اقفله لو عايز تشتغل في برنامج تاني وهو شغال في الخلفية."),
                              isOn: $settings.pauseOnUserInput)
            SettingsToggleRow(title: L("Run simple requests instantly", "نفّذ الطلبات البسيطة على طول"),
                              detail: L("Requests like “open Safari”, “new tab” or “scroll down” run straight away, without asking the AI model first.", "طلبات زي «افتح المتصفح» أو «صفحة جديدة» أو «انزل تحت» بتتنفذ فورًا، من غير ما يسأل الموديل الأول."),
                              isOn: $settings.instantCommands)
            SettingsToggleRow(title: L("Take the short way", "خد الطريق القصير"),
                              detail: L("Chef works on files and Excel sheets directly, without opening windows, and uses the mouse only for the rest. Deleting a file or replacing what you have in one always asks you first.", "شيف بيشتغل على الملفات وجداول الإكسيل مباشرة من غير ما يفتح شبابيك، وبيستخدم الماوس للباقي بس. حذف ملف أو استبدال اللي جواه بيسألك عليه الأول دايمًا."),
                              isOn: $shortWay)
            SettingsToggleRow(title: L("Say what he is doing", "قول بيعمل إيه"),
                              detail: L("A line in the bar shows the step Chef is at. Without it, the bar only says that he works. He asks before sending, paying or deleting either way.", "سطر في الشريط بيوريك الخطوة اللي شيف فيها. من غيره الشريط بيقول إنه شغال بس. وفي الحالتين بيسألك قبل ما يبعت أو يدفع أو يحذف."),
                              isOn: $showSteps)
        }
    }

    private var longerTasksSection: some View {
        Section(L("Longer tasks", "المهام الطويلة")) {
            GlowChoice(title: L("The plan, and going on after a break", "الخطة، والتكملة بعد ما يقف"), selection: $goesOnAlone, options: [(false, L("Ask me first", "اسألني الأول")), (true, L("Go on alone", "كمّل لوحدك"))])
            Text(L("Chef splits a longer task into steps, tells you the plan and remembers where he is. After a lost connection, sleep or a restart he goes on from the same step, and always looks at the screen first. Sending, paying and deleting ask you either way.", "شيف بيقسم المهمة الطويلة خطوات، ويقول لك الخطة، ويفتكر هو فين. لو النت قطع أو الجهاز نام أو اتقفل، بيكمّل من نفس الخطوة، وبيبص على الشاشة الأول دايمًا. الإرسال والدفع والحذف بيسألك عليهم في كل الأحوال."))
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @AppStorage(AgentOptions.Key.goesOnAlone, store: AgentOptions.store) private var goesOnAlone = false
    @AppStorage(AgentOptions.Key.startEarly, store: AgentOptions.store) private var startEarly = true
    @AppStorage(AgentOptions.Key.alwaysListen, store: AgentOptions.store) private var alwaysListen = false
    @AppStorage(AgentOptions.Key.understands, store: AgentOptions.store) private var understands = true
    @AppStorage(AgentOptions.Key.shortWay, store: AgentOptions.store) private var shortWay = true
    @AppStorage(AgentOptions.Key.showSteps, store: AgentOptions.store) private var showSteps = true

    private var voiceSection: some View {
        Section {
            GlowChoice(title: L("Listen", "السمع"), selection: $alwaysListen, options: [(false, L("When I click", "لما أدوس")), (true, L("Always, for “Hey Chef”", "دايمًا، لما أقول «يا شيف»"))])
            Text(alwaysListen
                 ? L("The microphone stays on and waits for his name, on this Mac only. What is said before his name is not kept and goes nowhere. A small microphone on Chef shows it all the time.", "الميكروفون بيفضل شغال ومستني اسمه، على الجهاز ده بس. الكلام اللي قبل اسمه ما بيتحفظش وما بيروحش في حتة. ميكروفون صغير على شيف بيبيّن كده طول الوقت.")
                 : L("The microphone is off until you click it. Then everything you say is for Chef.", "الميكروفون مقفول لحد ما تدوس عليه. بعدها كل اللي بتقوله لشيف."))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsToggleRow(title: L("Let Claude find out what is meant for Chef", "خلّي Claude يعرف الكلام لشيف ولا لأ"),
                              detail: L("While Chef listens, after his name or while he waits for an answer, the words said around him go to Claude (or the model you chose), which tells him what is for him and what is only talk. Never what is said before his name, and never your voice. Off: only this Mac decides, and is wrong a little more often.",
                                        "وهو صاحي وسامعك، الكلام اللي بيتقال حواليه بيروح لـ Claude (أو الموديل اللي اخترته) عشان يفرّق بين اللي ليه واللي بينكم. الكلام اللي قبل اسمه ما بيروحش، وصوتك ما بيروحش أبدًا. لو قفلته، جهازك بس اللي بيقرر، وهيغلط أكتر شوية."),
                              isOn: $understands)
            GlowMenu(title: L("Language", "لغة الكلام"), selection: $settings.voiceLocale, options: languages.map { ($0.id, $0.name) })
            GlowChoice(title: L("Listens with", "بيسمع بـ"), selection: $settings.voiceAccuracy, options: VoiceAccuracy.allCases.map { ($0, $0.shownName) })
            if settings.voiceAccuracy == .best {
                UIVoiceModelStatusRow(store: voiceModel, languageSupported: settings.voiceModelLanguage != nil)
            }
            LabeledContent(L("Send after a pause of", "ابعت بعد سكوت")) {
                HStack(spacing: 10) {
                    Slider(value: $settings.voiceCommitPause, in: 0.4...1.5, step: 0.05)
                        .frame(maxWidth: 200)
                    Text(String(format: L("%.2f s", "%.2f ث"), settings.voiceCommitPause))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .trailing)
                }
            }
            SettingsToggleRow(title: L("Start while I'm still talking", "ابدأ وأنا لسه بتكلم"),
                              detail: L("Chef begins at your first short breath, and adds the rest of what you say while he already works.", "شيف بيبدأ مع أول نفَس تاخده، وبيزوّد باقي كلامك وهو شغال."),
                              isOn: $startEarly)
        } header: {
            Text(L("Listening", "السمع"))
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
            return L("Your words appear live from Apple's speech recognition; when you pause, a model made for Egyptian Arabic (and English in between) reads them again on your Mac. Until it is downloaded, and for other languages, Apple's words count. The model never sends your voice anywhere. It is one download of \(VoiceModelStore.downloadSize), and takes about 2.7 GB of memory while you talk.",
                     "كلامك بيظهر على طول من سمع الماك نفسه، ولما تسكت بيقراه تاني موديل معمول للمصري (والإنجليزي اللي في وسطه) على جهازك. لحد ما يتنزّل، ومع اللغات التانية، بيتاخد بكلام الماك. الموديل ما بيبعتش صوتك لأي مكان. تنزيله مرة واحدة، \(VoiceModelStore.downloadSize)، وبياخد حوالي 2.7 جيجا من الذاكرة وإنت بتتكلم.")
        case .appleOnly:
            return L("What comes with macOS. No download.", "سمع الماك نفسه، من غير تنزيل.")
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
                        Text(L("e.g. Prefer keyboard shortcuts. My browser is Safari.", "مثلًا: استخدم اختصارات الكيبورد، والمتصفح بتاعي هو اللي نازل مع الجهاز."))
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
        } header: {
            Text(L("Custom instructions", "تعليماتك"))
        } footer: {
            Text(L("Added to every task.", "بتتضاف على كل مهمة."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var claudeSection: some View {
        Section(L("Claude Code CLI", "برنامج Claude Code")) {
            UIClaudeStatusRows(claude: claude)
            LabeledContent(L("Location", "مكان تاني")) {
                TextField(L("CLI path", "مكان البرنامج"), text: $settings.claudePath, prompt: Text(L("Found by itself", "بيلاقيه لوحده")))
                    .labelsHidden()
                    .font(.system(size: 12, design: settings.claudePath.isEmpty ? .default : .monospaced))
                    .frame(maxWidth: 300)
                    .onSubmit { claude.recheck() }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Chef Driver uses the Claude Code you already use in Terminal, with your subscription. If it isn't signed in, run claude in Terminal once and sign in.", "شيف درايفر بيستخدم Claude Code الموجود على جهازك وباشتراكك. لو مش مسجل دخول، شغّل الأمر ده مرة في برنامج الأوامر (Terminal) وسجّل دخولك."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                UICommandSnippet(command: "claude")
            }
        }
    }

    private var permissionsSection: some View {
        Section(L("On this Mac", "على الجهاز ده")) {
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

    private var efforts: [String] { AppSettings.efforts(with: settings.effort) }

    private var screenshotWidths: [Int] {
        Self.screenshotWidths.contains(settings.screenshotWidth) ? Self.screenshotWidths : Self.screenshotWidths + [settings.screenshotWidth]
    }

    private var languages: [(id: String, name: String)] {
        Self.languages.contains { $0.id == settings.voiceLocale }
            ? Self.languages
            : Self.languages + [(settings.voiceLocale, Locale(identifier: L("en", "ar")).localizedString(forIdentifier: settings.voiceLocale) ?? settings.voiceLocale)]
    }
}

/// State of the on-device voice model: download progress, preparing, ready, or an error with Retry.
struct UIVoiceModelStatusRow: View {
    @ObservedObject var store: VoiceModelStore
    /// Whether the model covers the speech language (otherwise Apple's text is used).
    let languageSupported: Bool

    var body: some View {
        LabeledContent(L("Voice model", "موديل الصوت")) {
            HStack(spacing: 8) {
                if store.state.isBusy {
                    ProgressView().controlSize(.small)
                }
                Text(languageSupported ? store.state.shownText : L("Not used for this language", "مش للغة دي"))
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
            if EgyptianEars.isBuiltIn { Button(L("Retry", "جرّب تاني")) { store.retry() } }
        case .notDownloaded:
            Button(L("Download (\(VoiceModelStore.downloadSize))", "نزّله (\(VoiceModelStore.downloadSize))")) { store.download() }
        case .notLoaded:
            Button(L("Load now", "شغّله دلوقتي")) { store.prepare() }
        case .downloading, .preparing, .ready:
            EmptyView()
        }
    }
}

/// Path, version and sign-in state of the local Claude Code CLI, with a Re-check button.
struct UIClaudeStatusRows: View {
    @ObservedObject var claude: UIClaudeStatusModel

    var body: some View {
        LabeledContent(L("Status", "الحالة")) {
            HStack(spacing: 8) {
                if claude.isChecking {
                    ProgressView().controlSize(.small)
                }
                Text(summary).foregroundStyle(claude.isReady ? .primary : .secondary)
                Button(L("Re-check", "راجع تاني")) { claude.recheck() }
                    .disabled(claude.isChecking)
            }
        }
        if let status = claude.status {
            LabeledContent(L("Path", "موجود في")) {
                Text(status.cliPath ?? L("Not found", "مش موجود"))
                    .environment(\.layoutDirection, status.cliPath == nil && CalmLook.isArabic ? .rightToLeft : .leftToRight)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let version = status.version {
                LabeledContent(L("Version", "الإصدار"), value: version)
            }
            if let detail = status.detail, !detail.isEmpty, !claude.isReady {
                Text(shownProblem(detail))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var summary: String {
        guard let status = claude.status else { return claude.isChecking ? L("Checking…", "براجع…") : L("Not checked", "لسه ما اتراجعش") }
        guard status.isInstalled else { return L("Not installed", "مش متنزّل") }
        guard status.loggedIn else { return L("Not signed in", "مش مسجل دخول") }
        if let method = status.authMethod, !method.isEmpty, method != "none" {
            return L("Signed in (\(method))", "مسجل دخول (\(method))")
        }
        return L("Signed in", "مسجل دخول")
    }
}
