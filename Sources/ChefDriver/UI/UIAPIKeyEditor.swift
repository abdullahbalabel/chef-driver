import SwiftUI
import ChefCore

/// Transient state of the provider editor (drafts, the model list, the last connection test). Owned by
/// the window that shows the editor and reset whenever the user picks another provider, so a result or a
/// half-typed key never carries over to the next provider.
@MainActor
final class UIProviderSetupState: ObservableObject {
    @Published private(set) var presetID = ""
    @Published var keyDraft = ""
    @Published var saveFailed = false
    @Published var baseURLDraft = ""
    @Published var customModel = ""
    @Published private(set) var fetchedModels: [String] = []
    @Published private(set) var refreshing = false
    @Published private(set) var listError: String?
    @Published private(set) var testing = false
    @Published private(set) var testResult: ModelConnectionTest?

    /// Starts over for `preset` (drafts cleared, the saved base URL loaded).
    func reset(for preset: ModelPreset, settings: AppSettings) {
        presetID = preset.id
        keyDraft = ""
        saveFailed = false
        baseURLDraft = settings.providerBaseURLs[preset.id] ?? ""
        customModel = ""
        fetchedModels = []
        refreshing = false
        listError = nil
        testing = false
        testResult = nil
    }

    /// Sends a one-word request with `config` and shows the latency or the exact error.
    func test(_ config: HTTPModelConfig) {
        let id = presetID
        testing = true
        testResult = nil
        Task { @MainActor in
            let outcome = config.backend == .openCode
                ? await OpenCodeSession.testConnection(config)
                : config.backend == .codex ? await CodexCLI.check() : await HTTPModelSession.testConnection(config)
            guard self.presetID == id else { return }
            self.testing = false
            self.testResult = outcome
        }
    }

    func clearTestResult() { testResult = nil }

    /// Fetches the provider's model list; `onLoaded` gets the names (only if the provider didn't change).
    func refreshModels(_ config: HTTPModelConfig, modelsURL: URL?, onLoaded: @escaping ([String]) -> Void = { _ in }) {
        let id = presetID
        refreshing = true
        listError = nil
        Task { @MainActor in
            do {
                let names = config.backend == .openCode
                    ? try await OpenCodeCLI.listModels()
                    : config.backend == .codex ? try await CodexCLI.listModels() : try await HTTPModelSession.listModels(config, modelsURL: modelsURL)
                guard self.presetID == id else { return }
                self.fetchedModels = names
                self.listError = names.isEmpty ? L("\(config.providerName) listed no models. Type the model name instead.", "ما لقيتش موديلات عند \(config.providerName). اكتب اسم الموديل بنفسك.") : nil
                onLoaded(names)
            } catch {
                guard self.presetID == id else { return }
                self.listError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            self.refreshing = false
        }
    }
}

/// Everything one API provider needs, as form rows: setup note, base URL (when the preset allows one),
/// API key, model (suggested + listed by the provider + any typed name), screenshots, a L("Test connection", "جرّب الاتصال")
/// button and a L("Get a key", "هات مفتاح") link. Shared by Settings and onboarding (`compact` leaves out the model list
/// refresh and the screenshot choice). Picking a model sets `settings.model`.
struct UIProviderSetup: View {
    let preset: ModelPreset
    @ObservedObject var settings: AppSettings
    @ObservedObject var keys: APIKeyStore
    @ObservedObject var state: UIProviderSetupState
    var compact = false

    @FocusState private var baseURLFocused: Bool
    @Environment(\.skin) private var skin

    private var currentModel: String {
        settings.apiPreset?.id == preset.id ? ModelChoice.apiModel(for: settings.model) : settings.lastModel(for: preset)
    }

    private var hasKey: Bool { keys.hasKey(for: preset.id) }
    private var requiresKey: Bool { settings.requiresAPIKey(preset) }
    /// Local servers take no key, unless their base URL is off the local network (then the server needs
    /// one, so there must be somewhere to enter it) or one is saved (so it can be removed). Every other
    /// provider gets the field (optional for custom OpenAI-compatible ones on the local network).
    private var showsKeyField: Bool { !preset.isLocal || requiresKey || hasKey }

