import AppKit
import SwiftUI
import ChefCore

/// First-run window: Chef introduces himself and asks for one thing at a time: a brain (the AI model), eyes and hands
/// (the two permissions), and, if the user likes, ears. What is there already is skipped.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    /// Called after the user presses Start or Continue anyway (the window is already closed).
    var onFinish: (() -> Void)?

    private let settings: AppSettings
    private let window: UIEditableWindow
    private let permissionMonitor: UIPermissionMonitor
    private let claudeStatus: UIClaudeStatusModel
    private let place: Place<SetupStep>

    /// `step`: opens on that page (tests).
    init(settings: AppSettings, claudeStatus: @escaping () async -> ClaudeStatus,
         permissions: PermissionsProviding, step: Int? = nil) {
        self.settings = settings
        place = Place(step.flatMap(SetupStep.init(rawValue:)) ?? .hello)
        permissionMonitor = UIPermissionMonitor(permissions: permissions)
        self.claudeStatus = UIClaudeStatusModel(fetch: claudeStatus)
        window = UIEditableWindow(
            contentRect: NSRect(x: 0, y: 0, width: SetupView.size.width, height: SetupView.size.height),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true)
        super.init()

        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.delegate = self
        nameWindow()
        NotificationCenter.default.addObserver(self, selector: #selector(nameWindow), name: CalmLook.languageChanged, object: nil)
        window.appearance = NSAppearance(named: .darkAqua)
        for button in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { window.standardWindowButton(button)?.isHidden = true }
        let host = NSHostingView(rootView: Dressed(isDarkInClassic: true) { SetupView(
            settings: settings,
            keys: APIKeyStore.shared,
            permissions: permissionMonitor,
            claude: self.claudeStatus,
            onFinish: { [weak self] in self?.finish() },
            place: place,
            provider: UIProviderSetupState()) })
        host.sizingOptions = []
        window.contentView = host
    }

    func show() {
        nameWindow()
        NSApp.activate()
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
        permissionMonitor.setActive(true)
        if !claudeStatus.isChecking { claudeStatus.recheck() }
    }

    /// Debug (`--panel-snapshot`): renders the window's content to a PNG.
    func debugSnapshot(to url: URL) -> String {
        window.uiDebugSnapshot(to: url)
    }

    /// For pictures: laid out and drawn, but nobody sees it.
    func debugShowUnseen() { window.uiShowUnseen(); claudeStatus.recheck() }
    @objc private func nameWindow() { window.title = L("Welcome to Chef Driver", "أهلًا بيك في شيف درايفر") }

    func close() { window.close() }

    private func finish() {
        settings.hasCompletedOnboarding = true
        window.close()
        onFinish?()
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        permissionMonitor.setActive(false)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        permissionMonitor.setActive(window.isVisible && window.occlusionState.contains(.visible))
    }

    /// Coming back from Terminal (after `claude auth login`) re-checks automatically.
    func windowDidBecomeKey(_ notification: Notification) {
        if !claudeStatus.isReady && !claudeStatus.isChecking { claudeStatus.recheck() }
    }
}

// MARK: - Steps

enum SetupStep: Int, CaseIterable {
    case hello, look, brain, eyes, hands, voice, ready

    var title: String {
        switch self {
        case .hello: return L("Hi, I'm Chef.", "أهلًا، أنا شيف.")
        case .look: return L("Pick my look.", "اختار شكلي.")
        case .brain: return L("Pick my brain.", "اختار عقلي.")
        case .eyes: return L("Let me see.", "خلّيني أشوف.")
        case .hands: return L("Lend me a hand.", "إديني إيد.")
        case .voice: return L("Rather talk?", "تحب نتكلم؟")
        case .ready: return L("We're ready.", "جاهزين.")
        }
    }

