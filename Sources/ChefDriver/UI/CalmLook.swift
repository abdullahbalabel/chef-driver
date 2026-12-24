import AppKit
import SwiftUI
import ChefCore

/// The second look, chosen in Setup or Settings: one calm bar on the top edge of the screen, around the camera notch, and
/// agents as a ring, a pointer or Chef himself. The first look stays as it is.
@MainActor
enum CalmLook {
    enum Key {
        static let style = "look"
        static let form = "calmAgentForm"
        static let tone = "calmTone"
        static let seeThrough = "calmSeeThrough"
        static let language = "calmLanguage"
        static let wroteArabic = "calmWroteArabic"
    }
    /// Everything of the app that is open: the windows and the bar are written again.
    static let languageChanged = Notification.Name("ChefInterfaceLanguage")

    /// For pictures (`--panel-snapshot`): used instead of what the user chose. (Set on the main thread only.)
    nonisolated(unsafe) static var preview: [String: String]? { didSet { MainActor.assumeIsolated { LookWatch.shared.objectWillChange.send() } } }

    /// The user chose this, or a picture shows it.
    static func choose(_ key: String, _ value: String) {
        if preview != nil { preview?[key] = value } else { AgentOptions.store.set(value, forKey: key) }
    }
    static var tone: String { choice(Key.tone, "system") }

    private nonisolated static func choice(_ key: String, _ fallback: String) -> String { preview?[key] ?? (preview == nil ? AgentOptions.store.string(forKey: key) : nil) ?? fallback }

    static var isOn: Bool { choice(Key.style, "classic") == "calm" }
    /// "ring", "arrow" or "chef".
    static var form: String { choice(Key.form, "ring") }
    /// How much of what is behind it shows through the bar: "none", "little" or "more".
    static var seeThrough: String { choice(Key.seeThrough, "little") }
    /// Everything that changes how it looks, to notice a change.
    static var signature: String { [choice(Key.style, "classic"), form, tone, seeThrough, choice(Key.language, "auto"), "\(isArabic)"].joined(separator: " ") }

    /// nil follows the Mac.
    static var appearance: NSAppearance? {
        switch tone {
        case "dark": return NSAppearance(named: .darkAqua)
        case "light": return NSAppearance(named: .aqua)
        default: return nil
        }
    }
    static var isDark: Bool { (appearance ?? NSApp.effectiveAppearance).uiIsDark }

    /// The one language of everything the app itself writes: windows, menus, bar. Arabic or English, never both. What the user
    /// or the model says stays in its own.
    nonisolated static var isArabic: Bool {
        switch choice(Key.language, "auto") {
        case "ar": return true
        case "en": return false
        default:
            if AgentOptions.store.object(forKey: Key.wroteArabic) != nil { return AgentOptions.store.bool(forKey: Key.wroteArabic) }
            return Locale.preferredLanguages.first?.hasPrefix("ar") ?? false
        }
    }

    /// Not chosen yet: from now on the language that was shown until now, or the Mac's. It never changes by itself again.
    static func settleLanguage() {
        guard preview == nil, !["ar", "en"].contains(choice(Key.language, "auto")) else { return }
        AgentOptions.store.set(isArabic ? "ar" : "en", forKey: Key.language)
    }
    static func setLanguage(_ language: String) {
        guard isArabic != (language == "ar") else { return }
        choose(Key.language, language)
        NotificationCenter.default.post(name: languageChanged, object: nil)
    }

    /// The language he speaks in: the user's, whatever the interface is set to.
    static var speaksArabic: Bool { preview == nil ? AgentOptions.store.object(forKey: Key.wroteArabic) as? Bool ?? isArabic : isArabic }

    static func wrote(_ text: String) {
        guard preview == nil, text.contains(where: \.isLetter) else { return }
        let before = AgentOptions.store.object(forKey: Key.wroteArabic) as? Bool
        guard let arabic = InArabic.speaks(text, before: before) else { return }
        if AgentOptions.store.object(forKey: Key.wroteArabic) == nil || AgentOptions.store.bool(forKey: Key.wroteArabic) != arabic { AgentOptions.store.set(arabic, forKey: Key.wroteArabic) }
    }

    /// An agent's colour: Chef's own green, or a teammate's, quieter than in the other look.
    nonisolated static func accent(hue: Double, dark: Bool) -> NSColor {
        if hue == AgentSkin.chefHue { return dark ? NSColor(srgbRed: 0.647, green: 0.875, blue: 0.682, alpha: 1) : NSColor(srgbRed: 0.173, green: 0.541, blue: 0.353, alpha: 1) }
        return NSColor(hue: hue / 360, saturation: dark ? 0.36 : 0.68, brightness: dark ? 0.92 : 0.68, alpha: 1)
    }
}

/// One agent of a team, for the bar.
struct CalmTeammate: Equatable, Identifiable {
    var name: String
    var hue: Double
    var job: String
    var doing = ""
    var isOver = false
    var failed = false
    var id: String { name }
}