    var body: some View {
        Group {
            if !preset.setupNote.isEmpty {
                Text(preset.shownNote)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if preset.allowsCustomBaseURL { baseURLRow }
            if showsKeyField { keyRow }
            modelRows
            if !compact { imageRow }
            testRow
        }
    }

    // MARK: Base URL

    private var baseURLRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(L("Base URL", "عنوان الخدمة")) {
                TextField(L("Base URL", "عنوان الخدمة"), text: $state.baseURLDraft,
                          prompt: Text(preset.baseURL.absoluteString))
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .textFieldStyle(GlowFieldStyle())
                    .font(.system(size: 12, design: .monospaced))
                    .focused($baseURLFocused)
                    .onSubmit(commitBaseURL)
                    .onChange(of: baseURLFocused) { _, focused in if !focused { commitBaseURL() } }
                    // Buttons don't take focus on macOS: save every valid edit, so L("Test connection", "جرّب الاتصال"),
                    // L("Refresh models", "حدّث الموديلات") and the agent use what the field shows (the settings observer debounces).
                    .onChange(of: state.baseURLDraft) { _, _ in commitBaseURL() }
                    .onDisappear(perform: commitBaseURL)
            }
            if let problem = baseURLProblem {
                Text(problem).font(.system(size: 11)).foregroundStyle(skin.badWords)
            }
        }
    }

    private var baseURLProblem: String? {
        let draft = state.baseURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty, AppSettings.parseBaseURL(draft) == nil else { return nil }
        return L("Enter an http:// or https:// address.", "اكتب عنوان بيبدأ بـ http:// أو https://")
    }

    /// Saves the draft when it is a valid address (or empty: the preset's own URL). Only for the preset the
    /// state belongs to: after a provider switch the draft holds the next provider's URL.
    private func commitBaseURL() {
        guard state.presetID == preset.id, baseURLProblem == nil else { return }
        let draft = state.baseURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard draft != (settings.providerBaseURLs[preset.id] ?? "") else { return }
        settings.setBaseURL(draft, for: preset)
        state.clearTestResult()
    }

    // MARK: Key

