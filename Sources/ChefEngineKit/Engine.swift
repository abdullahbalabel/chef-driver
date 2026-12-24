import ChefCore
import Foundation

/// The agent loop behind a desktop host: takes the host's messages, runs tasks, reports back.
@MainActor
public final class Engine: AgentUI {
    public static let protocolVersion = 1

    let host: DesktopHost
    private let perception: HostPerception
    private let executor: HostExecutor
    private(set) var settings = EngineSettings()
    var controller: AgentController!
    private let openTalk = OpenTalk()
    /// Decides what heard words are for, unless the user turned that off.
    let understanding = Understanding()
    private var microphoneIsOn = false
    let desk = RoutineDesk()
    private var pickedUp = false
    private var clock: Task<Void, Never>?
    /// The model that splits a task, while it thinks.
    var planner: ClaudeSessioning?
    /// The host's front app, from its last `front` message, for instant commands.
    private var frontBundle: String?

    public init(host: DesktopHost, session: ClaudeSessioning? = nil) {
        HostPlatform.current = .windows
        self.host = host
        perception = HostPerception(host: host)
        executor = HostExecutor(host: host, perception: perception)
        let session = session ?? SwitchingSession(settings: { [weak self] in self?.settings ?? EngineSettings() }, codexPath: { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.codexPath()
        })
        controller = AgentController(session: session, perception: perception, executor: executor, ui: self,
                                     settings: { [weak self] in self?.settings.agent ?? AgentSettings() })
        controller.memory = { [weak self] in self?.settings.memory }
        controller.frontmostBundleID = { [weak self] in self?.frontBundle }
        controller.placeFile = { [weak self] in self?.settings.place }
        controller.onEnded = { [weak self] ending, place, said in
            guard let self else { return }
            self.desk.ended(ending, place, said, waits: self.controller.place?.interrupted != nil && self.controller.place?.interrupted != .stopped)
        }
        controller.goOnWithTeam = { [weak self] place in self?.host.notify("teamGoesOn", ["text": place.task]) }
        understanding.makeSession = { [weak self] in self?.quickSession(system: $0) }
        controller.designer = ResultDesigner { [weak self] in self?.quickSession(system: $0) }
        understanding.moment = { [weak self] in self.map { $0.controller.heardMoment(routines: $0.desk.book?.routines ?? []) } ?? HeardMoment() }
        understanding.onRequest = { [weak self] in self?.controller.understood = ($0, $1) }
        desk.askValue = { [weak self] question, suggestion in
            self?.openTalk.valueQuestion = question
            self?.openTalk.suggestion = suggestion
            let answer = try? await self?.host.call("askValue", ["question": question, "suggestion": suggestion])
            return RoutineDesk.answer(answer?["text"] as? String ?? "", suggestion: suggestion)
        }
        desk.saveNow = { [weak self] in self?.save(as: $0) }
        desk.say = { [weak self] in self?.agentSaid($0) }
        desk.begin = { [weak self] task, place in self?.controller.start(task, place: place) }
        desk.changed = { [weak self] in guard let self else { return }; self.host.notify("routines", self.desk.all()) }
    }

    /// Where Codex is. The host looks: the ChatGPT app from the Store can only be found through Windows.
    func codexPath() async throws -> String {
        let found = try await host.call("codex", [:])
        if let path = found["path"] as? String { return path }
        throw found["old"] as? Bool == true ? CodexError.tooOld : CodexError.notInstalled
    }