/// The bar's words in Arabic, by their English: they also come from the engine, which only writes English.
enum CalmWords {
    private static let arabic: [String: String] = [
        "Chef": "شيف", "Say “Hey Chef”": "قول «يا شيف»", "Ask me anything": "اطلب مني أي حاجة", "I'm listening": "سامعك", "Tell me what you need": "قول لي عايز إيه",
        "I stopped to listen": "وقفت أسمعك", "Say “go on”, or change anything": "قول «كمّل»، أو عدّل أي حاجة", "Starting…": "ببدأ", "Thinking…": "بفكّر", "Working…": "شغال",
        "Paused while you use the mouse": "مستني لحد ما تخلّص", "Putting a team together": "بجمّع الفريق", "Getting the team back together": "برجّع الفريق يكمّل", "Continue": "كمّل", "Cancel": "لأ، استنى", "Try Again": "جرّب تاني", "Settings…": "الإعدادات",
        "Done": "خلصت", "Stopped": "وقفت", "is done": "خلّص", "didn't finish": "ما خلّصش", "Couldn't finish": "ما عرفتش أكمّل", "Something needs attention": "فيه حاجة محتاجاك",
        "Or say “yes”": "أو قول «أيوه»", "To approve by voice, say this word:": "عشان توافق بصوتك، قول الكلمة دي:", "That wasn't the word. Click Continue or Cancel.": "مش هي الكلمة. دوس على الزرار بنفسك.",
        "I heard you, but that isn't what I asked for. Say just that, or “yes” or “no”.": "سمعتك، بس مش ده اللي سألتك عنه. قوله لوحده، أو قول أيوه أو لا.",
        "I heard you, but that wasn't the word. Say:": "سمعتك، بس مش هي الكلمة. قول:", "I heard you, but I'm not sure what you mean. Say “start”, or what to change.": "سمعتك، بس مش متأكد قصدك إيه. قول «ابدأ»، أو قول لي أغيّر إيه.", "I heard you, but I'm not sure what you mean. Say yes or no.": "سمعتك، بس مش متأكد قصدك إيه. قول أيوه أو لا.",
        "That wasn't the word. Say:": "مش هي الكلمة. قول:", "Add to the task…": "زوّد على المهمة", "What should I do?": "أعمل لك إيه؟", "Stop": "وقّف", "Stop listening": "بطّل تسمع", "Talk to Chef": "كلّم شيف",
        "The microphone waits for “Hey Chef”": "الميكروفون مستني «يا شيف»", "Work as a team": "اشتغلوا فريق",
        "Start": "ابدأ", "Leave it": "سيبها", "That's right": "تمام", "Say “start”, or change any step": "قول «ابدأ»، أو عدّل أي خطوة", "Say “go on” or “leave it”": "قول «كمّل» أو «سيبها»",
        "Say “yes”, or something else": "قول «أيوه»، أو قول غيرها", "Say it, or write it": "قولها أو اكتبها", "Say “save it as …” and I'll do it again for you": "قول «احفظها باسم …» وأكررها لك",
        "I'll go on by myself in a moment.": "هكمّل لوحدي بعد شوية.", "I'll look at the screen first, so nothing is done twice.": "هبص على الشاشة الأول عشان ما أعملش حاجة مرتين.",
        "Keep": "احتفظ بها", "Open": "افتح", "Best choice": "الأفضل", "Close": "اقفل", "Links": "اللينكات", "Saved in Pictures › Chef": "اتحفظت في الصور، فولدر Chef", "Worked out here": "محسوبة هنا",
        "Read from a picture of the screen, so please check": "مقرية من صورة الشاشة، راجعها", "Source": "المصدر",
        "New Conversation": "محادثة جديدة", "Clear the Card and Drawings": "امسح الكارت والرسم", "Say yes or no.": "قول أيوه أو لا",
        "Open Chef Driver": "افتح شيف", "Stop Task": "وقّف المهمة", "Listen for “Hey Chef”": "اسمع «يا شيف»", "Use My Hand as the Mouse": "إيدي بدل الماوس", "Stop Using My Hand": "وقّف إشارات الإيد", "Setup & Permissions…": "التجهيز والأذونات", "Quit Chef Driver": "اقفل شيف",
    ]
    static func why(_ why: TaskPlace.Interruption, _ isArabic: Bool) -> String {
        switch why {
        case .connection: return isArabic ? "النت قطع." : "The connection was lost."
        case .sleep: return isArabic ? "الجهاز نام." : "The Mac went to sleep."
        case .closed: return isArabic ? "البرنامج اتقفل." : "Chef Driver was closed."
        case .limit: return isArabic ? "الخطوة دي خدت محاولات كتير." : "This step took too many tries."
        case .failed: return isArabic ? "حصلت مشكلة." : "Something went wrong."
        case .stopped, .renewed: return ""
        }
    }
    static func stoppedAt(_ place: TaskPlace, _ isArabic: Bool) -> String {
        let count = place.steps.count, step = min(place.current + 1, count)
        return count < 2 ? (isArabic ? "وقفت في نص المهمة" : "Stopped in the middle") : isArabic ? "وقفت عند خطوة \(step) من \(count)" : "Stopped at step \(step) of \(count)"
    }
    static func planTitle(_ count: Int, _ isArabic: Bool) -> String { isArabic ? "\(count == 2 ? "خطوتين" : count <= 10 ? "\(count) خطوات" : "\(count) خطوة")، وهسألك قبل أي إرسال" : "\(count) steps, and I ask before anything is sent" }
    static func of(_ text: String, _ isArabic: Bool) -> String {
        if isArabic, text.hasPrefix(VoiceAnswerHint.heardStart), text.hasSuffix(VoiceAnswerHint.heardEnd) { return "سمعت «\(text.dropFirst(VoiceAnswerHint.heardStart.count).dropLast(VoiceAnswerHint.heardEnd.count))». الكلمة هي:" }
        return isArabic ? arabic[text] ?? InArabic.of(text) ?? text : text
    }
    /// What he is doing. A step that has no Arabic is shown as work, not in English.
    static func step(_ text: String, _ isArabic: Bool) -> String {
        let told = of(text, isArabic)
        return !isArabic || told != text || InArabic.isArabic(text) || !text.contains(where: \.isLetter) ? told : "شغال على الخطوة دي"
    }
    static func isArabic(_ text: String) -> Bool { InArabic.isArabic(text) }
    static func atWork(_ count: Int, _ isArabic: Bool) -> String { !isArabic ? "\(count) agents at work" : count == 2 ? "وكيلين شغالين" : "\(count) وكلاء شغالين" }
    static func plan(_ count: Int, _ isArabic: Bool) -> String { !isArabic ? "\(count) parts, and I ask before anything is sent" : count == 2 ? "جزئين، وهسألك قبل أي إرسال" : "\(count) أجزاء، وهسألك قبل أي إرسال" }
}

