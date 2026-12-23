import AppKit
import ApplicationServices
import ChefCore
import os

/// Runs the model's actions strictly in order on a single worker task.
///
/// - `enqueue` returns immediately; a worker starts when the queue was idle.
/// - `drain()` waits until the queue is empty and nothing is in flight (any number of callers).
/// - `cancelAll()` drops the queue, cancels the in-flight action (input loops stop at their next
///   step, without leaving keys or buttons pressed) and resumes all drainers.
/// - While `isPaused`, the worker waits before starting the next action.
///
/// Failures (unresolvable elements, unknown keys, failed `open`) are reported to the delegate and
/// as feedback. A failure of a command that touches the UI, or a declined confirmation (explicit
/// `confirm`, typing into a password field, a guarded shortcut such as ⌘Q, or opening a file or
/// non-web URL), drops the rest of the queue, and later actions are dropped too until the agent loop
/// has read the feedback (`takeFeedback`) or called `cancelAll` (see `BatchDrop`): the rest of the
/// batch was planned on that command, and commands the model is still streaming can't run past the
/// user's "no".
///
/// Approvals are scoped: an approved `confirm` covers password checks in the next action only, and
/// only when it mentions a password (`PasswordCheck`); a password approval covers that field only;
/// guarded shortcuts and risky `open`s always ask with their own executor-written prompt, unless that
/// same prompt was the last one approved.
///
/// Chef Driver's own windows are invisible to perception, so input acts as if they weren't there:
/// the command panel gives up keyboard focus before keys are posted, and its windows let mouse
/// events through at a pointer target (see `ActuationWindows`).
@MainActor
final class ActionExecutor: ActionExecuting {
    weak var delegate: ActionExecutorDelegate?
    func beginTask() {
        ownWork.taskStarted()
        directFiles.taskStarted()
    }

    var isPaused = false {
        didSet {
            if !isPaused { resumePauseWaiters() }
        }
    }

    private let resolver: any ElementResolving
    private let overlay: any OverlayPresenting
    private let settings: AppSettings
    private let input: InputController
    private let launcher: AppLauncher

    private var queue: [Action] = []
    private var worker: Task<Void, Never>?
    /// Bumped by `cancelAll`; a worker or action from an older generation must not report back.
    private var generation = 0
    private var drainWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var pauseWaiters: [CheckedContinuation<Void, Never>] = []
    private var feedback: [String] = []
    /// When an explicit `confirm` was approved; the next action that touches the UI takes it.
    private var confirmApprovedAt: TimeInterval?
    /// The approved `confirm` mentioned a password, so it may cover the next action's password checks.
    private var confirmCoversPassword = false
    /// The `confirm` right before the action being performed covers its password checks.
    private var actionIsConfirmed = false
    /// The text of the last approved `confirm`, taken (like `confirmApprovedAt`) by the next action.
    private var approvedConfirmText: String?
    /// The approved `confirm` right before the action being performed, whatever it said: it can cover
    /// the live Return/Space question when it names the same button (`LiveKeyCheck.Question`).
    private var precedingConfirm: String?
    /// Password fields the user approved typing into, each approval for that field only.
    private var approvedPasswordFields: [(element: AXUIElement, uptime: TimeInterval)] = []
    /// The last approved guarded-shortcut or `open` prompt, cleared by any other approval.
    private var lastExactApproval: (prompt: String, uptime: TimeInterval)?
    /// Drops the rest of the batch after a failure or a "no", until `takeFeedback` or `cancelAll`.
    private var batchDrop = BatchDrop()
    /// The app this batch's last `open` brought forward, for the agent loop's done check.
    private(set) var openedAppPID: Int32?
    /// Set when an `open` returned before its app came to the front: keys wait for that app (see
    /// `ensureKeyboardTarget`). It ends when the app is in front, at the next observation, when the
    /// agent loop reads the feedback (`takeFeedback`, the end of a batch or instant run), on
    /// `cancelAll` (a new generation), or after `KeyboardTarget.Hold.lifetime`.
    private var keyboardHold: KeyboardTarget.Hold?

    private static let logger = Logger(subsystem: "app.chefdriver", category: "executor")
    /// How long an approval stays usable (a `confirm` for the next action, a password approval for
    /// its field, an exact prompt for an identical repeat).
    private static let approvalWindow: TimeInterval = 15
    private static let maxFeedbackItems = 20
    private static let maxWait = 15_000
    private static let passwordPrompt = "Type into a password field?"
    private static let unknownFieldPrompt = "Type into a field that may be a password field?"
    /// Half the side of the square drawn around a point target.
    private static let pointAnnotationRadius: CGFloat = 22

    private static let clickSettle: Duration = .milliseconds(35)
    private static let keySettle: Duration = .milliseconds(15)
    private static let typeSettle: Duration = .milliseconds(10)
    /// After the command panel gives keyboard focus back, before keys are posted.
    private static let focusSettle: Duration = .milliseconds(40)
    /// Around a pointer action whose target was under one of Chef Driver's windows.
    private static let passThroughSettle: Duration = .milliseconds(15)
    /// Polling for focus to move after a Tab or Return, and the longest wait for it.
    private static let focusPoll: Duration = .milliseconds(15)
    private static let focusMoveTimeout: Duration = .milliseconds(250)
    /// Polling for focus to land after `set` clicks its target or after ⌘L, and the longest wait.
    private static let focusLandPoll: Duration = .milliseconds(25)
    private static let focusLandTimeout: Duration = .milliseconds(250)
    /// After a shortcut that opens a field or a window, and when the focus was in that field already.
    private static let focusShortcutTimeout: Duration = .milliseconds(450)
    private static let focusAlreadyThere: Duration = .milliseconds(90)
    /// How long an app gets to put a copy on the clipboard.
    private static let copyTimeout: Duration = .milliseconds(450)
    /// Polling for a held app to come to the front before keys are sent, and the longest wait.
    private static let keyboardTargetPoll: Duration = .milliseconds(25)
    private static let keyboardTargetTimeout: Duration = .milliseconds(500)

    init(resolver: any ElementResolving, overlay: any OverlayPresenting, settings: AppSettings,
         input: InputController = InputController(), launcher: AppLauncher = AppLauncher()) {
        self.resolver = resolver
        self.overlay = overlay
        self.settings = settings
        self.input = input
        self.launcher = launcher
        launcher.prewarm()
    }

    // MARK: - ActionExecuting

    func enqueue(_ action: Action) {
        guard !action.isControl else { return }
        if batchDrop.isDropping {
            batchDrop.drop(action)
            Self.logger.info("Dropped \(action.actuationKind, privacy: .public) after a failed or declined command")
            return
        }
        queue.append(action)
        startWorkerIfNeeded()
    }