    /// Handles one message from the host.
    public func receive(_ message: [String: Any]) async {
        switch message["type"] as? String {
        case "configure":
            let before = settings
            settings = EngineSettings(json: message)
            if [before.provider, before.model, before.claudePath, before.apiKey] != [settings.provider, settings.model, settings.claudePath, settings.apiKey] || before.baseURL != settings.baseURL { understanding.renew() }
            understanding.use(microphoneIsOn && settings.understands)
            executor.shortWay = settings.usesShortWay
            executor.keepsPlace = !settings.worksAlone && settings.splitScreen
            perception.canvasLongEdge = settings.screenshotWidth
            controller.settingsChanged()
            desk.use(folder: settings.routinesFolder)
            if settings.place != nil, settings.worksAlone, !pickedUp { pickedUp = true; controller.pickUpPlace() }
            if !settings.routinesFolder.isEmpty, clock == nil { watchClock() }
        case "route": route(message["text"] as? String ?? "", id: JSON.int(message["id"]) ?? 0, isBusy: message["busy"] as? Bool ?? false)
        case "goOn": controller.goOn()
        case "forgetPlace": controller.forgetPlace()
        case "sleep": controller.suspend((message["why"] as? String).flatMap(TaskPlace.Interruption.init(rawValue:)) ?? .sleep)
        case "woke": controller.pickUpPlace()
        case "panelClosed": controller.panelClosed()
        case "panelKept": controller.panelKept()
        case "routines": host.notify("routines", desk.all())
        case "editRoutine": desk.edited(message["routine"])
        case "removeRoutine": desk.remove(message["routine"] as? String ?? "")
        case "runRoutine":
            guard let routine = desk.book?.routines.first(where: { $0.id == message["routine"] as? String }), !controller.phase.isBusy,
                  await desk.start(routine, rest: message["rest"] as? String ?? "", bySchedule: message["bySchedule"] as? Bool ?? false) else { host.notify("notStarted", [:]); return }
        case "submit":
            frontBundle = message["frontBundle"] as? String
            // An agent of a team whose part was interrupted goes on with it.
            if !settings.worksAlone, !controller.phase.isBusy, var left = settings.place?.load() {
                left.interrupted = left.interrupted ?? .closed
                controller.start(left.task, place: left)
                return
            }
            controller.submit(message["text"] as? String ?? "", source: message["voice"] as? Bool == true ? .voice : .typed)
        case "stop":
            if message["said"] as? Bool != true { understanding.stopped() } // said aloud, it has seen to that itself
            controller.stop()
        case "newConversation": controller.newConversation()
        case "prewarm": controller.prewarm()
        case "talk": talk(message)
        case "userTookOver": controller.userTookOver()
        case "userResumed": controller.userResumed()
        case "providers":
            host.notify("providers", ["providers": Self.providers()])
            await refreshClaudeModels()
        case "test": await test(EngineSettings(json: message))
        case "claudeStatus": await claudeStatus(path: message["claudePath"] as? String ?? "")
        case "models": await listModels(EngineSettings(json: message))
        case "plan":
            controller.settleResult()
            let screen = JSON.rect(message["screen"]) ?? CGRect(x: 0, y: 0, width: 1920, height: 1080)
            if message["goesOn"] as? Bool == true, let left = controller.place, left.team?.isEmpty == false { goOn(left, screen: screen, split: message["split"] as? Bool ?? true) } else { await plan(message["text"] as? String ?? "", screen: screen, browser: message["browser"] as? String ?? "Microsoft Edge", asked: message["asked"] as? Bool ?? false, split: message["split"] as? Bool ?? true) }
        case "teamDone": controller.teamDone(message["name"] as? String ?? "", said: message["said"] as? String ?? "")
        case "teamTold": controller.teamTold(from: message["from"] as? String ?? "", to: message["to"] as? String, message["text"] as? String ?? "")
        case "teamWindow": if let window = JSON.int(message["window"]) { controller.teamWorks(message["name"] as? String ?? "", in: window) }
        case "teamLeft": controller.teamLeft((message["why"] as? String).flatMap(TaskPlace.Interruption.init(rawValue:)), problem: message["problem"] as? String ?? "")
        case "teamFinished":
            if message["ok"] as? Bool == true {
                controller.teamOver(message["text"] as? String ?? "", result: message["result"] as? String ?? "")
                desk.finishedByTeam(message["text"] as? String ?? "", message["result"] as? String ?? "")
                controller.showResult(message["result"] as? String ?? "", of: message["text"] as? String ?? "")
            }
            settings.memory?.finished(message["text"] as? String ?? "", result: message["result"] as? String ?? "")
        case "stopPlanning": planner?.shutdown(); planner = nil
        case "told": executor.told(by: message["from"] as? String ?? "", message["text"] as? String ?? "")
        case "shutdown": understanding.stopped(); understanding.use(false); controller.quit()
        default: host.notify("log", ["text": "unknown message \(message["type"] as? String ?? "?")"])
        }
    }