/// What the calm bar shows.
enum CalmMoment: Equatable {
    case rest, type, listen, steer, plan, work, team, ask, done, trouble
    /// The steps he is going to take; one value he needs; a task that was interrupted.
    case told, value, broken

    /// `isLive`: the live voice is on, and says beside or below the notch how it is.
    func width(notch: CGFloat, isLive: Bool = false) -> CGFloat {
        switch self {
        // Only as wide as his sign and the microphone need: the icons of the menu bar begin right beside the notch.
        case .rest: return notch > 0 ? notch + (isLive ? 170 : 84) : 232
        case .type, .listen, .team: return max(410, notch + 170)
        case .value: return max(360, notch + 170)
        case .steer: return max(350, notch + 170)
        case .ask: return max(360, notch + 170)
        default: return max(384, notch + 170)
        }
    }
}

extension CommandPanelModel {
    var calmMoment: CalmMoment {
        switch surface {
        case .confirming: return guess != nil ? .value : asksAboutPlan ? .told : .ask
        case .listening where outcome != nil && liveTranscript == nil: return .done // awake for a follow-up; his answer stays
        case .listening where isBroken && liveTranscript == nil && newestError != nil && !errorDismissed: return .broken
        case .listening, .transcribing: return .listen
        case .steering where isListening && !panelIsKey: return .steer
        case .working, .steering: return !crew.isEmpty ? (isPlanning ? .plan : .team) : showsPlan && hasSteps ? .told : .work
        case .error: return isBroken ? .broken : .trouble
        case .finished: return .done
        case .typing, .conversation: return .type
        case .resting: return .rest
        }
    }
}

struct CalmPalette {
    let bar, ink, soft, line, fill, track, accent, amber: Color

    init(dark: Bool, aroundNotch: Bool = true) {
        func c(_ v: UInt32, _ alpha: Double = 1) -> Color { Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, opacity: alpha) }
        // Around the notch the dark bar is as black as the notch itself.
        bar = dark ? (aroundNotch && Island.hasNotch ? .black : c(0x17191C)) : c(0xFDFDFC)
        ink = dark ? c(0xF1F2F2) : c(0x1A1C1F)
        soft = dark ? c(0xA1A7AD) : c(0x62676E)
        line = dark ? c(0xFFFFFF, 0.12) : c(0x14181C, 0.13)
        fill = dark ? c(0xFFFFFF, 0.08) : c(0x14181C, 0.06)
        track = dark ? c(0xFFFFFF, 0.16) : c(0x14181C, 0.12)
        accent = Color(nsColor: CalmLook.accent(hue: AgentSkin.chefHue, dark: dark))
        amber = dark ? c(0xE8BF83) : c(0xA86F1C)
    }
}

/// The bar's surface: its colour, and as much of what is behind it as the user likes, blurred so that the words stay easy to read.
struct CalmGlass: View {
    let palette: CalmPalette
    let dark: Bool
    let radius: CGFloat
    /// The answer card is round at the top, too.
    var isRoundAbove = false
    @AppStorage(CalmLook.Key.seeThrough, store: AgentOptions.store) private var chosen = "little"
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.commandBarDebugBackdrop) private var isPicture

    /// How much of the bar's own colour lies over the blur.
    private var cover: Double { reduceTransparency || isPicture ? 1 : Self.cover(chosen, dark: dark) }
    static func cover(_ chosen: String, dark: Bool) -> Double {
        switch chosen {
        case "none": return 1
        case "more": return dark ? 0.34 : 0.4
        default: return dark ? 0.58 : 0.62
        }
    }

    var body: some View {
        ZStack {
            if cover < 1 { CalmBlur(dark: dark, radius: radius, isRoundAbove: isRoundAbove).allowsHitTesting(false) }
            palette.bar.opacity(cover)
        }
    }
}

/// What is behind the window, blurred. It has to be cut to the bar's shape itself: a clip around it doesn't reach the blur.
private struct CalmBlur: NSViewRepresentable {
    let dark: Bool
    let radius: CGFloat
    let isRoundAbove: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        (view.material, view.blendingMode, view.state) = (.hudWindow, .behindWindow, .active)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        guard context.coordinator.radius != radius else { return }
        context.coordinator.radius = radius
        view.maskImage = Self.mask(radius, isRoundAbove)
    }

    final class Coordinator { var radius: CGFloat = -1 }
    func makeCoordinator() -> Coordinator { Coordinator() }

    /// The bar is straight at the top, where it meets the edge of the screen, and round below.
    private static func mask(_ radius: CGFloat, _ isRoundAbove: Bool) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            if !isRoundAbove { NSRect(x: 0, y: radius, width: side, height: radius + 1).fill() }
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

struct CalmBarView: View {
    @ObservedObject var model: CommandPanelModel
    let meter: CommandPanelVoiceMeter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ar: Bool { model.isArabic }
    private func t(_ text: String) -> String { CalmWords.of(text, ar) }
    private func step(_ text: String) -> String { CalmWords.step(text, ar) }
    /// At rest around the notch, with nothing to say.
    private var isSlim: Bool { model.notch.width > 0 && model.live == nil }

