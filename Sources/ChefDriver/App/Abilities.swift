import AppKit
import ChefCore

/// Longer tasks that go on after a break, routines, and answers to look at: how the app joins them to the agent.
extension AppDelegate {
    var desk: RoutineDesk { RoutineStore.shared.desk }

    func wireAbilities() {
        AgentOptions.teamNext = false // pressed before the last quit: that task never came
        agent.placeFile = { AgentOptions.placeFile }
        agent.onEnded = { [weak self] ending, place, said in
            guard let self else { return }
            let why = self.agent.place?.interrupted
            self.desk.ended(ending, place, said, waits: why != nil && why != .stopped)
            self.panel.offerToKeep(ending == .done && self.panel.wasRealWork)
        }
        agent.goOnWithTeam = { [weak self] place in self?.startTeam(place.task, source: .typed, after: place) }
        desk.saveNow = { [weak self] in self?.save(as: $0) }
        desk.say = { [weak self] in self?.uiFanout.agentSaid($0) }
        desk.begin = { [weak self] task, place in self?.agent.start(task, place: place) }
        desk.askValue = { [weak self] question, guess in await self?.askValue(question, guess: guess) }
        panel.onGoOn = { [weak self] in self?.agent.goOn() }
        panel.onLeaveIt = { [weak self] in self?.agent.forgetPlace() }
        panel.answer.onClosed = { [weak self] in self?.agent.panelClosed() }
        panel.answer.onKept = { [weak self] in self?.agent.panelKept() }
        RoutineStore.shared.run = { [weak self] in self?.runRoutine($0) }
        uiFanout.allows = { [weak self] question in
            guard let self, question != AgentController.planQuestion, let routine = self.desk.current, routine.approval == .limits else { return false }
            // Only what the screen itself proves to be inside the limits goes ahead.
            return RoutineLimits.allows(question, routine: routine, screen: await self.perception.observe(includeScreenshot: false))
        }
        uiFanout.onApproved = { [weak self] in self?.desk.approved($0, inAdvance: $1) }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.breakTeam(.sleep); self?.agent.suspend() } }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(6)) // the network comes back later than the screen
                while self?.isLocked == true { try? await Task.sleep(for: .seconds(1)) }
                self?.agent.pickUpPlace()
            }
        }
        // Looks a few times a minute whether a routine's time has come.
        Task { [weak self] in
            while let self {
                self.startDueRoutine()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        agent.pickUpPlace()
    }

    /// What the user's words are for: an answer he waits for, a routine, the open panel, the task that waits. True when
    /// that is done with them; otherwise they are a task.
    func routed(_ text: String, source: InputSource) -> Bool {
        if panel.asksValue { panel.giveValue(text); return true }
        panel.answer.stay()
        let what = desk.route(text, controller: agent)
        if case .saveWhenDone(let name) = what { uiFanout.agentSaid(desk.saveWhenDone(as: name)); agent.release(); return true }
        guard team == nil else { return false }
        switch what {
        case .task: return false
        case .closePanel: panel.answer.close()
        case .keepPanel: panel.answer.keep()
        case .goOn: agent.goOn()
        case .leaveIt: agent.forgetPlace()
        case let .run(routine, rest): runRoutine(routine, rest: rest)
        case .save(let name): save(as: name)
        case .saveWhenDone: break
        }
        return true
    }

    private func save(as name: String) {
        Task { [weak self] in
            guard let self else { return }
            let run = TeamRun(task: "", modelID: self.settings.model, settings: self.settings, overlay: self.overlay)
            self.uiFanout.agentSaid(await self.desk.save(as: name) { try await run.ask($0, $1) })
        }
    }

    func runRoutine(_ routine: Routine, rest: String = "", bySchedule: Bool = false) {
        guard !agent.phase.isBusy, team == nil else { return panel.agentError("I'm still busy with another task.") }
        if bySchedule { speaker.wrote() } else { _ = AgentOptions.takeTeamNext() } // nobody talked to him: that is no spoken task
        Task { [weak self] in _ = await self?.desk.start(routine, rest: rest, bySchedule: bySchedule) }
    }

    private func startDueRoutine() {
        guard !agent.phase.isBusy, team == nil, !desk.isPreparing, !panel.hasPendingConfirmation, !isLocked, onboarding == nil, let routine = desk.book?.due() else { return }
        runRoutine(routine, bySchedule: true)
    }

    private func askValue(_ question: String, guess: String) async -> String? {
        ChefFeelings.feel(.asking)
        defer { ChefFeelings.feel(.happy) }
        conversation.asksForValue(question, guess: guess)
        // Nobody there: a routine that started by itself doesn't wait for ever.
        let limit = Task { [weak self] in try? await Task.sleep(for: .seconds(600)); if !Task.isCancelled { self?.panel.giveValue(nil) } }
        defer { limit.cancel(); conversation.gotValue() }
        return await panel.askValue(question, guess: guess).flatMap { RoutineDesk.answer($0, suggestion: guess) }
    }
}