    /// What the user's words are for: a routine, the open panel, the task that waits, or simply a new task. The host asks
    /// before it starts anything.
    private func route(_ text: String, id: Int, isBusy: Bool) {
        func answer(_ kind: String, _ more: [String: Any] = [:]) { host.notify("routed", ["id": id, "kind": kind].merging(more) { $1 }) }
        // Written while he, or his team, works: the same orders as said aloud.
        if isBusy, let order = SpokenOrder.written(text) {
            switch order {
            case .stop: return answer("stop")
            case .wait: return answer("wait")
            case .goOn: return answer("onWithIt")
            default: break
            }
        }
        if let said = controller.progress(askedWith: text) {
            host.notify("progress", ["text": said])
            controller.release()
            return answer("progress")
        }
        switch desk.route(text, controller: controller) {
        case .task: answer("task")
        case .closePanel: controller.panelClosed(); host.notify("panel", ["close": true]); answer("handled")
        case .keepPanel: host.notify("panel", ["keep": true]); answer("handled")
        case .leaveIt: controller.forgetPlace(); answer("handled")
        case .goOn: answer("goOn")
        case let .run(routine, rest): answer("routine", ["routine": routine.id, "name": routine.name, "rest": rest])
        case .save(let name): answer("handled"); save(as: name)
        case .saveWhenDone(let name):
            agentSaid(desk.saveWhenDone(as: name))
            controller.release()
            answer("handled")
        }
    }

    private func save(as name: String) {
        Task { [weak self] in
            guard let self else { return }
            self.agentSaid(await self.desk.save(as: name) { try await self.ask($0, $1) })
        }
    }

