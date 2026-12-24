import ChefCore
import SwiftUI

/// The live voice in Settings > Voice: who talks with the user, what leaves this Mac, which voice, and how long a day.
struct LiveVoiceCard: View {
    @ObservedObject var settings: AppSettings
    @State private var account: LiveAccount?
    @AppStorage(AgentOptions.Key.localHelps, store: AgentOptions.store) private var localHelps = false

    private var voices: [(value: String, name: String)] {
        let own = account?.voices.first { $0.id == account?.chosen }?.name
        return [("", L("As in ChatGPT", "زي اللي في ChatGPT") + (own.map { " (\($0))" } ?? ""))] + (account?.voices ?? []).map { ($0.id, Self.shown($0.name)) }
            // The chosen one stays in the list while Codex is asked, or can't be.
            + (settings.liveVoiceName.isEmpty || account?.voices.contains { $0.id == settings.liveVoiceName } == true ? [] : [(settings.liveVoiceName, settings.liveVoiceName.capitalized)])
    }

    /// "Juniper · Arabic": the name stays, what comes after it is said in the language of the interface.
    private static func shown(_ voice: String) -> String {
        let parts = voice.components(separatedBy: " · ")
        guard CalmLook.isArabic, parts.count > 1 else { return voice }
        return parts[0] + (parts[1].lowercased().contains("arabic") ? " · عربي" : "")
    }

    private var helper: Binding<AppSettings.Talker?> {
        Binding { localHelps ? settings.speechServerHelps ? .server : .mac : nil } set: { (localHelps, settings.speechServerHelps) = ($0 != nil, $0 == .server) }
    }

