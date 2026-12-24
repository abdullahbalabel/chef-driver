import AppKit
import ChefCore

/// The lead of a team: splits a task, starts one agent per part, brings them together to agree, passes their
/// questions to the user and collects the results.
@MainActor
final class TeamRun {
    enum Outcome: Equatable {
        /// One agent is enough for this.
        case solo
        case finished(String)
        case failed(String)
        /// Something came in between: the unfinished parts can go on later. nil: the text tells what it was.
        case broken(String, TaskPlace.Interruption?)
        case stopped
    }

    private let task: String
    private let modelID: String
    private let settings: AppSettings
    private let overlay: OverlayController
    /// What happens, in words ("Basil → Pepper: 45").
    var onEvent: (String) -> Void = { _ in }
    var confirm: (String) async -> Bool = { _ in false }
    /// Who works on it and what each one does; true while they still agree on it.
    var onCrew: ([CalmTeammate], Bool) -> Void = { _, _ in }
    private var crew: [CalmTeammate] = [] { didSet { if crew != oldValue { onCrew(crew, isAgreeing) } } }
    private var isAgreeing = true { didSet { onCrew(crew, isAgreeing) } }
    /// The agents' own output, line by line (tests).
    var onOutput: ((String, String) -> Void)?

    private var agents: [String: Process] = [:]
    private var isStopped = false
    /// Keeps where the team is; nil for a team that is only tried out (`--team`).
    private let keeper: AgentController?
    /// The team goes on after a break.
    private let after: TaskPlace?
    /// The user wants a team for this very task.
    private let asked: Bool
    private var planning: ClaudeSessioning?

    init(task: String, modelID: String, settings: AppSettings, overlay: OverlayController, keeper: AgentController? = nil, after: TaskPlace? = nil, asked: Bool = false) {
        self.task = task
        self.asked = asked
        self.keeper = keeper
        self.after = after?.team?.isEmpty == false ? after : nil
        self.modelID = modelID
        self.settings = settings
        self.overlay = overlay
    }

    // Everybody stands still while the user speaks up

    private var board: TeamBoard?
    private(set) var isHeld = false
    func hold() { guard !isHeld else { return }; isHeld = true; board?.post(TeamNote(kind: .hold, from: TeamScript.lead, to: TeamBoard.everyone, text: "")) }
    func release() { guard isHeld else { return }; isHeld = false; board?.post(TeamNote(kind: .goOn, from: TeamScript.lead, to: TeamBoard.everyone, text: "")) }

    /// The browser a team shares: the one that opens the user's links.
    private static func usualBrowser() -> String {
        let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
        let name = app.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? ""
        return TeamPlan.isBrowser(name) ? name : "Safari"
    }

    func stop() {
        isStopped = true
        planning?.shutdown()
        for agent in agents.values where agent.isRunning { agent.terminate() }
    }

