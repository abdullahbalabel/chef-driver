import ChefCore
import SwiftUI

/// The live voice in Settings > Voice: who talks with the user, what leaves this Mac, which voice, and how long a day.
struct LiveVoiceCard: View {
    @ObservedObject var settings: AppSettings
    @State private var account: LiveAccount?
    @AppStorage(AgentOptions.Key.localHelps, store: AgentOptions.store) private var localHelps = false

    private var voices: [(value: String, name: String)] {
        let own = account?.voices.first { $0.id == account?.chosen }?.name
        return [("", "As in ChatGPT" + (own.map { " (\($0))" } ?? ""))] + (account?.voices ?? []).map { ($0.id, $0.name) }
            // The chosen one stays in the list while Codex is asked, or can't be.
            + (settings.liveVoiceName.isEmpty || account?.voices.contains { $0.id == settings.liveVoiceName } == true ? [] : [(settings.liveVoiceName, settings.liveVoiceName.capitalized)])
    }

    private var helper: Binding<AppSettings.Talker?> {
        Binding { localHelps ? settings.speechServerHelps ? .server : .mac : nil } set: { (localHelps, settings.speechServerHelps) = ($0 != nil, $0 == .server) }
    }

    var body: some View {
        Section("Who talks with you") {
            GlowChoice(title: "Voice", selection: $settings.talker, options: [(.mac, "This Mac"), (.server, "My voice server"), (.live, "ChatGPT live voice")])
            if settings.liveVoice {
                VStack(alignment: .leading, spacing: 12) {
                    Text(LiveTexts.privacy).fixedSize(horizontal: false, vertical: true)
                    Text(LiveTexts.privacyArabic).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, .rightToLeft)
                }
                .font(.system(size: 13, weight: .medium))
                small(account?.line ?? "Asking Codex…")
                GlowMenu(title: "Speaks as", selection: $settings.liveVoiceName, options: voices)
                GlowChoice(title: "At most, a day", selection: $settings.liveMinutes, options: [(5, "5 min"), (15, "15 min"), (30, "30 min"), (60, "60 min")])
                small("Used today: \(LiveUse(folder: AppDelegate.liveFolder).minutes) of \(settings.liveMinutes) minutes.")
                GlowChoice(title: "When it can't speak", selection: helper, options: [(nil, "Only write"), (.mac, "This Mac's voice"), (.server, "My voice server")])
                small("For example when the limit of your ChatGPT plan is used up. The bar then says why, and when it is back.")
                if localHelps, settings.speechServerHelps { SpeechServerRows(settings: settings) }
                if account?.hasCredits == true || settings.liveCredits {
                    SettingsToggleRow(title: "Go on with my ChatGPT credits", detail: "After the plan's limit the live voice spends the credits you bought from ChatGPT. Off: it waits until the limit is back.", isOn: $settings.liveCredits)
                }
                small(LiveTexts.use)
            } else if settings.usesSpeechServer {
                small("You are heard on this Mac. Your server reads aloud what Chef says.")
                SpeechServerRows(settings: settings)
            } else {
                small("Everything is heard and said on this Mac.")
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
        LabeledContent("Address of the server") {
            TextField("Address of the server", text: $address, prompt: Text("http://127.0.0.1:8000/v1")).labelsHidden().frame(width: 280)
                .focused($isInAddress).onSubmit { move() }.onChange(of: isInAddress) { if !isInAddress { move() } }
        }
        small(state)
        choice("Model", offer.models, $settings.speechModel)
        choice("Voice of the server", offer.voices, $settings.speechVoice)
        HStack(spacing: 10) {
            Button("Try it", action: tryIt).buttonStyle(GlowButtonStyle(filled: false))
            Button("Check again") { if move() == .same { look() } }.buttonStyle(GlowButtonStyle(filled: false))
        }
        small("Any server that reads aloud the way OpenAI's does (/v1/audio/speech). Only the text of what Chef says goes to this address. When it doesn't answer, the answer stays written and Chef's bar says so.")
            .onAppear { address = settings.speechAddress; look() }
            .onDisappear { Self.trial?.stop(); move() }
    }

    /// From its list; typed where it has none.
    @ViewBuilder private func choice(_ title: String, _ known: [SpeechServer.Choice], _ chosen: Binding<String>) -> some View {
        if known.isEmpty {
            LabeledContent(title) { TextField(title, text: chosen, prompt: Text("The server's own")).labelsHidden().frame(width: 280) }
        } else {
            let mine = chosen.wrappedValue
            GlowMenu(title: title, selection: chosen, options: known.map { ($0.id, $0.name) } + (mine.isEmpty || known.contains { $0.id == mine } ? [] : [(mine, mine)]))
        }
    }

    /// Takes the address that was typed. Another server has other names.
    private enum Move { case same, new, wrong }
    @discardableResult private func move() -> Move {
        let whole = SpeechServer.whole(address)
        if whole.isEmpty, !address.trimmingCharacters(in: .whitespaces).isEmpty { asked += 1; state = "✗ This is no address. It looks like http://127.0.0.1:8000/v1"; return .wrong }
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
        state = "Asking the server…"
        let task = Task {
            let found = await settings.speechServer.look()
            guard mine == asked else { return }
            offer = found
            if settings.speechModel.isEmpty, let first = found.models.first { settings.speechModel = first.id }
            if settings.speechVoice.isEmpty, let first = found.voices.first { settings.speechVoice = first.id }
            if !isTrying { state = found.problem.map { "✗ " + $0 } ?? "✓ The server answers" + (found.voices.isEmpty ? ". It has no list of voices: type the name of one." : " and has \(found.voices.count) voices.") }
        }
        looking = task
        return task
    }
    @State private var looking: Task<Void, Never>?

    private func tryIt() {
        guard move() != .wrong else { return }
        (isTrying, state) = (true, "Making the sound…")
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
        voice.began = { state = "✓ It speaks, \(String(format: "%.1f", Date().timeIntervalSince(start))) seconds after it was asked." }
        voice.failed = { state = "✗ The server didn't speak: \($0)" }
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
        Section("What he says aloud") {
            GlowChoice(title: "He answers aloud", selection: $settings.speaks, options: [(.always, "Always"), (.spoken, "When I talk to him"), (.never, "Never")])
            if settings.speaks != .never {
                GlowChoice(title: "Of a long answer", selection: $saysShort, options: [(false, "All of it"), (true, "Only the point")])
                SettingsToggleRow(title: "Tell me how far he is", detail: "In a longer task he also says the plan and each finished step.", isOn: $tellsSteps)
            }
            Text("Everything is always on the screen as well. It is said with \(settings.liveVoice ? "ChatGPT's live voice" : settings.usesSpeechServer ? "your voice server" : "the voice of this Mac"), as chosen above.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