    /// Looks a few times a minute whether a routine's time has come. The host says when it can start.
    private func watchClock() {
        clock = Task { [weak self] in
            while !Task.isCancelled {
                if let self, !self.controller.phase.isBusy, !self.desk.isPreparing, let routine = self.desk.book?.due() { self.host.notify("routineDue", ["routine": routine.id, "name": routine.name]) }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    /// The open conversation. The host turns speech into text on this computer and asks here what it means; words that
    /// aren't for Chef end here.
    private func talk(_ message: [String: Any]) {
        let text = message["text"] as? String ?? ""
        switch message["what"] as? String {
        case "mode":
            openTalk.always = message["always"] as? Bool ?? false
            host.notify("hints", ["name": [ChefName.hint(arabic: true), ChefName.hint(arabic: false)], "orders": [SpokenOrder.hint(arabic: true), SpokenOrder.hint(arabic: false)], "break": [SpokenOrder.breakHint(arabic: true), SpokenOrder.breakHint(arabic: false)], "start": [SpokenOrder.startHint(arabic: true), SpokenOrder.startHint(arabic: false)],
                                  "words": [VoiceApproval.hint(arabic: true), VoiceApproval.hint(arabic: false)]])
        // The microphone was turned on or off.
        case "ears":
            microphoneIsOn = message["on"] as? Bool ?? false
            understanding.use(microphoneIsOn && settings.understands)
        case "busy": openTalk.busy = message["busy"] as? Bool ?? false
        // The first second of something said while he sleeps: is it his name?
        case "head":
            let called = openTalk.hears(text, chefSays: message["chefSays"] as? String)
            var params: [String: Any] = ["id": JSON.int(message["id"]) ?? 0, "called": called, "near": !called && (ChefName.isNear(text) || message["chefSays"] is String && ChefName.isBeginning(text))]
            if called, ChefName.isAtEnd(text) { params["last"] = true }
            if called, openTalk.wokeWithoutName { params["onlyOrder"] = true }
            // Or a yes or no to the plan he is still reading out?
            if let says = message["chefSays"] as? String, let yes = openTalk.answers(text, chefSays: says) { params["answer"] = yes ? "yes" : "no" }
            host.notify("named", params)
        // How long a silence is the end of these words.
        case "pause":
            let pause = SpeechPause.enough(after: text, setting: JSON.double(message["setting"]) ?? 0.9, early: message["early"] as? Bool ?? false, spokenFor: JSON.double(message["spokenFor"]) ?? 0, goesOn: message["goesOn"] as? Bool ?? false)
            host.notify("named", ["id": JSON.int(message["id"]) ?? 0, "called": false, "pause": openTalk.isTheWord(text) ? min(pause, SpeechPause.breath) : pause])
        case "asks":
            var params: [String: Any] = ["id": JSON.int(message["id"]) ?? 0]
            if let word = openTalk.asks(text).word { (params["arabic"], params["english"]) = (word.arabic, word.english) }
            host.notify("approval", params)
        case "called": _ = openTalk.hears("يا شيف") // by a click
        case "value": openTalk.wantsValue = message["asks"] as? Bool ?? false
        case "answered": openTalk.askedNoMore()
        case "quiet": openTalk.answered()
        case "sleep": openTalk.sleep()
        case "hold": controller.hold()
        // The host acted on an order over his own words.
        case "obeyed": understanding.obey(text == "stop" ? .stop : text == "goOn" ? .goOn : .wait)
        case "goOn": controller.release()
        case "heard":
            let heard = OpenTalk.Heard(text, called: message["called"] as? Bool ?? false, open: message["open"] as? Bool ?? false, chefSays: message["chefSays"] as? String, justSaid: message["justSaid"] as? String, gap: JSON.double(message["gap"]))
            let told = openTalk.clearOrder(in: heard)
            understanding.hear(heard, talk: openTalk) { [weak self] in self?.tell($0, id: JSON.int(message["id"]), told: told) }
        default: break
        }
    }

    /// `id`: which of the things that were heard. A clear one is answered before one that is still being weighed.
    /// `told`: a clear order was in it, also when there was nothing for it to be about.
    private func tell(_ order: OpenTalk.Order, id: Int?, told: SpokenOrder?) {
        var params: [String: Any] = [:]
        if let id { params["id"] = id }
        if let told { params["told"] = "\(told)" }
        switch order {
        case .ignore: params["order"] = "ignore"
        case .listen: params["order"] = "listen"
        case .ask(let words): (params["order"], params["text"]) = ("ask", words)
        case .stop: params["order"] = "stop"
        case .goOn: params["order"] = "goOn"
        case .approve: params["order"] = "approve"
        case .decline: params["order"] = "decline"
        case .unclear: params["order"] = "unclear"
        case .tryAgain(let clickOnly): (params["order"], params["clickOnly"]) = ("tryAgain", clickOnly)
        }
        params["awake"] = openTalk.isAwake()
        params["awakeFor"] = openTalk.awakeFor()
        if openTalk.waits { (params["wait"], params["waitFor"]) = (true, openTalk.waitsFor) }
        host.notify("order", params)
    }

    /// Claude Code's own list. The host gets the providers again when it says something new.
    private func refreshClaudeModels() async {
        let models = await ClaudeModels.ask(claudePath: settings.claudePath)
        guard !models.isEmpty, models != ClaudeModels.known else { return }
        ClaudeModels.known = models
        host.notify("providers", ["providers": Self.providers()])
        controller.settingsChanged()
    }

    static func providers() -> [[String: Any]] {
        let choices = ClaudeModels.choices()
        let claude: [String: Any] = [
            "id": "claude", "title": "Claude Code (your Claude subscription)", "defaultModel": "haiku",
            "models": choices.map(\.id), "titles": Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0.title) }), "needsKey": false, "customURL": false, "local": false,
            "note": "Install Claude Code, run claude once in a terminal and sign in. No API key needed.",
        ]
        return [claude] + ModelPreset.all.map { preset in
            var entry: [String: Any] = [
                "id": preset.id, "title": preset.title, "defaultModel": preset.defaultModel, "models": preset.models,
                "needsKey": preset.needsAPIKey, "customURL": preset.allowsCustomBaseURL, "local": preset.isLocal,
                "baseURL": preset.baseURL.absoluteString, "note": preset.setupNote,
            ]
            if let help = preset.keyHelpURL { entry["keyURL"] = help.absoluteString }
            return entry
        }
    }

    private func test(_ settings: EngineSettings) async {
        let ok: Bool
        let text: String
        if settings.preset?.backend == .codex {
            let result = await CodexCLI.check(path: codexPath)
            (ok, text) = (result.ok, result.message)
        } else if let config = settings.apiConfig(), config.backend != .openCode {
            let result = await HTTPModelSession.testConnection(config)
            (ok, text) = (result.ok, result.message)
        } else if settings.preset != nil {
            let path = await OpenCodeCLI.resolve()
            (ok, text) = (path != nil, path == nil ? "OpenCode isn't installed. Get it from opencode.ai." : "OpenCode is installed.")
        } else {
            let status = await ClaudeCLI.status(override: settings.claudePath)
            (ok, text) = (status.isInstalled && status.loggedIn, status.detail ?? (status.loggedIn ? "Signed in" : "Not signed in"))
        }
        host.notify("testResult", ["ok": ok, "text": text, "arabic": InArabic.problem(text)])
    }