    var body: some View {
        let palette = CalmPalette(dark: scheme == .dark)
        let moment = model.calmMoment
        // Beside the notch there is no room for words: why an answer is only written stands below it.
        let saysWhy = model.live?.silence != nil && model.notch.width > 0
        let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: moment == .rest ? 16 : 22, bottomTrailingRadius: moment == .rest ? 16 : 22, topTrailingRadius: 0, style: .continuous)
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    content(moment, palette)
                    if let live = model.live, moment != .rest || saysWhy { LiveLine(sign: live, isArabic: ar, ink: palette.ink, soft: palette.soft, on: palette.accent).padding(.top, moment == .rest ? 3 : 9) }
                }
                    .padding(.horizontal, moment == .rest && isSlim ? 9 : 16)
                    .padding(.top, moment == .rest ? 0 : model.notch.height + 10)
                    .padding(.bottom, moment == .rest ? saysWhy ? 10 : 0 : 13)
                    .frame(width: model.width)
                    .id(moment)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .modifier(active: CalmSwap(y: 7), identity: CalmSwap(y: 0)), removal: .modifier(active: CalmSwap(y: -5), identity: CalmSwap(y: 0))))
            }
            .background { CalmGlass(palette: palette, dark: scheme == .dark, radius: moment == .rest ? 16 : 22).contentShape(Rectangle()).onTapGesture { model.onRowClicked() } }
            .clipShape(shape)
            .overlay { shape.strokeBorder(palette.line, lineWidth: 1).allowsHitTesting(false) }
            .background {
                // The shadow lies around the bar, not under it: there it would darken what shows through.
                shape.fill(.black).shadow(color: .black.opacity(0.32), radius: 9, y: 4)
                    .overlay { shape.fill(.black).blendMode(.destinationOut) }
                    .compositingGroup()
                    .allowsHitTesting(false)
            }
        }
        .foregroundStyle(palette.ink)
        .environment(\.layoutDirection, ar ? .rightToLeft : .leftToRight)
        .padding(.horizontal, Island.glowMargin)
        .padding(.bottom, Island.glowMargin)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { model.onContentHeightChange($0) }
        .onChange(of: model.width) { model.onWidthChange() }
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.78), value: moment)
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .contextMenu {
            Button(t("New Conversation")) { model.onNewConversation() }
            Button(t("Clear the Card and Drawings")) { model.onClearScreen() }
            CalmHandItem(isArabic: ar)
            Button(t("Settings…")) { model.onSettings() }
        }
    }

    @ViewBuilder
    private func content(_ moment: CalmMoment, _ p: CalmPalette) -> some View {
        switch moment {
        case .rest: rest(p)
        case .type:
            VStack(spacing: 0) {
                if model.showsHistory { talk(p).padding(.bottom, 10) }
                if let hint = model.setupHint { line(ar ? InArabic.problem(hint) : hint, 12.5, p.soft).padding(.bottom, 8) }
                HStack(spacing: 11) { CalmOrb(colour: p.accent, track: p.track); field; tools(p); mic(p) }.frame(minHeight: 26)
            }
        case .listen, .steer: listen(moment == .steer, p)
        case .plan: plan(p)
        case .work: work(p)
        case .team: team(p)
        case .ask: ask(p)
        case .done: done(p)
        case .trouble: trouble(p)
        case .told: told(p)
        case .value: value(p)
        case .broken: broken(p)
        }
    }

    // MARK: Pieces

    private func line(_ text: String, _ size: CGFloat, _ colour: Color, bold: Bool = false, lines: Int? = nil, copied: Bool = false) -> some View {
        Text(InArabic.sided(ar ? InArabic.named(text) : text, otherwise: ar, whole: !copied)).font(.system(size: size, weight: bold ? .semibold : .regular)).foregroundStyle(colour).lineLimit(lines).lineSpacing(3)
            .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: text)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: lines != 1).allowsHitTesting(false)
    }

    private var field: some View {
        CommandPanelTextField(text: $model.input, placeholder: t(model.phase.isBusy ? "Add to the task…" : "What should I do?"), fontSize: 14.5, rightToLeft: ar, placeholderColor: .secondaryLabelColor,
                              onReturn: { model.onReturn() }, onEscape: { model.onEscape() }, onEdit: { model.onTextEdited() }, onCreate: { model.textField = $0; model.onFieldCreated() })
    }

    /// The microphone, always in the same corner: grey while it is off, green whenever it is open.
    private func mic(_ p: CalmPalette) -> some View {
        let isOn = model.isListening || model.waitsForName
        return HStack(spacing: 6) {
            if model.isListening, model.calmMoment != .work { CalmVoice(meter: meter, colour: p.accent).frame(width: 44, height: 20) }
            CalmButton(symbol: isOn ? "mic.fill" : "mic", colour: isOn ? p.accent : p.soft, fill: p.fill, name: t(model.isListening ? "Stop listening" : model.waitsForName ? "The microphone waits for “Hey Chef”" : "Talk to Chef")) { model.onToggleVoice() }
        }
    }

    private func stop(_ p: CalmPalette) -> some View { CalmButton(symbol: "stop.fill", colour: p.soft, fill: p.fill, name: t("Stop")) { model.onStop() } }

    @ViewBuilder
    private func tools(_ p: CalmPalette) -> some View {
        CalmHandButton(colour: p.soft, chosen: p.accent, fill: p.fill, isArabic: ar) { EmptyView() }
        CalmTeamButton(colour: p.soft, chosen: p.accent, fill: p.fill, name: t("Work as a team"))
        Menu {
            ForEach(model.modelSections) { section in
                Section(section.title) {
                    Picker(section.title, selection: Binding(get: { model.modelID }, set: { model.onSelectModel($0) })) { ForEach(section.choices) { Text($0.menuTitle).tag($0.id) } }.pickerStyle(.inline).labelsHidden()
                }
            }
        } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 13)).foregroundStyle(p.soft).frame(width: 26, height: 26) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help(ModelChoice.named(model.modelID).name)
            .accessibilityLabel(L("Model: \(ModelChoice.named(model.modelID).name)", "الموديل: \(ModelChoice.named(model.modelID).name)"))
    }

    private func clock(_ p: CalmPalette) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(model.taskStartedAt.map { CommandBarTiming.elapsedText(context.date.timeIntervalSince($0)) } ?? "").font(.system(size: 12.5).monospacedDigit()).foregroundStyle(p.soft)
        }
    }

    /// While he works or asks, a click on the bar brings the line to write in.
    @ViewBuilder
    private func more(_ p: CalmPalette, always: Bool = false) -> some View {
        if always || model.panelIsKey || !model.input.isEmpty {
            Rectangle().fill(p.line).frame(height: 1).padding(.top, 11)
            field.padding(.top, 9)
        }
    }

    // MARK: Moments

    /// On both sides of the notch, or one small line on a screen without one.
    private func rest(_ p: CalmPalette) -> some View {
        HStack(spacing: 9) {
            // While the hand is the mouse, its sign stands in his place, and a click on it ends that. The bar gets no wider.
            CalmHandButton(colour: p.soft, chosen: p.accent, fill: p.fill, isArabic: ar) { CalmOrb(colour: p.accent, track: p.track, size: 18) }
            if !isSlim { Text(t("Chef")).font(.system(size: 13, weight: .semibold)).allowsHitTesting(false) }
            if let live = model.live { LiveDot(sign: live, on: p.accent, soft: p.soft).help(live.meaning(ar)) }
            if model.notch.width == 0, let live = model.live {
                Text([live.words(ar), live.time(ar)].filter { !$0.isEmpty }.joined(separator: "  ·  ")).font(.system(size: 11.5)).foregroundStyle(p.soft).lineLimit(1).minimumScaleFactor(0.8).allowsHitTesting(false)
            } else if model.notch.width == 0 {
                Text(t(model.waitsForName ? "Say “Hey Chef”" : "Ask me anything")).font(.system(size: 12)).foregroundStyle(p.soft).lineLimit(1).allowsHitTesting(false)
            }
            Spacer(minLength: 0)
            mic(p)
        }
        .frame(height: max(34, model.notch.height + 2))
    }

    private func listen(_ interrupted: Bool, _ p: CalmPalette) -> some View {
        let words = model.liveTranscript ?? model.settlingTranscript
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                line(t(interrupted ? "I stopped to listen" : "I'm listening"), 12.5, p.soft, lines: 1)
                CalmVoice(meter: meter, colour: p.accent).frame(width: 100, height: 20)
                CalmButton(symbol: "xmark", colour: p.soft, fill: p.fill, name: t("Stop listening")) { model.onToggleVoice() }
            }
            line(words ?? t(interrupted ? "Say “go on”, or change anything" : "Tell me what you need"), 15, words == nil ? p.soft : p.ink, bold: words != nil)
        }
    }

    private func work(_ p: CalmPalette) -> some View {
        let doing = step(model.phase == .paused ? "Paused while you use the mouse" : model.displayActivity ?? (model.phase == .starting ? "Starting…" : "Thinking…"))
        // In a longer task the step is what matters; what he clicks on comes below it.
        let place = model.hasSteps ? model.place : nil
        let at = place.map { min($0.current, $0.steps.count - 1) } ?? 0
        let below = place != nil && model.displayActivity != nil ? doing : model.latestReply?.text
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                CalmOrb(colour: p.accent, track: p.track, spins: true)
                line(model.phase == .paused ? doing : place?.steps[at].text ?? doing, 14.5, p.ink, bold: true, lines: 1)
                if let place { Text(ar ? "\(at + 1) من \(place.steps.count)" : "\(at + 1) of \(place.steps.count)").font(.system(size: 12.5).monospacedDigit()).foregroundStyle(p.soft).fixedSize() } else { clock(p) }
                mic(p)
                stop(p)
            }
            if let below { line(below, 13, p.soft, lines: 3).padding(.leading, 32) }
            if let place { CalmSteps(count: place.steps.count, at: place.current, colour: p.accent, track: p.track).padding(.top, 5) }
            more(p)
        }
    }

    /// The steps he is going to take. While he asks, a yes starts it and anything else changes it.
    private func told(_ p: CalmPalette) -> some View {
        let steps = model.place?.steps ?? [], asks = model.confirmation != nil
        return VStack(alignment: .leading, spacing: 7) {
            HStack { line(CalmWords.planTitle(steps.count, ar), 14.5, p.ink, bold: true, lines: 1); if !asks { stop(p) } }
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)").font(.system(size: 13).monospacedDigit()).foregroundStyle(p.soft)
                    line(step.text, 13.5, p.ink, lines: 2)
                }
                .modifier(CalmArrives(delay: 0.16 + Double(i) * 0.11))
            }
            if asks {
                HStack(spacing: 8) {
                    CalmAnswer(title: t("Start"), text: p.bar, fill: p.ink) { model.onConfirm(true) }
                    CalmAnswer(title: t("Cancel"), text: p.ink, fill: p.fill) { model.onConfirm(false) }
                }
                .padding(.top, 5)
                if let voice = model.voiceAnswer { byVoice(voice.text.hasPrefix("I heard") ? voice.text : "Say “start”, or change any step", p) }
            }
            more(p)
        }
    }

    private func byVoice(_ hint: String, _ p: CalmPalette) -> some View {
        HStack { line(t(hint), 12.5, p.soft, lines: 1); CalmVoice(meter: meter, colour: p.accent).frame(width: 64, height: 20) }.padding(.top, 2)
    }

    /// One value he needs, with what it probably is.
    private func value(_ p: CalmPalette) -> some View {
        let guess = model.guess ?? ""
        return VStack(alignment: .leading, spacing: 10) {
            line(model.confirmation ?? "", 14.5, p.ink, bold: true)
            if !guess.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    line(guess, 19, p.ink, bold: true)
                    if model.isListening || model.waitsForName { line(t(model.voiceAnswer?.text ?? "Say “yes”, or something else"), 12.5, model.voiceAnswer == nil ? p.soft : p.amber) }
                }
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.fill))
            } else { line(t(model.voiceAnswer?.text ?? "Say it, or write it"), 12.5, model.voiceAnswer == nil ? p.soft : p.amber) }
            HStack(spacing: 8) {
                if !guess.isEmpty { CalmAnswer(title: t("That's right"), text: p.bar, fill: p.ink) { model.onConfirm(true) } }
                CalmAnswer(title: t("Cancel"), text: p.ink, fill: p.fill) { model.onConfirm(false) }
            }
            if guess.isEmpty || model.panelIsKey || !model.input.isEmpty { more(p, always: true) }
        }
    }

    /// Something came in between; he knows where he was.
    private func broken(_ p: CalmPalette) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let place = model.place {
                HStack(spacing: 10) { CalmOrb(colour: p.amber, track: p.track); line(CalmWords.stoppedAt(place, ar), 14.5, p.ink, bold: true, lines: 1); mic(p) }
                line([place.interrupted.map { CalmWords.why($0, ar) } ?? "", t(model.goesOn ? "I'll go on by myself in a moment." : "I'll look at the screen first, so nothing is done twice.")].joined(separator: " "), 13, p.soft).padding(.leading, 32)
                if model.hasSteps { CalmSteps(count: place.steps.count, at: place.current, colour: p.amber, track: p.track).padding(.top, 8) }
            }
            HStack(spacing: 8) {
                CalmAnswer(title: t("Continue"), text: p.bar, fill: p.ink) { model.onGoOn() }
                CalmAnswer(title: t("Leave it"), text: p.ink, fill: p.fill) { model.onLeaveIt() }
            }
            .padding(.top, 10)
            if model.isListening || model.waitsForName { line(t("Say “go on” or “leave it”"), 12.5, p.soft).padding(.top, 7) }
            more(p)
        }
    }

    private func plan(_ p: CalmPalette) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack { line(CalmWords.plan(model.crew.count, ar), 14.5, p.ink, bold: true, lines: 1); stop(p) }
            ForEach(Array(model.crew.enumerated()), id: \.element.id) { i, one in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)").font(.system(size: 13).monospacedDigit()).foregroundStyle(p.soft)
                    line("\(shownName(one.name)): \(one.job)", 13.5, p.ink, lines: 2)
                }
                .modifier(CalmArrives(delay: 0.16 + Double(i) * 0.11))
            }
        }
    }

    private func team(_ p: CalmPalette) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) { line(CalmWords.atWork(model.crew.count, ar), 14.5, p.ink, bold: true, lines: 1); clock(p); mic(p); stop(p) }
            ForEach(model.crew) { one in
                let colour = Color(nsColor: CalmLook.accent(hue: one.hue, dark: scheme == .dark))
                HStack(spacing: 9) {
                    CalmOrb(colour: colour, track: p.track, size: 19, spins: !one.isOver, filled: one.isOver ? 1 : 0)
                    Text(shownName(one.name)).font(.system(size: 13, weight: .semibold))
                    line(step(one.isOver ? (one.failed ? "didn't finish" : "is done") : one.doing.isEmpty ? "Working…" : one.doing), 12.5, p.soft, lines: 1)
                }
                .frame(height: 25)
            }
            more(p)
        }
    }

    private func ask(_ p: CalmPalette) -> some View {
        let voice = model.voiceAnswer, needsWord = voice.map { !$0.text.hasPrefix("Say yes") } ?? false
        return VStack(alignment: .leading, spacing: 0) {
            line(t(model.confirmation ?? ""), 14.5, p.ink, bold: true)
            if needsWord, let voice {
                VStack(alignment: .leading, spacing: 2) {
                    line(t(voice.text), 12.5, voice.text.hasPrefix("That wasn't") || voice.text.hasPrefix(VoiceAnswerHint.heardStart) ? p.amber : p.soft)
                    if let word = voice.word { line(word, 20, p.ink, bold: true) }
                }
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.fill))
                .padding(.top, 10)
            }
            HStack(spacing: 8) {
                CalmAnswer(title: t("Continue"), text: p.bar, fill: p.ink) { model.onConfirm(true) }
                CalmAnswer(title: t("Cancel"), text: p.ink, fill: p.fill) { model.onConfirm(false) }
            }
            .padding(.top, 11)
            if voice != nil {
                HStack { line(t(needsWord ? "I'm listening" : "Or say “yes”"), 12.5, p.soft, lines: 1); CalmVoice(meter: meter, colour: p.accent).frame(width: 64, height: 20) }.padding(.top, 8)
            }
            more(p)
        }
    }

    private func done(_ p: CalmPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            result(p)
            if model.canKeep, model.outcome == .done { line(t("Say “save it as …” and I'll do it again for you"), 12.5, p.soft).padding(.leading, 32) }
        }
    }

    private func result(_ p: CalmPalette) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if model.outcome == .stopped { CalmOrb(colour: p.soft, track: p.track) } else { CalmTick(colour: p.accent) }
            if model.outcome != .stopped, let reply = model.latestReply {
                ScrollView { line(reply.text, 14, p.ink, bold: reply.text.count < 90, copied: true).textSelection(.enabled).padding(.top, 2) }
                    .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(maxHeight: 300).fixedSize(horizontal: false, vertical: true)
            } else { line(t(model.outcome == .stopped ? "Stopped" : "Done"), 14.5, p.ink, bold: true, lines: 1).padding(.top, 2) }
            mic(p)
        }
    }

    private func trouble(_ p: CalmPalette) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) { CalmOrb(colour: p.amber, track: p.track); line(t(model.headline.text), 14.5, p.ink, bold: true, lines: 1) }
            if let error = model.newestError { line(error.text, 13, p.soft).padding(.leading, 32) }
            HStack(spacing: 8) {
                if model.retryInstruction != nil { CalmAnswer(title: t("Try Again"), text: p.bar, fill: p.ink) { model.onRetry() } }
                CalmAnswer(title: t("Settings…"), text: p.ink, fill: p.fill) { model.onSettings() }
            }
            .padding(.top, 9)
            more(p)
        }
    }

    private func talk(_ p: CalmPalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(model.messages.suffix(14)) { one in line(one.text, 14, one.role == .user ? p.soft : one.role == .error ? p.amber : p.ink) }
            }
        }
        .defaultScrollAnchor(.bottom).scrollIndicators(.never).frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Small parts

