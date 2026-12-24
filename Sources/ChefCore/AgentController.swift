import Foundation
#if canImport(os)
import os
#endif

private let agentLog = Logger(subsystem: "app.chefdriver", category: "agent")

/// The agent loop: observe the screen → send it to Claude → run each streamed command the moment its
/// line arrives → observe again, until the model writes `done` (or answers, or the user stops it).
///
/// Everything runs on the main actor. Asynchronous steps (observing, draining the executor, waiting
/// for a confirmation, settling) are tagged with a task *generation*; `stop`, steering and errors bump
/// it, so work belonging to an older task can never act on a newer one.
@MainActor
public final class AgentController: ActionExecutorDelegate {

    /// Every change is reported to `ui.agentPhaseChanged` and `onPhaseChange`.
    public private(set) var phase: AgentPhase = .idle {
        didSet {
            guard phase != oldValue else { return }
            ui.agentPhaseChanged(phase)
            onPhaseChange?(phase)
        }
    }

    public var onPhaseChange: ((AgentPhase) -> Void)?
    public private(set) var lastMetrics: TurnMetrics?

    private let session: ClaudeSessioning
    private let perception: Perceiving
    private let executor: ActionExecuting
    private let ui: AgentUI
    private let settings: @MainActor () -> AgentSettings

    // MARK: Task state

    private var generation = 0
    private var stepCount = 0
    private var formatRetries = 0
    /// How often this task's replies went on with a <screen> the model made up.
    private var inventedScreens = 0
    /// Progress tracking within a task: the screen the last commands acted on, those commands, and how many
    /// batches in a row repeated the previous one without changing the screen.
    private var lastScreenFingerprint: Int?
    private var lastBatch: [Action] = []
    private var pendingBatch: [Action] = []
    private var repeatStreak = 0
    /// The task's first message, until it has been sent (a steer before then folds into it).
    private var unsentTaskInstruction: String?
    private var pendingSteer: String?
    /// A steer is waiting for the interrupted turn's `result` before it is sent.
    private var steerAwaitsInterruptedResult = false
    private var steerTimeoutTask: Task<Void, Never>?
    private var phaseBeforeConfirm: AgentPhase?
    /// An off-main lookup for the CLI (login shell) is running.
    private var resolvingCLI = false
    /// The task's first message waits for that lookup.
    private var taskAwaitsCLI = false
    /// The screen the live turn's commands refer to (for the risk gate; no screenshot kept).
    private var screenForGate: ScreenObservation?
    /// The first command of the live turn that failed or was refused before it ran, and why. The rest of
    /// the batch is dropped (by the executor, see `BatchDrop`, or here for refused lines), and a `done`
    /// in that turn doesn't count. Reset when the next message goes out.
    private var batchFailure: (command: String, error: String)?
    /// Turns in a row that had a failure and made no progress (the same failure as the turn before, or a
    /// screen that didn't change); the task stops at `maxFailedTurns`.
    private var consecutiveFailedTurns = 0
    /// The failure of the last turn that had one, to tell a repeat from a new problem.
    private var lastFailure: (command: String, error: String)?
    /// The failure of the batch whose continuation is being prepared; judged once its screen is read.
    private var drainedFailure: (command: String, error: String)?
    /// The look (and settle) after a batch, a done check, or the first look of a task or steer. Cancelled
    /// whenever the task is abandoned, so its in-flight walk frees the perception queue for the next look.
    private var lookTask: Task<Void, Never>?
    /// How often a `done` was refused in this task (see `DoneCheck`); a second refusal ends the task.
    private var doneRefusals = 0
    /// The last instant scroll, so "again" can repeat it.
    private var lastInstantScroll: (at: Date, dy: Int)?
    /// The full element list the model last saw, so later screens can go out as change lists.
    private var screenLists = ScreenListMemory()
    /// The next screen goes out with its full element list (after the user took over).
    private var nextScreenInFull = false

    // MARK: CLI turn bookkeeping
    //
    // The CLI handles messages strictly in order, so stream events always belong to the oldest turn
    // that has no `result` yet. Interrupted turns stay counted until their result arrives; while the
    // oldest outstanding turn is an ignored one, every stream event is dropped.

    private var outstandingTurns = 0
    private var ignoredTurns = 0
    /// A turn whose output we act on is running.
    private var turnInFlight: Bool { outstandingTurns > ignoredTurns }
    /// Stream events currently belong to the live turn.
    private var acceptingStream: Bool { outstandingTurns > 0 && ignoredTurns == 0 }

    private var parser = StreamingActionParser()
    private var turn = TurnState()

    // MARK: Conversation state

    private var conversationTurns = 0
    /// Size of the conversation after the latest turn, from the CLI's usage report (0 if unknown).
    private var contextTokens = 0
    /// The last task stopped at the step limit, so the next one is probably "keep going".
    private var lastTaskHitStepLimit = false
    private var lastActivity: Date?
    /// Launch-relevant settings changed while busy; restart before the next task.
    private var needsRestart = false
    /// The settings the current CLI process was launched with (nil if unknown).
    private var launchSettings: AgentSettings?

    static let staleConversationInterval: TimeInterval = 15 * 60
    /// Every turn re-reads the whole conversation (a full <screen> per turn), so a long one slows
    /// down the first token. A new task starts a fresh conversation past these limits.
    static let maxConversationTurns = 20
    static let maxConversationTokens = 50_000
    /// Even "keep going" after the step limit starts afresh past this, well before the context
    /// window fills up and the CLI has to compact it.
    static let hardConversationTokens = 150_000
    /// How long a steer waits for the interrupted turn's `result` before it is sent anyway.
    var steerResultTimeout: Duration = .milliseconds(1500)
    /// How long a `done` check waits for the screen to show the last command's effect, and how often it looks.
    /// Both count from the end of the batch, first look (`settleDelayMs`) included: the check is the settle.
    var doneCheckTimeout: Duration = .milliseconds(1500)
    var doneCheckInterval: Duration = .milliseconds(150)
    /// When the first look after a batch still shows the screen the batch acted on, look again after these
    /// waits (the last repeats) until it changes, then until two looks match, within the cap (see `SettleTracker`).
    var settleRechecks: [Duration] = [.milliseconds(150), .milliseconds(250), .milliseconds(500)]
    var settleQuiet: Duration = .milliseconds(100)
    var settleCap: Duration = .milliseconds(1000)
    /// An app being opened or brought to the front can take longer.
    var settleCapAfterOpen: Duration = .milliseconds(1500)
    static let maxFailedTurns = 3
    /// Past this conversation size every screen goes out in full: a CLI may compact the conversation as it
    /// nears its context window, and a change list must never build on a full list that was summarized away.
    static let changeListTokenLimit = 100_000
    /// The bundle id of the app that would get an instant command's keys: nil when unknown or when
    /// Chef Driver itself is in front, so app-specific shortcuts go to the model. The app sets it.
    public var frontmostBundleID: @MainActor () -> String? = { nil }
    /// Whether Chef Driver itself is the frontmost app (after Settings, say): instant key shortcuts would land
    /// in its own windows, so those requests go to the model. The app sets it.
    public var frontmostIsSelf: @MainActor () -> Bool = { false }
    /// Finds the CLI off the main thread, login shell included, so the session's next launch finds
    /// it in the cache (`ClaudeCLI.makeLaunchConfig` never asks a login shell on the main thread).
    /// Returns whether it was found. Tests replace it.
    var locateCLI: @MainActor (AgentSettings) async -> Bool = { await ClaudeCLI.resolve(override: $0.claudePath) != nil }

    /// What is kept between tasks; nil when the user turned it off. The app sets it.
    public var memory: @MainActor () -> AgentMemory? = { nil }
    /// When the last spoken words arrived; more within `sameBreath` seconds belong to them.
    private var lastVoiceAt: Date?
    private var steerGoesOn = false
    /// Since when somebody has been talking to him (`hold`).
    private var voiceBegan: Date?
    /// The plan was told, and nobody agreed to it yet.
    private var planIsOpen = false
    /// He was asked whether the user's last words mean that they don't want the plan at all.
    private var askedIfLeft = false
    /// The change came by voice while he worked: the plan changes, what is done stays done.
    private var steerInterrupts = false
    /// It only asks something: the task stays as it is. `steerIsUnderstood`: the model said so, not a list of words.
    private var steerAsks = false, steerIsUnderstood = false
    /// What the model found the words to be that come next: only a question, or more than that (see `Understanding`).
    public var understood: (text: String, asks: Bool)?
    /// The task as it was before the last words that came while he worked: they are taken out again when he finds that they are no
    /// part of it. nil when they never went in, or can't be told apart from others.
    private var beforeWords: (task: String?, words: String?, said: String)?
    /// He was told already that answering those words didn't end the task.
    private var toldToGoOn = false
    static let sameBreath: TimeInterval = 8
    /// The model has read the memory in this conversation.
    private var memoryIsKnown = false
    /// The running task in the user's words, and the last thing said about it.
    private var taskInWords: String?
    private var lastSaid = ""

    // MARK: A longer task

    /// Where he is in the task that runs, or in one that was interrupted.
    public private(set) var place: TaskPlace?
    /// What he works on right now, in the user's words.
    public var taskNow: String? { phase.isBusy ? taskInWords ?? place?.task : nil }
    /// Where that is kept; nil keeps it in memory only. The app sets it.
    public var placeFile: @MainActor () -> TaskPlaceFile? = { nil }
    /// An interrupted task that steps back for a small one ("open the calculator", or a word heard wrong). It waits again
    /// afterwards; only another task with a plan of its own takes its place.
    private var shelved: TaskPlace?
    /// The first message of the running task tells where it was left.
    private var picksUp = false
    /// Waits to go on alone after the connection was lost.
    private var comeback: Task<Void, Never>?
    private var comebacks = 0
    static let comebackWaits: [Double] = [8, 20, 60, 120, 300]
    static let maxComebacks = 20
    /// How long a wait of one second is. Tests make it short.
    var comebackSecond: Double = 1
    /// How a task ended, with where he was in it and the last thing he said (or what went wrong).
    public enum Ending: Sendable { case done, gaveUp, stopped, failed }
    public var onEnded: ((Ending, TaskPlace, String) -> Void)?
    public static let planQuestion = OpenTalk.planQuestion

    /// Everything the model could read in this conversation, for the numbers of a panel.
    private var facts = KnownFacts()
    /// What a team told the user, until the model has read it with the user's next words.
    private var teamResult: String?
    /// The answer that is open on the screen; the app says when the user closed it.
    public private(set) var panel: AnswerPanel?
    /// What a task came to was said in this conversation already.
    private var panelForModel: String? { panelCameItself || panel?.isResult == true ? nil : panel?.forModel }
    /// The open panel is what a task came to, and not an answer that was asked for.
    public private(set) var panelCameItself = false
    private var panelRefusals = 0
    /// The task that runs has shown a panel itself.
    private var panelIsNew = false
    /// It touched something, and didn't only answer.
    private var didWork = false
    /// All that he said since the model last thought: an answer can be several sentences in a row. What he answered to a question in
    /// between is no part of it.
    private var answer: [String] = [], asides: [String] = [], answerIsOld = false
    /// It may be the card of the task before: then the new one still comes.
    public func panelClosed() { panel = nil; if pending?.isShown == true { dropDesign() } }
    /// It stays as the user kept it.
    public func panelKept() { if pending?.isShown == true { dropDesign() } }