    var text: String {
        switch self {
        case .hello: return L("Tell me what you want done on your Mac. I click, type and point things out while you watch, and I ask before anything risky.", "قول لي عايز إيه يتعمل على جهازك. أنا بدوس وبكتب وبشاور وإنت بتتفرج، وبسألك قبل أي حاجة خطرة.")
        case .look: return L("Playful, or calm and out of the way. I work the same in both, and you can switch at any time in Settings.", "مرح، أو هادي وبعيد عن شغلك. بشتغل بنفس الطريقة في الاتنين، وتقدر تغيّر في أي وقت من الإعدادات.")
        case .brain: return L("The AI model that reads your screen and decides the next step. You can change it whenever you like.", "موديل الذكاء الاصطناعي اللي بيقرا شاشتك ويقرر الخطوة الجاية. تقدر تغيّره وقت ما تحب.")
        case .eyes: return L("Screen Recording lets me look at the screen when the text on it isn't enough. Pictures go only to the AI model you picked.", "إذن تسجيل الشاشة بيخليني أبص على الشاشة لما الكلام اللي عليها ما يكفيش. الصور بتروح للموديل اللي اخترته بس.")
        case .hands: return L("Accessibility lets me read buttons and fields, click and type for you. Password fields are always left out.", "إذن تسهيلات الاستخدام بيخليني أقرا الزراير والخانات، وأدوس وأكتب بدالك. خانات كلمة السر دايمًا بره.")
        case .voice: return L("Hold a conversation instead of typing. Your speech is turned into text on this Mac. You can skip this.", "كلّمني بدل ما تكتب. كلامك بيتحول لكتابة على جهازك. وتقدر تعدّي الخطوة دي.")
        case .ready: return L("Press the shortcut anywhere and tell me what you need. Press Esc twice to stop me at any moment.", "دوس على الاختصار من أي مكان وقول لي عايز إيه. ودوس زرار esc مرتين عشان توقفني في أي لحظة.")
        }
    }

    var mood: ChefMood {
        switch self {
        case .hello: return .happy
        case .look: return .proud
        case .brain: return .thinking
        case .eyes: return .asking
        case .hands: return .focused
        case .voice: return .talking
        case .ready: return .proud
        }
    }

    var permissions: [PermissionKind] {
        switch self {
        case .eyes: return [.screenRecording]
        case .hands: return [.accessibility]
        case .voice: return [.microphone, .speechRecognition]
        default: return []
        }
    }
}

// MARK: - View

private struct SetupView: View {
    static let size = CGSize(width: 960, height: 620)