/// Red while the user's voice leaves this Mac.
struct LiveDot: View {
    let sign: LiveSign
    let on, soft: Color
    var body: some View { Circle().fill(sign.hears ? Color(red: 0.95, green: 0.33, blue: 0.29) : sign.silence != nil ? Color(red: 0.93, green: 0.64, blue: 0.2) : sign.isOpening ? soft : on).frame(width: 7, height: 7) }
}

/// The last line of the bar, in both looks, while the live voice is open.
struct LiveLine: View {
    let sign: LiveSign
    let isArabic: Bool
    let ink, soft, on: Color
    var body: some View {
        HStack(spacing: 7) {
            LiveDot(sign: sign, on: on, soft: soft)
            Text(sign.words(isArabic)).foregroundStyle(sign.hears || sign.silence != nil ? ink : soft)
            Spacer(minLength: 8)
            Text(sign.time(isArabic)).monospacedDigit().foregroundStyle(soft)
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .contentShape(Rectangle())
        .help(sign.meaning(isArabic))
        .accessibilityElement(children: .combine)
    }
}

private struct CalmSwap: ViewModifier {
    let y: CGFloat
    func body(content: Content) -> some View { content.offset(y: y).blur(radius: y == 0 ? 0 : 5).opacity(y == 0 ? 1 : 0) }
}

private struct CalmArrives: ViewModifier {
    let delay: Double
    @State private var isHere = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.opacity(isHere || reduceMotion ? 1 : 0).offset(y: isHere || reduceMotion ? 0 : 6)
            .onAppear { withAnimation(.spring(response: 0.42, dampingFraction: 0.78).delay(delay)) { isHere = true } }
    }
}