    /// Lays out what a task came to, so that it is seen and not read. nil: the words stay as they are.
    public var designer: ResultDesigner?
    private var designing: Task<Void, Never>?
    /// How long the user waits for the card before the plain one comes up, in milliseconds.
    var designPatience = 9000
    /// The plain card of the result that is being laid out, and whether it is on the screen already.
    private var pending: (plain: AnswerPanel, isShown: Bool)?
    private func dropDesign() { designing?.cancel(); (designing, pending) = (nil, nil) }

    static let takeoverFeedback = "The user took over the mouse and keyboard: your commands that hadn't run yet were dropped, "
        + "and the screen may have changed. Check it before you continue."

    static let heldFeedback = "The user spoke to you for a moment, so your commands that hadn't run yet were dropped. Nothing about the task "
        + "changed: go on from where you are."

    public init(session: ClaudeSessioning, perception: Perceiving, executor: ActionExecuting, ui: AgentUI,
                settings: @escaping @MainActor () -> AgentSettings) {
        self.session = session
        self.perception = perception
        self.executor = executor
        self.ui = ui
        self.settings = settings
        executor.delegate = self
        session.eventHandler = { [weak self] event in self?.handle(event) }
        session.terminationHandler = { [weak self] stderrTail in self?.sessionTerminated(stderrTail) }
    }

    // MARK: Public API