    /// Whether Claude Code is there and signed in, for Setup and Settings.
    private func claudeStatus(path: String) async {
        let status = await ClaudeCLI.status(override: path)
        var params: [String: Any] = ["installed": status.isInstalled, "signedIn": status.loggedIn]
        if let v = status.cliPath { params["path"] = v }
        if let v = status.version { params["version"] = v }
        if let v = status.detail { (params["text"], params["arabic"]) = (v, InArabic.problem(v)) }
        host.notify("claudeStatus", params)
    }

    private func listModels(_ settings: EngineSettings) async {
        do {
            var models = settings.preset == nil ? ClaudeModels.choices().map(\.id) : []
            if settings.preset?.backend == .codex { models = try await CodexCLI.listModels(path: codexPath) }
            else if let preset = settings.preset, let config = settings.apiConfig(), config.backend != .openCode {
                models = config.backend == .ollama ? await HTTPModelSession.ollamaModels(baseURL: config.baseURL)
                    : try await HTTPModelSession.listModels(config, modelsURL: preset.modelsURL)
            }
            host.notify("models", ["provider": settings.provider, "models": models])
        } catch {
            host.notify("models", ["provider": settings.provider, "models": [String](), "error": error.localizedDescription, "text": error.localizedDescription, "arabic": InArabic.problem(error.localizedDescription)])
        }
    }

    // MARK: AgentUI

    public func agentPhaseChanged(_ phase: AgentPhase) {
        var params: [String: Any] = ["busy": phase.isBusy]
        switch phase {
        case .idle: params["phase"] = "idle"
        case .starting: params["phase"] = "starting"
        case .thinking: params["phase"] = "thinking"
        case .acting: params["phase"] = "acting"
        case .confirming: params["phase"] = "confirming"
        case .paused: params["phase"] = "paused"
        case .error(let text):
            params["phase"] = "error"
            (params["text"], params["arabic"]) = (text, InArabic.problem(text))
        }
        host.notify("phase", params)
    }

    public func agentActivity(_ text: String?) { host.notify("activity", Self.both(text ?? "")) }
    public func agentSaid(_ text: String) { understanding.said(text); host.notify("said", ["text": text]) }
    public func agentError(_ text: String) { host.notify("error", Self.wrong(text)) }
    public func agentTaskStarted(_ instruction: String) { executor.taskStarted(); host.notify("taskStarted", ["text": instruction]) }

    /// What went wrong, for an interface in either language.
    private static func wrong(_ text: String) -> [String: Any] { ["text": text, "arabic": InArabic.problem(text)] }

    /// The sentence, and its Arabic when it is one of the app's own.
    private static func both(_ text: String) -> [String: Any] {
        var params: [String: Any] = ["text": text]
        if let arabic = InArabic.of(text) { params["arabic"] = arabic }
        return params
    }

    /// Anything but a clear yes from the host counts as no.
    public func agentConfirm(_ question: String) async -> Bool {
        // A routine with limits set before: only what the screen itself proves to be inside them goes ahead.
        if question != AgentController.planQuestion, let routine = desk.current, routine.approval == .limits,
           RoutineLimits.allows(question, routine: routine, screen: await perception.observe(includeScreenshot: false)) {
            desk.approved(question, inAdvance: true)
            return true
        }
        let answer = try? await host.call("confirm", Self.both(question))
        let approved = answer?["approved"] as? Bool == true
        if approved { desk.approved(question, inAdvance: false) }
        return approved
    }

    public func agentPlace(_ place: TaskPlace?, aloud: String, goesOn: Bool) {
        guard let place else { return host.notify("place", [:]) }
        var params: [String: Any] = ["steps": place.steps.map { ["text": $0.text, "done": $0.done, "note": $0.note ?? ""] as [String: Any] }, "at": place.current, "task": place.task, "aloud": aloud]
        if let why = place.interrupted { (params["interrupted"], params["goesOn"]) = (why.rawValue, goesOn) }
        if let name = place.routineName { params["routine"] = name }
        host.notify("place", params)
    }

    public func agentPanel(_ panel: AnswerPanel?) {
        host.notify("panel", panel.map { ["panel": RoutineDesk.json($0)] } ?? ["close": true])
    }

    public func agentMetrics(_ m: TurnMetrics) {
        var params: [String: Any] = [:]
        if let v = m.firstTokenMs { params["firstTokenMs"] = v }
        if let v = m.firstActionMs { params["firstActionMs"] = v }
        if let v = m.turnMs { params["turnMs"] = v }
        if let v = m.perceptionMs { params["perceptionMs"] = v }
        host.notify("metrics", params)
    }
}