/// A small ring with a point in the middle: still, going round while he works, or filled as far as something is done.
struct CalmOrb: View {
    let colour: Color
    let track: Color
    var size: CGFloat = 22
    var spins = false
    var filled: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().inset(by: 2).stroke(track, lineWidth: 2)
            Circle().fill(colour).frame(width: size * 0.28, height: size * 0.28)
            TimelineView(.animation(paused: !spins || reduceMotion)) { context in
                Circle().inset(by: 2).trim(from: 0, to: spins ? 0.32 : filled).stroke(colour, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(spins && !reduceMotion ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.9) / 1.9 * 360 - 90 : -90))
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// How far a longer task is: one small bar for each step.
private struct CalmSteps: View {
    let count, at: Int
    let colour, track: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { i in Capsule().fill(i < at ? colour : i == at ? colour.opacity(0.45) : track).frame(height: 3) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: at)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(L("Step \(min(at + 1, count)) of \(count)", "خطوة \(min(at + 1, count)) من \(count)"))
    }
}

/// One line that moves with the user's voice. Without movement it only gets higher and lower.
struct CalmVoice: View {
    @ObservedObject var meter: CommandPanelVoiceMeter
    let colour: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            Canvas { canvas, size in
                let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000)
                let reach = 1.2 + 7.6 * min(1, Double(meter.level) * 1.5)
                var path = Path()
                for x in stride(from: 0.0, through: Double(size.width), by: 2.5) {
                    let y = Double(size.height) / 2 + pow(max(0, sin(.pi * x / Double(size.width))), 1.6) * reach * (sin(x * 0.16 + t * 5.2) * 0.6 + sin(x * 0.27 - t * 7.1) * 0.4)
                    if x == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                canvas.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct CalmTick: View {
    let colour: Color
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Path { $0.move(to: CGPoint(x: 5, y: 11.5)); $0.addLine(to: CGPoint(x: 9, y: 15.5)); $0.addLine(to: CGPoint(x: 17, y: 6.5)) }
            .trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
            .stroke(colour, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(width: 22, height: 22)
            .environment(\.layoutDirection, .leftToRight)
            .onAppear { withAnimation(.easeOut(duration: 0.5).delay(0.2)) { drawn = true } }
            .accessibilityHidden(true)
    }
}

private struct CalmButton: View {
    let symbol: String
    let colour: Color
    let fill: Color
    let name: String
    let action: () -> Void
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12.5, weight: .medium)).foregroundStyle(colour).frame(width: 26, height: 26).background(Circle().fill(isOver ? fill : .clear)).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .help(name)
        .accessibilityLabel(name)
    }
}