    /// Spawns the CLI ahead of the first task (costs no tokens).
    public func prewarm() {
        guard !session.isRunning else { return }
        do {
            try startPrewarmed()
        } catch ClaudeSessionError.cliNotFound {
            // Not at a usual install location. A login shell may know it, but never on the main thread.
            resolveCLIInBackground()
        } catch {
            agentLog.info("Prewarm failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func startPrewarmed() throws {
        try session.start()
        resetConversation()
        launchSettings = settings()
        needsRestart = false
    }

    /// Whether the user speaks Arabic with him: what he says of himself, and what went wrong, is then in Arabic too.
    private var speaksArabic: Bool?
    /// What went wrong is told in the language of the interface, where that has one of its own; nil: in the user's.
    public var problemsInArabic: () -> Bool? = { nil }
    private func mine(_ text: String) -> String { speaksArabic == true ? InArabic.of(text) ?? text : text }

    /// A new task when idle; otherwise steers the running task toward the new instruction.
    public func submit(_ instruction: String, source: InputSource) {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        speaksArabic = InArabic.speaks(text, before: speaksArabic)
        if !phase.isBusy, canGoOn, SpokenOrder.of(SpokenWords.of(text), asked: false) == .goOn, goOn() { return }
        if phase.isBusy {
            let known = understood.flatMap { $0.text == text ? $0.asks : nil }
            let asks = known ?? SideQuestion.isQuestion(text)
            steerIsUnderstood = known == true && (pendingSteer == nil || steerIsUnderstood)
            understood = nil
            askedIfLeft = false
            steerAsks = asks && (pendingSteer == nil || steerAsks)
            beforeWords = pendingSteer == nil && !asks ? (place?.task, taskInWords, text) : nil
            if !asks { addToTask(text) }
            steerInterrupts = heldByVoice || source == .voice && phase == .confirming
            steerGoesOn = source == .voice && lastVoiceAt.map { (voiceBegan ?? Date()).timeIntervalSince($0) < Self.sameBreath } ?? false
            (lastVoiceAt, voiceBegan) = (source == .voice ? Date() : nil, nil)
            steer(text)
            // Said with a hand on the mouse: it goes out when that is still. What was written needed the keyboard, and is done.
            if handsAreOn { if source == .voice { pause() } else { handsAreOn = false } }
        } else {
            lastVoiceAt = source == .voice ? Date() : nil
            startTask(text)
        }
    }

    /// Words that came while he worked belong to the task from now on, also after a break.
    private func addToTask(_ text: String) {
        place?.task += "; " + text
        taskInWords = taskInWords.map { "\($0); \(text)" }
    }

    /// They only asked something, or made no sense: they are no part of the task.
    private func takeOutOfTask() {
        guard let before = beforeWords else { return }
        (turn.tookOut, beforeWords) = (before.said, nil)
        if let task = before.task { place?.task = task }
        taskInWords = before.words
        savePlace()
    }

    public func stop() {
        comeback?.cancel()
        let ended = phase.isBusy ? place : nil
        defer { if let ended { onEnded?(.stopped, ended, "") } }
        if phase.isBusy { leavePlace(place.map { $0.finished > 0 } == true ? .stopped : nil) }
        keepTask(result: "stopped by the user")
        generation += 1
        cancelLook()
        executor.cancelAll()
        // Results and skip notes of the stopped batch must not reach the next task's first screen.
        _ = executor.takeFeedback()
        executor.isPaused = false
        (heldByVoice, planIsOpen, handsAreOn) = (false, false, false)
        batchFailure = nil
        clearSteer()
        unsentTaskInstruction = nil
        taskAwaitsCLI = false
        phaseBeforeConfirm = nil
        if turnInFlight {
            ignoredTurns += 1
            session.interrupt()
        }
        phase = .idle
        ui.agentActivity(nil)
    }

    /// Stops and continues with a fresh CLI process (pre-warmed when possible).
    public func newConversation() {
        stop()
        teamResult = nil
        do {
            try session.restart(config: nil)
            launchSettings = settings()
        } catch {
            // Never keep the old conversation alive by accident; the next task launches anew.
            session.shutdown()
            launchSettings = nil
            agentLog.info("Restart failed: \(error.localizedDescription, privacy: .public)")
        }
        resetConversation()
        needsRestart = false
    }

    /// The user grabbed the mouse/keyboard. Everything queued or still streaming was planned for the
    /// screen as it was, so (as with a steer) it is dropped, the live turn is interrupted, and the task
    /// carries on from a fresh look at the screen in `userResumed()`.
    /// Ignored while confirming (the user is answering the prompt) or when not busy.
    public func userTookOver() {
        guard phase.isBusy else { return }
        handsAreOn = true
        guard phase != .confirming else { return } // the answer comes first; then he waits for the hands
        pause()
    }

    /// A click on Continue is made with the mouse: he goes on when it is still.
    private func untilHandsAreOff(_ gen: Int) async {
        while handsAreOn, gen == generation, phase == .confirming { try? await Task.sleep(for: .milliseconds(30)) }
    }

    private func pause() {
        guard phase != .paused else { return }
        generation += 1
        cancelLook()
        executor.cancelAll()
        executor.isPaused = true
        batchFailure = nil
        drainedFailure = nil
        if turnInFlight {
            ignoredTurns += 1
            session.interrupt()
        }
        // A steer waiting for its interrupted turn goes out on resume instead, with a fresh look.
        steerAwaitsInterruptedResult = false
        steerTimeoutTask?.cancel()
        steerTimeoutTask = nil
        // The interrupted turn may not have been kept whole: the screen after the takeover goes out in full.
        nextScreenInFull = true
        phase = .paused
    }

    /// The user called Chef while he works: he stands still and listens. What he is told next changes the plan
    /// (`submit`), or he goes on (`release`). False when there is nothing to hold.
    @discardableResult
    public func hold() -> Bool {
        guard phase.isBusy, phase != .confirming else { return false }
        // Somebody whose hands are on the mouse can speak up as well: then both have to be over before he goes on.
        if phase != .paused { handsAreOn = false }
        pause()
        (heldByVoice, voiceBegan) = (true, Date())
        return true
    }

    /// Paused because the user spoke, not because they used the mouse.
    private var heldByVoice = false
    /// The user's hands are on the mouse or keyboard, since `userTookOver`.
    private var handsAreOn = false

    /// Nothing more was said after `hold`: go on.
    public func release() {
        guard heldByVoice else { return }
        guard !handsAreOn else { heldByVoice = false; return } // `userResumed` ends that.
        resume()
    }

    /// The user let go: look at the screen again and continue from there.
    public func userResumed() {
        handsAreOn = false
        guard !heldByVoice else { return } // `release` ends that.
        resume()
    }

    private func resume() {
        guard phase == .paused else { return }
        executor.isPaused = false
        let spoke = heldByVoice
        (heldByVoice, voiceBegan) = (false, nil)
        guard !taskAwaitsCLI else {
            phase = .starting // The first message goes out once the CLI is found.
            return
        }
        let gen = generation
        // Held between telling the plan and asking about it: nothing begins before the yes.
        if planIsOpen, pendingSteer == nil, unsentTaskInstruction == nil { return askAboutPlan(generation: gen) }
        let outgoing: Outgoing
        if unsentTaskInstruction != nil {
            outgoing = .task
        } else if pendingSteer != nil {
            outgoing = .steer
        } else {
            outgoing = .continuation(extraFeedback: [spoke ? Self.heldFeedback : Self.takeoverFeedback])
        }
        phase = session.isRunning ? .thinking : .starting
        lookTask = Task { [weak self] in await self?.observeAndSend(outgoing, wantScreenshot: false, generation: gen) }
    }

    /// Applies new settings: restarts the CLI right away when idle, or before the next task when busy.
    /// Settings that don't affect the CLI process (steps, screenshots…) take effect on the next turn
    /// without dropping the conversation.
    public func settingsChanged() {
        let current = settings()
        if let launched = launchSettings, Self.sameLaunchSettings(launched, current) {
            needsRestart = false
            return
        }
        if phase.isBusy {
            needsRestart = true
            return
        }
        needsRestart = false
        guard session.isRunning else { return } // The next start() reads the new configuration.
        do {
            try session.restart(config: nil)
            launchSettings = current
        } catch {
            session.shutdown()
            launchSettings = nil
            agentLog.info("Restart after settings change failed: \(error.localizedDescription, privacy: .public)")
        }
        resetConversation()
    }

    // MARK: ActionExecutorDelegate

    public func executorWillPerform(_ action: Action, description: String) {
        if place?.interrupted == nil { place?.did(action) }
        if action.touchesUI || action.isDirect { savePlace() }
        doingNow = description
        ui.agentActivity(description)
    }

    public func executorDidFail(_ action: Action, error: String) {
        instantRunFailed = true
        // The executor drops the rest of the batch; the model hears about it through
        // `executor.takeFeedback()` in the next <screen>, and this turn's `done` doesn't count.
        if BatchDrop.failureDropsRest(action), batchFailure == nil {
            batchFailure = (action.shortDescription, error)
        }
        let what = action.shortDescription
        ui.agentActivity("Couldn't \(what.prefix(1).lowercased() + what.dropFirst()): \(error)")
    }

    public func executorNeedsConfirmation(_ message: String) async -> Bool {
        let gen = generation
        if phase != .confirming { phaseBeforeConfirm = phase }
        phase = .confirming
        let approved = await ui.agentConfirm(message)
        if approved { await untilHandsAreOff(gen) }
        guard gen == generation else { return false }
        let restored = phaseBeforeConfirm ?? .acting
        phaseBeforeConfirm = nil
        guard approved else {
            // Ends the task now, even if the model is still streaming more commands.
            stop()
            ui.agentSaid(mine("Okay, I stopped there."))
            return false
        }
        phase = restored
        if place?.interrupted == nil { place?.approved.append(AgentMemory.tidy(message)); savePlace() }
        return true
    }

    public func executorDidFinishStep(_ number: Int, note: String) {
        guard place?.finish(number, note: note) == true, let place else { return }
        (stepCount, comebacks) = (0, 0)
        reachedStep = true
        savePlace()
        ui.agentPlace(place, aloud: place.stepAloud, goesOn: false)
    }

    public func executorDidSay(_ text: String) {
        lastSaid = text
        if let i = asides.firstIndex(of: text) { asides.remove(at: i) } else {
            if answerIsOld { (answer, answerIsOld) = ([], false) }
            if !Self.announcesWork(text) || LiveWords.sentences(text).count > 1 { answer.append(text) } // "I'll open the sheet." is no result
        }
        ui.agentSaid(text)
    }

    // MARK: Starting and steering

    /// Set when an action fails during an instant command, so the task falls back to the model.
    private var instantRunFailed = false

    /// Runs a request the instant-command grammar understood, without a model turn. If any command fails
    /// (an app name that isn't installed, say), the request goes to the model with that feedback.
    private func runInstant(_ actions: [Action], instruction: String) {
        generation += 1
        cancelLook()
        let gen = generation
        resetProgressTracking()
        clearSteer()
        phaseBeforeConfirm = nil
        executor.isPaused = false
        instantRunFailed = false
        // Ends any dropping left from a task that ended on a failure, so these commands run.
        _ = executor.takeFeedback()
        ui.agentTaskStarted(instruction)
        phase = .acting
        for action in actions {
            if let question = RiskGate.question(for: action, screen: screenForGate, openedApp: nil) {
                executor.enqueue(.confirm(question))
            }
            executor.enqueue(action)
        }
        // "again" repeats a scroll, and nothing else.
        let scrollLines: Int? = actions.allSatisfy({ if case .scroll = $0 { return true } else { return false } })
            ? actions.last.flatMap { if case let .scroll(_, _, dy) = $0 { return dy } else { return nil } } : nil
        Task { [weak self, executor] in
            await executor.drain()
            guard let self, gen == self.generation else { return }
            if self.instantRunFailed {
                agentLog.info("Instant command failed; asking the model")
                // The failure (and anything it made the executor skip) reaches the model as feedback.
                self.startTask(instruction, allowInstant: false)
            } else {
                _ = executor.takeFeedback()
                self.lastInstantScroll = scrollLines.map { (Date(), $0) }
                self.finishTask()
            }
        }
    }

    /// "How far are you?" while he or a team works: what he knows already, without a turn of the model. nil: it is
    /// something else, or nothing is going on.
    public func progress(askedWith text: String) -> String? {
        let teamWorks = place?.team != nil && place?.interrupted == nil
        guard phase.isBusy || teamWorks, SideQuestion.isProgress(text) else { return nil }
        let arabic = InArabic.isArabic(text)
        if teamWorks, let team = place?.team, !team.isEmpty {
            let names = (place?.unfinished ?? []).map(\.member.name).joined(separator: arabic ? "، " : ", ")
            return arabic ? "خلص \(place!.finished) من \(team.count). لسه شغالين: \(names)." : "\(place!.finished) of \(team.count) parts are done. Still working: \(names)."
        }
        if let place, !place.steps.isEmpty, place.current < place.steps.count {
            let step = place.steps[place.current].text
            guard place.finished > 0 else { return arabic ? "لسه في أول خطوة من \(place.steps.count): \(step)." : "At the first of \(place.steps.count) steps: \(step)." }
            return arabic ? "خلصت \(place.finished) من \(place.steps.count). دلوقتي: \(step)." : "\(place.finished) of \(place.steps.count) done. Now: \(step)."
        }
        let doing = doingNow.map { arabic ? InArabic.of($0) ?? $0 : $0 }
        return arabic ? "لسه شغال عليها." + (doing.map { " دلوقتي: \($0)." } ?? "") : "Still at it." + (doing.map { " Now: \($0)." } ?? "")
    }
    private var doingNow: String?

    /// What he is doing, for whoever has to find out what words are meant for.
    public func heardMoment(routines: [Routine]) -> HeardMoment {
        var now = HeardMoment()
        now.task = phase.isBusy || place?.team != nil ? taskInWords ?? place?.task ?? "" : ""
        now.plan = place?.steps.map(\.text) ?? []
        now.step = place.flatMap { $0.steps.indices.contains($0.current) ? $0.steps[$0.current].text : nil } ?? doingNow ?? ""
        now.hasWaitingTask = canGoOn
        now.routines = routines.filter(\.isOn).map(\.name)
        return now
    }

    // MARK: Going on after a break

    private var reachedStep = false

    private func savePlace() {
        if place?.steps.isEmpty == false { shelved = nil }
        guard shelved == nil, var now = place, now.isWorthKeeping, let file = placeFile() else { return }
        now.touched = Date()
        place?.touched = now.touched
        file.save(now)
    }

    /// The task ended: keeps where he was, when it can go on from there, or forgets it.
    private func leavePlace(_ why: TaskPlace.Interruption?) {
        if let waiting = shelved {
            (shelved, place) = (nil, waiting)
            placeFile()?.save(waiting)
            let alone = waiting.interrupted == .connection && settings().goesOnAlone
            ui.agentPlace(waiting, aloud: "", goesOn: alone)
            if alone { comeBackLater() }
            return
        }
        guard let why, var left = place, left.isWorthKeeping else {
            if place != nil { place = nil; placeFile()?.clear(); ui.agentPlace(nil, aloud: "", goesOn: false) }
            return
        }
        (left.interrupted, left.touched) = (why, Date())
        place = left
        placeFile()?.save(left)
        let alone = why == .connection && settings().goesOnAlone && !settings().isInTeam && comebacks < Self.maxComebacks
        ui.agentPlace(left, aloud: "", goesOn: alone)
        if alone { comeBackLater() }
    }

    /// Tries again after a while, and after a longer one the next time.
    private func comeBackLater() {
        let seconds = Self.comebackWaits[min(comebacks, Self.comebackWaits.count - 1)] * comebackSecond
        comebacks += 1
        comeback?.cancel()
        comeback = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.goOn()
        }
    }

    /// A task was interrupted and waits.
    public var canGoOn: Bool { !phase.isBusy && place?.interrupted != nil }

    /// Goes on with the interrupted task from where it was left, after a look at the screen as it is now.
    @discardableResult
    public func goOn() -> Bool {
        guard canGoOn, var left = place else { return false }
        if left.team != nil, let goOnWithTeam {
            comeback?.cancel()
            place?.interrupted = nil
            savePlace()
            ui.agentPlace(nil, aloud: "", goesOn: false)
            goOnWithTeam(left)
            return true
        }
        left.team = nil // no teams here: he does the rest alone
        startTask(left.task, allowInstant: false, from: left)
        return true
    }

    // A team's task. The app runs the team; where it is, asking, and going on are the same as for one agent.

    /// Starts the team again, for the parts that aren't finished. The app sets it.
    public var goOnWithTeam: ((TaskPlace) -> Void)?

    public func teamBegan(_ plan: TeamPlan) {
        comeback?.cancel()
        (comebacks, shelved) = (0, nil)
        placeFile()?.clear()
        place = TaskPlace(task: plan.goal, team: plan.members)
        savePlace()
    }

    /// The planner couldn't be reached: nothing is lost, but he comes back to it when he goes on alone.
    public func teamNotPlanned(_ task: String, problem: String) {
        guard !phase.isBusy else { return }
        let again = place?.team?.isEmpty == true && place?.task == task
        guard Self.passes(problem), again || settings().goesOnAlone else { return again ? leavePlace(nil) : () }
        if !again {
            (comebacks, shelved) = (0, nil)
            placeFile()?.clear()
            place = TaskPlace(task: task, team: [])
        }
        place?.since = ["nothing yet"]
        leavePlace(.connection)
    }

    /// `said`: the result of this part.
    public func teamDone(_ name: String, said: String) { place?.partDone(name, said: said); comebacks = 0; if place?.team != nil { savePlace() } }
    public func teamTold(from: String, to: String?, _ text: String) { place?.told(from: from, to: to, text); if place?.team != nil { savePlace() } }
    public func teamWorks(_ name: String, in window: Int) { place?.works(name, in: window); if place?.team != nil { savePlace() } }

    /// The team stopped before everything was done. nil: `problem` tells what kind of break it was.
    public func teamLeft(_ why: TaskPlace.Interruption?, problem: String = "") {
        guard !phase.isBusy, let now = place, now.team != nil, now.interrupted == nil else { return }
        let why = why ?? (Self.passes(problem) ? .connection : .failed)
        leavePlace(why == .stopped && now.finished == 0 ? nil : why)
    }

    /// All parts are finished. `result`: what the team told the user, for what the user says next.
    public func teamOver(_ task: String = "", result: String = "") {
        if !result.isEmpty {
            teamResult = """
            <team_result> (agents working beside you just finished this for the user; you didn't do it yourself)
            Task: \(task.replacingOccurrences(of: "<", with: "‹"))
            \(String(result.prefix(6000)).replacingOccurrences(of: "<", with: "‹"))
            </team_result>
            "Them", "the results", "put it in a table" and the like mean all of this, not what happens to be on the screen.
            """
        }
        if !phase.isBusy, place?.team != nil { leavePlace(nil) }
    }

    /// The user doesn't want the interrupted task any more.
    public func forgetPlace() {
        comeback?.cancel()
        guard !phase.isBusy else { return }
        leavePlace(nil)
    }

    /// Chef Driver closes: what he is at can go on the next time.
    public func quit() { if phase.isBusy { suspend(.closed) } else { comeback?.cancel() } }

    /// The computer is about to sleep: stops in a clean way.
    public func suspend(_ why: TaskPlace.Interruption = .sleep) {
        guard phase.isBusy else { return }
        let left = shelved ?? place
        shelved = nil
        let asked = unsentTaskInstruction
        stop()
        guard var left = left ?? asked.map({ TaskPlace(task: $0) }) else { return }
        if !left.isWorthKeeping { left.since = ["nothing yet"] }
        place = left
        leavePlace(why)
    }

    /// What was left when Chef Driver closed or the computer slept: shown, and gone on with when that is wanted.
    /// Something old is always asked about first.
    public func pickUpPlace(now: Date = Date()) {
        guard !phase.isBusy, place?.team == nil || place?.interrupted != nil else { return } // else a team is at work
        if place == nil { place = placeFile()?.load(now: now) }
        guard var left = place, left.isWorthKeeping, left.interrupted != .stopped else { return }
        left.interrupted = left.interrupted ?? .closed
        place = left
        let alone = settings().goesOnAlone && [.closed, .sleep, .connection].contains(left.interrupted) && now.timeIntervalSince(left.touched) < 2 * 3600
        ui.agentPlace(left, aloud: "", goesOn: alone)
        if alone { goOn() }
    }

    /// A long conversation makes every step slower and dearer: after a finished step it can start afresh, because all
    /// that matters is in the place. False when it goes on as it is.
    private func renewConversation() -> Bool {
        guard reachedStep, contextTokens > Self.maxConversationTokens, outstandingTurns == 0, let now = place, now.current < now.steps.count else { return false }
        reachedStep = false
        do { try session.restart(config: nil) } catch { return false }
        resetConversation()
        launchSettings = settings()
        resetProgressTracking()
        place?.interrupted = nil
        (unsentTaskInstruction, picksUp) = (now.task, true)
        let gen = generation
        lookTask = Task { [weak self] in await self?.observeAndSend(.task, wantScreenshot: false, generation: gen) }
        return true
    }

    /// The plan is on the screen: goes on once the user agrees. Anything else they say changes it (`submit`).
    private func askAboutPlan(generation gen: Int) {
        phase = .confirming
        Task { [weak self] in
            guard let self else { return }
            let approved = await self.ui.agentConfirm(Self.planQuestion)
            guard gen == self.generation else { return }
            guard approved else { return self.leavePlan(said: false) }
            await self.untilHandsAreOff(gen)
            guard gen == self.generation else { return }
            self.planIsOpen = false
            self.phase = .thinking
            self.lookTask = Task { [weak self] in
                await self?.observeAndSend(.continuation(extraFeedback: ["the user agreed to the plan: start with step 1"]), wantScreenshot: false, generation: gen)
            }
        }
    }

    /// The user doesn't want what the plan is for: nothing of it was done, and nothing waits.
    private func leavePlan(said: Bool) {
        leavePlace(nil)
        stop()
        if !said { ui.agentSaid(mine("Okay, I stopped there.")) }
    }

    /// Starts a task whose steps are known already (a routine).
    public func start(_ instruction: String, place: TaskPlace) {
        guard !phase.isBusy else { return }
        speaksArabic = InArabic.speaks(instruction, before: speaksArabic)
        startTask(instruction, allowInstant: false, from: place)
    }

    private func startTask(_ instruction: String, allowInstant: Bool = true, from left: TaskPlace? = nil) {
        if allowInstant, settings().instantCommands,
           let actions = InstantCommands.actions(for: instruction, frontmostBundleID: frontmostBundleID(),
                                                 frontIsSelf: frontmostIsSelf(), lastScroll: lastInstantScroll) {
            runInstant(actions, instruction: instruction)
            return
        }
        lastInstantScroll = nil // "again" after a model task is not about the old scroll.
        comeback?.cancel()
        if left == nil {
            comebacks = 0
            if let old = place, let why = old.interrupted, why != .stopped, !old.steps.isEmpty { shelved = old } else if place != nil { placeFile()?.clear() }
        } else { shelved = nil }
        picksUp = left?.interrupted != nil
        place = left ?? TaskPlace(task: instruction)
        reachedStep = false
        generation += 1
        cancelLook()
        let gen = generation
        stepCount = 0
        formatRetries = 0
        inventedScreens = 0
        resetProgressTracking()
        clearSteer()
        phaseBeforeConfirm = nil
        taskAwaitsCLI = false
        executor.isPaused = false
        (heldByVoice, handsAreOn) = (false, false)
        if left == nil { executor.beginTask() }
        unsentTaskInstruction = instruction
        (taskInWords, lastSaid, doingNow, planIsOpen, askedIfLeft) = (instruction, "", nil, false, false)
        (panelIsNew, didWork, answer, asides, answerIsOld) = (false, false, [], [], false)
        settleResult()
        panelRefusals = 0
        ui.agentTaskStarted(instruction)
        if let left, !left.steps.isEmpty { var shown = left; shown.interrupted = nil; ui.agentPlace(shown, aloud: "", goesOn: false) }

        phase = session.isRunning ? .thinking : .starting
        do {
            try launchForTask(settings())
        } catch ClaudeSessionError.cliNotFound {
            // Not at any of the usual install locations. A login shell may know where it is, but that
            // lookup never runs on the main thread: the first message goes out once it's done.
            taskAwaitsCLI = true
            resolveCLIInBackground()
            return
        } catch {
            fail(with: error)
            return
        }
        if turnInFlight {
            // Not expected (a live turn means we were busy), but never mix two turns' output.
            ignoredTurns = outstandingTurns
            session.interrupt()
        }
        lookTask = Task { [weak self] in
            if left == nil { await self?.openFirstApp(for: instruction, generation: gen) }
            await self?.observeAndSend(.task, wantScreenshot: false, generation: gen)
        }
    }

    /// Opens the app the task starts with, so the first screen the model gets already shows it: one turn less.
    /// When it doesn't open, nothing is lost: the model starts from the screen as it is.
    private func openFirstApp(for instruction: String, generation gen: Int) async {
        guard settings().headStart, let app = InstantCommands.headStart(for: instruction) else { return }
        _ = executor.takeFeedback() // ends any dropping left from the last task, so this runs
        executor.enqueue(.open(app))
        await executor.drain()
        guard gen == generation else { return }
        _ = executor.takeFeedback()
        batchFailure = nil
    }

    /// Launches the CLI for a new task, or restarts it for a fresh conversation when the current one
    /// is stale, too long, or runs with other launch settings than `current` (e.g. a model picked just
    /// before submitting, before the debounced `settingsChanged()` arrived).
    private func launchForTask(_ current: AgentSettings) throws {
        let wasRunning = session.isRunning
        let stale = lastActivity.map { Date().timeIntervalSince($0) > Self.staleConversationInterval } ?? false
        let launchedDifferently = launchSettings.map { !Self.sameLaunchSettings($0, current) } ?? false
        if wasRunning && (needsRestart || stale || launchedDifferently || conversationIsTooLong) {
            try session.restart(config: nil)
            resetConversation()
        } else {
            if !wasRunning { resetConversation() }
            try session.start()
        }
        needsRestart = false
        launchSettings = current
        lastTaskHitStepLimit = false
    }

    /// Checked between tasks, where switching to a fresh (pre-warmed) process costs nothing.
    private var conversationIsTooLong: Bool {
        if lastTaskHitStepLimit {
            // "keep going" needs the history: start over only before the context would overflow.
            return contextTokens > Self.hardConversationTokens
        }
        return conversationTurns > Self.maxConversationTurns || contextTokens > Self.maxConversationTokens
    }

    /// Looks for the CLI off the main thread (the login-shell lookup can take seconds), then launches
    /// it for the waiting task, or as a prewarm.
    private func resolveCLIInBackground() {
        guard !resolvingCLI else { return }
        resolvingCLI = true
        let current = settings()
        Task { [weak self] in
            guard let self else { return }
            let found = await self.locateCLI(current)
            self.resolvingCLI = false
            self.cliResolved(found: found)
        }
    }

    private func cliResolved(found: Bool) {
        guard taskAwaitsCLI else {
            // A prewarm: launch now unless something else already did.
            guard found, !phase.isBusy, !session.isRunning else { return }
            do {
                try startPrewarmed()
            } catch {
                agentLog.info("Prewarm failed: \(error.localizedDescription, privacy: .public)")
            }
            return
        }
        taskAwaitsCLI = false
        guard phase.isBusy, unsentTaskInstruction != nil else { return }
        do {
            guard found else { throw ClaudeSessionError.cliNotFound }
            try launchForTask(settings())
        } catch {
            fail(with: error)
            return
        }
        guard phase != .paused else { return } // userResumed() sends it.
        let gen = generation
        lookTask = Task { [weak self] in await self?.observeAndSend(.task, wantScreenshot: false, generation: gen) }
    }

    private func resetProgressTracking() {
        lastScreenFingerprint = nil
        lastBatch = []
        pendingBatch = []
        repeatStreak = 0
        batchFailure = nil
        consecutiveFailedTurns = 0
        lastFailure = nil
        drainedFailure = nil
        doneRefusals = 0
    }

    /// Feedback about progress for the next message, and whether to stop: compares the new screen with the
    /// one the last commands acted on. Only for screens with an element list (a screenshot-only screen
    /// can change without its elements changing).
    func progressNotes(for observation: ScreenObservation, afterBatch batch: [Action]) -> (notes: [String], stop: Bool) {
        let fingerprint = ScreenFingerprint.of(observation)
        defer {
            lastScreenFingerprint = fingerprint
            if !batch.isEmpty { lastBatch = batch }
        }
        guard let fingerprint, let previous = lastScreenFingerprint, !batch.isEmpty, fingerprint == previous else {
            repeatStreak = 0
            return ([], false)
        }
        repeatStreak = batch == lastBatch ? repeatStreak + 1 : 0
        if repeatStreak >= 2 { return ([], true) }
        var notes = ["the screen looks the same as before your last commands: they may not have worked"]
        if repeatStreak == 1 {
            notes.append("you repeated the same commands and nothing changed: don't repeat them; try another way or say what is blocking you")
        }
        return (notes, false)
    }

    /// Counts a failed turn toward `maxFailedTurns` when it made no progress: it failed the same way as the
    /// turn before, or the screen (`observation`, read after it) still matches the one it acted on. A turn
    /// that failed differently and changed the screen resets the count. Returns whether the task should stop.
    private func failedTurnsExhausted(_ failure: (command: String, error: String), observation: ScreenObservation) -> Bool {
        drainedFailure = nil
        let repeated = lastFailure.map { $0.command == failure.command && $0.error == failure.error } ?? false
        // Screens without a fingerprint can't be compared: count them, as a repeat.
        let unchanged = ScreenFingerprint.of(observation).map { $0 == lastScreenFingerprint } ?? true
        lastFailure = failure
        consecutiveFailedTurns = repeated || unchanged ? consecutiveFailedTurns + 1 : 0
        return consecutiveFailedTurns >= Self.maxFailedTurns
    }

    private func steer(_ instruction: String) {
        cancelLook()
        executor.cancelAll()
        if phase == .paused { executor.isPaused = false }
        heldByVoice = false
        phaseBeforeConfirm = nil
        generation += 1
        let gen = generation
        stepCount = 0
        formatRetries = 0
        inventedScreens = 0
        toldToGoOn = false
        resetProgressTracking()

        if let unsent = unsentTaskInstruction {
            // The task's first message hasn't gone out yet (still observing): fold the new words into it.
            unsentTaskInstruction = "\(unsent); \(instruction)"
            beforeWords = nil
            if taskAwaitsCLI {
                phase = .starting // It goes out once the CLI is found.
            } else {
                phase = .thinking
                lookTask = Task { [weak self] in await self?.observeAndSend(.task, wantScreenshot: false, generation: gen) }
            }
            return
        }
        phase = .thinking

        pendingSteer = pendingSteer.map { "\($0); \(instruction)" } ?? instruction
        if turnInFlight {
            ignoredTurns += 1
            session.interrupt()
            steerAwaitsInterruptedResult = true
            scheduleSteerTimeout()
        } else if !steerAwaitsInterruptedResult {
            lookTask = Task { [weak self] in await self?.observeAndSend(.steer, wantScreenshot: false, generation: gen) }
        }
        // Otherwise the combined steer goes out when the interrupted turn's result arrives.
    }

    /// Safety net in case the interrupted turn's `result` never shows up.
    private func scheduleSteerTimeout() {
        guard steerTimeoutTask == nil else { return }
        let timeout = steerResultTimeout
        steerTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self else { return }
            self.steerTimeoutTask = nil
            if self.steerAwaitsInterruptedResult {
                agentLog.info("No result after interrupt; sending the new instruction anyway")
                self.sendPendingSteer()
            }
        }
    }