    @ObservedObject var settings: AppSettings
    @ObservedObject var keys: APIKeyStore
    @ObservedObject var permissions: UIPermissionMonitor
    @ObservedObject var claude: UIClaudeStatusModel
    let onFinish: () -> Void
    @ObservedObject var place: Place<SetupStep>
    private var step: SetupStep { place.page }
    @State private var isForward = true
    /// Something was just allowed: Chef is happy about it for a moment, then the next page comes.
    @State private var celebrates = false
    @ObservedObject var provider: UIProviderSetupState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.skin) private var skin

    var body: some View {
        ZStack {
            Backdrop(phase: Double(step.rawValue) / 6).animation(.easeInOut(duration: 1.4), value: step)
            HStack(spacing: 0) {
                stage.frame(width: 400)
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    page
                        .id(step)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .modifier(active: Slide(x: isForward ? far : -far, blurs: !skin.isCalm), identity: Slide(x: 0)),
                            removal: .modifier(active: Slide(x: isForward ? -far : far, blurs: !skin.isCalm), identity: Slide(x: 0))))
                    Spacer(minLength: 0)
                    footer
                }
                .padding(.trailing, 54)
                .padding(.top, 48)
                .padding(.bottom, 32)
            }
            if step == .ready, !reduceMotion, !skin.isCalm { Confetti() }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .toggleStyle(GlowToggleStyle())
        .labeledContentStyle(GlowRowStyle())
        .onAppear(perform: resetProvider)
        .onChange(of: settings.providerID) { _, _ in resetProvider() }
        .onChange(of: isDone(step)) { was, now in
            guard !was, now, !step.permissions.isEmpty else { return }
            celebrate()
        }
    }

    /// How far a page slides.
    private var far: CGFloat { skin.isCalm ? 14 : 70 }

    // MARK: Chef

    private var mood: ChefMood { celebrates ? .proud : isDone(step) && step == .brain ? .happy : step.mood }

    /// He floats over a pool of light and watches the pointer. In the calm look he, or his ring or arrow, stays in his place.
    private var stage: some View {
        ZStack {
            if !skin.isCalm { pool }
            Figure(size: 215, mood: mood)
                .phaseAnimator(reduceMotion || skin.isCalm ? [0.0] : [0.0, 1.0]) { figure, phase in
                    figure.offset(y: skin.isCalm ? 0 : 8 - phase * 16)
                } animation: { _ in .easeInOut(duration: 1.9) }
                .scaleEffect(celebrates ? (skin.isCalm ? 1.05 : 1.12) : 1)
                .rotationEffect(.degrees(celebrates && !skin.isCalm ? -6 : 0))
                .animation(.spring(response: 0.35, dampingFraction: skin.isCalm ? 0.8 : 0.38), value: celebrates)
                .id(skin.isCalm) // floating begins with the first look
                .accessibilityHidden(true)
        }
        .frame(maxHeight: .infinity)
        .padding(.leading, 20)
    }

    private var pool: some View {
        ZStack {
            Ellipse()
                .fill(RadialGradient(colors: [Look.lime.opacity(0.5), Look.lime.opacity(0)], center: .center, startRadius: 0, endRadius: 170))
                .frame(width: 340, height: 96)
                .offset(y: 158)
                .blur(radius: 6)
            Circle()
                .fill(RadialGradient(colors: [Look.lime.opacity(celebrates ? 0.5 : 0.22), .clear], center: .center, startRadius: 10, endRadius: 220))
                .frame(width: 440, height: 440)
                .animation(.easeOut(duration: 0.4), value: celebrates)
        }
    }

    // MARK: Pages

    private var page: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(step.title)
                .font(skin.title(step == .hello || step == .ready ? 58 : 48))
                .tracking(skin.isCalm ? -0.5 : -1.4)
                .foregroundStyle(LinearGradient(colors: [skin.ink(), skin.ink(0.78)], startPoint: .top, endPoint: .bottom))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(step.text)
                .font(.system(size: 16.5, weight: .regular, design: skin.design))
                .foregroundStyle(skin.ink(0.72))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440, alignment: .leading)
            extra.padding(.top, 14)
        }
    }

    @ViewBuilder
    private var extra: some View {
        switch step {
        case .hello:
            HStack(spacing: 10) {
                chip("cursorarrow.click.2", L("Clicks", "بدوس"))
                chip("keyboard", L("Types", "بكتب"))
                chip("scribble.variable", L("Points things out", "بشاور لك"))
            }
        case .look:
            VStack(alignment: .leading, spacing: 18) {
                LookChoice()
                LanguageChoice()
            }
            .frame(width: 460)
        case .brain: brain
        case .eyes, .hands: PermissionScene(name: step == .eyes ? L("Screen & System Audio Recording", "تسجيل الشاشة وصوت النظام") : L("Accessibility", "تسهيلات الاستخدام"), isAllowed: isDone(step))
        case .voice:
            HStack(spacing: 20) {
                Image(systemName: isDone(.voice) ? "checkmark" : "mic.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isDone(.voice) ? AnyShapeStyle(skin.accentWords) : AnyShapeStyle(skin.ink()))
                    .contentTransition(.symbolEffect(.replace))
                Speaking(bars: 34, height: 60)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 18)
            .glass(28)
            .tilts()
        case .ready:
            VStack(alignment: .leading, spacing: 26) {
                Keycaps(shortcut: settings.hotKey.displayName)
                VStack(alignment: .leading, spacing: 9) {
                    Text(L("Try one of these", "جرّب واحدة من دول")).font(.system(size: 12.5, weight: .semibold, design: skin.design)).foregroundStyle(skin.ink(0.5))
                    idea(L("Where do I change my wallpaper? Show me", "أغيّر خلفية الشاشة منين؟ ورّيني"))
                    idea(L("As a team: compare the heights of two towers in a table", "كفريق: قارنوا طول برجين في جدول"))
                }
            }
        }
    }

    private func chip(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 13, weight: .medium, design: skin.design))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glass(16)
    }

    private func idea(_ text: String) -> some View {
        Text(L("“\(text)”", "«\(text)»"))
            .font(.system(size: 13.5, weight: .medium, design: skin.design))
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .glass(15)
    }

    // MARK: The AI model

    private var brain: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                card(isOn: settings.apiPreset == nil, symbol: "sparkles", title: "Claude Code", detail: claudeLine) {
                    settings.selectProvider(AppSettings.claudeProviderID)
                }
                card(isOn: settings.apiPreset != nil, symbol: "key.horizontal.fill", title: settings.apiPreset?.shownTitle ?? L("Another model", "موديل تاني"),
                     detail: settings.apiPreset == nil ? L("Your own key, or a model on this Mac", "بمفتاحك، أو موديل على جهازك") : aiReady ? L("Ready", "جاهز") : L("Needs a few details", "ناقصه كام حاجة")) {
                    if settings.apiPreset == nil, let first = ModelPreset.all.first { settings.selectProvider(first.id) }
                }
            }
            if let preset = settings.apiPreset {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        GlowMenu(title: L("Provider", "مقدّم الخدمة"), selection: Binding(get: { settings.providerID }, set: { settings.selectProvider($0) }),
                                 options: ModelPreset.all.map { ($0.id, $0.shownTitle) })
                        UIProviderSetup(preset: preset, settings: settings, keys: keys, state: provider, compact: true).buttonStyle(CalmOnlyButtonStyle())
                        Text(settings.privacyNote(for: preset))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(18)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: 190)
                .glass(18)
            } else if !claude.isReady, !claude.isChecking {
                HStack(spacing: 12) {
                    Text(claude.status?.isInstalled == false ? L("Install it, then run claude once:", "نزّله، وبعدها شغّل claude مرة:") : L("Run it once in Terminal and sign in:", "شغّله مرة في Terminal وسجّل دخولك:"))
                        .font(.system(size: 13, design: skin.design)).foregroundStyle(skin.ink(0.7))
                    UICommandSnippet(command: claude.status?.isInstalled == false ? "curl -fsSL https://claude.ai/install.sh | bash" : "claude")
                    Button(L("Check again", "راجع تاني")) { claude.recheck() }.buttonStyle(GlowButtonStyle(filled: false))
                }
                .fixedSize()
            }
        }
    }

    private var claudeLine: String {
        guard let status = claude.status else { return claude.isChecking ? L("Looking for it…", "بدوّر عليه…") : L("Uses your subscription", "بيشتغل باشتراكك") }
        if !status.isInstalled { return L("Not installed yet", "لسه مش متنزّل") }
        return status.loggedIn ? L("Found, signed in and ready", "موجود ومسجل دخول وجاهز") : L("Found, not signed in", "موجود، بس مش مسجل دخول")
    }

    private func card(isOn: Bool, symbol: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { action() } } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(isOn ? skin.accentWords : skin.ink(0.6))
                    Spacer()
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17))
                        .foregroundStyle(isOn ? skin.colour : skin.ink(0.25))
                        .contentTransition(.symbolEffect(.replace))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .semibold, design: skin.design)).lineLimit(1)
                    Text(detail).font(.system(size: 12, design: skin.design)).foregroundStyle(skin.ink(0.6)).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(18)
            .frame(width: 222, alignment: .leading)
            .glass(20, glow: isOn ? Look.lime : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tilts(6)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Moving on

    private var footer: some View {
        HStack(spacing: 14) {
            HStack(spacing: 7) {
                ForEach(SetupStep.allCases, id: \.self) { item in
                    Button { go(to: item) } label: {
                        Capsule()
                            .fill(item == step ? skin.accent()
                                  : AnyShapeStyle(item.rawValue < step.rawValue ? skin.ink(0.5) : skin.calm?.track ?? .white.opacity(0.17)))
                            .frame(width: item == step ? 34 : 9, height: 9)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Step \(item.rawValue + 1) of \(SetupStep.allCases.count): \(item.title)", "خطوة \(item.rawValue + 1) من \(SetupStep.allCases.count): \(item.title)"))
                }
            }
            Spacer()
            if let skip = skipTitle {
                Button(skip) { next() }
                    .buttonStyle(.plain)
                    .font(.system(size: 13.5, weight: .medium, design: skin.design))
                    .foregroundStyle(skin.ink(0.55))
            }
            Button(action: primary) {
                HStack(spacing: 8) {
                    if isBusy { ProgressView().controlSize(.small) }
                    Text(primaryTitle).contentTransition(.opacity)
                }
            }
            .buttonStyle(GlowButtonStyle(large: true))
            .keyboardShortcut(.defaultAction)
            .disabled(isBusy || (step == .brain && !aiReady))
        }
        .frame(height: 50)
    }

    private var isBusy: Bool { step.permissions.contains { permissions.requesting.contains($0) } || (step == .brain && settings.apiPreset == nil && claude.isChecking) }

    private var primaryTitle: String {
        switch step {
        case .hello: return L("Let's go", "يلا بينا")
        case .look, .brain: return L("Continue", "كمّل")
        case .eyes, .hands, .voice: return isDone(step) ? L("Continue", "كمّل") : step.permissions.contains { permissions.state($0) == .denied } ? L("Open System Settings", "افتح إعدادات الجهاز") : L("Allow", "اسمح")
        case .ready: return L("Start", "ابدأ")
        }
    }

    private var skipTitle: String? {
        switch step {
        case .brain where !aiReady, .eyes where !isDone(.eyes), .hands where !isDone(.hands): return L("Later", "بعدين")
        case .voice where !isDone(.voice): return L("Skip", "عدّيها")
        default: return nil
        }
    }

    private func primary() {
        switch step {
        case .hello, .look, .brain: next()
        case .eyes, .hands, .voice:
            if isDone(step) {
                next()
            } else if let denied = step.permissions.first(where: { permissions.state($0) == .denied }) {
                permissions.request(denied) // asks where macOS still allows it
                permissions.openSystemSettings(denied)
            } else {
                permissions.requestInOrder(step.permissions)
            }
        case .ready: onFinish()
        }
    }

    /// The next page that still has something to do.
    private func next() {
        var target = step.rawValue + 1
        while let item = SetupStep(rawValue: target), !item.permissions.isEmpty, isDone(item) { target += 1 }
        go(to: SetupStep(rawValue: target) ?? .ready)
    }

    private func go(to target: SetupStep) {
        guard target != step else { return }
        isForward = target.rawValue > step.rawValue
        celebrates = false
        withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { place.page = target }
    }

    private func celebrate() {
        let from = step
        celebrates = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            celebrates = false
            if step == from { next() }
        }
    }

    private var aiReady: Bool { settings.apiPreset != nil ? settings.apiSetupProblem(keys: keys) == nil : claude.isReady }

    private func isDone(_ step: SetupStep) -> Bool {
        step == .brain ? aiReady : !step.permissions.isEmpty && step.permissions.allSatisfy { permissions.state($0) == .granted }
    }

    private func resetProvider() {
        if let preset = settings.apiPreset, provider.presetID != preset.id { provider.reset(for: preset, settings: settings) }
    }
}