private struct CalmTeamButton: View {
    @AppStorage(AgentOptions.Key.splitsAlone, store: AgentOptions.store) private var isOn = false
    let colour, chosen, fill: Color
    let name: String
    var body: some View { CalmButton(symbol: isOn ? "person.3.fill" : "person.3", colour: isOn ? chosen : colour, fill: fill, name: name) { isOn.toggle() }.accessibilityAddTraits(isOn ? .isSelected : []) }
}

/// Switches the hand in front of the camera on and off. `rest`: shown instead while it is off, where there is no room for both.
private struct CalmHandButton<Rest: View>: View {
    @ObservedObject private var hands = HandModel.shared
    let colour, chosen, fill: Color
    let isArabic: Bool
    let rest: Rest

    init(colour: Color, chosen: Color, fill: Color, isArabic: Bool, @ViewBuilder rest: () -> Rest) { (self.colour, self.chosen, self.fill, self.isArabic, self.rest) = (colour, chosen, fill, isArabic, rest()) }

    var body: some View {
        if !hands.isOn, Rest.self != EmptyView.self { rest } else {
            CalmButton(symbol: hands.isOn ? "hand.raised.fill" : "hand.raised", colour: hands.isOn ? chosen : colour, fill: fill, name: CalmWords.of(hands.isOn ? "Stop Using My Hand" : "Use My Hand as the Mouse", isArabic)) { hands.turn(!hands.isOn) }
                .accessibilityAddTraits(hands.isOn ? .isSelected : [])
        }
    }
}