    private func sendPendingSteer() {
        steerAwaitsInterruptedResult = false
        steerTimeoutTask?.cancel()
        steerTimeoutTask = nil
        guard pendingSteer != nil else { return }
        let gen = generation
        lookTask = Task { [weak self] in await self?.observeAndSend(.steer, wantScreenshot: false, generation: gen) }
    }

    private func cancelLook() {
        lookTask?.cancel()
        lookTask = nil
    }

    private func clearSteer() {
        pendingSteer = nil
        (beforeWords, toldToGoOn) = (nil, false)
        steerAwaitsInterruptedResult = false
        steerTimeoutTask?.cancel()
        steerTimeoutTask = nil
    }

    // MARK: Observing and sending

    private enum Outgoing {
        case task
        case steer
        case continuation(extraFeedback: [String])
        case formatReminder(problems: [String])
    }

    /// Observes and sends `outgoing`. With `settle`, a continuation looks again while the screen still
    /// matches the one its batch acted on (see `SettleTracker`), so a slow app isn't reported as unchanged.
    private func observeAndSend(_ outgoing: Outgoing, wantScreenshot: Bool, generation gen: Int,
                                settle: (plan: SettleTracker.Plan, batchEnded: ContinuousClock.Instant)? = nil) async {
        guard gen == generation else { return }
        let current = settings()
        let clock = ContinuousClock()
        let started = clock.now
        guard var observation = await observeOnce(current, modelAsked: wantScreenshot, generation: gen) else { return }
        var readStarted = started
        var settleMs: Int?
        if let settle, case .continuation = outgoing, !pendingBatch.isEmpty {
            // Each look again decides on the screenshot in its own pass (after the walk, one encode), so the
            // look that ends the settle already carries one under the same policy and isn't read again.
            let policy = current.screenshotPolicy
            let threshold = current.sparseElementThreshold
            let modelAsked = wantScreenshot
            let screenshotIf: @Sendable (ScreenObservation) -> Bool = { candidate in
                AgentController.needsScreenshot(policy: policy, modelAsked: modelAsked, observation: candidate,
                                                sparseThreshold: threshold)
            }
            guard let settled = await self.settle(settle.plan, baseline: lastScreenFingerprint, batchEnded: settle.batchEnded,
                                                  first: (observation, started), generation: gen,
                                                  screenshotIf: screenshotIf, wholeDisplay: wantScreenshot) else { return }
            if settled.reads > 1 {
                observation = settled.observation
                readStarted = settled.lastReadStarted
                settleMs = Self.milliseconds(started.duration(to: readStarted))
            }
        }
        let perceptionMs = Self.milliseconds(readStarted.duration(to: clock.now))
        send(outgoing, observation: observation, perceptionMs: perceptionMs, settleMs: settleMs)
    }