    func run() async -> Outcome {
        let screen = Self.screen()
        var mood = ChefMood.happy
        overlay.stays = true
        ChefFeelings.feel(.thinking)
        let middle = TeamScript(plan: TeamPlan(goal: "", opening: "", members: []), startsAt: 0, screen: screen).seat(-1)
        overlay.moveAgentCursor(to: middle, duration: 0)
        defer {
            overlay.stays = false
            ChefFeelings.feel(mood)
        }
        let plan: TeamPlan
        if let after { plan = after.restOfTeam } else {
            let reply: String
            do { reply = try await ask(TeamPlan.plannerPrompt(browser: Self.usualBrowser(), asked: asked), AgentOptions.memory?.forPlanner(task) ?? task) } catch {
                overlay.hideAgentCursor()
                if !isStopped { mood = .sorry }
                return isStopped ? .stopped : .failed("I couldn't plan this: \(error.localizedDescription)")
            }
            // Told to wait while the plan was made: nobody begins.
            while isHeld, !isStopped { try? await Task.sleep(for: .milliseconds(50)) }
            guard !isStopped else { overlay.hideAgentCursor(); return .stopped }
            guard let split = TeamPlan.parse(reply, goal: task, sharesBrowser: true) else { overlay.hideAgentCursor(); return .solo }
            plan = split
            keeper?.teamBegan(plan)
        }
        /// Who had finished before the break.
        let before = (after?.team ?? []).compactMap { part in part.said.map { (member: part.member, said: $0) } }

        var script = TeamScript(plan: plan, startsAt: Date().timeIntervalSince1970 + 0.9, screen: screen)
        script.after = after
        let board: TeamBoard
        do { board = try TeamBoard.create(script) } catch { return .failed("I couldn't start the team: \(error.localizedDescription)") }
        defer { board.remove() }
        self.board = board
        // What was said before the break is said again: the agents begin a new conversation.
        for part in after?.unfinished ?? [] { for note in part.told { board.post(TeamNote(kind: .tell, from: note.from, to: part.member.name, text: note.text)) } }
        for one in before { board.post(TeamNote(kind: .done, from: one.member.name, to: TeamBoard.everyone, text: one.said)) }
        _ = board.news()
        // An app that was opened for an agent who never touched it is an empty window: it goes again. Everything else
        // stays, because the result is in there, and what the user had open is never touched.
        let began = Date(), alreadyOpen = Set(plan.members.filter { TargetApp.resolve($0.app) != nil }.map(\.name))
        defer {
            for member in plan.members where !alreadyOpen.contains(member.name) && !plan.members.contains(where: { $0.app.lowercased() == member.app.lowercased() && board.wasUsed($0.name) }) {
                guard let app = TargetApp.resolve(member.app), let launched = app.launchDate, launched >= began, launched < began.addingTimeInterval(20), !app.isActive else { continue }
                app.terminate()
            }
        }
        crew = plan.members.reduce(into: []) { $0.append(CalmTeammate(name: $1.name, hue: AgentSkin.hue(for: $1.name, taken: $0.map(\.hue)), job: $1.job, doing: $1.app)) }
        crew += before.map { one in
            var mate = CalmTeammate(name: one.member.name, hue: AgentSkin.hue(for: one.member.name, taken: crew.map(\.hue)), job: one.member.job, doing: "")
            mate.isOver = true
            return mate
        }
        for (i, member) in plan.members.enumerated() {
            onEvent("\(member.name) · \(member.app): \(member.job)")
            do { try start(member, index: i, board: board) } catch { onEvent("\(member.name) couldn't start") }
        }
        let scene = Task { [overlay] in
            await TeamScene.play(script, as: -1, on: overlay)
            overlay.stays = false
            overlay.hideAgentCursor()
            isAgreeing = false
        }

        var results: [String: String] = [:]
        /// Their step wasn't approved by the user, so they stopped.
        var refused: Set<String> = []
        /// Interrupted, and why.
        var left: [String: TaskPlace.Interruption] = [:]
        func isDone(_ note: TeamNote) {
            results[note.from] = note.text
            if note.approved == false { refused.insert(note.from) }
            left[note.from] = note.left.flatMap(TaskPlace.Interruption.init(rawValue:))
            if note.left == nil, !note.text.isEmpty { keeper?.teamDone(note.from, said: note.text) }
        }
        while agents.values.contains(where: \.isRunning) {
            for note in board.news() {
                switch note.kind {
                case .tell:
                    onEvent("\(note.from) → \(note.to): \(note.text)")
                    keeper?.teamTold(from: note.from, to: note.to == TeamBoard.everyone ? nil : note.to, note.text)
                    if let i = crew.firstIndex(where: { $0.name == note.from }) { crew[i].doing = "→ \(note.to): \(note.text)" }
                case .done:
                    isDone(note)
                    onEvent("\(note.from) \(note.left == nil ? "✓" : "stopped:") \(note.text)")
                    if let i = crew.firstIndex(where: { $0.name == note.from }) { (crew[i].isOver, crew[i].failed) = (true, note.approved == false || note.text.isEmpty || note.left != nil) }
                case .ask:
                    let approved = await confirm("\(note.from): \(note.text)")
                    board.post(TeamNote(id: note.id, kind: .answer, from: TeamScript.lead, to: note.from, text: "", approved: approved))
                case .answer, .hold, .goOn: break
                }
            }
            for (name, agent) in agents where !agent.isRunning && results[name] == nil {
                results[name] = "" // stopped without a result: the others mustn't wait for it
                board.post(TeamNote(kind: .done, from: name, to: TeamBoard.everyone, text: "it stopped before finishing", left: TaskPlace.Interruption.failed.rawValue))
                onEvent("\(name) stopped before finishing")
                if let i = crew.firstIndex(where: { $0.name == name }) { (crew[i].isOver, crew[i].failed) = (true, true) }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        for note in board.news() where note.kind == .done && note.from != TeamScript.lead && results[note.from] == nil { isDone(note) }
        scene.cancel()
        guard !isStopped else { return .stopped }
        let lines = before.map { "\($0.member.name): \($0.said)" }
            + plan.members.compactMap { member in results[member.name].flatMap { $0.isEmpty ? nil : "\(member.name): \($0)" } }
        let missing = plan.members.filter { (results[$0.name] ?? "").isEmpty || left[$0.name] != nil }.map(\.name)
        guard missing.isEmpty else {
            mood = .sorry
            let others = missing.map(shownName)
            let last = L("\(others.joined(separator: " and ")) didn't finish.", others.joined(separator: " و") + (others.count > 1 ? " ما خلصوش." : " ما خلّصش."))
            return .broken((lines.map { CalmLook.isArabic ? InArabic.named($0) : $0 } + [last]).joined(separator: "\n"), left.values.first { $0 != .failed } ?? left.values.first)
        }
        if refused.isEmpty { mood = .proud }
        return .finished(lines.joined(separator: "\n"))
    }

    private static func screen() -> CGRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.screens.first
        return screen.map { ScreenGeometry.quartzRect(fromCocoa: $0.visibleFrame) } ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func start(_ member: TeamMember, index: Int, board: TeamBoard) throws {
        let agent = Process()
        agent.executableURL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        agent.arguments = ["--team-member", board.folder.path, "--agent-name", member.name, "--app", member.app, "--model", modelID] + (keeper == nil ? [] : ["--keeps-place"])
        agent.standardInput = FileHandle.nullDevice
        agent.standardError = FileHandle.nullDevice
        if let onOutput {
            let pipe = Pipe()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { handle.readabilityHandler = nil; return }
                let text = String(decoding: data, as: UTF8.self)
                Task { @MainActor in text.split(separator: "\n").forEach { onOutput(member.name, String($0)) } }
            }
            agent.standardOutput = pipe
        } else {
            agent.standardOutput = FileHandle.nullDevice
        }
        try agent.run()
        agents[member.name] = agent
    }

    /// A model with another system prompt and nothing else.
    static func bareSession(system: String, modelID: String, settings: AppSettings, effort: String? = nil) -> ClaudeSessioning? {
        if ModelChoice.apiPreset(for: modelID) != nil {
            guard var config = DebugOptions.apiConfig(for: modelID, baseURL: nil, settings: settings).config else { return nil }
            config.systemPrompt = system
            if let effort, config.backend == .codex { config.reasoningEffort = effort }
            return makeAPISession(config)
        }
        var agent = settings.agentSettings
        (agent.model, agent.effort) = (modelID, effort ?? agent.effort)
        guard var config = ClaudeCLI.makeLaunchConfig(settings: agent) else { return nil }
        config.systemPrompt = system
        let final = config
        return ClaudeSession(configProvider: { final }, prewarmStandby: false)
    }

    /// One question to the selected model, without the screen.
    func ask(_ system: String, _ question: String) async throws -> String {
        struct Problem: LocalizedError { var errorDescription: String? }
        if ModelChoice.apiPreset(for: modelID) == nil { _ = await ClaudeCLI.status(override: settings.claudePath) }
        guard let session = Self.bareSession(system: system, modelID: modelID, settings: settings) else {
            throw ModelChoice.apiPreset(for: modelID) == nil ? ClaudeSessionError.cliNotFound : Problem(errorDescription: DebugOptions.apiConfig(for: modelID, baseURL: nil, settings: settings).problem ?? "no model")
        }
        planning = session
        defer { session.shutdown(); planning = nil }
        var streamed = "", whole = "", isOver = false, problem: String?, seconds = 30.0
        session.eventHandler = { event in
            switch event {
            case let .textDelta(text): streamed += text
            case let .assistant(text, _): whole += text
            case .result: isOver = true
            case .waiting: seconds = 120 // too many requests this minute
            default: break
            }
        }
        session.terminationHandler = { problem = $0 ?? "the model stopped"; isOver = true }
        try session.start()
        try session.send(text: question, imageJPEG: nil, priority: nil)
        let began = ContinuousClock.now
        while !isOver, !isStopped, ContinuousClock.now - began < .seconds(seconds) { try await Task.sleep(for: .milliseconds(25)) }
        if let problem { throw Problem(errorDescription: problem) }
        guard isOver else { throw Problem(errorDescription: "the model didn't answer") }
        return streamed.isEmpty ? whole : streamed
    }

    /// Only this app may start a member: it acts with the app's permissions, whoever launched it.
    static func isChildOfItself() -> Bool {
        func path(_ pid: pid_t) -> String? {
            var buffer = [CChar](repeating: 0, count: 4096)
            return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
        }
        guard let own = path(getpid()), let parent = path(getppid()) else { return false }
        return own == parent
    }
}