private struct CalmHandItem: View {
    @ObservedObject private var hands = HandModel.shared
    let isArabic: Bool
    var body: some View { Button(CalmWords.of(hands.isOn ? "Stop Using My Hand" : "Use My Hand as the Mouse", isArabic)) { hands.turn(!hands.isOn) } }
}

private struct CalmAnswer: View {
    let title: String
    let text: Color
    let fill: Color
    let action: () -> Void

    private struct Press: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.13), value: configuration.isPressed) } }

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(text).frame(maxWidth: .infinity, minHeight: 34).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill)).contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .focusable(false) // no key press can answer by accident
    }
}

// MARK: - Choosing

/// The two looks side by side, each as a small picture of itself; a click shows it at once. For Setup and Settings.
struct LookChoice: View {
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            card("classic", L("Playful", "مرح"), L("Chef sits on your screen and opens a bubble.", "شيف قاعد على شاشتك وبيفتح فقاعة.")) {
                HStack(alignment: .top, spacing: 8) {
                    BubbleShape(tailX: 78, radius: 13, tail: 0).fill(LinearGradient(colors: [Look.lime.opacity(0.85), Look.lime], startPoint: .top, endPoint: .bottom)).frame(width: 90, height: 32).padding(.top, 42)
                    ChefFigure(size: 40, mood: .happy)
                }
            }
            card("calm", L("Calm", "هادي"), L("One quiet bar at the top of the screen.", "شريط واحد هادي فوق الشاشة.")) {
                let p = CalmPalette(dark: true)
                HStack(spacing: 9) { CalmOrb(colour: p.accent, track: p.track, size: 15, spins: true); Capsule().fill(p.ink.opacity(0.75)).frame(width: 52, height: 5); Capsule().fill(p.soft.opacity(0.7)).frame(width: 14, height: 5) }
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 13, bottomTrailingRadius: 13, topTrailingRadius: 0, style: .continuous).fill(p.bar).shadow(color: .black.opacity(0.4), radius: 6, y: 3))
            }
        }
    }

    private func card(_ id: String, _ title: String, _ detail: String, @ViewBuilder picture: () -> some View) -> some View {
        let isOn = skin.isCalm == (id == "calm")
        return Button { SettingsStagger.reset(); CalmLook.choose(CalmLook.Key.style, id) } label: {
            VStack(alignment: .leading, spacing: 3) {
                ZStack(alignment: .top) { LinearGradient(colors: [Color(white: 0.27), Color(white: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing); picture() }
                    .frame(height: 104).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).padding(.bottom, 7)
                Text(title).font(.system(size: 14.5, weight: .semibold, design: skin.design))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(20, glow: isOn ? Look.lime : nil)
            .overlay { RoundedRectangle(cornerRadius: skin.radius(20), style: .continuous).strokeBorder(isOn ? skin.colour : .clear, lineWidth: 1.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Arabic or English, for the whole app. Its names are said in the language that is shown, like everything else.
struct LanguageChoice: View {
    @AppStorage(CalmLook.Key.language, store: AgentOptions.store) private var language = "" // a change comes here
    var body: some View {
        GlowChoice(title: L("Language of the app", "لغة البرنامج"), selection: Binding(get: { CalmLook.isArabic ? "ar" : "en" }, set: { CalmLook.setLanguage($0) }),
                   options: [("ar", L("Arabic", "العربية")), ("en", L("English", "الإنجليزية"))])
    }
}

struct SettingsLookTab: View {
    @Environment(\.skin) private var skin
    @AppStorage(CalmLook.Key.form, store: AgentOptions.store) private var form = "ring"
    @AppStorage(CalmLook.Key.tone, store: AgentOptions.store) private var tone = "system"
    @AppStorage(CalmLook.Key.seeThrough, store: AgentOptions.store) private var seeThrough = "little"

    var body: some View {
        let _ = (form, tone) // a change of either comes here; a picture may show another one than the user's
        let shownForm = CalmLook.form, shownTone = CalmLook.tone
        Section(L("Language", "اللغة")) {
            LanguageChoice()
            Text(L("All of Chef Driver is written in it. He answers you in the language you speak or write to him.", "شيف درايفر كله بيتكتب بيها. وهو بيرد عليك باللغة اللي تكلمه أو تكتب له بيها."))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Section {
            LookChoice()
        } header: { Text(L("How Chef looks", "شكل شيف")) } footer: {
            Text(L("The change shows at once, also while Chef works.", "التغيير بيظهر على طول، حتى وشيف شغال.")).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        if skin.isCalm {
            Section(L("The calm look", "الشكل الهادي")) {
                GlowChoice(title: L("Agents on the screen", "الوكلاء على الشاشة"), selection: Binding(get: { shownForm }, set: { CalmLook.choose(CalmLook.Key.form, $0) }), options: [("ring", L("Ring", "حلقة")), ("arrow", L("Pointer", "مؤشر")), ("chef", L("Chef", "شيف"))])
                GlowChoice(title: L("Light", "الإضاءة"), selection: Binding(get: { shownTone }, set: { CalmLook.choose(CalmLook.Key.tone, $0) }), options: [("system", L("Like macOS", "زي الجهاز")), ("dark", L("Dark", "غامق")), ("light", L("Light", "فاتح"))])
                GlowChoice(title: L("See-through bar", "شفافية الشريط"), selection: $seeThrough, options: [("none", L("Off", "مقفولة")), ("little", L("A little", "شوية")), ("more", L("More", "أكتر"))])
            }
        }
    }
}