    /// One observation under the screenshot policy. nil when a stop or steer abandoned the task meanwhile.
    /// A screenshot the model asked for covers the whole display (not just the front window): what it looks
    /// for may be outside the window.
    private func observeOnce(_ current: AgentSettings, modelAsked: Bool, generation gen: Int) async -> ScreenObservation? {
        let upFront = Self.screenshotUpFront(policy: current.screenshotPolicy, modelAsked: modelAsked)
        var observation: ScreenObservation
        if upFront || current.screenshotPolicy == .never {
            observation = await perception.observe(includeScreenshot: upFront, wholeDisplay: modelAsked)
        } else {
            // `.auto`: only pay for a screenshot once the element list turns out not to be enough. The
            // perception layer decides that in the same pass, right after reading the tree.
            let policy = current.screenshotPolicy
            let threshold = current.sparseElementThreshold
            let needsScreenshot: @Sendable (ScreenObservation) -> Bool = { candidate in
                AgentController.needsScreenshot(policy: policy, modelAsked: false, observation: candidate,
                                                sparseThreshold: threshold)
            }
            observation = await perception.observe(screenshotIf: needsScreenshot, wholeDisplay: false)
        }
        guard gen == generation else { return nil }
        if current.screenshotPolicy == .never { observation.screenshotJPEG = nil }
        return observation
    }

    private struct Settled {
        var observation: ScreenObservation
        var reads: Int
        var lastReadStarted: ContinuousClock.Instant
    }

    /// Looks at the screen on `plan`'s schedule until it shows the batch's effect (or `goal` is met) or the
    /// plan runs out; the continuation and the done check share it. Looks after `first` carry a screenshot
    /// only when `screenshotIf` asks for one, and cover the whole display with `wholeDisplay` (see `observeOnce`).
    /// nil when a stop or steer abandoned the task meanwhile.
    private func settle(_ plan: SettleTracker.Plan, baseline: Int?, batchEnded: ContinuousClock.Instant,
                        first: (observation: ScreenObservation, started: ContinuousClock.Instant)?, generation gen: Int,
                        goal: ((ScreenObservation) -> Bool)? = nil,
                        screenshotIf: (@Sendable (ScreenObservation) -> Bool)? = nil,
                        wholeDisplay: Bool = false) async -> Settled? {
        let clock = ContinuousClock()
        var tracker = SettleTracker(baseline: baseline, plan: plan)
        var observation: ScreenObservation
        var started: ContinuousClock.Instant
        if let first {
            (observation, started) = first
        } else {
            started = clock.now
            observation = await perception.observe(includeScreenshot: false)
            guard gen == generation else { return nil }
        }
        while true {
            let step = tracker.record(fingerprint: ScreenFingerprint.of(observation), at: batchEnded.duration(to: clock.now),
                                      goalMet: goal?(observation))
            switch step {
            case .finish:
                return Settled(observation: observation, reads: tracker.reads, lastReadStarted: started)
            case let .wait(pause):
                try? await Task.sleep(for: pause)
                guard gen == generation else { return nil }
                started = clock.now
                if let screenshotIf {
                    observation = await perception.observe(screenshotIf: screenshotIf, wholeDisplay: wholeDisplay)
                } else {
                    observation = await perception.observe(includeScreenshot: false, wholeDisplay: wholeDisplay)
                }
                guard gen == generation else { return nil }
            }
        }
    }

    /// How a continuation settles after `batch` (see `SettleTracker`).
    private func continuationSettlePlan(after batch: [Action]) -> SettleTracker.Plan {
        let opensApp = batch.contains { if case .open = $0 { return true } else { return false } }
        return SettleTracker.Plan(recheckWaits: settleRechecks, quiet: settleQuiet,
                                  cap: opensApp ? settleCapAfterOpen : settleCap)
    }

    /// The `<screen>` block for `observation`: the full element list, or a change list against the full list
    /// the model last saw (see `ScreenListMemory`). A new task or instruction, a format reminder and the
    /// screen after a failed or refused step (`forceFull`) always carry the full list.
    private func screenText(_ observation: ScreenObservation, feedback: [String], forceFull: Bool) -> String {
        let full = forceFull || nextScreenInFull
        nextScreenInFull = false
        let visible = session.keepsEarlierScreens && contextTokens < Self.changeListTokenLimit
        return screenLists.render(observation, feedback: feedback, forceFull: full, baseVisible: visible).text
    }

    private func send(_ outgoing: Outgoing, observation: ScreenObservation, perceptionMs: Int, settleMs: Int? = nil) {
        let text: String
        var words = ""
        // Taken once: what he read is kept with his place, too.
        func results() -> [String] {
            let all = executor.takeFeedback()
            let read = all.filter { $0.first == DirectWork.mark }
            if !read.isEmpty, place?.interrupted == nil { read.forEach { place?.learned($0) }; savePlace() }
            return all
        }
        switch outgoing {
        case .task:
            guard let instruction = unsentTaskInstruction else { return }
            lastScreenFingerprint = ScreenFingerprint.of(observation)
            let screen = screenText(observation, feedback: results(), forceFull: true)
            let block = picksUp ? place.map { var now = $0; now.interrupted = now.interrupted ?? .renewed; return now.block() } : place.flatMap { now in now.routineName.map { now.opening($0) } }
            text = TurnMessage.task(instruction, observation: [screen, memoryIsKnown ? nil : memory()?.block(), teamResult, panelForModel, block].compactMap { $0 }.joined(separator: "\n\n"))
            (memoryIsKnown, teamResult) = (true, nil)
        case .steer:
            guard let instruction = pendingSteer else { return }
            lastScreenFingerprint = ScreenFingerprint.of(observation)
            let screen = screenText(observation, feedback: results(), forceFull: true)
            text = TurnMessage.steer(instruction, observation: [screen, panelForModel].compactMap { $0 }.joined(separator: "\n\n"), goesOn: steerGoesOn, interrupts: steerInterrupts, asks: steerAsks, planIsOpen: planIsOpen,
                                     place: place?.soFar)
        case let .continuation(extraFeedback):
            // A step failed or was refused: the model may have misread the screen, so it gets the whole list.
            let stepFailed = drainedFailure != nil
            if let failure = drainedFailure, failedTurnsExhausted(failure, observation: observation) {
                pendingBatch = []
                ui.agentSaid(mine("I stopped: commands kept failing. The last one, “\(failure.command)”, failed: \(failure.error)"))
                finishTask(.gaveUp)
                return
            }
            let progress = progressNotes(for: observation, afterBatch: pendingBatch)
            pendingBatch = []
            if progress.stop {
                ui.agentSaid(mine("I stopped: the same steps kept repeating without changing anything."))
                finishTask(.gaveUp)
                return
            }
            let feedback = results() + extraFeedback + progress.notes
            let screen = screenText(observation, feedback: feedback, forceFull: stepFailed)
            text = TurnMessage.continuation(observation: screen)
        case let .formatReminder(problems):
            // The next batch acts on this screen: the done check and the settle compare with it.
            lastScreenFingerprint = ScreenFingerprint.of(observation)
            let screen = screenText(observation, feedback: results(), forceFull: true)
            text = TurnMessage.formatReminder(observation: screen, problems: problems)
        }

        do {
            try session.send(text: text, imageJPEG: observation.screenshotJPEG, priority: nil)
        } catch {
            screenLists.reset() // The model never got this screen.
            fail(with: error)
            return
        }
        facts.add(text)
        if observation.screenshotJPEG != nil { facts.sawPicture = true }
        var gateScreen = observation
        gateScreen.screenshotJPEG = nil
        screenForGate = gateScreen

        switch outgoing {
        case .task:
            unsentTaskInstruction = nil
            picksUp = false
            place?.interrupted = nil // from here on he works on it again
        case .steer: (words, pendingSteer) = (pendingSteer ?? "", nil)
        case .continuation, .formatReminder: break
        }
        parser.reset()
        answerIsOld = true
        turn = TurnState(sentAt: ContinuousClock.now, perceptionMs: perceptionMs, settleMs: settleMs)
        if case .steer = outgoing { (turn.answersUser, turn.answersQuestion, turn.onlyAsked, turn.words) = (true, steerAsks, steerAsks && steerIsUnderstood, words) }
        batchFailure = nil // `takeFeedback()` above also ended the executor's dropping.
        outstandingTurns += 1
        conversationTurns += 1
        lastActivity = Date()
        setWorkingPhase(.thinking)
    }