    private var keyRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if preset.backend == .codex {
                HStack(spacing: 12) {
                    Text(L("No key needed: it uses the sign-in of ChatGPT or Codex on this Mac.", "مش محتاج مفتاح: بيستخدم دخولك في ChatGPT أو Codex على الجهاز ده.")).foregroundStyle(.secondary)
                    if let url = preset.keyHelpURL { Link(L("Get Codex", "نزّل Codex"), destination: url).foregroundStyle(Color.accentColor) }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11.5))
            } else if preset.backend == .openCode {
                // OpenCode needs no key here: its free models need none, other providers use OpenCode's own sign-in.
                HStack(spacing: 12) {
                    Text(L("No key needed. For other providers, sign in with opencode auth login in Terminal.", "مش محتاج مفتاح. للخدمات التانية، سجّل دخولك في Terminal بالأمر opencode auth login"))
                        .foregroundStyle(.secondary)
                    if let url = preset.keyHelpURL {
                        Link(L("Get OpenCode", "نزّل OpenCode"), destination: url)
                            .foregroundStyle(skin.link)
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11.5))
            } else if keys.keyIsFromEnvironment(for: preset.id) {
                Text(L("Using the key from \(APIKeyStore.environmentVariable(for: preset.id)) in the environment.", "بيستخدم المفتاح الموجود في إعدادات الجهاز باسم \(APIKeyStore.environmentVariable(for: preset.id))"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(L("API key", "مفتاح الخدمة")) {
                    HStack(spacing: 8) {
                        SecureField(L("API key", "مفتاح الخدمة"), text: $state.keyDraft, prompt: Text(keyPlaceholder))
                            .labelsHidden()
                            .multilineTextAlignment(.leading)
                            .textFieldStyle(GlowFieldStyle())
                            .onSubmit(saveKey)
                        Button(L("Save", "احفظ"), action: saveKey)
                            .disabled(state.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                HStack(spacing: 12) {
                    if hasKey {
                        Label(L("Saved in your Keychain", "محفوظ في سلسلة المفاتيح"), systemImage: "key.fill")
                            .foregroundStyle(.secondary)
                        LinkButton(title: L("Remove key", "شيل المفتاح")) {
                            state.saveFailed = !keys.setKey("", for: preset.id)
                            state.clearTestResult()
                        }
                    } else if !requiresKey {
                        Text(L("Optional: only if the server asks for one.", "اختياري: لو السيرفر طلبه بس.")).foregroundStyle(.secondary)
                    }
                    if let url = preset.keyHelpURL {
                        Link(L("Get a key", "هات مفتاح"), destination: url)
                            .foregroundStyle(skin.link)
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11.5))
                if state.saveFailed {
                    Text(L("Couldn't update the key in your Keychain.", "ما عرفتش أحفظ المفتاح في سلسلة المفاتيح."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(skin.badWords)
                } else if keys.keychainReadFailed(for: preset.id) {
                    Text(L("Chef Driver couldn't read the key from your Keychain. Allow access when macOS asks, or save the key again.", "شيف درايفر ما عرفش يقرا المفتاح من سلسلة المفاتيح. اسمح له لما الجهاز يسألك، أو احفظ المفتاح تاني."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(skin.badWords)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var keyPlaceholder: String {
        if hasKey { return L("Paste a new key to replace it", "الصق مفتاح جديد مكانه") }
        return requiresKey ? L("Paste your key", "الصق المفتاح") : L("Optional", "اختياري")
    }

    private func saveKey() {
        let value = state.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        commitBaseURL()
        state.saveFailed = !keys.setKey(value, for: preset.id)
        guard !state.saveFailed else { return }
        state.keyDraft = ""
        // Check the new key right away, when there is a model to try it with.
        if !currentModel.isEmpty, !settings.needsBaseURL(preset) { runTest() }
    }

    // MARK: Model

    @ViewBuilder
    private var modelRows: some View {
        GlowMenu(title: L("Model", "الموديل"), selection: modelBinding, options: modelOptions.map { ($0, $0) })
        // Onboarding keeps the custom model field (OpenRouter's note says to type any id) but leaves out
        // the list refresh for providers that ship suggestions.
        customModelField
        if preset.backend == .codex, !compact { GlowChoice(title: L("Thinking", "التفكير"), selection: $settings.effort, options: AppSettings.efforts(with: settings.effort).map { ($0, AppSettings.effortName($0)) }) }
        if !compact || preset.models.isEmpty { refreshModelsRow }
    }

    private var customModelField: some View {
        LabeledContent(L("Custom model", "موديل تاني")) {
            HStack(spacing: 8) {
                TextField(L("Custom model", "موديل تاني"), text: $state.customModel, prompt: Text(L("Type any model name", "اكتب اسم أي موديل")))
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .textFieldStyle(GlowFieldStyle())
                    .onSubmit(useCustomModel)
                Button(L("Use", "استخدمه"), action: useCustomModel)
                    .disabled(state.customModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var refreshModelsRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button(state.refreshing ? L("Refreshing…", "بحدّث…") : L("Refresh models", "حدّث الموديلات"), action: refreshModels)
                .disabled(state.refreshing || !canList)
                .help(canList ? L("Ask \(preset.shownTitle) which models it offers", "اسأل \(preset.shownTitle) عنده موديلات إيه") : L("Add the key or base URL first", "ضيف المفتاح أو العنوان الأول"))
            modelListStatus
            Spacer(minLength: 0)
        }
        .onAppear(perform: autoRefresh)
    }

    @ViewBuilder
    private var modelListStatus: some View {
        if let error = state.listError {
            Text(shownProblem(error))
                .font(.system(size: 11))
                .foregroundStyle(skin.warningWords)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        } else if !state.fetchedModels.isEmpty {
            Text(L("\(state.fetchedModels.count) models from \(preset.shownTitle).", "\(state.fetchedModels.count) موديل من \(preset.shownTitle)."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        } else if !canList {
            Text(settings.needsBaseURL(preset) ? L("Enter the base URL to list models.", "اكتب عنوان الخدمة عشان تظهر الموديلات.") : L("Add the key to list models.", "ضيف المفتاح عشان تظهر الموديلات."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var modelOptions: [String] {
        var seen = Set<String>()
        return (preset.models + state.fetchedModels + [currentModel]).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private var modelBinding: Binding<String> {
        Binding(get: { currentModel },
                set: { selectModel($0) })
    }

    private func selectModel(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        settings.model = ModelChoice.apiID(preset: preset, model: trimmed)
        state.clearTestResult()
    }

    private func useCustomModel() {
        selectModel(state.customModel)
        state.customModel = ""
    }

    /// Listing works without a key only where the provider's list is public (an explicit models URL) or local.
    private var canList: Bool {
        !settings.needsBaseURL(preset) && (hasKey || !requiresKey || preset.modelsURL != nil)
    }

    private func refreshModels() {
        commitBaseURL()
        let config = settings.apiModelConfig(for: ModelChoice.apiID(preset: preset, model: currentModel),
                                             apiKey: keys.key(for: preset.id))
        guard let config else { return }
        state.refreshModels(config, modelsURL: preset.modelsURL) { names in
            // A local server with no model chosen yet: take the first one it serves.
            if currentModel.isEmpty, let first = names.first { selectModel(first) }
        }
    }

    /// The list loads as soon as it is shown, so new models are there without asking. OpenRouter's hundreds wait
    /// for the button.
    private func autoRefresh() {
        guard preset.isLocal || hasKey && canList && preset.id != ModelPreset.openrouter.id, state.fetchedModels.isEmpty, !state.refreshing, state.listError == nil else { return }
        refreshModels()
    }

    // MARK: Screenshots

    private var imageRow: some View {
        GlowMenu(title: L("Image input", "صور الشاشة للموديل"), selection: Binding(get: { settings.imageMode(for: preset) }, set: { settings.setImageMode($0, for: preset) }),
                 options: ProviderImageMode.allCases.map { ($0, $0.displayName) })
        .help(preset.isTextOnly(model: currentModel)
              ? L("Automatic: \(currentModel) can't read images, so it gets the element list only.", "لوحده: \(currentModel) ما بيقراش صور، فبيوصله وصف اللي على الشاشة بس.")
              : L("Automatic: screenshots are sent when needed; if the model rejects images, Chef Driver falls back to the element list.", "لوحده: الصور بتتبعت وقت الحاجة. ولو الموديل رفضها، بيوصله وصف اللي على الشاشة."))
    }

    // MARK: Test

    private var testRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button(state.testing ? L("Testing…", "بجرّب…") : L("Test connection", "جرّب الاتصال"), action: runTest)
                    .disabled(state.testing || testBlocker != nil)
                if state.testing {
                    ProgressView().controlSize(.small)
                }
                if let blocker = testBlocker, !state.testing {
                    Text(shownProblem(blocker)).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let result = state.testResult {
                Label(shownProblem(result.message), systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(result.ok ? skin.goodWords : skin.badWords)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    /// Why the test can't run yet (nothing to test with).
    private var testBlocker: String? {
        settings.providerSetupProblem(preset, model: currentModel, hasKey: hasKey)?
            .replacingOccurrences(of: L(" in Chef Driver Settings", " من إعدادات شيف درايفر"), with: "")
    }

    private func runTest() {
        commitBaseURL()
        guard let config = settings.apiModelConfig(for: ModelChoice.apiID(preset: preset, model: currentModel),
                                                   apiKey: keys.key(for: preset.id)) else { return }
        state.test(config)
    }
}

extension AppSettings {
    /// One sentence on where the screen goes with this provider, for Settings and onboarding.
    func privacyNote(for preset: ModelPreset) -> String {
        let url = baseURL(for: preset)
        if preset.backend == .codex {
            return L("What Chef Driver sees on screen goes to OpenAI through Codex on this Mac; password fields never do.", "اللي شيف درايفر بيشوفه على الشاشة بيروح لشركة OpenAI عن طريق Codex على الجهاز ده. خانات كلمة السر عمرها ما بتروح.")
        }
        if preset.backend == .openCode {
            return L("With OpenCode, what Chef Driver sees on screen goes through OpenCode to the model's provider (for free models, OpenCode's partners); password fields never are.", "مع OpenCode، اللي شيف درايفر بيشوفه على الشاشة بيروح لصاحب الموديل عن طريقه (وفي الموديلات المجانية، لشركاء OpenCode). خانات كلمة السر عمرها ما بتروح.")
        }
        if preset.isLocal, Self.isLoopback(url) {
            return L("Runs on this Mac: what Chef Driver sees on screen stays on your computer.", "شغال على الجهاز ده: اللي شيف درايفر بيشوفه على الشاشة ما بيخرجش بره.")
        }
        let keyNote = preset.isLocal ? "" : L("Keys are stored in your Keychain. ", "المفاتيح محفوظة في سلسلة المفاتيح. ")
        let destination: String
        if needsBaseURL(preset) {
            destination = L("the server you enter above", "السيرفر اللي هتكتبه فوق")
        } else if preset.isLocal {
            // A local preset pointed at another machine: say where the screen really goes.
            destination = L("the \(preset.shownTitle) server at \(Self.hostDescription(url))", "سيرفر \(preset.shownTitle) على \(Self.hostDescription(url))")
        } else {
            destination = preset.makeConfig(model: lastModel(for: preset), systemPrompt: "", baseURL: url).providerName
        }
        let plainHTTP = url.scheme?.lowercased() == "http" && !Self.isLoopback(url) && !needsBaseURL(preset)
        let transport = plainHTTP ? L(" over an unencrypted (http) connection", " على اتصال مش متشفّر") : ""
        return keyNote + L("With this provider, what Chef Driver sees on screen is sent to \(destination)\(transport); password fields never are.", "مع الخدمة دي، اللي شيف درايفر بيشوفه على الشاشة بيتبعت إلى \(destination)\(transport). خانات كلمة السر عمرها ما بتتبعت.")
    }

    /// `host` or `host:port` of a base URL.
    nonisolated static func hostDescription(_ url: URL) -> String {
        let host = url.host ?? url.absoluteString
        return url.port.map { "\(host):\($0)" } ?? host
    }
}
