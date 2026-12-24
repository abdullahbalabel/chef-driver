import AppKit
import ChefCore

/// This agent's place in a team: it plays its part while they agree on the plan, passes messages, and shows both on screen.
@MainActor
final class TeamLink {
    static var shared: TeamLink?

    let board: TeamBoard
    let script: TeamScript
    let index: Int
    var member: TeamMember { script.plan.members[index] }
    var name: String { member.name }
    var overlay: OverlayController?

    /// Told to this agent and not read by its model yet.
    private var inbox: [TeamNote] = []
    private var lastTold: [String: String] = [:]
    private var finished: [String: String] = [:]
    /// Teammates whose part was interrupted.
    private var broken: [String: TaskPlace.Interruption] = [:]
    /// What this agent waits for comes only after the break: he keeps his place and stops too.
    var onBreak: (TaskPlace.Interruption) -> Void = { _ in }
    /// Everybody, also those who had finished before a break.
    private var names: [String] { script.after?.team?.map(\.member.name) ?? script.plan.members.map(\.name) }
    /// Where he keeps what he did; nil when the lead keeps nothing either.
    var placeFile: TaskPlaceFile? { CommandLine.arguments.contains("--keeps-place") ? AgentOptions.placeFile.part(name) : nil }
    private var answers: [String: Bool] = [:]
    private var reader: Timer?

    /// Joins the team whose folder is `folder`. nil when there is no such team or agent.
    init?(folder: String, name: String?) {
        board = TeamBoard(folder: URL(fileURLWithPath: folder, isDirectory: true))
        guard let script = board.script, let index = script.plan.members.firstIndex(where: { $0.name == name }) else { return nil }
        self.script = script
        self.index = index
        Stage.isOn = true
        Stage.opensAt = script.endsAt
        AgentRegion.sharedPoint = CGPoint(x: script.screen.midX, y: script.screen.midY)
        AgentRegion.fix(index: index, count: script.plan.members.count)
        ChefFeelings.isHeld = true
        reader = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
    }

    /// The user speaks up: everybody stands still.
    private(set) var isHeld = false
    var onHold: (Bool) -> Void = { _ in }

    /// It works in its app from now on: the lead won't close it at the end.
    func markUsed() { board.markUsed(name) }

    /// This agent's window, ready when the work starts: the one that is open already, or a new one when a teammate has that.
    /// An app that isn't running opens behind the others while they talk.
    func openApp() async {
        WindowPlace.start() // also for a window that comes later
        let launched = TargetApp.resolve() == nil
        if launched {
            await AppLauncher().openQuietly(member.app)
            for _ in 0..<40 where TargetApp.resolve()?.isFinishedLaunching != true { try? await Task.sleep(for: .milliseconds(100)) }
        }
        guard let app = TargetApp.resolve() else { return }
        await OwnWindow.find(in: app, on: board, launched: launched)
        if OwnWindow.element != nil { Stage.place() }
    }

    // MARK: Messages

    private func read() {
        if getppid() == 1 { exit(1) } // the lead is gone
        for note in board.news() where note.from != name {
            switch note.kind {
            case .tell where note.to == name || note.to == TeamBoard.everyone:
                inbox.append(note)
                lastTold[note.from] = note.text
                receive(note)
            case .done:
                finished[note.from] = note.text
                broken[note.from] = note.left.flatMap(TaskPlace.Interruption.init(rawValue:))
            case .answer where note.to == name: answers[note.id] = note.approved ?? false
            case .hold: isHeld = true; onHold(true)
            case .goOn: isHeld = false; onHold(false)
            default: break
            }
        }
    }

    /// Finds a teammate by what the model wrote.
    private func teammate(_ raw: String) -> String? {
        let key = raw.trimmingCharacters(in: CharacterSet(charactersIn: "@:,\"' ")).lowercased()
        if ["all", "everyone", "team"].contains(key) { return TeamBoard.everyone }
        return names.first { $0 != name && $0.lowercased() == key }
    }

    /// Nobody talks over the agreement on screen.
    func untilAgreed() async throws {
        let wait = script.endsAt + 0.5 - Date().timeIntervalSince1970
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
    }

    /// nil when sent, else what is wrong.
    func tell(_ raw: String, _ text: String) -> String? {
        guard let to = teammate(raw) else {
            return "there is no teammate called \(raw). Yours: " + names.filter { $0 != name }.joined(separator: ", ")
        }
        if script.after != nil, finished[to] != nil, broken[to] == nil { return "\(to) has finished and doesn't need it" }
        board.post(TeamNote(kind: .tell, from: name, to: to, text: text))
        let others = to == TeamBoard.everyone ? script.plan.members.map(\.name).filter { $0 != name } : [to]
        let places = others.compactMap(place(of:))
        overlay?.look(at: places.first, for: 1.6)
        overlay?.speak((to == TeamBoard.everyone ? "" : "@\(to)  ") + text, for: max(2.6, min(5, 1.6 + Double(text.count) / 22)))
        for place in places { overlay?.sendNote(to: place) }
        return nil
    }