    /// In `.auto` mode a screenshot is taken up front only when the model asked for one.
    nonisolated static func screenshotUpFront(policy: ScreenshotPolicy, modelAsked: Bool) -> Bool {
        switch policy {
        case .always: return true
        case .never: return false
        case .auto: return modelAsked
        }
    }

    /// Whether the message for `observation` should carry a screenshot.
    /// `.auto`: when the model asked, Accessibility is unavailable, or the element list (menu bar
    /// excluded) is sparser than `sparseThreshold` — typical of games, canvases and some web apps.
    nonisolated static func needsScreenshot(policy: ScreenshotPolicy, modelAsked: Bool, observation: ScreenObservation,
                                            sparseThreshold: Int) -> Bool {
        switch policy {
        case .always: return true
        case .never: return false
        case .auto:
            if modelAsked || !observation.accessibilityAvailable { return true }
            let count = observation.elements.reduce(0) { $1.isMenuBarItem ? $0 : $0 + 1 }
            return count < sparseThreshold
        }
    }

    // MARK: Stream events

    private struct TurnState {
        var sentAt: ContinuousClock.Instant?
        var perceptionMs: Int?
        /// Time spent looking again after the first look, until the screen showed the last batch's effect.
        var settleMs: Int?
        var firstTokenMs: Int?
        var firstActionMs: Int?
        /// Text deltas arrived for the current message (so its full `assistant` copy must not run again).
        var deltasInMessage = false
        var sawDone = false
        var sawLook = false
        var wantScreenshot = false
        var sawUIAction = false
        /// Any command or prose (anything but invalid lines).
        var hadValidOutput = false
        var invalid: [String] = []
        /// It said in plain words that it is about to begin.
        var announced = false
        /// Text of a CLI-generated (`<synthetic>`) message, usually an error notice.
        var syntheticText: String?
        /// The text of a `confirm` that is the latest command touching the UI: it stands in for the risk
        /// gate's question about the next command when it names the same step (`RiskGate.covers`).
        var lastConfirm: String?
        /// `done` or `look` ended the batch: later lines are not run (`look` means "show me first").
        var closedBy: String?
        var ignoredAfterEnd = 0
        /// It answers something the user said while he worked; and that was only a question.
        var answersUser = false, answersQuestion = false, said = false
        /// There is no doubt that it was only a question.
        var onlyAsked = false
        /// What the user said; and what of it he found to be no part of the task.
        var words = "", tookOut: String?
        /// He told the plan, and the user is to agree first.
        var asksAboutPlan = false
        /// Something was asked for (`file read`…) whose answer comes with the next screen.
        var awaitsContent = false
        /// A line was refused before it ran (a missing id, an unterminated quote, an invalid line after
        /// commands): later lines are not run, since they were planned on it.
        var halted = false
        /// Short descriptions of the lines not run because of `halted`.
        var notRun: [String] = []
        /// The target of an `open` in this batch: later commands probably go to that app.
        var openedApp: String?
        /// No command touching the UI came after that `open`. A later click or key may hand off to another
        /// app on purpose (Calendar's Join opens Zoom), so only then must the opened app be in front.
        var openIsLastUI = false
        /// The opened app the done check expects in front.
        var doneCheckApp: String? { openIsLastUI ? openedApp : nil }
        /// The commands of this turn that touch the UI (for spotting a batch that repeats without effect).
        var uiActions: [Action] = []
    }

    private func handle(_ event: ClaudeEvent) {
        switch event {
        case .messageStart:
            guard acceptingStream else { return }
            parser.reset()
            turn.deltasInMessage = false
        case let .textDelta(text):
            guard acceptingStream else { return }
            turn.deltasInMessage = true
            noteFirstToken()
            process(parser.feed(text))
        case .messageStop:
            guard acceptingStream else { return }
            process(parser.finish())
        case let .assistant(text, synthetic):
            guard acceptingStream else { return }
            if synthetic {
                turn.syntheticText = text
            } else if !turn.deltasInMessage, !text.isEmpty {
                // Partial messages are missing: run the complete message instead.
                noteFirstToken()
                process(parser.feed(text))
                process(parser.finish())
            }
        case let .result(result):
            handleResult(result)
        case .waiting: if acceptingStream { ui.agentActivity("Waiting for the model's server, then it goes on by itself") }
        case .initialized, .blockStart, .controlResponse, .controlRequest, .other:
            break
        }
    }

    private func noteFirstToken() {
        if turn.firstTokenMs == nil { turn.firstTokenMs = Self.elapsedMilliseconds(since: turn.sentAt) }
    }

    private func process(_ results: [ParseResult]) {
        for result in results {
            guard acceptingStream else { return } // A callback may have stopped or steered us.
            if let closedBy = turn.closedBy {
                turn.ignoredAfterEnd += 1
                agentLog.info("Ignored a line after \(closedBy, privacy: .public)")
                continue
            }
            if let line = result.unrunLine, ActionParser.looksLikeInventedScreen(line) {
                // The model went on with a screen of its own making: whatever follows, "done" and "it worked"
                // included, is about things that never happened. Stop here and show it the real one.
                inventedScreens += 1
                turn.hadValidOutput = true
                turn.sawLook = true
                turn.closedBy = "an invented screen"
                turn.invalid.append("you wrote a screen yourself; only the app sends <screen>. Nothing after that point ran or happened. Go by the real screen below, and end a batch with look when you need to see one")
                continue
            }
            if turn.awaitsContent, !turn.halted {
                // Only more reading may follow: the model can't know yet what it reads.
                if case .action(.direct(let job)) = result, job.asksForContent {} else {
                    turn.closedBy = "reading"
                    if case .action(let action) = result, action.isControl { continue }
                    turn.ignoredAfterEnd += 1
                    continue
                }
            }
            switch result {
            case .action(.done):
                turn.hadValidOutput = true
                turn.sawDone = true
                turn.closedBy = "done"
            case let .action(.look(screenshot)):
                turn.hadValidOutput = true
                turn.sawLook = true
                turn.wantScreenshot = turn.wantScreenshot || screenshot
                turn.closedBy = "look"
            case let .action(action):
                if turn.halted {
                    turn.notRun.append(action.shortDescription)
                } else if batchFailure == nil, let problem = ElementTargetCheck.problem(for: action, in: screenForGate) {
                    turn.hadValidOutput = true // A command, just not one that can run: no format reminder.
                    turn.invalid.append("could not run '\(action.shortDescription)': \(problem)")
                    halt(command: action.shortDescription, error: problem)
                } else {
                    enqueue(action)
                    if case .hear = action {
                        // What the teammate says isn't known yet, so nothing written after this can count, `done` least of all.
                        turn.sawLook = true
                        turn.closedBy = "hear"
                    }
                }
            case let .prose(text) where TurnMessage.aside(in: text) != nil:
                guard let answer = TurnMessage.aside(in: text) else { continue }
                turn.answersQuestion = true
                takeOutOfTask()
                if turn.halted { turn.notRun.append(answer.truncatedForDisplay(40)) } else { asides.append(answer); enqueue(.say(answer)) }
            case let .prose(text):
                if turn.halted {
                    turn.notRun.append(text.truncatedForDisplay(40))
                } else {
                    if Self.announcesWork(text) { turn.announced = true }
                    enqueue(.say(text))
                }
            case let .invalid(line, reason):
                turn.invalid.append("could not run '\(line)': \(reason)")
                // Later lines may depend on this one: a half-typed message must not be sent by the next
                // `key enter`, and a step missing from the middle of a batch leaves the rest aimed wrong.
                if !turn.halted, turn.sawUIAction || reason == ActionParser.unterminatedQuoteReason {
                    halt(command: line.truncatedForDisplay(40), error: reason)
                }
            }
        }
    }

    /// Stops running the rest of the turn's lines and refuses its `done`.
    private func halt(command: String, error: String) {
        turn.halted = true
        if batchFailure == nil { batchFailure = (command, error) }
    }

    private func enqueue(_ action: Action) {
        turn.hadValidOutput = true
        if batchFailure != nil {
            // A command failed: the executor drops this one and reports it with the rest of the batch.
            executor.enqueue(action)
            return
        }
        switch action {
        case let .remember(text):
            guard let memory = memory() else { return }
            if memory.remember(text) { ui.agentActivity(action.shortDescription) } else { ui.agentSaid(mine("I don't keep passwords, codes or card numbers.")) }
            return
        case let .forget(text):
            if memory()?.forget(text) == true { ui.agentActivity(action.shortDescription) }
            return
        case let .plan(steps):
            // "How far are you?" is no reason for another plan.
            if turn.onlyAsked, turn.tookOut == nil, place?.steps.isEmpty == false {
                if planIsOpen { (turn.asksAboutPlan, turn.closedBy) = (true, "the plan") } else { turn.sawLook = turn.sawLook || !turn.sawUIAction }
                return
            }
            // A new plan after all: then the words were more than a question.
            if let said = turn.tookOut { addToTask(said); (turn.tookOut, turn.answersQuestion) = (nil, false) }
            let isFirst = place?.finished == 0 || planIsOpen
            place?.plan(steps)
            savePlace()
            guard let place else { return }
            ui.agentPlace(place, aloud: isFirst ? place.planAloud : "", goesOn: false)
            if isFirst, !settings().goesOnAlone, place.routine == nil {
                turn.asksAboutPlan = true
                planIsOpen = true
                turn.closedBy = "the plan"
            } else {
                planIsOpen = false
                turn.sawLook = turn.sawLook || !turn.sawUIAction
            }
            return
        case let .show(json):
            do {
                guard settings().visualAnswers else { throw AnswerPanel.Problem(message: "the user turned panels off; answer with say") }
                let next = try AnswerPanel.read(json, known: facts)
                panel = next
                (panelIsNew, panelCameItself) = (true, false)
                dropDesign()
                ui.agentPanel(next)
            } catch {
                let problem = (error as? AnswerPanel.Problem)?.message ?? error.localizedDescription
                panelRefusals += 1
                // The work is done and he couldn't put it right: that is no failure, the result gets its card anyway.
                if panelRefusals > 1, didWork, settings().showsResults { return }
                turn.invalid.append("the panel was not shown: \(problem)")
                halt(command: "show", error: problem)
            }
            return
        default: break
        }
        // The plan was changed, or something was asked in between: the user still has to agree before anything is done.
        if planIsOpen, turn.answersQuestion, action.touchesUI || action.isDirect { turn.ignoredAfterEnd += 1; return } // he is asked again
        if planIsOpen, action.touchesUI || action.changesFiles {
            let problem = "the user hasn't agreed to the plan yet; reply with one `plan` and nothing else"
            turn.invalid.append("could not run '\(action.shortDescription)': \(problem)")
            return halt(command: action.shortDescription, error: problem)
        }
        var action = action
        do { action = try withClearDates(action) } catch {
            let problem = error.localizedDescription
            turn.invalid.append("could not run '\(action.shortDescription)': \(problem)")
            return halt(command: action.shortDescription, error: problem)
        }
        if case .direct(let job) = action {
            turn.sawLook = true // the model sees what came of it
            didWork = true
            if job.asksForContent { turn.awaitsContent = true }
        }
        if action.touchesUI {
            turn.sawUIAction = true
            didWork = true
            turn.uiActions.append(action)
        }
        if case .say(let text) = action {
            // The first thing he says to a question in between answers that, and is no part of the result.
            if turn.answersQuestion, !turn.said, asides.last != text { asides.append(text) }
            turn.said = true
        }
        if turn.firstActionMs == nil { turn.firstActionMs = Self.elapsedMilliseconds(since: turn.sentAt) }
        // The prompt asks for `confirm` right before anything outward-facing or destructive; when the
        // model left it out, or its confirm names something else, ask the user anyway.
        if let question = RiskGate.riskQuestion(for: action, screen: screenForGate, openedApp: turn.openedApp),
           !(turn.lastConfirm.map { RiskGate.covers($0, question) } ?? false) {
            executor.enqueue(.confirm(question.text))
        }
        switch action {
        case let .confirm(text):
            turn.lastConfirm = text
        case let .open(target):
            turn.openedApp = target
            turn.openIsLastUI = true
            turn.lastConfirm = nil
        default:
            if action.touchesUI || action.isDirect {
                turn.lastConfirm = nil
                turn.openIsLastUI = false
            }
        }
        executor.enqueue(action)
        setWorkingPhase(.acting)
    }