    func drain() async {
        guard isBusy else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if Task.isCancelled || !isBusy {
                    continuation.resume()
                } else {
                    drainWaiters[id] = continuation
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in self?.resumeDrainWaiter(id) }
        }
    }

    /// Whether the browser's tab in front is one he opened in this task. The user's own page never makes room for his.
    private var tabIsOwn = false
    func taskStarted() { tabIsOwn = OwnWindow.opened }

    func cancelAll() {
        generation &+= 1
        queue.removeAll()
        worker?.cancel()
        Stage.giveBack()
        worker = nil
        batchDrop = BatchDrop()
        confirmApprovedAt = nil
        confirmCoversPassword = false
        actionIsConfirmed = false
        approvedConfirmText = nil
        precedingConfirm = nil
        approvedPasswordFields.removeAll()
        lastExactApproval = nil
        heldConfirm = nil
        openedAppPID = nil
        resumePauseWaiters() // a paused (now stale) worker wakes up and exits
        resumeDrainWaiters()
    }

    func takeFeedback() -> [String] {
        var items = feedback + (TeamLink.shared?.takeInbox() ?? [])
        if let note = batchDrop.takeNote() { items.append(note) }
        feedback.removeAll()
        heldConfirm = nil
        keyboardHold = nil // the batch is over; the next one starts from a fresh look
        openedAppPID = nil
        // A `confirm` covers the next action of its own batch only. One whose action never ran (the line
        // after it was refused before reaching the queue) must not carry into the next turn.
        confirmApprovedAt = nil
        confirmCoversPassword = false
        approvedConfirmText = nil
        precedingConfirm = nil
        return items
    }

    private let directFiles = MacDirectFiles()
    /// What he wrote himself in this task: replacing that isn't asked about.
    private let ownWork = OwnWork()

    // MARK: - Queue

    private var isBusy: Bool { worker != nil || !queue.isEmpty }

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        let generation = generation
        worker = Task { [weak self] in
            await self?.runQueue(generation: generation)
        }
    }

    private func runQueue(generation gen: Int) async {
        while gen == generation, !Task.isCancelled {
            if isPaused {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    pauseWaiters.append(continuation)
                }
                continue
            }
            guard !queue.isEmpty else { break }
            let action = queue.removeFirst()
            await perform(action, generation: gen)
        }
        // After cancelAll, the new generation owns `worker` and the drainers were already resumed.
        guard gen == generation else { return }
        worker = nil
        Stage.giveBackSoon()
        resumeDrainWaiters()
    }

    private func resumeDrainWaiters() {
        let waiters = drainWaiters
        drainWaiters.removeAll()
        for waiter in waiters.values { waiter.resume() }
    }

    private func resumeDrainWaiter(_ id: UUID) {
        drainWaiters.removeValue(forKey: id)?.resume()
    }

    private func resumePauseWaiters() {
        let waiters = pauseWaiters
        pauseWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func addFeedback(_ text: String) {
        feedback.append(text)
        if feedback.count > Self.maxFeedbackItems {
            feedback.removeFirst(feedback.count - Self.maxFeedbackItems)
        }
    }

    // MARK: - Performing

    private enum ExecutorError: Error {
        /// Reported to the delegate and fed back to the model.
        case failed(String)
        /// The user said no: feed back and drop the rest of the queue.
        case declined(String)
    }

    /// `verify` found a button or field disabled; `resolveEnabled` gives it a moment before refusing.
    private struct DisabledTarget: Error {
        let message: String
    }

    /// Where an action lands on screen.
    private struct ResolvedTarget {
        var point: CGPoint
        var element: ResolvedElement?
    }

    private func perform(_ action: Action, generation gen: Int) async {
        let started = ContinuousClock.now
        if action.touchesUI || action.isDirect {
            // An approved `confirm` that mentioned a password covers the next action that does
            // something, and only that one.
            let confirmIsFresh = confirmApprovedAt.map {
                ProcessInfo.processInfo.systemUptime - $0 < Self.approvalWindow
            } ?? false
            actionIsConfirmed = confirmCoversPassword && confirmIsFresh
            precedingConfirm = confirmIsFresh ? approvedConfirmText : nil
            confirmApprovedAt = nil
            confirmCoversPassword = false
            approvedConfirmText = nil
        }
        let outcome: String
        do {
            try await execute(action, generation: gen)
            outcome = "done"
        } catch ExecutorError.failed(let message) {
            outcome = "failed"
            if gen == generation {
                addFeedback(message)
                if BatchDrop.failureDropsRest(action) {
                    batchDrop.start(.failed(action.shortDescription), dropping: queue)
                    queue.removeAll()
                }
                delegate?.executorDidFail(action, error: message)
                // The message can carry an `open` target (a URL or search text): keep it out of the
                // persisted log.
                Self.logger.error("\(action.actuationKind, privacy: .public) failed: \(message, privacy: .private)")
            }
        } catch ExecutorError.declined(let message) {
            outcome = "declined"
            if gen == generation {
                addFeedback("User declined: \(message)")
                batchDrop.start(.declined, dropping: queue)
                queue.removeAll()
            }
        } catch {
            outcome = "cancelled"
        }
        let elapsed = (ContinuousClock.now - started).actuationMilliseconds
        Self.logger.debug("\(action.actuationKind, privacy: .public) \(outcome, privacy: .public) in \(elapsed, format: .fixed(precision: 1)) ms")
    }

    /// This agent's turn with its own window in front. Without it nothing of the batch may run: it would go to somebody else's.
    private func takeTurn() async throws {
        do { try await Stage.take() } catch let error as OwnWindowError { throw ExecutorError.failed(error.localizedDescription) }
    }

    private func execute(_ action: Action, generation gen: Int) async throws {
        if action.touchesUI { try await takeTurn() }
        switch action {
        case let .click(target, button, count, modifiers):
            let mods = modifiers.isEmpty ? "" : " with " + KeyCombo(modifiers: modifiers, key: "").displayName
            announce(action, "\(Self.clickVerb(button: button, count: count)) \(phrase(for: target))\(mods)")
            try await click(resolveEnabled(target), button: button, count: count, modifiers: modifiers)

        case .move(let target):
            announce(action, "Move to \(phrase(for: target))")
            let point = try resolve(target).point
            try await withPointerPassThrough(at: [point]) {
                try await glide(to: point)
                await input.hover(at: point)
            }

        case let .drag(from, to):
            announce(action, "Drag \(phrase(for: from)) to \(phrase(for: to))")
            let start = try resolve(from)
            let end = try resolve(to)
            try await withPointerPassThrough(at: [start.point, end.point]) {
                try await glide(to: start.point)
                try Task.checkCancellation()
                let duration = max(0.2, settings.mouseSpeed.glideDuration * 1.5)
                try ensureInOwnRegion(end.point)
                overlay.moveAgentCursor(to: end.point, duration: duration)
                await input.drag(from: start.point, to: end.point, duration: duration)
                await settle(Self.clickSettle)
            }

        case let .scroll(target, dx, dy):
            announce(action, Self.scrollDescription(dx: dx, dy: dy) + (target.map { " in \(phrase(for: $0))" } ?? ""))
            // In the background the user's pointer can be anywhere: scroll where the agent is, or in the middle
            // of the window it works in.
            let point = try target.map { try resolve($0).point }
                ?? (BackgroundMode.worksInFrontApp ? overlay.agentCursorPoint ?? Self.frontWindowMiddle() : nil)
            // Without a target the wheel event goes wherever the pointer is, which may be the panel
            // the user just clicked into.
            try await withPointerPassThrough(at: [point ?? input.mouseLocation]) {
                if let point {
                    try await glide(to: point)
                    try Task.checkCancellation()
                }
                await input.scroll(at: point, dx: dx, dy: dy)
            }

        case .type(let text):
            await prepareKeyboard()
            try await ensureKeyboardTarget()
            let field = await ActuationAX.focusedField()
            try Task.checkCancellation()
            announce(action, Self.typeDescription(Self.firstPart(of: text), into: field))
            try await checkPasswordField(field, generation: gen)
            try await typeGuarded(text, firstField: field, action: action, generation: gen)

        case let .set(target, text):
            try await set(target, to: text, action: action, generation: gen)

        case .key(let combos):
            announce(action, "Press " + combos.map(\.displayName).joined(separator: " "))
            if combos.contains(where: { $0.modifiers == [.command] && ["t", "n"].contains($0.key) }) { tabIsOwn = true }
            let unknown = input.unknownKeys(in: combos)
            guard unknown.isEmpty else {
                throw ExecutorError.failed("unknown key " + unknown.map { "\"\($0)\"" }.joined(separator: ", "))
            }
            if Stage.isOn, AgentRegion.current != nil, combos.contains(where: { $0.rearrangesWindows(in: TargetApp.query ?? "") }) { throw ExecutorError.failed(KeyCombo.staysInPlace) }
            let held = heldConfirm
            heldConfirm = nil
            if var prompt = await Self.guardedShortcutPrompt(for: combos) {
                if let held, !prompt.contains("“") { prompt += " The agent says: “\(held.truncatedForDisplay(90))”" }
                try await requireExactApproval(prompt, generation: gen)
            } else if let held {
                try await askUser(held, generation: gen) // another app came to the front: ask what was held back
            }
            await prepareKeyboard()
            try await ensureKeyboardTarget()
            try Task.checkCancellation()
            let last = combos.last
            var focusBefore: ActuationAX.FocusedField?
            if last.map(Self.movesFocus) == true {
                focusBefore = await ActuationAX.focusedField()
            } else if last?.key == "return", last?.modifiers.isEmpty == true,
                      NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" {
                // Return on a selected file opens its name for typing (it ends the typing when already there).
                let field = await ActuationAX.focusedField()
                if !Self.isTextInput(field.role) { focusBefore = field }
            }
            let clipboardBefore = NSPasteboard.general.changeCount
            try await pressCheckingLiveTargets(combos, generation: gen)
            await settle(InputController.frontIsOffice ? .milliseconds(120) : Self.keySettle)
            if combos.contains(where: { $0.modifiers == [.command] && $0.key == "n" }) { await OwnWindow.waitForNew() }
            if let focusBefore {
                await waitForFocusToMove(from: focusBefore)
            } else if last.map(Self.copies) == true {
                try await waitForCopy(since: clipboardBefore)
            }

        case .open(let target):
            announce(action, "Open \(target.truncatedForDisplay(48))")
            // While keys are held for another app, no keys: the page opens through the launcher.
            let page = AppLauncher.webURL(for: target)
            var place: (browser: AppLauncher.FrontBrowser, isFront: Bool)?
            if page != nil { do { place = try AppLauncher.browserForPage() } catch { throw ExecutorError.failed(error.localizedDescription) } }
            if let url = page, let (browser, isFront) = place {
                // The user's page stays: the first one goes in a new tab. After that the same tab, like typing in the
                // address bar: "open YouTube" then "play a video" must not leave the user with two YouTube tabs.
                if isFront, activeKeyboardHold() == nil, try await openInTab(url, in: browser) {
                    addFeedback("opened \(url.absoluteString.truncatedForDisplay(80)) in a tab of \(browser.name), which was open")
                    break
                }
                let result = try await launcherResult {
                    try await self.launcher.openWebPage(url, in: browser)
                }
                adoptOpenResult(result, note: "in a new tab", generation: gen)
                tabIsOwn = true
                break
            }
            let result = try await launcherResult {
                try await self.launcher.open(target) { prompt in
                    try await self.requireExactApproval(prompt, generation: gen)
                }
            }
            adoptOpenResult(result, note: nil, generation: gen)
            tabIsOwn = page != nil

        case .wait(let milliseconds):
            announce(action, action.shortDescription)
            try await Task.sleep(for: .milliseconds(min(max(milliseconds, 0), Self.maxWait)))

        case .say(let text):
            announce(action, text.truncatedForDisplay(60))
            delegate?.executorDidSay(text)

        case .annotate(let annotation):
            announce(action, action.shortDescription)
            let drawing = try resolveAnnotation(annotation)
            if AgentOptions.showDrawings { overlay.showAnnotation(drawing) }

        case .clearAnnotations:
            announce(action, action.shortDescription)
            overlay.clearAnnotations()

        case let .tell(name, text):
            announce(action, action.shortDescription)
            guard let team = TeamLink.shared else {
                delegate?.executorDidSay(text)
                break
            }
            try await team.untilAgreed()
            if let problem = team.tell(name, text) { throw ExecutorError.failed(problem) }

        case let .finished(number, note): delegate?.executorDidFinishStep(number, note: note)
        case .remember, .forget, .plan, .show: break // the agent loop did it

        case .direct(let job):
            announce(action, action.shortDescription)
            guard AgentOptions.shortWay else { throw ExecutorError.failed("the user turned the short way off; use the app's window") }
            directFiles.tellUser = { [weak self] in self?.delegate?.executorDidSay($0) }
            let work = DirectWork(host: directFiles, own: ownWork) { [weak self] question in try await self?.askUser(question, generation: gen) }
            do {
                let result = try await work.run(job)
                try Task.checkCancellation()
                addFeedback(result)
            } catch let failure as DirectFailure {
                throw ExecutorError.failed(failure.message)
            } catch let error as CocoaError {
                throw ExecutorError.failed(error.localizedDescription)
            }

        case .hear(let name):
            announce(action, action.shortDescription)
            guard let team = TeamLink.shared else { throw ExecutorError.failed("there are no teammates here") }
            Stage.giveBackSoon()
            try await team.untilAgreed()
            if let note = try await team.hear(name) { addFeedback(note) }

        case .confirm(let asked):
            announce(action, action.shortDescription)
            // The question about a plan is the app's own: a yes to it can come from a gesture, and allows nothing risky.
            let message = asked.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(AgentController.planQuestion) == .orderedSame ? "Go on with this step?" : asked
            if try await guardedShortcutIsNext(generation: gen) {
                heldConfirm = message
                break
            }
            try await askUser(message, generation: gen)
            confirmApprovedAt = ProcessInfo.processInfo.systemUptime
            confirmCoversPassword = PasswordCheck.confirmCovers(message)
            approvedConfirmText = message
            lastExactApproval = nil

        case .look, .done:
            return // handled by the agent loop
        }
    }

    private static func frontWindowMiddle() -> CGPoint? {
        guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != getpid(),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in windows where info[kCGWindowOwnerPID as String] as? Int == Int(front) && info[kCGWindowLayer as String] as? Int == 0 {
            guard let raw = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: raw), frame.height > 80 else { continue }
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        return nil
    }

    private func announce(_ action: Action, _ description: String) {
        delegate?.executorWillPerform(action, description: description)
    }

    // MARK: - Pointer actions

    private func click(_ target: ResolvedTarget, button: MouseButton, count: Int, modifiers: [KeyModifier]) async throws {
        try await withPointerPassThrough(at: [target.point]) {
            try await glide(to: target.point)
            try Task.checkCancellation()

            // Menu items respond reliably to AXPress (no hover/timing issues); fall back to clicking.
            if button == .left, count == 1, modifiers.isEmpty,
               let element = target.element, let axElement = element.axElement,
               BackgroundMode.enabled || element.info.isMenuBarItem || element.info.role == "AXMenuItem" || element.info.role == "AXMenuBarItem" {
                let outcome: ActuationAX.PressOutcome
                if element.info.isMenuBarItem || ActuationAX.isPressable(role: element.info.role) {
                    outcome = await ActuationAX.press(axElement)
                } else if Self.isListItem(element) {
                    outcome = await ActuationAX.select(axElement) ? .performed : .unsupported
                } else {
                    outcome = .unsupported
                }
                try Task.checkCancellation()
                if outcome == .performed {
                    overlay.showClickRipple(at: target.point)
                    await settle(Self.clickSettle)
                    return
                }
            }

            await input.click(at: target.point, button: button, count: count, modifiers: modifiers)
            overlay.showClickRipple(at: target.point)
            await settle(Self.clickSettle)
        }
    }

    /// A file, a row or a cell, whose click means "select this". A text field counts only as a file's name in
    /// Finder; anywhere else the click has to put the caret in it.
    private static func isListItem(_ element: ResolvedElement) -> Bool {
        switch element.info.role {
        case "AXRow", "AXOutlineRow", "AXCell": return true
        case "AXImage", "AXStaticText", "AXTextField", "AXGroup":
            return !element.info.focused && NSRunningApplication(processIdentifier: element.pid)?.bundleIdentifier == "com.apple.finder"
        default: return false
        }
    }

    /// Focuses the target, checks that the focus landed on it, selects all, then types the text
    /// (or deletes when empty). A target that can never take text, or a focus that stays elsewhere
    /// (the click hit a label or padding), is refused before ⌘A, so a document or page around the
    /// field is never selected and replaced.
    private func set(_ target: Target, to text: String, action: Action, generation gen: Int) async throws {
        let info = elementInfo(for: target)
        if case .element(let id) = target, let refusal = SetFocusCheck.preflight(targetRole: info?.role, id: id) {
            throw ExecutorError.failed(refusal)
        }
        let knownSecure = info?.isSecure ?? false
        announce(action, knownSecure
                 ? "Fill password field \(phrase(for: target))"
                 : "Set \(phrase(for: target)) to “\(Self.firstPart(of: text).truncatedForDisplay(32))”")
        let resolved = try await resolveEnabled(target)
        if knownSecure {
            let field = ActuationAX.FocusedField(element: resolved.element?.axElement, role: nil, security: .secure)
            try await checkPasswordField(field, generation: gen)
        }

        let field: ActuationAX.FocusedField
        if !knownSecure, let focused = await focusWithoutClicking(resolved) {
            field = focused
        } else {
            try await withPointerPassThrough(at: [resolved.point]) {
                try await glide(to: resolved.point)
                try Task.checkCancellation()
                await input.click(at: resolved.point, button: .left, count: 1, modifiers: [])
                overlay.showClickRipple(at: resolved.point)
                await settle(Self.clickSettle)
            }
            try Task.checkCancellation()
            await prepareKeyboard()
            field = try await focusAfterClick(on: resolved, target: target)
        }
        try Task.checkCancellation()
        try await ensureKeyboardTarget()
        // The element list may not have flagged it (e.g. a coordinate target): check what got focus.
        if !knownSecure { try await checkPasswordField(field, generation: gen) }
        await prepareKeyboard() // a question takes the keyboard
        try Task.checkCancellation()

        await input.press([KeyCombo(modifiers: [.command], key: "a")])
        await settle(Self.keySettle)
        try Task.checkCancellation()
        if text.isEmpty {
            await input.press([KeyCombo(key: "delete")])
            await settle(Self.keySettle)
        } else {
            try await typeGuarded(text, firstField: field, action: action, generation: gen)
        }
    }

    /// The fast way into a native field: ask the app to focus it through accessibility, skipping
    /// the glide and the click. Only for an element of the frontmost app (AX focus doesn't
    /// activate an app, so keys would go elsewhere), and only when reading the focus back shows
    /// the target has it. Nil means "click it instead".
    private func focusWithoutClicking(_ resolved: ResolvedTarget) async -> ActuationAX.FocusedField? {
        guard let element = resolved.element, let axElement = element.axElement,
              element.pid == (TargetApp.resolve()?.processIdentifier ?? NSWorkspace.shared.frontmostApplication?.processIdentifier) else { return nil }
        await prepareKeyboard()
        guard !Task.isCancelled, await ActuationAX.setFocused(axElement) else { return nil }
        let field = await ActuationAX.focusedField()
        let relation = await ActuationAX.relation(of: field.element, to: axElement)
        return SetFocusCheck.focusLanded(focusedRole: field.role, relation: relation) ? field : nil
    }

    /// After `set` clicked its target, reads the focus until it lands on the target (see
    /// `SetFocusCheck.decide`) and returns that reading; throws when it never does.
    private func focusAfterClick(on resolved: ResolvedTarget, target: Target) async throws -> ActuationAX.FocusedField {
        let axTarget = resolved.element?.axElement
        let name: String
        switch target {
        case .element(let id): name = "#\(id)"
        case .point(let point): name = Self.pointText(point)
        }
        let deadline = ContinuousClock.now + Self.focusLandTimeout
        while true {
            let deadlinePassed = ContinuousClock.now >= deadline
            let field = await ActuationAX.focusedField()
            try Task.checkCancellation()
            var relation = SetFocusCheck.FocusRelation.unknown
            if let axTarget { relation = await ActuationAX.relation(of: field.element, to: axTarget) }
            switch SetFocusCheck.decide(targetIsElement: axTarget != nil, focusedRole: field.role, relation: relation,
                                        deadlinePassed: deadlinePassed, targetName: name) {
            case .proceed:
                return field
            case .wait:
                await settle(Self.focusLandPoll)
                try Task.checkCancellation()
            case .refuse(let message):
                throw ExecutorError.failed(message)
            }
        }
    }

    /// Runs a pointer action while Chef Driver's own windows at `points` let mouse events through.
    /// Perception never shows those windows (the command panel at the top center of the screen),
    /// so the model aims at what is under them; without this the click, scroll or hover would land
    /// on the panel, and a click would also give it keyboard focus.
    private func withPointerPassThrough(at points: [CGPoint], _ body: () async throws -> Void) async throws {
        let windows = ActuationWindows.letMouseThrough(at: points)
        guard !windows.isEmpty else { return try await body() }
        defer { ActuationWindows.restoreMouse(windows) }
        await settle(Self.passThroughSettle) // let the window server apply it before the first event
        try await body()
        await settle(Self.passThroughSettle) // route the last events before the panel takes the mouse back
    }

    /// With several agents working, an agent may only act inside its own band of the screen.
    private func ensureInOwnRegion(_ point: CGPoint) throws {
        guard !Stage.isOn, let region = AgentRegion.current else { return } // in turns nobody is in the way
        guard region.insetBy(dx: -30, dy: -30).contains(point) else {
            throw ExecutorError.failed("That point is outside your part of the screen. Several agents are working at the same time and yours is x \(Int(region.minX)) to \(Int(region.maxX)), y \(Int(region.minY)) to \(Int(region.maxY)). Work only inside it.")
        }
    }

    /// Glides the real pointer and the overlay's cursor badge together.
    private func glide(to point: CGPoint) async throws {
        await AgentRegion.waitUntilPlaced()
        try ensureInOwnRegion(point)
        var duration = glideDuration(to: point)
        if BackgroundMode.enabled, duration > 0 {
            // Only the agent cursor moves: long enough to follow with the eye, short enough not to hold up the click.
            let from = overlay.agentCursorPoint ?? input.mouseLocation
            let distance = Double(hypot(point.x - from.x, point.y - from.y))
            duration = distance < 4 ? 0 : min(0.32, 0.13 + distance / 5000)
        }
        overlay.moveAgentCursor(to: point, duration: duration)
        await input.moveMouse(to: point, duration: duration)
    }

    /// The configured glide, shortened for short hops (40 % minimum, full length from 600 pt).
    private func glideDuration(to point: CGPoint) -> TimeInterval {
        let base = settings.mouseSpeed.glideDuration
        guard base > 0 else { return 0 }
        let from = input.mouseLocation
        let distance = Double(hypot(point.x - from.x, point.y - from.y))
        guard distance >= 1 else { return 0 }
        return base * min(1, max(0.4, distance / 600))
    }

    /// Short sleep so the target app can keep up; cancellation is noticed by the next check.
    private func settle(_ duration: Duration) async {
        try? await Task.sleep(for: duration)
    }

    // MARK: - Keyboard actions

    /// ⌘L, ⌘F, ⌘N…: what is typed next belongs in the field or window they bring up.
    private static func movesFocus(_ combo: KeyCombo) -> Bool {
        Set(combo.modifiers).subtracting([.shift]) == [.command] && ["l", "f", "n", "t", "k", "o", "g"].contains(combo.key)
    }

    private static func copies(_ combo: KeyCombo) -> Bool { combo.modifiers == [.command] && ["c", "x"].contains(combo.key) }

    /// Waits until the app has moved the focus after such a shortcut, so the next text doesn't go to the old
    /// place. Apps that react at once cost a few milliseconds; the longest wait is `focusShortcutTimeout`.
    private func waitForFocusToMove(from before: ActuationAX.FocusedField) async {
        let started = ContinuousClock.now
        while !Task.isCancelled {
            let now = await ActuationAX.focusedField()
            let waited = ContinuousClock.now - started
            if now.element != nil, !now.isSameElement(as: before) { return }
            // It was there already (⌘L in the address bar), or the app doesn't say.
            if now.isSameElement(as: before), Self.isTextInput(now.role), waited >= Self.focusAlreadyThere { return }
            if waited >= Self.focusShortcutTimeout { return }
            await settle(Self.focusPoll)
        }
    }

    private static func isTextInput(_ role: String?) -> Bool { ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role ?? "") }

    /// Waits for the copied text to arrive. When nothing was selected the clipboard doesn't change: saying so stops
    /// the batch before it pastes whatever was copied earlier.
    private func waitForCopy(since before: Int) async throws {
        let deadline = ContinuousClock.now + Self.copyTimeout
        while NSPasteboard.general.changeCount == before {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else {
                throw ExecutorError.failed("nothing was copied: nothing is selected. Select the text first (triple-click a paragraph, or cmd+a in a field)")
            }
            try await Task.sleep(for: Self.focusPoll)
        }
    }

    /// The command panel keeps keyboard focus after the user types an instruction or answers a
    /// question; hand it back to the app being controlled before posting keys.
    private func prepareKeyboard() async {
        if ActuationWindows.resignKeyFocus() { await settle(Self.focusSettle) }
    }

    /// Refuses to post keys when they would go to the wrong app: a system dialog the model hasn't
    /// seen is in front, or an `open` returned before its app came to the front (`keyboardHold`).
    /// In the second case it waits up to 500 ms for that app first. It never activates the app
    /// itself: that could pull focus away from a dialog the app just opened. Costs one frontmost
    /// lookup when nothing is held.
    private func ensureKeyboardTarget() async throws {
        let front = NSWorkspace.shared.frontmostApplication
        let observedBundle = resolver.lastObservation?.bundleID
        if KeyboardTarget.isUnseenSystemPrompt(frontBundle: front?.bundleIdentifier, observedBundle: observedBundle) {
            Self.logger.info("Keys refused: \(front?.bundleIdentifier ?? "?", privacy: .public) is in front, observed \(observedBundle ?? "?", privacy: .public)")
            throw ExecutorError.failed(KeyboardTarget.systemPromptMessage(front: front?.localizedName))
        }
        guard var hold = activeKeyboardHold() else { return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // After one refusal in this batch, later keys are refused at once instead of waiting again.
        let deadline = ContinuousClock.now + (hold.refused ? .zero : Self.keyboardTargetTimeout)
        while true {
            let front = NSWorkspace.shared.frontmostApplication
            switch KeyboardTarget.verdict(pending: hold.pid, front: front?.processIdentifier, ownPID: ownPID,
                                          deadlinePassed: ContinuousClock.now >= deadline) {
            case .proceed:
                keyboardHold = nil
                return
            case .wait:
                try await Task.sleep(for: Self.keyboardTargetPoll)
            case .refuse:
                hold.refused = true
                keyboardHold = hold
                let expectedBundle = NSRunningApplication(processIdentifier: hold.pid)?.bundleIdentifier
                Self.logger.info("Keys refused: \(front?.bundleIdentifier ?? "?", privacy: .public) is in front, not \(expectedBundle ?? "?", privacy: .public)")
                throw ExecutorError.failed(KeyboardTarget.refusalMessage(front: front?.localizedName, expected: hold.name))
            }
        }
    }

    /// The keyboard hold, unless it has ended (the model looked again, the queue was cancelled, or
    /// it expired).
    private func activeKeyboardHold() -> KeyboardTarget.Hold? {
        guard let hold = keyboardHold else { return nil }
        if hold.isStale(observationStamp: resolver.lastObservation?.timestamp, generation: generation,
                        now: ProcessInfo.processInfo.systemUptime) {
            keyboardHold = nil
            return nil
        }
        return hold
    }

    /// Loads `url` in the frontmost browser's current tab: ⌘L, then the address and Return, but
    /// only once the focus is in the browser's address bar and not in a field of the page. False
    /// when it never got there (nothing was typed).
    private func openInTab(_ url: URL, in browser: AppLauncher.FrontBrowser) async throws -> Bool {
        await prepareKeyboard()
        try Task.checkCancellation()
        await input.press([KeyCombo(modifiers: [.command], key: tabIsOwn ? "l" : "t")])
        await settle(Self.keySettle)
        let deadline = ContinuousClock.now + Self.focusLandTimeout
        while true {
            try Task.checkCancellation()
            if await isAddressBarFocused(browserPID: browser.pid) { break }
            guard ContinuousClock.now < deadline else { return false }
            await settle(Self.focusLandPoll)
        }
        try Task.checkCancellation()
        await input.type(url.absoluteString)
        await input.press([KeyCombo(key: "return")])
        await settle(Self.keySettle)
        tabIsOwn = true
        return true
    }

    /// Whether the keyboard focus is the address bar of the browser with `browserPID`.
    private func isAddressBarFocused(browserPID: pid_t) async -> Bool {
        let field = await ActuationAX.focusedField()
        guard let element = field.element else { return false }
        let pidMatches = ActuationAX.pid(of: element) == browserPID
        // Only walk the parents of something that could be an address bar.
        guard pidMatches, let role = field.role, AddressBarCheck.roles.contains(role) else { return false }
        let inWebArea = await ActuationAX.isInsideWebArea(element)
        return AddressBarCheck.accepts(role: role, inWebArea: inWebArea, pidMatches: pidMatches)
    }

    /// Runs a launcher call, turning its errors into feedback for the model; a decline and a
    /// cancellation pass through unchanged.
    private func launcherResult(_ body: () async throws -> AppLauncher.OpenResult) async throws -> AppLauncher.OpenResult {
        let result: AppLauncher.OpenResult
        do {
            result = try await body()
        } catch let error as ExecutorError {
            throw error // the user declined
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ExecutorError.failed(error.localizedDescription)
        }
        try Task.checkCancellation()
        return result
    }

    /// Reports what `open` did. When its app isn't in front yet, keys are held for it so they
    /// don't land in the previous app; an `open` that did bring its app forward ends any hold.
    private func adoptOpenResult(_ result: AppLauncher.OpenResult, note: String?, generation gen: Int) {
        var message = result.message
        if let note { message += " (\(note))" }
        openedAppPID = result.pid
        if let pending = result.notFrontmost {
            keyboardHold = KeyboardTarget.Hold(pid: pending.pid, name: pending.name,
                                               observationStamp: resolver.lastObservation?.timestamp, generation: gen,
                                               setAt: ProcessInfo.processInfo.systemUptime)
            message += "; keys wait for it and are refused if another app stays in front"
        } else {
            keyboardHold = nil
        }
        addFeedback(message)
    }

    /// Types `text` in parts that end after a run of Tabs or Returns, because those keys can move
    /// focus (from a user name to a password field, say). The caller has checked `firstField`, where
    /// the first part goes; before each later part the new focus is announced and checked the same
    /// way, so `type "name\tpassword"` can't skip the password question.
    private func typeGuarded(_ text: String, firstField: ActuationAX.FocusedField, action: Action,
                             generation gen: Int) async throws {
        let pastes = input.willPaste(text)
        let parts = pastes ? [text] : Self.focusParts(of: text)
        var field = firstField
        for (index, part) in parts.enumerated() {
            if index > 0 {
                field = await focusedField(after: parts[index - 1], previous: field)
                try Task.checkCancellation()
                announce(action, Self.typeDescription(part, into: field))
                try await checkPasswordField(field, generation: gen)
            }
            await prepareKeyboard()
            try Task.checkCancellation()
            // The part ends with its Return: check what it would press, once the keyboard is back with the
            // app (a password question just asked leaves the focus in Chef Driver's panel, which reads as
            // unknown), and after the text before it is in: typing can enable a default button ("Type the
            // name to confirm" sheets, a Send that stays disabled while empty). A paste inserts newlines as
            // text and presses nothing.
            if !pastes, let newline = part.firstIndex(where: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }) {
                let before = String(part[..<newline])
                if !before.isEmpty {
                    await input.type(before)
                    await settle(Self.keySettle)
                    await prepareKeyboard()
                    try Task.checkCancellation()
                }
                try await checkLiveKeyTarget("return", generation: gen)
                await input.type(String(part[newline...]))
            } else {
                await input.type(part)
            }
        }
        await settle(Self.typeSettle)
    }

    /// Presses `combos` in order, checking the live target (`checkLiveKeyTarget`) right before each
    /// unmodified Return or Space, after the keys before it have been pressed.
    private func pressCheckingLiveTargets(_ combos: [KeyCombo], generation gen: Int) async throws {
        var pending: [KeyCombo] = []
        for combo in combos {
            if LiveKeyCheck.isGuarded(combo) {
                if !pending.isEmpty {
                    await input.press(pending)
                    pending.removeAll()
                    await settle(Self.keySettle) // let the focus follow the keys before reading it
                    try Task.checkCancellation()
                }
                try await checkLiveKeyTarget(combo.key, generation: gen)
            }
            pending.append(combo)
        }
        await input.press(pending)
    }

    /// Asks before Return or Space (`key`) when what it would press now is a Send / Delete-style button,
    /// or a button accepting a warning in its sheet or dialog (`LiveKeyCheck`). The risk gate judged the
    /// screen from when the batch was sent; this sees a sheet an earlier command just opened and the
    /// window's default button. A target that can't be read asks nothing here (the gate's check stands),
    /// and an approved `confirm` or identical question right before covers it.
    private func checkLiveKeyTarget(_ key: String, generation gen: Int) async throws {
        guard let target = await ActuationAX.keyTarget(for: key) else { return }
        try Task.checkCancellation()
        let appName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "the app"
        guard let question = LiveKeyCheck.question(key: key, target: target, appName: appName) else { return }
        if let confirm = precedingConfirm, question.isCovered(byConfirm: confirm) { return }
        // A guarded shortcut just approved covers the default button it brings up when its executor-written
        // prompt names it ("Empty the Trash (⇧⌘⌫)?" then Return on Finder's “Empty Trash”). Used up here: one
        // approval, one press. Model-written confirms never take this route.
        if let last = lastExactApproval, ProcessInfo.processInfo.systemUptime - last.uptime < Self.approvalWindow,
           question.isCovered(byConfirm: last.prompt) {
            lastExactApproval = nil
            return
        }
        // Every risky press is approved on its own: an identical question later (a second Send) asks again.
        try await askUser(question.text, generation: gen)
        lastExactApproval = nil
        await prepareKeyboard() // a question takes the keyboard
        try Task.checkCancellation()
    }

    /// The focus after typing `part`, which ended with Tabs or Returns. When the keys probably
    /// moved focus (a Tab, or Return in a single-line field, as in a two-step sign-in), polls until
    /// it changes, because apps (web views especially) update their accessibility focus a frame or
    /// more later. Multi-line text areas keep focus, so they get a single quick read.
    private func focusedField(after part: String, previous: ActuationAX.FocusedField) async -> ActuationAX.FocusedField {
        let role = previous.role
        let mayMoveFocus = role != kAXTextAreaRole
            && (part.contains("\t") || role == kAXTextFieldRole || role == kAXComboBoxRole)
        guard mayMoveFocus else { return await ActuationAX.focusedField() }
        let deadline = ContinuousClock.now + Self.focusMoveTimeout
        var field: ActuationAX.FocusedField
        repeat {
            await settle(Self.focusPoll)
            field = await ActuationAX.focusedField()
        } while field.isSameElement(as: previous) && ContinuousClock.now < deadline && !Task.isCancelled
        return field
    }

    /// Splits text after each run of Tabs and Returns: `"user\tpass\n"` → `["user\t", "pass\n"]`.
    private static func focusParts(of text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var endsWithKey = false
        for character in text {
            let isKey = character == "\t" || character == "\n" || character == "\r" || character == "\r\n"
            if !isKey, endsWithKey {
                parts.append(current)
                current = ""
            }
            current.append(character)
            endsWithKey = isKey
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// The text up to the first Tab or Return run, for descriptions: later parts may go into a
    /// password field and are described when they are typed.
    private static func firstPart(of text: String) -> String {
        focusParts(of: text).first ?? text
    }

    /// The activity line for typing `text` into `field`; text bound for a field that is (or may
    /// be) a password field is never shown.
    private static func typeDescription(_ text: String, into field: ActuationAX.FocusedField) -> String {
        switch field.security {
        case .secure: return "Type into a password field"
        case .unknown: return "Type into the focused field"
        case .notSecure: return "Type “\(text.truncatedForDisplay(40))”"
        }
    }

    // MARK: - Targets

    /// Where `target` is now, for a click or `set`: a button or field whose live state says it is
    /// disabled is refused (acting on it would do nothing), after up to `ElementCheck.enabledWait` for
    /// it to turn enabled (a Next button that the text just typed enables can lag behind). An enabled
    /// or unreadable control costs nothing extra.
    private func resolveEnabled(_ target: Target) async throws -> ResolvedTarget {
        var refusal: String?
        let resolved = try await ElementCheck.untilEnabled { () -> ResolvedTarget? in
            do {
                return try resolve(target, requireEnabled: true)
            } catch let disabled as DisabledTarget {
                refusal = disabled.message
                return nil
            }
        }
        try Task.checkCancellation()
        guard let resolved else { throw ExecutorError.failed(refusal ?? "the target is disabled; look again") }
        return resolved
    }

    /// Where `target` is now. With `requireEnabled`, a button or field whose live state says it is
    /// disabled throws `DisabledTarget`.
    private func resolve(_ target: Target, requireEnabled: Bool = false) throws -> ResolvedTarget {
        switch target {
        case .element(let id):
            guard let element = resolver.resolve(elementID: id), let frame = currentFrame(of: element) else {
                throw ExecutorError.failed(Self.goneMessage(id))
            }
            guard let point = Self.onScreenPoint(in: frame) else {
                throw ExecutorError.failed("#\(id) is off screen; scroll it into view or look again")
            }
            try verify(element, id: id, at: point, requireEnabled: requireEnabled)
            return ResolvedTarget(point: point, element: element)
        case .point(let canvasPoint):
            let point = resolver.currentCanvas.toScreen(canvasPoint)
            guard ScreenGeometry.screen(containingQuartz: point) != nil else {
                throw ExecutorError.failed("\(Self.pointText(canvasPoint)) is outside the screen")
            }
            return ResolvedTarget(point: point, element: nil)
        }
    }

    /// Refuses to act on `#id` when it is no longer what the model saw: its role changed, its label changed in
    /// a way that matters (a "Cancel" that became "Delete": the risk gate judged the old label), it is a
    /// disabled button or field (with `requireEnabled`), or another window, sheet or app now covers it (the
    /// click would land on that instead). Reads that fail are not refusals.
    private func verify(_ element: ResolvedElement, id: Int, at point: CGPoint, requireEnabled: Bool) throws {
        guard let axElement = element.axElement else { return }
        if let live = ActuationAX.identity(of: axElement) {
            if requireEnabled,
               let refusal = ElementCheck.disabledRefusal(role: live.role ?? element.info.role, enabled: live.enabled,
                                                          id: id, label: live.label ?? element.info.label) {
                throw DisabledTarget(message: refusal)
            }
            if let role = live.role, !role.isEmpty, !element.info.role.isEmpty, role != element.info.role {
                throw ExecutorError.failed("#\(id) changed since you looked (it is now a different kind of element); look again")
            }
            if let label = live.label,
               ElementCheck.labelChangeMatters(role: element.info.role, old: element.info.label, new: label) {
                throw ExecutorError.failed("#\(id) changed from “\(element.info.label.truncatedForDisplay(30))” to “\(label.truncatedForDisplay(30))”; look again")
            }
        }
        switch ActuationAX.coverage(at: point, of: axElement, pid: element.pid) {
        case .coveredByApp(let name):
            // Several agents on one wide screen each keep to their own column, so another app cannot sit on top of a
            // target there; the hit test then reports a neighbour's pointer or menu bar. CHEF_SLOT runs trust the columns.
            if AgentRegion.fixedSlot != nil { return }
            throw ExecutorError.failed("#\(id) is covered by \(name); look again")
        case .coveredByWindow(let title):
            throw ExecutorError.failed("#\(id) is covered by \(title.map { "the window “\($0.truncatedForDisplay(30))”" } ?? "another window"); look again")
        case .coveredBySheet:
            throw ExecutorError.failed("#\(id) is behind an open sheet; use the sheet's buttons or close it, then look again")
        case .clear, .unknown:
            return
        }
    }

    /// The element's live frame from its AX handle (falling back to the observed frame); nil when
    /// the element is gone or has no size.
    private func currentFrame(of element: ResolvedElement) -> CGRect? {
        var frame = element.info.frame
        if let axElement = element.axElement {
            switch ActuationAX.currentFrame(of: axElement) {
            case .frame(let live): frame = live
            case .gone: return nil
            case .unavailable: break
            }
        }
        return frame.width > 0 && frame.height > 0 ? frame : nil
    }

    /// The frame's center if it is on a display, else the center of its largest visible part.
    private static func onScreenPoint(in frame: CGRect) -> CGPoint? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if ScreenGeometry.screen(containingQuartz: center) != nil { return center }
        var best = CGRect.null
        for screen in NSScreen.screens {
            let visible = frame.intersection(ScreenGeometry.quartzFrame(of: screen))
            guard !visible.isNull, visible.width >= 1, visible.height >= 1 else { continue }
            if best.isNull || visible.width * visible.height > best.width * best.height { best = visible }
        }
        return best.isNull ? nil : CGPoint(x: best.midX, y: best.midY)
    }

    private func elementInfo(for target: Target) -> UIElementInfo? {
        guard case .element(let id) = target else { return nil }
        return resolver.resolve(elementID: id)?.info
    }

    /// `“Send”`, `button #12` (no label), `#12` (unknown) or `640,412`.
    private func phrase(for target: Target) -> String {
        switch target {
        case .element(let id):
            guard let info = resolver.resolve(elementID: id)?.info else { return "#\(id)" }
            let label = info.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty { return "“\(label.truncatedForDisplay(32))”" }
            return "\(ObservationFormatter.roleName(info.role, subrole: info.subrole)) #\(id)"
        case .point(let point):
            return Self.pointText(point)
        }
    }

    private static func pointText(_ point: CGPoint) -> String {
        "\(Int(point.x.rounded())),\(Int(point.y.rounded()))"
    }

    private static func goneMessage(_ id: Int) -> String {
        "#\(id) is no longer on screen; look again"
    }

    private static func clickVerb(button: MouseButton, count: Int) -> String {
        switch (button, count) {
        case (.right, _): return "Right-click"
        case (.middle, _): return "Middle-click"
        case (.left, 2): return "Double-click"
        case (.left, 3...): return "Triple-click"
        case (.left, _): return "Click"
        }
    }

    private static func scrollDescription(dx: Int, dy: Int) -> String {
        if dy != 0 { return "Scroll \(dy > 0 ? "down" : "up") \(abs(dy))" }
        return "Scroll \(dx > 0 ? "right" : "left") \(abs(dx))"
    }

    // MARK: - Annotations

    private func resolveAnnotation(_ annotation: Annotation) throws -> ResolvedAnnotation {
        let canvas = resolver.currentCanvas
        var rect: CGRect?
        if let canvasRect = annotation.rect {
            rect = canvas.toScreen(canvasRect.standardized)
        } else if let target = annotation.target {
            switch target {
            case .element(let id):
                guard let element = resolver.resolve(elementID: id), let frame = currentFrame(of: element) else {
                    throw ExecutorError.failed(Self.goneMessage(id))
                }
                rect = frame
            case .point(let canvasPoint):
                let point = canvas.toScreen(canvasPoint)
                let r = Self.pointAnnotationRadius
                rect = CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)
            }
        }
        return ResolvedAnnotation(kind: annotation.kind,
                                  rect: rect,
                                  points: annotation.points.map { canvas.toScreen($0) },
                                  label: annotation.label,
                                  color: Self.color(named: annotation.color))
    }

    /// Named system colors or `#RRGGBB` / `#RGB`; nil (overlay default) otherwise.
    private static func color(named raw: String?) -> NSColor? {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty else {
            return nil
        }
        switch name {
        case "red": return .systemRed
        case "orange": return .systemOrange
        case "yellow": return .systemYellow
        case "green": return .systemGreen
        case "blue": return .systemBlue
        case "purple": return .systemPurple
        case "pink": return .systemPink
        case "white": return .white
        case "black": return .black
        case "gray", "grey": return .systemGray
        case "cyan": return .systemCyan
        case "teal": return .systemTeal
        case "indigo": return .systemIndigo
        case "brown": return .systemBrown
        case "mint": return .systemMint
        default: break
        }
        guard name.hasPrefix("#") else { return nil }
        var hex = String(name.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let value = UInt32(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                       green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255,
                       alpha: 1)
    }

    // MARK: - Confirmation

    /// Asks before typing into a password field, or into a field whose kind couldn't be read,
    /// unless the `confirm` right before this action covers it or the user already approved that
    /// very field. Approving a password field covers that field only.
    private func checkPasswordField(_ field: ActuationAX.FocusedField, generation gen: Int) async throws {
        let prompt: String
        switch field.security {
        case .notSecure:
            return
        case .secure:
            if actionIsConfirmed || isApprovedPasswordField(field.element) { return }
            prompt = Self.passwordPrompt
        case .unknown:
            if actionIsConfirmed { return }
            prompt = Self.unknownFieldPrompt
        }
        try await askUser(prompt, generation: gen)
        lastExactApproval = nil
        if field.security == .secure, let element = field.element {
            approvedPasswordFields.append((element: element, uptime: ProcessInfo.processInfo.systemUptime))
        }
    }

    /// Whether the user approved typing into this password field within the approval window.
    private func isApprovedPasswordField(_ element: AXUIElement?) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        approvedPasswordFields.removeAll { now - $0.uptime >= Self.approvalWindow }
        guard let element else { return false }
        return approvedPasswordFields.contains { CFEqual($0.element, element) }
    }

    /// The model's question about a shortcut that gets its own, exact question anyway: asked only if that one isn't.
    private var heldConfirm: String?

    /// Whether a `confirm` is about a guarded shortcut: that comes next, or right after selecting something in a list.
    /// Two questions about one step would be one too many, and the executor's own names what is really selected.
    /// Anything else in between (a button, typing) could be the risky step itself, so then the model's question is asked.
    private func guardedShortcutIsNext(generation gen: Int) async throws -> Bool {
        var next = 0
        for _ in 0..<25 {
            guard gen == generation else { return false }
            while next < queue.count, next < 2, selectsInList(queue[next]) { next += 1 }
            if next < queue.count { break }
            await settle(.milliseconds(20)) // still streaming in
        }
        guard next < queue.count, case let .key(combos) = queue[next],
              combos.contains(where: { combo in Self.guardedShortcuts.contains { $0.key == combo.key && $0.modifiers == Set(combo.modifiers) } })
        else { return false }
        try await takeTurn() // in a team: whether it is guarded depends on the app in front
        let prompt = await Self.guardedShortcutPrompt(for: combos)
        return gen == generation && prompt != nil
    }

    private func selectsInList(_ action: Action) -> Bool {
        guard case let .click(.element(id), .left, 1, _) = action, let role = resolver.resolve(elementID: id)?.info.role else { return false }
        return ["AXRow", "AXCell", "AXTextField", "AXStaticText", "AXImage"].contains(role)
    }

    /// Asks with an executor-written prompt naming the exact step (a guarded shortcut, or an
    /// `open` that could run something). Only the same prompt approved just before, with no other
    /// approval in between, skips the question; a model-written `confirm` never does.
    private func requireExactApproval(_ prompt: String, generation gen: Int) async throws {
        if let last = lastExactApproval, last.prompt == prompt,
           ProcessInfo.processInfo.systemUptime - last.uptime < Self.approvalWindow {
            return
        }
        try await askUser(prompt, generation: gen)
        lastExactApproval = (prompt: prompt, uptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Asks the user; throws `.declined` on "no", or `CancellationError` if the queue was
    /// cancelled while the question was up. Callers record what the approval covers.
    private func askUser(_ message: String, generation gen: Int) async throws {
        let approved = await delegate?.executorNeedsConfirmation(message) ?? false
        guard gen == generation, !Task.isCancelled else { throw CancellationError() }
        guard approved else { throw ExecutorError.declined(message) }
    }

    private struct GuardedShortcut {
        let modifiers: Set<KeyModifier>
        let key: String
        let finderOnly: Bool
        /// "{app}" is replaced with the frontmost app's name.
        let prompt: String
    }

    private static let guardedShortcuts: [GuardedShortcut] = [
        GuardedShortcut(modifiers: [.command], key: "q", finderOnly: false, prompt: "Quit {app} (⌘Q)?"),
        GuardedShortcut(modifiers: [.command, .shift], key: "q", finderOnly: false, prompt: "Log out of your Mac (⇧⌘Q)?"),
        GuardedShortcut(modifiers: [.command, .option, .shift], key: "q", finderOnly: false,
                        prompt: "Log out of your Mac immediately (⌥⇧⌘Q)?"),
        GuardedShortcut(modifiers: [.control, .command], key: "q", finderOnly: false, prompt: "Lock the screen (⌃⌘Q)?"),
        GuardedShortcut(modifiers: [.command, .option], key: "escape", finderOnly: false,
                        prompt: "Open the Force Quit window (⌥⌘⎋)?"),
        GuardedShortcut(modifiers: [.command], key: "delete", finderOnly: true,
                        prompt: "Move the selected items to the Trash (⌘⌫)?"),
        GuardedShortcut(modifiers: [.command, .shift], key: "delete", finderOnly: true, prompt: "Empty the Trash (⇧⌘⌫)?"),
        GuardedShortcut(modifiers: [.command, .option, .shift], key: "delete", finderOnly: true,
                        prompt: "Empty the Trash without asking (⌥⇧⌘⌫)?"),
    ]

    /// The confirmation prompt for the first guarded shortcut in `combos`, if any.
    private static func guardedShortcutPrompt(for combos: [KeyCombo]) async -> String? {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let inFinder = frontmost?.bundleIdentifier == "com.apple.finder"
        for combo in combos {
            let modifiers = Set(combo.modifiers)
            guard let shortcut = guardedShortcuts.first(where: {
                $0.key == combo.key && $0.modifiers == modifiers && (!$0.finderOnly || inFinder)
            }) else { continue }
            if shortcut.finderOnly, shortcut.modifiers == [.command], let pid = frontmost?.processIdentifier {
                var names = await ActuationAX.selectedFiles(pid: pid)
                for _ in 0..<5 where names.isEmpty { // the list is still taking in the click
                    try? await Task.sleep(for: .milliseconds(60))
                    names = await ActuationAX.selectedFiles(pid: pid)
                }
                if !names.isEmpty {
                    let shown = names.prefix(3).map { "“\($0.truncatedForDisplay(60))”" }.joined(separator: ", ")
                    return "Move \(shown)\(names.count > 3 ? " and \(names.count - 3) more" : "") to the Trash (⌘⌫)?"
                }
            }
            return shortcut.prompt.replacingOccurrences(of: "{app}", with: frontmost?.localizedName ?? "the app")
        }
        return nil
    }
}

private extension Action {
    /// Kind name for logs (never includes typed text or labels).
    var actuationKind: String {
        switch self {
        case .click: return "click"
        case .move: return "move"
        case .drag: return "drag"
        case .scroll: return "scroll"
        case .type: return "type"
        case .set: return "set"
        case .key: return "key"
        case .open: return "open"
        case .wait: return "wait"
        case .look: return "look"
        case .say: return "say"
        case .annotate: return "annotate"
        case .clearAnnotations: return "clear"
        case .tell: return "tell"
        case .hear: return "hear"
        case .plan: return "plan"
        case .finished: return "finished"
        case .show: return "show"
        case .remember: return "remember"
        case .forget: return "forget"
        case .direct: return "direct"
        case .confirm: return "confirm"
        case .done: return "done"
        }
    }
}

private extension Duration {
    var actuationMilliseconds: Double {
        let parts = components
        return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
    }
}