    var body: some View {
        Section(L("Who talks with you", "مين بيكلمك")) {
            GlowChoice(title: L("Voice", "الصوت"), selection: $settings.talker, options: [(.mac, L("This Mac", "الجهاز ده")), (.server, L("My voice server", "سيرفر الصوت بتاعي")), (.live, L("ChatGPT live voice", "صوت ChatGPT الحي"))])
            if settings.liveVoice {
                Text(L(LiveTexts.privacy, LiveTexts.privacyArabic)).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                small(account?.line(CalmLook.isArabic) ?? L("Asking Codex…", "بسأل Codex…"))
                GlowMenu(title: L("Speaks as", "بيتكلم بصوت"), selection: $settings.liveVoiceName, options: voices)
                GlowChoice(title: L("At most, a day", "أقصى وقت في اليوم"), selection: $settings.liveMinutes, options: [(5, L("5 min", "5 دقايق")), (15, L("15 min", "15 دقيقة")), (30, L("30 min", "30 دقيقة")), (60, L("60 min", "ساعة"))])
                small(L("Used today: \(LiveUse(folder: AppDelegate.liveFolder).minutes) of \(settings.liveMinutes) minutes.", "استخدمت النهارده \(LiveUse(folder: AppDelegate.liveFolder).minutes) من \(settings.liveMinutes) دقيقة."))
                GlowChoice(title: L("When it can't speak", "لما ما يقدرش يتكلم"), selection: helper, options: [(nil, L("Only write", "يكتب بس")), (.mac, L("This Mac's voice", "صوت الجهاز ده")), (.server, L("My voice server", "سيرفر الصوت بتاعي"))])
                small(L("For example when the limit of your ChatGPT plan is used up. The bar then says why, and when it is back.", "مثلًا لما حد اشتراكك في ChatGPT يخلص. الشريط بيقول لك السبب وهيرجع إمتى."))
                if localHelps, settings.speechServerHelps { SpeechServerRows(settings: settings) }
                if account?.hasCredits == true || settings.liveCredits {
                    SettingsToggleRow(title: L("Go on with my ChatGPT credits", "كمّل برصيدي في ChatGPT"), detail: L("After the plan's limit the live voice spends the credits you bought from ChatGPT. Off: it waits until the limit is back.", "بعد ما حد الاشتراك يخلص، الصوت الحي بيصرف من الرصيد اللي اشتريته من ChatGPT. لو مقفول: بيستنى لحد ما الحد يرجع."), isOn: $settings.liveCredits)
                }
                small(L(LiveTexts.use, LiveTexts.useArabic))
            } else if settings.usesSpeechServer {
                small(L("You are heard on this Mac. Your server reads aloud what Chef says.", "بيسمعك على الجهاز ده. والسيرفر بتاعك بيقول كلام شيف بصوته."))
                SpeechServerRows(settings: settings)
            } else {
                small(L("Everything is heard and said on this Mac.", "السمع والكلام كله على الجهاز ده."))
            }
        }
        .task(id: settings.liveVoice) {
            guard settings.liveVoice else { account = nil; return }
            account = await LiveAccount.look()
        }
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// The user's own voice server: where it is, which model and voice, and a try.
struct SpeechServerRows: View {
    @ObservedObject var settings: AppSettings
    @State private var address = ""
    @State private var state = ""
    @State private var asked = 0
    @State private var offer = SpeechServer.Offer()
    @State private var isTrying = false
    @FocusState private var isInAddress: Bool
    /// Only for trying it. It is his voice all the same: he knows it in the microphone, and "stop" ends it.
    static private(set) var trial: ServerVoice?
    /// What he is saying ends when a trial begins.
    static var quiet: () -> Void = {}

    var body: some View {
        LabeledContent(L("Address of the server", "عنوان السيرفر")) {
            TextField(L("Address of the server", "عنوان السيرفر"), text: $address, prompt: Text("http://127.0.0.1:8000/v1")).labelsHidden().frame(width: 280)
                .focused($isInAddress).onSubmit { move() }.onChange(of: isInAddress) { if !isInAddress { move() } }
        }
        small(state)
        choice(L("Model", "الموديل"), offer.models, $settings.speechModel)
        choice(L("Voice of the server", "صوت السيرفر"), offer.voices, $settings.speechVoice)
        HStack(spacing: 10) {
            Button(L("Try it", "جرّبه"), action: tryIt).buttonStyle(GlowButtonStyle(filled: false))
            Button(L("Check again", "راجع تاني")) { if move() == .same { look() } }.buttonStyle(GlowButtonStyle(filled: false))
        }
        small(L("Any server that reads aloud the way OpenAI's does (/v1/audio/speech). Only the text of what Chef says goes to this address. When it doesn't answer, the answer stays written and Chef's bar says so.", "أي سيرفر صوت بيشتغل بنفس طريقة OpenAI. اللي بيروح للعنوان ده هو كلام شيف المكتوب بس. لو السيرفر ما ردش، الإجابة بتفضل مكتوبة وشريط شيف بيقول لك."))
            .onAppear { address = settings.speechAddress; look() }
            .onDisappear { Self.trial?.stop(); move() }
    }

    /// From its list; typed where it has none.
    @ViewBuilder private func choice(_ title: String, _ known: [SpeechServer.Choice], _ chosen: Binding<String>) -> some View {
        if known.isEmpty {
            LabeledContent(title) { TextField(title, text: chosen, prompt: Text(L("The server's own", "بتاع السيرفر نفسه"))).labelsHidden().frame(width: 280) }
        } else {
            let mine = chosen.wrappedValue
            GlowMenu(title: title, selection: chosen, options: known.map { ($0.id, $0.name) } + (mine.isEmpty || known.contains { $0.id == mine } ? [] : [(mine, mine)]))
        }
    }

    /// Takes the address that was typed. Another server has other names.
    private enum Move { case same, new, wrong }
    @discardableResult private func move() -> Move {
        let whole = SpeechServer.whole(address)
        if whole.isEmpty, !address.trimmingCharacters(in: .whitespaces).isEmpty { asked += 1; state = L("✗ This is no address. It looks like http://127.0.0.1:8000/v1", "✗ ده مش عنوان. شكله المفروض يكون http://127.0.0.1:8000/v1"); return .wrong }
        address = whole
        guard whole != settings.speechAddress else { return .same }
        (settings.speechAddress, settings.speechModel, settings.speechVoice) = (whole, "", "")
        look()
        return .new
    }

    @discardableResult private func look() -> Task<Void, Never> {
        asked += 1
        let mine = asked
        isTrying = false
        state = L("Asking the server…", "بسأل السيرفر…")
        let task = Task {
            let found = await settings.speechServer.look()
            guard mine == asked else { return }
            offer = found
            if settings.speechModel.isEmpty, let first = found.models.first { settings.speechModel = first.id }
            if settings.speechVoice.isEmpty, let first = found.voices.first { settings.speechVoice = first.id }
            if !isTrying { state = found.problem.map { "✗ " + shownProblem($0) } ?? L("✓ The server answers", "✓ السيرفر بيرد") + (found.voices.isEmpty ? L(". It has no list of voices: type the name of one.", "، بس معندوش قايمة أصوات: اكتب اسم الصوت.") : L(" and has \(found.voices.count) voices.", "، وعنده \(found.voices.count) صوت.")) }
        }
        looking = task
        return task
    }
    @State private var looking: Task<Void, Never>?

    private func tryIt() {
        guard move() != .wrong else { return }
        (isTrying, state) = (true, L("Making the sound…", "بجهّز الصوت…"))
        Task {
            // A server that was only just entered: first its names for the model and the voice.
            if settings.speechModel.isEmpty || settings.speechVoice.isEmpty { await looking?.value }
            if isTrying { say() }
        }
    }

    private func say() {
        let voice = Self.trial ?? ServerVoice(server: { [settings] in settings.speechServer }, sound: ServerSound().sound), start = Date()
        Self.trial = voice
        Self.quiet()
        voice.began = { let wait = String(format: "%.1f", Date().timeIntervalSince(start)); state = L("✓ It speaks, \(wait) seconds after it was asked.", "✓ بيتكلم، بعد \(wait) ثانية من الطلب.") }
        voice.failed = { state = L("✗ The server didn't speak: \($0)", "✗ السيرفر ما اتكلمش: \(InArabic.problem($0))") }
        voice.speak(CalmLook.isArabic ? "أهلا بيك. ده الصوت اللي هتسمعه لما الشغل يخلص." : "Hello. This is the voice you will hear when the work is done.")
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Settings > Voice: when he says his answers aloud, and how much of them. One place for both voices.
struct SpokenAnswersCard: View {
    @ObservedObject var settings: AppSettings
    @AppStorage(AgentOptions.Key.tellsSteps, store: AgentOptions.store) private var tellsSteps = true
    @AppStorage(AgentOptions.Key.saysShort, store: AgentOptions.store) private var saysShort = false

    var body: some View {
        Section(L("What he says aloud", "بيقول إيه بصوته")) {
            GlowChoice(title: L("He answers aloud", "يرد بصوته"), selection: $settings.speaks, options: [(.always, L("Always", "دايمًا")), (.spoken, L("When I talk to him", "لما أكلمه بصوتي")), (.never, L("Never", "أبدًا"))])
            if settings.speaks != .never {
                GlowChoice(title: L("Of a long answer", "لو الرد طويل"), selection: $saysShort, options: [(false, L("All of it", "كله")), (true, L("Only the point", "الخلاصة بس"))])
                SettingsToggleRow(title: L("Tell me how far he is", "قول لي وصل لفين"), detail: L("In a longer task he also says the plan and each finished step.", "في المهمة الطويلة بيقول كمان الخطة وكل خطوة خلصت."), isOn: $tellsSteps)
            }
            Text(L("Everything is always on the screen as well. It is said with \(settings.liveVoice ? "ChatGPT's live voice" : settings.usesSpeechServer ? "your voice server" : "the voice of this Mac"), as chosen above.", "كل حاجة بتفضل مكتوبة على الشاشة كمان. بيقولها بـ\(settings.liveVoice ? "صوت ChatGPT الحي" : settings.usesSpeechServer ? "سيرفر الصوت بتاعك" : "صوت الجهاز ده")، زي ما اخترت فوق."))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