    /// What is typed into a spreadsheet: every date in it so that it can't become another one (see `SheetDates`).
    private func withClearDates(_ action: Action) throws -> Action {
        guard SheetDates.isSheet(app: screenForGate?.bundleID, opened: turn.openedApp) else { return action }
        switch action {
        case .type(let text): return .type(try SheetDates.clean(text))
        case let .set(target, text): return .set(target, try SheetDates.clean(text))
        default: return action
        }
    }

    private func handleResult(_ result: TurnResult) {
        guard outstandingTurns > 0 else { return }
        lastActivity = Date()
        if let tokens = result.conversationTokens, tokens > 0 { contextTokens = tokens }
        if ignoredTurns > 0 {
            // The result of a turn we interrupted.
            outstandingTurns -= 1
            ignoredTurns -= 1
            if ignoredTurns == 0, steerAwaitsInterruptedResult { sendPendingSteer() }
            return
        }
        if result.terminalReason == TurnResult.outputLimitReason {
            // The reply stopped at the output limit mid-line: running that line would run a cut-off command
            // (`click #1` of `click #12`, `type "hello wor`).
            let cutOff = parser.pending.trimmingCharacters(in: .whitespacesAndNewlines)
            parser.reset()
            if !cutOff.isEmpty {
                turn.invalid.append("your reply was cut off at the output limit, so its last line '\(cutOff)' was not run; keep replies short")
            }
        } else if result.isError {
            // The task ends: a half-received last line must not run.
            parser.reset()
        } else {
            process(parser.finish())
        }
        outstandingTurns -= 1
        let finished = turn
        let gen = generation

        // A CLI notice (e.g. "API Error: …") instead of any model output is a failure even if the
        // result isn't flagged as one.
        let onlyCLINotice = !(finished.syntheticText ?? "").isEmpty && !finished.hadValidOutput && finished.invalid.isEmpty
        if result.isError || onlyCLINotice {
            failTurn(result, syntheticText: finished.syntheticText)
            return
        }

        let metrics = TurnMetrics(firstTokenMs: finished.firstTokenMs, firstActionMs: finished.firstActionMs,
                                  turnMs: Self.elapsedMilliseconds(since: finished.sentAt),
                                  perceptionMs: finished.perceptionMs, settleMs: finished.settleMs)
        lastMetrics = metrics
        ui.agentMetrics(metrics)

        Task { [weak self, executor] in
            await executor.drain()
            self?.turnDrained(finished, generation: gen)
        }
    }

    /// Every command of the finished turn ran: decide whether to finish, pause or continue.
    private func turnDrained(_ finished: TurnState, generation gen: Int) {
        guard gen == generation else { return }
        // Read live: a command can fail during the drain, after `finished` was copied.
        let failure = batchFailure
        drainedFailure = nil
        if failure == nil, finished.sawUIAction {
            consecutiveFailedTurns = 0
            lastFailure = nil
        }
        if finished.asksAboutPlan, failure == nil { askAboutPlan(generation: gen); return }
        let onlyTalked = !finished.sawUIAction && !finished.sawLook && finished.invalid.isEmpty
        // "خلاص سيبك منها", and he let it go.
        if finished.sawDone, failure == nil, !finished.sawUIAction, SpokenOrder.letsGo(SpokenWords.of(finished.words)) { return planIsOpen ? leavePlan(said: finished.said) : finishTask(.stopped) }
        // The question about the plan was put aside for something else: it comes again.
        if planIsOpen, failure == nil, onlyTalked, place?.steps.isEmpty == false {
            // Unless what they said means that they don't want it any more. Then it ends here, and nothing was done. When he also said
            // something ("I didn't get that"), he is asked once whether that is what they meant.
            if finished.sawDone, !finished.answersQuestion {
                guard finished.said, !askedIfLeft else { return leavePlan(said: finished.said || askedIfLeft) }
                askedIfLeft = true
                stepCount += 1
                let feedback = "your plan still waits for the user's yes. If they don't want the task any more, reply with done alone; if they want it changed, reply with one `plan`; if you only answered or didn't understand, reply with look"
                lookTask = Task { [weak self] in await self?.observeAndSend(.continuation(extraFeedback: [feedback]), wantScreenshot: false, generation: gen) }
                return
            }
            askAboutPlan(generation: gen)
            return
        }
        if askedIfLeft, planIsOpen, failure == nil, !finished.sawUIAction { askAboutPlan(generation: gen); return }
        if finished.sawUIAction || finished.sawLook { (beforeWords, toldToGoOn) = (nil, false) }
        let isOpen = place.map { !$0.steps.isEmpty && $0.current < $0.steps.count } ?? false
        // He ends it once more, with steps still open: then "go on" brings it back.
        if finished.sawDone, failure == nil, !finished.sawUIAction, toldToGoOn, isOpen {
            leavePlace(.stopped)
            return finishTask(.stopped)
        }
        // He answered something said in between, and would stop there. The task isn't finished by that, unless he says so once more.
        if finished.answersUser, failure == nil, onlyTalked && finished.said || finished.answersQuestion && finished.sawDone, place.map({ $0.steps.isEmpty || $0.current < $0.steps.count }) ?? true {
            stepCount += 1
            toldToGoOn = true
            let task = (taskInWords ?? place?.task).map { " (“\($0.truncatedForDisplay(300))”)" } ?? ""
            let feedback = "the user has your answer. The task itself\(task) goes on\(place?.whereItIs.map { ", and \($0)" } ?? ""): do what is left of it now. Only if it is finished already, or the user wants it stopped or replaced, reply with done alone"
            lookTask = Task { [weak self] in await self?.observeAndSend(.continuation(extraFeedback: [feedback]), wantScreenshot: false, generation: gen) }
            return
        }
        if finished.sawDone, failure == nil {
            if finished.sawUIAction,
               DoneCheck.needsCheck(lastUIAction: finished.uiActions.last, openedApp: finished.doneCheckApp,
                                    focused: screenForGate?.elements.first(where: \.focused)) {
                verifyDone(finished, generation: gen)
            } else {
                finishTask()
            }
            return
        }
        let problems = finished.invalid + (finished.announced && !finished.sawUIAction && !finished.sawLook ? ["you said what you are going to do, but wrote no command"] : []) + Self.skippedLineNotes(finished, failure: failure)
        // "Let me start by reading the file.", and then nothing: that is no answer, it only forgot the commands.
        let onlyAnnounced = finished.announced && failure == nil && !finished.sawUIAction && !finished.sawLook && formatRetries < 1
        let onlyInvalid = !finished.invalid.isEmpty && !finished.hadValidOutput || onlyAnnounced
        guard (failure != nil && !onlyInvalid) || finished.sawUIAction || finished.sawLook
                || (onlyInvalid && formatRetries < 1) else {
            if onlyInvalid { ui.agentSaid(mine("I couldn't turn Claude's reply into commands, so I stopped.")) }
            // Only say/annotations/prose: the model answered.
            finishTask(onlyInvalid ? .gaveUp : .done)
            return
        }
        let current = settings()
        guard stepCount < current.maxStepsPerTask else {
            ui.agentSaid(mine("I paused after \(stepCount) steps. Say \"keep going\" to continue."))
            // "keep going" should still hear what the last batch did.
            leavePlace(place?.steps.isEmpty == false || settings().isInTeam ? .limit : nil)
            finishTask(.gaveUp, keepFeedback: true)
            lastTaskHitStepLimit = true
            return
        }
        guard inventedScreens < 3 else {
            ui.agentSaid(mine("The AI model lost track of the real screen, so I stopped. Please check what was done, or try a smarter model."))
            finishTask(.gaveUp)
            return
        }
        if failure == nil, !onlyInvalid, renewConversation() { return }
        reachedStep = false
        stepCount += 1
        let outgoing: Outgoing
        if onlyInvalid {
            formatRetries += 1
            outgoing = .formatReminder(problems: problems)
        } else {
            outgoing = .continuation(extraFeedback: problems)
            // Judged with the screen read after the batch (`failedTurnsExhausted`), when it goes out.
            drainedFailure = failure
        }
        pendingBatch = finished.uiActions
        let batchEnded = ContinuousClock.now
        let firstLookMs = finished.sawUIAction ? max(0, current.settleDelayMs) : 0
        // Look again while the screen looks unchanged, unless nothing in the batch would show, a command
        // failed (the model hears about that anyway), or the element tree can't show the effect (a point
        // click or drag on a canvas, a sparse screen where pixels matter): those looks would only run to the cap.
        let sparse = screenForGate.map {
            Self.needsScreenshot(policy: .auto, modelAsked: false, observation: $0, sparseThreshold: current.sparseElementThreshold)
        } ?? true
        let settle = !onlyInvalid && failure == nil && SettleTracker.expectsVisibleChange(finished.uiActions)
            && SettleTracker.treeCanShowEffect(of: finished.uiActions, actedOnSparseScreen: sparse)
            ? (plan: continuationSettlePlan(after: finished.uiActions), batchEnded: batchEnded) : nil
        lookTask = Task { [weak self] in
            if firstLookMs > 0 {
                // Let the UI catch up before looking; a stop or steer abandons this via the generation.
                try? await Task.sleep(for: .milliseconds(firstLookMs))
            }
            guard let self, gen == self.generation else { return }
            await self.observeAndSend(outgoing, wantScreenshot: finished.wantScreenshot, generation: gen, settle: settle)
        }
    }

    static func announcesWork(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(let me|i'll|i’ll|i will|i'm going to|i’m going to|first, i)\b|(هبدأ|هبتدي|سأبدأ|سأقوم|خليني|دعني|هقوم)"#, options: .regularExpression) != nil
    }