/// Pages slide in and sharpen, and blur away.
private struct Slide: ViewModifier {
    let x: CGFloat
    var blurs = true
    func body(content: Content) -> some View {
        content.offset(x: x).blur(radius: blurs ? abs(x) / 9 : 0).opacity(x == 0 ? 1 : 0)
    }
}

/// What to press in System Settings, acted out: the pointer comes and turns Chef Driver on, until it really is.
private struct PermissionScene: View {
    let name: String
    let isAllowed: Bool
    @State private var isOn = false
    @State private var pointer = CGSize(width: 40, height: 74)
    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.75)).frame(width: 9, height: 9) }
                Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(skin.ink(0.65)).padding(.leading, 6)
            }
            .padding(14)
            Rectangle().fill(skin.line(0.08)).frame(height: 1)
            row(L("Another app", "برنامج تاني"), dim: true) { Image(systemName: "app.fill").font(.system(size: 24)).foregroundStyle(skin.ink(0.3)) } toggle: { GlowSwitch(isOn: false) }
            Rectangle().fill(skin.line(0.06)).frame(height: 1).padding(.leading, 58)
            row(L("Chef Driver", "شيف درايفر"), dim: false) { SettingsFace(size: 28) } toggle: {
                GlowSwitch(isOn: isOn || isAllowed, pressed: pressed)
                    .overlay {
                        if !isAllowed {
                            Image(systemName: "cursorarrow").font(.system(size: 21, weight: .medium))
                                .foregroundStyle(.white).shadow(color: .black, radius: 2)
                                .scaleEffect(pressed ? 0.82 : 1)
                                .offset(pointer)
                        }
                    }
            }
            .background(skin.colour.opacity(isAllowed ? 0.16 : 0.06))
        }
        .frame(width: 440)
        .clipShape(RoundedRectangle(cornerRadius: skin.radius(20), style: .continuous))
        .glass(20, glow: isAllowed ? Look.lime : nil)
        .tilts()
        .task(id: isAllowed) {
            guard !isAllowed, !reduceMotion else { return }
            while !Task.isCancelled {
                withAnimation(.easeInOut(duration: 0.85)) { pointer = CGSize(width: 14, height: 11) }
                try? await Task.sleep(for: .seconds(1.05))
                withAnimation(.easeOut(duration: 0.12)) { pressed = true }
                try? await Task.sleep(for: .seconds(0.16))
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { pressed = false; isOn = true }
                try? await Task.sleep(for: .seconds(1.7))
                withAnimation(.easeInOut(duration: 0.6)) { pointer = CGSize(width: 40, height: 74); isOn = false }
                try? await Task.sleep(for: .seconds(1.1))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isAllowed ? L("\(name) is on for Chef Driver", "\(name) شغال لشيف درايفر") : L("In System Settings, turn on Chef Driver under \(name)", "في إعدادات الجهاز، شغّل شيف درايفر تحت \(name)"))
    }

    private func row(_ title: String, dim: Bool, @ViewBuilder icon: () -> some View, @ViewBuilder toggle: () -> some View) -> some View {
        HStack(spacing: 14) {
            icon().frame(width: 30, height: 30)
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(skin.ink(dim ? 0.35 : 1))
            Spacer()
            toggle().opacity(dim ? 0.4 : 1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