    /// Waits until `raw` (or anyone, when nil) told this agent something it hasn't read. nil when it did, else why not.
    func hear(_ raw: String?) async throws -> String? {
        let from = raw.flatMap(teammate).flatMap { $0 == TeamBoard.everyone ? nil : $0 }
        overlay?.look(at: from.flatMap(place(of:)), for: 60)
        defer { overlay?.look(at: nil, for: 0) }
        for _ in 0..<900 {
            if inbox.contains(where: { from == nil || $0.from == from }) { return nil }
            if let why = from.map({ broken[$0] }) ?? (finished.count >= names.count - 1 ? broken.values.first : nil) {
                onBreak(why)
                return "the team was interrupted"
            }
            if let from, let last = finished[from] {
                return "\(from) has finished and won't say more. \(lastTold[from].map { "It told you: “\($0)”" } ?? "Its result: “\(last)”")"
            }
            if finished.count >= names.count - 1 { return "your teammates have all finished; nobody will say more" }
            try await Task.sleep(for: .milliseconds(80))
        }
        return "\(from ?? "nobody") said anything for a long time; ask, or go on without it"
    }

    /// What teammates said since the last look, for the next <screen>.
    func takeInbox() -> [String] {
        defer { inbox.removeAll() }
        return inbox.map { "\($0.from) told you: “\($0.text)”" }
    }

    /// Passes a question to the user through the lead and waits for the decision.
    func ask(_ question: String) async -> Bool {
        let note = TeamNote(kind: .ask, from: name, to: TeamScript.lead, text: question)
        board.post(note)
        overlay?.speak(CalmWords.of(question, CalmLook.isArabic), for: 6)
        while answers[note.id] == nil {
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return false }
        }
        return answers[note.id] ?? false
    }

    /// `refused`: the user didn't approve a step, so it stopped there.
    /// `left`: it was interrupted before its part was done.
    func finish(_ result: String, refused: Bool, left: TaskPlace.Interruption? = nil) {
        if !board.wasUsed(name) { OwnWindow.closeUnused() }
        if let left, !refused { return board.post(TeamNote(kind: .done, from: name, to: TeamBoard.everyone, text: result, left: left.rawValue)) }
        board.post(TeamNote(kind: .done, from: name, to: TeamBoard.everyone,
                            text: refused ? InArabic.told("stopped, because you didn't approve that step", CalmLook.speaksArabic) : result, approved: refused ? false : nil))
    }

    // MARK: On screen

    private func place(of name: String) -> CGPoint? {
        AgentRegistry.live().first { $0.name == name && $0.working }.flatMap { record in
            record.x.flatMap { x in record.y.map { CGPoint(x: x, y: $0) } }
        }
    }

    /// The card is on its way: when it lands he looks up, nods and says he has it.
    private func receive(_ note: TeamNote) {
        guard let overlay else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(0, note.at + OverlayController.noteFlight - Date().timeIntervalSince1970)))
            overlay.look(at: place(of: note.from), for: 1.6)
            overlay.nod()
            let arabic = note.text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
            overlay.speak(arabic ? "وصلت يا \(note.from)" : "Got it, \(note.from)!", for: 1.5)
        }
    }

    /// Everyone stands together, listens to whoever speaks, nods, and flies to his own part of the screen.
    func agree() async {
        guard let overlay else { return }
        await TeamScene.play(script, as: index, on: overlay)
        ChefFeelings.isHeld = false
        ChefFeelings.feel(.focused)
        if let home = AgentRegion.current {
            overlay.moveAgentCursor(to: CGPoint(x: home.midX, y: home.minY + min(home.height * 0.35, 260)), duration: 0.6)
        }
    }
}

/// The moment the team agrees on the plan.
@MainActor
enum TeamScene {
    static func play(_ script: TeamScript, as index: Int, on overlay: OverlayController) async {
        func until(_ t: Double) async {
            let wait = script.startsAt + t - Date().timeIntervalSince1970
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        }
        await until(index < 0 ? 0 : 0.08 + 0.09 * Double(index))
        overlay.stays = true
        ChefFeelings.feel(.happy)
        let seat = script.seat(index)
        overlay.moveAgentCursor(to: seat, duration: overlay.agentCursorPoint == nil ? 0 : 0.4)
        for turn in script.turns {
            await until(turn.start)
            guard Date().timeIntervalSince1970 < script.startsAt + turn.start + turn.length else { continue } // joined late
            if turn.speaker == index {
                overlay.look(at: index < 0 ? CGPoint(x: seat.x, y: seat.y + 300) : script.seat(-1), for: turn.length)
                overlay.speak(turn.text, for: turn.length - 0.1)
            } else {
                overlay.look(at: script.seat(turn.speaker), for: turn.length)
                if turn.speaker < 0 {
                    await until(turn.start + turn.length - 0.45)
                    overlay.nod()
                }
            }
        }
        await until(script.endsAt - script.startsAt - 0.3)
        overlay.look(at: nil, for: 0)
        overlay.nod()
        await until(script.endsAt - script.startsAt)
    }
}