    /// Feedback about lines of the turn that were not run: after a refused line, and after `done` or `look`.
    private static func skippedLineNotes(_ finished: TurnState, failure: (command: String, error: String)?) -> [String] {
        var notes: [String] = []
        if !finished.notRun.isEmpty {
            notes.append("\(finished.notRun.count) later line(s) were not run because an earlier one could not run: "
                         + finished.notRun.prefix(5).joined(separator: "; "))
        }
        if finished.ignoredAfterEnd > 0, let closedBy = finished.closedBy {
            let advice = closedBy == "look" || closedBy == "reading" ? ": write commands after you see the new screen" : ""
            notes.append("\(finished.ignoredAfterEnd) line(s) after \(closedBy) were not run\(advice)")
        }
        if finished.sawDone, let failure {
            notes.append("your done was not accepted because “\(failure.command)” did not run; check the screen: if the "
                         + "earlier commands already did the task, reply with done alone; don't repeat a step that may have worked")
        }
        return notes
    }

    // MARK: Checking done

    /// A `done` after a click, Return or app `open`: look until the screen shows the effect (or a short
    /// timeout), then finish, or tell the model once why the done was not accepted. This is the turn's
    /// only settle: the first look comes `settleDelayMs` after the batch, and the timeout counts from there too.
    private func verifyDone(_ finished: TurnState, generation gen: Int) {
        let current = settings()
        let before = lastScreenFingerprint
        let batchEnded = ContinuousClock.now
        let firstLookMs = max(0, current.settleDelayMs)
        let lastUIAction = finished.uiActions.last
        let openedApp = finished.doneCheckApp
        // The app the executor's `open` actually brought forward: matched by pid, whatever its localized name.
        let openedPID = openedApp == nil ? nil : executor.openedAppPID
        let focused = screenForGate?.elements.first(where: \.focused)
        let threshold = current.sparseElementThreshold
        let plan = SettleTracker.Plan(recheckWaits: [doneCheckInterval], quiet: nil, cap: doneCheckTimeout)
        func refusal(_ observation: ScreenObservation) -> String? {
            DoneCheck.refusal(lastUIAction: lastUIAction, before: before, after: observation, openedApp: openedApp,
                              openedPID: openedPID, focused: focused, sparseThreshold: threshold)
        }
        lookTask = Task { [weak self] in
            if firstLookMs > 0 { try? await Task.sleep(for: .milliseconds(firstLookMs)) }
            guard let self, gen == self.generation else { return }
            guard let check = await self.settle(plan, baseline: before, batchEnded: batchEnded, first: nil, generation: gen,
                                                goal: { refusal($0) == nil }) else { return }
            guard let refusal = refusal(check.observation) else {
                self.finishTask()
                return
            }
            guard self.doneRefusals == 0 else {
                self.ui.agentSaid(mine("I'm not certain the last step worked."))
                self.finishTask(showsResult: false) // also drops the batch's feedback, so it can't reach the next task
                return
            }
            self.doneRefusals += 1
            self.stepCount += 1
            self.pendingBatch = [] // The refusal already says nothing changed.
            let feedback = ["You wrote done, but \(refusal). Look at the screen: if the task already took effect, reply "
                            + "with done alone; otherwise try another way. Don't repeat a send or submit that may have worked."]
            let outgoing = Outgoing.continuation(extraFeedback: feedback + finished.invalid
                                                 + Self.skippedLineNotes(finished, failure: nil))
            if Self.needsScreenshot(policy: current.screenshotPolicy, modelAsked: false, observation: check.observation,
                                    sparseThreshold: current.sparseElementThreshold) {
                // The check looked without a screenshot; this message should carry one.
                await self.observeAndSend(outgoing, wantScreenshot: false, generation: gen)
            } else {
                let readMs = Self.milliseconds(check.lastReadStarted.duration(to: ContinuousClock.now))
                self.send(outgoing, observation: check.observation, perceptionMs: readMs)
            }
        }
    }

    /// What a task or a team came to, in a card, when the user wants that.
    public func showResult(_ said: String, of task: String) {
        let current = settings()
        guard current.showsResults, let result = AnswerPanel.result(said, of: task, withSmall: current.showsSmallResults) else { return }
        dropDesign()
        // "I opened Safari." needs no design.
        guard current.visualAnswers, let designer, !AnswerPanel.isSmall(said) else { return put(result) }
        let patience = designPatience
        pending = (result, false)
        designing = Task { [weak self] in
            let plain = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(patience))
                if !Task.isCancelled, let self { self.pending?.isShown = true; self.put(result) }
            }
            let design = await withTaskCancellationHandler { await designer.design(result, said: said, task: task) } onCancel: { plain.cancel() }
            plain.cancel()
            // Cancelled: the user closed or kept the plain one, or something newer came up.
            guard let self, !Task.isCancelled else { return }
            (self.designing, self.pending) = (nil, nil)
            self.put(design ?? result)
        }
    }

    /// Something new begins: a result that still waits for its design comes up as it is.
    public func settleResult() {
        if let pending, !pending.isShown { put(pending.plain) }
        dropDesign()
    }

    private func put(_ result: AnswerPanel) {
        guard panel != result else { return }
        (panel, panelCameItself) = (result, true)
        ui.agentPanel(result)
    }

    /// Puts the task that ended into the memory.
    private func keepTask(result: String? = nil) {
        guard let task = taskInWords else { return }
        taskInWords = nil
        memory()?.finished(task, result: result ?? lastSaid)
    }

    /// Ends the task. The executor's leftover feedback (results, failures, skip notes) is dropped so it can't
    /// reach an unrelated next task's first screen, unless `keepFeedback` (the step-limit pause, where
    /// "keep going" continues the same work).
    /// `showsResult`: he is sure enough of it for a card.
    private func finishTask(_ ending: Ending = .done, keepFeedback: Bool = false, showsResult: Bool = true) {
        let ended = taskInWords == nil ? nil : place
        defer { if let ended { onEnded?(ending, ended, lastSaid) } }
        if place?.interrupted == nil { leavePlace(nil) }
        // A chart that he was only asked about stays: he answered, and changed nothing.
        if ending == .done, showsResult, !settings().isInTeam, let task = taskInWords, !panelIsNew, didWork || panelCameItself || panel?.isResult != false {
            let said = answer.joined(separator: "\n")
            // He did nothing yet and asks which one is meant.
            if didWork || said.contains("http") || LiveWords.sentences(said).last.map(LiveWords.isQuestion) != true { showResult(said, of: task) }
        }
        if ending == .done, panelIsNew, didWork, settings().showsResults { panelCameItself = true }
        keepTask()
        if !keepFeedback { _ = executor.takeFeedback() }
        executor.isPaused = false
        (heldByVoice, planIsOpen, handsAreOn) = (false, false, false)
        clearSteer()
        phase = .idle
        ui.agentActivity(nil)
    }

    // MARK: Failures

    private func failTurn(_ result: TurnResult, syntheticText: String?) {
        let synthetic = syntheticText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // An API model (HTTPModelSession): its message names the provider and what to fix. Provider details
        // in it ("requested 140123 tokens", "authorization") must not turn it into a Claude Code sign-in error.
        if result.terminalReason == TurnResult.modelAPIErrorReason {
            let text = (result.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            endTaskWithError(text.isEmpty ? (synthetic.isEmpty ? "The model returned an error" : synthetic) : text)
            return
        }
        let lowered = synthetic.lowercased()
        let isAuth = result.looksLikeAuthError || lowered.contains("login") || lowered.contains("log in")
            || lowered.contains("auth")
        let message: String
        let apiKeyText = [result.text ?? "", synthetic].first { $0.localizedCaseInsensitiveContains("api key") }
        if isAuth, let apiKeyText, !apiKeyText.isEmpty {
            // An API model (MiniMax, …): its own message names the provider and where to fix the key.
            message = apiKeyText.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if isAuth {
            #if os(Windows)
            message = "Claude isn't signed in on this PC. \(ClaudeCLI.howToSignIn)"
            #else
            message = "Claude Code rejected its sign-in. Open Terminal, run claude, and sign in again."
            #endif
        } else if let text = result.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            message = text
        } else if !synthetic.isEmpty {
            message = synthetic
        } else {
            message = "Claude returned an error"
        }
        endTaskWithError(message)
    }

    private func fail(with error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        endTaskWithError(message)
    }

    /// An error that passes: the connection, a busy server, a process that died.
    static func passes(_ message: String) -> Bool {
        message.range(of: #"(?i)offline|internet|connection|connect to|couldn.t (reach|find)|didn.t respond|network|timed? ?out|overloaded|rate limit|temporarily|server error|took too long|closed the|stopped unexpectedly|usage limit|limit reached|\b(429|50[0234]|529)\b|econn|enotfound|fetch failed"#, options: .regularExpression) != nil
            && message.range(of: #"(?i)api key|sign in|signed in|base url isn.t valid|\(404\)"#, options: .regularExpression) == nil
    }

    private func endTaskWithError(_ message: String) {
        let why: TaskPlace.Interruption = Self.passes(message) ? .connection : .failed
        // A lost connection right at the start loses nothing, but he should still come back to it by himself.
        if why == .connection, settings().goesOnAlone, place?.isWorthKeeping == false { place?.since = ["nothing yet"] }
        let ended = place
        defer { if let ended { onEnded?(.failed, ended, message) } }
        let left = why == .failed && place?.steps.isEmpty != false && !settings().isInTeam ? nil : why
        keepTask(result: "failed: \(message)")
        generation += 1
        cancelLook()
        executor.cancelAll()
        _ = executor.takeFeedback()
        executor.isPaused = false
        clearSteer()
        unsentTaskInstruction = nil
        taskAwaitsCLI = false
        phaseBeforeConfirm = nil
        (heldByVoice, handsAreOn) = (false, false)
        let shown = problemsInArabic() ?? (speaksArabic == true) ? InArabic.problem(message) : message
        ui.agentError(shown)
        phase = .error(shown)
        ui.agentActivity(nil)
        leavePlace(left)
    }

    private func sessionTerminated(_ stderrTail: String?) {
        resetConversation()
        launchSettings = nil
        guard phase.isBusy else { return }
        var message = "Claude Code stopped unexpectedly."
        if let tail = stderrTail?.trimmingCharacters(in: .whitespacesAndNewlines), !tail.isEmpty {
            message += " " + String(tail.suffix(400))
        }
        endTaskWithError(message)
    }

    // MARK: Helpers

    /// Forget the turn counters of the previous CLI process (after a restart or exit). Callers only
    /// do this while no task is mid-flight (it is ending, or a new one is starting).
    private func resetConversation() {
        screenLists.reset()
        facts = KnownFacts()
        memoryIsKnown = false
        nextScreenInFull = false
        conversationTurns = 0
        contextTokens = 0
        lastTaskHitStepLimit = false
        lastActivity = nil
        outstandingTurns = 0
        ignoredTurns = 0
    }

    /// Sets a working phase, or records it to restore after a confirmation. A pause stays until
    /// `userResumed()` (or a steer) moves on.
    private func setWorkingPhase(_ newPhase: AgentPhase) {
        switch phase {
        case .paused: break
        case .confirming: phaseBeforeConfirm = newPhase
        default: phase = newPhase
        }
    }

    static func sameLaunchSettings(_ a: AgentSettings, _ b: AgentSettings) -> Bool {
        a.model == b.model && a.effort == b.effort && a.customInstructions == b.customInstructions
            && a.claudePath == b.claudePath
    }

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant?) -> Int? {
        start.map { milliseconds($0.duration(to: ContinuousClock.now)) }
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }
}
