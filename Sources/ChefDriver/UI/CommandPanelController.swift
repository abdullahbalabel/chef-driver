import AppKit
import Combine
import SwiftUI
import ChefCore

/// The floating command bar: a non-activating panel that takes typing without making
/// Chef Driver the active app, so the user's frontmost app stays frontmost. Also the agent
/// loop's `AgentUI`.
@MainActor
final class CommandPanelController: PanelPresenting {
    weak var delegate: PanelDelegate?

    private let model: CommandPanelModel
    private let meter = CommandPanelVoiceMeter()
    private let pointer = CommandBarPointer()
    private let panel: CommandPanelWindow
    private let host: CommandPanelHostingView
    private var subscriptions: Set<AnyCancellable> = []
    /// `--panel-snapshot`: never read or write the saved anchor.
    private let isSnapshotMode = CommandLine.arguments.contains("--panel-snapshot")

    /// Content height reported by SwiftUI; the panel's top edge stays put as it changes.
    private var contentHeight: CGFloat = CommandPanelView.restingSize.height
    private var layoutScheduled = false
    private var shrinkTask: Task<Void, Never>?
    /// The screen the bar is laid out on while visible (picked by show() and by a drag).
    private var layoutScreen: NSScreen?
    private var followTimer: Timer?
    private var pendingScreen: NSScreen?
    private var moveGeneration = 0
    private var anchor: CommandBarAnchor
    /// The panel is fading out; it is ordered out when the fade ends unless shown again.
    private var isHiding = false
    private var beaconTimer: Timer?
    private var presentationGeneration = 0
    /// The user is dragging the bar (a synchronous drag loop): layout waits so the bar isn't yanked back.
    private var isDragging = false

    private var confirmContinuation: CheckedContinuation<Bool, Never>?
    /// The answer to one value he needs ("Which month?"); nil when the user doesn't want to.
    private var valueContinuation: CheckedContinuation<String?, Never>?
    private var planTask: Task<Void, Never>?
    /// He clicked, typed or changed something in this task, rather than only answering.
    private(set) var wasRealWork = false
    var onGoOn: () -> Void = {}
    var onLeaveIt: () -> Void = {}
    /// The panel with an answer in it.
    let answer = AnswerPanelController()
    private var confirmToken: UUID?
    private var wasKeyBeforeConfirm = false
    private var confirmShownUptime: TimeInterval = 0
    private var escapeArming = CommandBarEscapeArming()
    private var escapeDisarmTask: Task<Void, Never>?
    /// Ends the click-through that lets the agent's clicks reach the app under the panel.
    private var clickThroughTask: Task<Void, Never>?
    /// Hover is ignored until then (the agent's pointer is moving).
    private var hoverSuppressedUntil: TimeInterval = 0

    private var pendingActivity: String?
    private var activityTask: Task<Void, Never>?
    private var lastActivityUptime: TimeInterval = 0
    private var collapseTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?

    /// A Return this soon after the confirm card appears was already on its way: it doesn't approve.
    private static let confirmReturnDelay: TimeInterval = 0.4
    /// How long the panel stays click-through after the agent's pointer arrives under it.
    private static let clickThroughSlack: TimeInterval = 0.6

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(settings: AppSettings) {
        model = CommandPanelModel(modelID: settings.model)
        let saved = CommandLine.arguments.contains("--panel-snapshot") ? nil
            : UserDefaults.standard.string(forKey: CommandBarAnchor.defaultsKey).flatMap(CommandBarAnchor.init(rawValue:))
        anchor = Island.enabled ? .center : (saved ?? .center)
        model.anchor = anchor
        model.hotKeyName = settings.hotKey.displayName
        let size = CommandPanelView.restingSize
        panel = CommandPanelWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: true)
        host = CommandPanelHostingView(rootView: CommandPanelView(model: model, meter: meter, pointer: pointer))
        configurePanel()
        wireModel()
        applyLook()
        // Another look, or how the calm one looks: shows at once, whatever is going on.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.applyLook() } }
            .store(in: &subscriptions)

        settings.$model
            .removeDuplicates()
            .sink { [weak self] id in self?.model.modelID = id }
            .store(in: &subscriptions)

        settings.$hotKey
            .map(\.displayName)
            .removeDuplicates()
            .sink { [weak self] name in self?.model.hotKeyName = name }
            .store(in: &subscriptions)

        // The model menu lists the providers that are usable: rebuild it when the model, a key or a
        // base URL changes. @Published fires before the value is stored, so read it on the next tick.
        model.modelSections = settings.modelMenuSections(keys: APIKeyStore.shared)
        Publishers.MergeMany(
            settings.$model.map { _ in () }.eraseToAnyPublisher(),
            settings.$providerBaseURLs.map { _ in () }.eraseToAnyPublisher(),
            settings.$claudeModels.map { _ in () }.eraseToAnyPublisher(),
            APIKeyStore.shared.$revision.map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: CalmLook.languageChanged).map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak settings] in
            guard let self, let settings else { return }
            let sections = settings.modelMenuSections(keys: APIKeyStore.shared)
            if self.model.modelSections != sections { self.model.modelSections = sections }
            if self.model.hotKeyName != settings.hotKey.displayName { self.model.hotKeyName = settings.hotKey.displayName }
        }
        .store(in: &subscriptions)

        // Width follows the surface (two widths only); the height follows SwiftUI's measurement.
        model.$surface
            .removeDuplicates()
            .sink { [weak self] _ in self?.scheduleLayout() }
            .store(in: &subscriptions)

        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.publisher(for: name, object: panel)
                .sink { [weak self] _ in
                    MainActor.assumeIsolated {
                        // While fading out the bar keeps its look (the keyboard already went back).
                        guard let self, !self.isHiding, self.model.panelIsKey != self.panel.isKeyWindow else { return }
                        self.model.panelIsKey = self.panel.isKeyWindow
                    }
                }
                .store(in: &subscriptions)
        }

        NotificationCenter.default.publisher(for: UIAgentPointer.willMoveNotification)
            .sink { [weak self] note in
                guard let move = UIAgentPointer.move(from: note) else { return }
                MainActor.assumeIsolated { self?.agentPointerWillMove(to: move.point, duration: move.duration) }
            }
            .store(in: &subscriptions)

        // An agent flew into the bar: gulp in its colour once it arrives.
        DistributedNotificationCenter.default().publisher(for: BarBeacon.arrivedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                let info = note.userInfo ?? [:]
                let color = Color(.sRGB, red: info["r"] as? Double ?? 0.4, green: info["g"] as? Double ?? 0.8,
                                  blue: info["b"] as? Double ?? 0.4)
                let delay = info["delay"] as? Double ?? 0
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated {
                        self?.model.noteAgentColor(color)
                        self?.updateBubbleAppearance()
                        guard let self, AgentOptions.playfulBar, self.panel.isVisible, !self.reduceMotion else { return }
                        self.model.gulpColor = color
                        self.model.gulpTick += 1
                    }
                }
            }
            .store(in: &subscriptions)

        // The bar follows the screen the pointer is on.
        followTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followActiveScreen() }
        }

        // Agents in other processes find the bar through its published frame (top row only).
        beaconTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.panel.isVisible, !self.isHiding, !self.isSnapshotMode {
                    // Agents fly to (and from) the icon: publish the icon's place, not the whole window.
                    let window = ScreenGeometry.quartzRect(fromCocoa: self.panel.frame)
                    let centerX: CGFloat
                    switch self.anchor {
                    case .leading: centerX = window.minX + Island.glowMargin + 8 + 28
                    case .center: centerX = window.midX
                    case .trailing: centerX = window.maxX - Island.glowMargin - 8 - 28
                    }
                    BarBeacon.publish(quartzFrame: CGRect(x: centerX - 28, y: window.minY + 3, width: 56, height: 56))
                } else {
                    BarBeacon.clear()
                }
            }
        }

        // A display was added, removed or rearranged, or the menu bar / Dock moved: put the bar back at its
        // anchor on a screen that still exists (it could otherwise stay off screen or under the menu bar).
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.screensChanged() }
            }
            .store(in: &subscriptions)

        UIActivation.startTracking()
    }

    private func configurePanel() {
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        updateBubbleAppearance()
        // Drags are handled by the bar's empty areas (so a click without a drag can focus the field).
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = !Island.enabled
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.worksWhenModal = true
        panel.acceptsMouseMovedEvents = true

        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        host.frame = NSRect(origin: .zero, size: CommandPanelView.restingSize)
        host.onHoverChange = { [weak self] hovered in self?.setHovered(hovered) }
        host.onPointerMove = { [weak self] location in
            guard let self, self.pointer.location != location else { return }
            self.pointer.location = location
        }
        host.hoverAllowed = { [weak self] in self?.hoverAllowed ?? false }
        panel.contentView = host

        panel.onEscape = { [weak self] in self?.handleEscape() }
        panel.onReturn = { [weak self] in self?.handleReturn() }
        panel.onToggleVoice = { [weak self] in self?.toggleVoiceFromKeyboard() }
    }

    private var shownLook = ""

    func applyLook() {
        guard CalmLook.signature != shownLook else { return }
        shownLook = CalmLook.signature
        model.isArabic = CalmLook.isArabic
        updateBubbleAppearance()
        guard model.isCalm != CalmLook.isOn else { return }
        model.isCalm = CalmLook.isOn
        if model.isCalm { model.hoverOpen = false }
        contentHeight = model.minimumHeight
        scheduleLayout()
    }

    func setTeam(_ crew: [CalmTeammate], planning: Bool) {
        if model.crew != crew { model.crew = crew }
        if model.isPlanning != planning { model.isPlanning = planning }
    }

    private func wireModel() {
        model.onWidthChange = { [weak self] in self?.scheduleLayout() }
        model.onReturn = { [weak self] in self?.handleReturn() }
        model.onEscape = { [weak self] in self?.handleEscape() }
        model.onStop = { [weak self] in
            guard let self else { return }
            self.dropQuestion()
            self.delegate?.panelRequestedStop()
        }
        model.onToggleVoice = { [weak self] in self?.delegate?.panelToggledVoice() }
        model.onNewConversation = { [weak self] in self?.delegate?.panelRequestedNewConversation() }
        model.onClearScreen = { [weak self] in self?.delegate?.panelRequestedClearScreen() }
        model.onSettings = { [weak self] in self?.delegate?.panelRequestedSettings() }
        model.onRetry = { [weak self] in
            guard let self, let instruction = self.model.retryInstruction else { return }
            self.model.errorDismissed = true
            self.delegate?.panelSubmitted(instruction)
            self.resignKeyFocus()
        }
        model.onSelectModel = { [weak self] id in
            self?.model.modelID = id
            self?.delegate?.panelSelectedModel(id)
        }
        model.onConfirm = { [weak self] approved in
            guard let self else { return }
            // What is sent, paid or deleted is never agreed to with a gesture, and a pinch on the button is one.
            if approved, self.asks == "risk", HandActs.isHand(NSApp.currentEvent) { Hands.shared?.refuseRisk(); return }
            guard self.asksValue else { return self.resolveConfirmation(approved) }
            // Without a guess there is nothing to agree to: it has to be written or said.
            if approved, self.model.guess?.isEmpty != false { self.focusInput() } else { self.giveValue(approved ? self.model.guess : nil) }
        }
        model.onGoOn = { [weak self] in self?.onGoOn() }
        model.onLeaveIt = { [weak self] in self?.onLeaveIt() }
        model.onContentHeightChange = { [weak self] height in self?.contentHeightChanged(height) }
        // The X only hides the bar: a running task keeps going.
        model.onMinimize = { [weak self] in self?.hide() }
        model.onRowClicked = { [weak self] in
            guard let self else { return }
            self.endDrag()
            self.focusInput()
        }
        model.onDragStarted = { [weak self] in self?.isDragging = true }
        model.onDragEnded = { [weak self] in
            guard let self else { return }
            self.isDragging = false
            self.snapToAnchor()
        }
        // The field is created with the row that holds it (often just after focusInput asked for it).
        model.onFieldCreated = { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.panel.isKeyWindow else { return }
                    self.focusField()
                }
            }
        }
        model.onTextEdited = { [weak self] in
            guard let self, !self.model.input.isEmpty else { return }
            self.delegate?.panelTyping()
            guard self.model.surface == .error else { return }
            self.model.errorDismissed = true
        }
    }

    // MARK: - PanelPresenting

    var isVisible: Bool { panel.isVisible && !isHiding }

    /// A confirmation is waiting for an answer (the shortcut then focuses the bar instead of hiding it).
    var hasPendingConfirmation: Bool { confirmContinuation != nil || asksValue }

    /// What he waits for, for other apps: the yes to a `plan`, to a `risk`, or a `value`.
    var asks: String? { asksValue ? "value" : confirmContinuation == nil ? nil : model.confirmation == AgentController.planQuestion ? "plan" : "risk" }
    /// From another app (a thumb up in front of the camera). A yes only to a plan: what is sent, paid or deleted is asked again, and the user says that himself.
    /// `id`: the question that was seen (`askID`), so that an answer never lands on the next one.
    var askID: String? { confirmToken?.uuidString }
    func answerPlan(_ yes: Bool, id: String) -> Bool {
        // A no is safe for a risky step too.
        guard asks == "plan" || asks == "risk" && !yes, id == askID else { return false }
        resolveConfirmation(yes)
        return true
    }

    func show() {
        if isVisible { return }
        presentationGeneration += 1
        let wasOnScreen = panel.isVisible
        isHiding = false
        // Shown again mid-fade: the key state was frozen for the fade.
        if !isSnapshotMode, model.panelIsKey != panel.isKeyWindow { model.panelIsKey = panel.isKeyWindow }
        if !wasOnScreen {
            layoutScreen = Self.screenWithMouse()
            applyFrame(targetFrame())
            panel.alphaValue = 0
        }
        panel.orderFrontRegardless()
        if !model.isOnScreen { model.isOnScreen = true }
        if isSnapshotMode {
            // Rendered with cacheDisplay: never visible on the desktop, never in the way of a click.
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
            return
        }
        // Clicks were off while fading out; keep them off only while the agent's pointer is passing through.
        panel.ignoresMouseEvents = clickThroughTask != nil
        let reduce = reduceMotion
        if !reduce && !wasOnScreen { model.presentScale = 0.97 }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduce ? 0.1 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: reduce ? .linear : .easeOut)
            panel.animator().alphaValue = 1
        } completionHandler: { [weak self] in
            // The shadow was taken from the content at 97% scale: take it again at full size.
            MainActor.assumeIsolated { self?.panel.invalidateShadow() }
        }
        if reduce {
            model.presentScale = 1
        } else {
            withAnimation(.easeOut(duration: 0.16)) { model.presentScale = 1 }
        }
    }

    /// The icon (island) mode never goes away: "hide" folds the text box back into the Chef icon.
    func hide() {
        if Island.enabled, !isSnapshotMode {
            collapseToIcon()
            return
        }
        hideCompletely()
    }

    /// Shows the bar as the small Chef icon (without taking the keyboard).
    func showIcon() {
        show()
        if !isSnapshotMode { resignKeyFocus() }
    }

    private func collapseToIcon() {
        resolveConfirmation(false, restoreFocus: false)
        if !isVisible {
            showIcon()
            return
        }
        model.autoShown = false
        model.isHovered = false
        model.hoverOpen = false
        model.input = ""
        hoverCloseTask?.cancel()
        hoverCloseTask = nil
        resignKeyFocus()
    }

    private func hideCompletely() {
        resolveConfirmation(false, restoreFocus: false)
        guard panel.isVisible, !isHiding else { return }
        isHiding = true
        if isSnapshotMode {
            model.panelIsKey = false
        } else if panel.isKeyWindow {
            // Give the keyboard back now, not after the fade: keys typed meanwhile belong to the user's
            // app, never to the fading field (a Return there would submit the draft).
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        model.autoShown = false
        model.isHovered = false
        model.hoverOpen = false
        pointer.location = nil
        meter.reset()
        // A click on the fading bar would make it key again (and take the keyboard) just before it goes.
        if !isSnapshotMode { panel.ignoresMouseEvents = true }
        presentationGeneration += 1
        let generation = presentationGeneration
        let reduce = reduceMotion
        if !reduce { withAnimation(.easeIn(duration: 0.12)) { model.presentScale = 0.98 } }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduce ? 0.1 : 0.12
            context.timingFunction = CAMediaTimingFunction(name: reduce ? .linear : .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.presentationGeneration == generation else { return }
                self.isHiding = false
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1
                self.model.presentScale = 1
                if self.model.panelIsKey { self.model.panelIsKey = false }
                if self.model.isOnScreen { self.model.isOnScreen = false }
            }
        }
    }

    /// Hides the panel if it has keyboard focus; otherwise shows it (if needed) and focuses it. A pending
    /// confirmation is never hidden this way (hiding would decline it): the bar is focused instead.
    func toggle() {
        if confirmContinuation == nil && isVisible && isKey { hide() } else { focusInput() }
    }

    /// Whether the bar has the keyboard (simulated in snapshot mode, which never takes it).
    private var isKey: Bool { isSnapshotMode ? model.panelIsKey : panel.isKeyWindow }

    func focusInput() {
        show()
        // The user opened it: it no longer hides by itself when Finished collapses.
        model.autoShown = false
        if isSnapshotMode {
            // Never take the keyboard while rendering snapshots: keys meant for another app would land here.
            model.panelIsKey = true
            return
        }
        // makeKeyAndOrderFront on a non-activating panel takes keyboard focus without activating Chef Driver.
        panel.makeKeyAndOrderFront(nil)
        // The SwiftUI text field is created on first layout; force it, and retry once if still absent.
        panel.contentView?.layoutSubtreeIfNeeded()
        if !focusField() {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { _ = self?.focusField() }
            }
        }
    }

    /// Puts the caret at the end of the text field. Returns false if the field doesn't exist yet.
    @discardableResult
    private func focusField() -> Bool {
        guard let field = model.textField, field.window === panel, panel.isVisible else { return false }
        if panel.firstResponder !== field.currentEditor() {
            panel.makeFirstResponder(field)
        }
        if let editor = field.currentEditor() {
            editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        }
        return true
    }

    /// Gives keyboard focus back to the frontmost app without hiding the panel, before the agent
    /// acts there: synthetic keystrokes go to whichever window is key. Also hands activation back
    /// if Chef Driver itself is active (after Settings, onboarding or launch).
    func resignKeyFocus() {
        if isSnapshotMode {
            model.panelIsKey = false
            return
        }
        if panel.isKeyWindow, panel.isVisible {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        UIActivation.yieldToPreviousApp()
    }

    func setListening(_ listening: Bool) {
        if model.isListening != listening { model.isListening = listening }
        if !listening { meter.reset() }
    }

    func setWaitingForName(_ waiting: Bool) { if model.waitsForName != waiting { model.waitsForName = waiting } }
    func setVoiceAnswer(_ hint: VoiceAnswerHint?) { if model.confirmation != nil { model.voiceAnswer = hint } }
    func answer(_ approved: Bool) { resolveConfirmation(approved) }

    func setVoiceLevel(_ level: Float) {
        // ~20 updates a second: none while the bar is minimized (nothing would show them).
        guard model.isListening, isVisible else { return }
        meter.update(level)
    }

    func setLiveTranscript(_ text: String?) {
        let value = text.flatMap { $0.isEmpty ? nil : $0 }
        if model.liveTranscript != value { model.liveTranscript = value }
        if value != nil { clearSettlingTranscript() }
    }

    func setModel(_ modelID: String) {
        if model.modelID != modelID { model.modelID = modelID }
    }

    /// The live voice in the bar. While the user's voice leaves this Mac, the bar is there to say so.
    func setLive(_ sign: LiveSign?) {
        guard model.live != sign else { return }
        model.live = sign
        if sign?.hears == true, !isVisible { show() }
        // An answer without a voice: he sees why, also when the bar is away.
        if sign?.silence != nil, !isVisible {
            model.autoShown = true
            show()
            startCollapseTimer()
        }
    }

    func setSetupHint(_ text: String?) {
        let value = text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        if model.setupHint != value { model.setupHint = value }
    }

    /// Words the recognizer committed. Idle: they show dimmed until the task starts. Busy: they steer the
    /// task, so they join the conversation as a follow-up.
    func voiceCommitted(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if model.phase.isBusy {
            model.append(.user, trimmed, isSteer: true)
            return
        }
        model.settlingTranscript = trimmed
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(CommandBarTiming.settleTimeout)) } catch { return }
            self?.model.settlingTranscript = nil
        }
    }

    /// The user asked to stop the running task: it ends as Stopped rather than Done.
    func noteStopRequested() {
        model.stopRequested = true
    }

    private func clearSettlingTranscript() {
        settleTask?.cancel()
        settleTask = nil
        if model.settlingTranscript != nil { model.settlingTranscript = nil }
    }

    // MARK: - AgentUI

    func agentPhaseChanged(_ phase: AgentPhase) {
        let wasBusy = model.phase.isBusy
        if case .error = phase, model.phase != phase {
            // The agent reports the error message just before switching to `.error`: that message ended the task.
            model.taskErrorID = model.messages.last.flatMap { $0.role == .error ? $0.id : nil }
        }
        if phase.isBusy, !wasBusy { (wasRealWork, model.canKeep) = (false, false) }
        if model.phase != phase { model.phase = phase }
        if phase.isBusy {
            clearSettlingTranscript()
        } else {
            activityTask?.cancel()
            activityTask = nil
            pendingActivity = nil
            if model.activity != nil { model.activity = nil }
            if model.stopRequested {
                // Stopped by a double Escape the app's monitor saw first: the panel's own second press is
                // still coming and must not hide the bar. The arming lapses within the second.
                if model.escapeArmed { model.escapeArmed = false }
            } else {
                disarmEscape()
            }
        }
        guard wasBusy, !phase.isBusy else { return }
        if model.place != nil, model.place?.interrupted == nil { model.place = nil }
        if case .error = phase {
            // A task-ending error comes back on screen by itself, then collapses again.
            if !isVisible {
                model.autoShown = true
                show()
                startCollapseTimer()
            }
            return
        }
        model.outcome = model.stopRequested ? .stopped : .done
        if !isVisible && model.latestReply != nil && !model.stopRequested {
            // The task's final reply comes back on screen by itself (never with the keyboard).
            model.autoShown = true
            show()
        }
        startCollapseTimer()
    }

    func agentActivity(_ text: String?) {
        if let text, !["", "Thinking…", "Working…", "Listening to you…", "Look at the screen", "Show the answer"].contains(text), !text.hasPrefix("Wait"), !text.hasPrefix("Paused") { wasRealWork = true }
        // Headlines change at most every 0.25 s, so quick steps don't flicker.
        pendingActivity = text
        let now = ProcessInfo.processInfo.systemUptime
        let wait = lastActivityUptime + CommandBarTiming.headlineMinInterval - now
        if wait <= 0 {
            flushActivity()
        } else if activityTask == nil {
            activityTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                self?.flushActivity()
            }
        }
    }

    private func flushActivity() {
        activityTask = nil
        lastActivityUptime = ProcessInfo.processInfo.systemUptime
        let shown = AgentOptions.showSteps ? pendingActivity : nil // without it the headline only says that he works
        if model.activity != shown { model.activity = shown }
    }

    func agentSaid(_ text: String) { agentSaid(text, inBubble: false) }

    func agentSaid(_ text: String, inBubble: Bool) {
        model.append(.agent, text, inBubble: inBubble)
        // A reply that arrives after the task ended: show it if minimized.
        if !inBubble, !model.phase.isBusy, model.outcome != nil, !isVisible {
            model.autoShown = true
            show()
            startCollapseTimer()
        }
    }

    func agentError(_ text: String) {
        model.append(.error, shownProblem(text))
    }

    // MARK: - Longer tasks, routines and answers to look at

    /// Where he is now. `aloud` is only there when the plan is new, or a step is done.
    func agentPlace(_ place: TaskPlace?, aloud: String, goesOn: Bool) {
        let isNew = place.map { $0.interrupted == nil && $0.finished == 0 && !aloud.isEmpty } ?? false
        (model.place, model.goesOn) = (place, goesOn)
        planTask?.cancel()
        model.showsPlan = false
        if isNew, AgentOptions.goesOnAlone {
            if model.isCalm {
                model.showsPlan = true
                planTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { self?.model.showsPlan = false }
                }
            } else if let place { model.append(.agent, place.steps.enumerated().map { "\($0 + 1). \(model.isArabic ? InArabic.named($1.text) : $1.text)" }.joined(separator: "\n")) }
        }
        // The answer to a small task in between is read first: then the collapse timer shows it.
        if place?.interrupted != nil, model.messages.last?.role != .agent { showBreak() }
    }

    /// Something came in between: it is on the screen until the user says what to do with it.
    private func showBreak() {
        guard model.isBroken || model.phase.isBusy, let text = model.breakText, model.place?.interrupted != .stopped else { return }
        if model.newestError == nil { model.append(.error, text) }
        model.errorDismissed = false
        model.autoShown = false // it waits for the user, so it doesn't hide by itself
        if !isVisible { show() }
    }

    func agentPanel(_ panel: AnswerPanel?) {
        guard let panel else { return answer.close() }
        answer.show(panel, on: layoutScreen, arabic: model.isArabic)
    }

    /// Whether "save it as…" is worth a hint.
    func offerToKeep(_ can: Bool) { model.canKeep = can }

    var asksValue: Bool { valueContinuation != nil }

    /// Asks for one value. What the user writes or says is the answer.
    func askValue(_ question: String, guess: String) async -> String? {
        resolveConfirmation(false, restoreFocus: false)
        giveValue(nil)
        wasKeyBeforeConfirm = isVisible && isKey
        confirmShownUptime = ProcessInfo.processInfo.systemUptime
        model.voiceAnswer = nil
        model.guess = guess
        model.confirmation = question
        if wasKeyBeforeConfirm { focusInput() } else { show() }
        return await withCheckedContinuation { valueContinuation = $0 }
    }

    func giveValue(_ text: String?) {
        guard let continuation = valueContinuation else { return }
        valueContinuation = nil
        (model.guess, model.confirmation) = (nil, nil)
        continuation.resume(returning: text)
        resignKeyFocus()
    }

    /// Stopping, however it was asked for, answers a waiting question with no and takes it off the screen.
    func dropQuestion() {
        resolveConfirmation(false, restoreFocus: false)
        giveValue(nil)
    }

    func agentConfirm(_ question: String) async -> Bool {
        giveValue(nil)
        // A newer confirmation supersedes (declines) any pending one and inherits its focus state.
        let wasKey = confirmContinuation != nil ? wasKeyBeforeConfirm : (isVisible && isKey)
        resolveConfirmation(false, restoreFocus: false)
        let token = UUID()
        confirmToken = token
        wasKeyBeforeConfirm = wasKey
        confirmShownUptime = ProcessInfo.processInfo.systemUptime
        model.voiceAnswer = nil
        model.confirmation = question
        // Never grab the keyboard to ask: keys the user meant for another app (a Return included)
        // would land on the card. It is answered with a click, or Return / Escape once the user
        // has focused the panel themselves.
        if wasKey { focusInput() } else { show() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                confirmContinuation = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.confirmToken == token else { return }
                self.resolveConfirmation(false)
            }
        }
    }

    func agentMetrics(_ metrics: TurnMetrics) {
        model.metrics = metrics
    }

    func agentTaskStarted(_ instruction: String) {
        CalmLook.wrote(instruction)
        model.resetConversation(instruction: instruction)
        activityTask?.cancel()
        activityTask = nil
        pendingActivity = nil
        model.activity = nil
        model.metrics = nil
        model.outcome = nil
        model.stopRequested = false
        model.errorDismissed = false
        model.place = nil
        model.showsPlan = false
        disarmEscape()
        clearSettlingTranscript()
        model.taskStartedAt = Date()
        // A bar that is on screen when a task starts is the user's (it came back for the last task, then
        // they used it): it must not hide itself when this task's Finished state collapses.
        model.autoShown = false
        collapseTask?.cancel()
        collapseTask = nil
        // Typed or spoken, the task acts in the user's app: the keyboard must not stay in the panel.
        resignKeyFocus()
    }

    // MARK: - Finished

    /// Collapses Finished after max(8 s, words / 3.5 s), at most 30 s, counting only while the bar is
    /// neither hovered nor focused. A bar that came back by itself hides again.
    private func startCollapseTimer() {
        collapseTask?.cancel()
        collapseTask = Task { @MainActor [weak self] in
            var elapsed: TimeInterval = 0
            let tick: TimeInterval = 0.25
            while true {
                do { try await Task.sleep(for: .seconds(tick)) } catch { return }
                guard let self else { return }
                if !(self.model.isHovered || self.model.panelIsKey) { elapsed += tick }
                // Reading time for what is on show: the error's message, otherwise the final reply.
                let shown = self.model.surface == .error ? self.model.newestError?.text : self.model.latestReply?.text
                let words = CommandBarTiming.wordCount(shown)
                if elapsed >= CommandBarTiming.collapseDelay(words: words) { break }
            }
            guard let self else { return }
            self.collapseTask = nil
            if self.model.outcome != nil { self.model.outcome = nil }
            if self.model.isBroken, self.model.newestError == nil { self.model.autoShown = false; self.showBreak(); return }
            if self.model.autoShown {
                self.model.autoShown = false
                self.hide()
            }
        }
    }

    // MARK: - Keys

    private func handleReturn() {
        let text = model.input.trimmingCharacters(in: .whitespacesAndNewlines)
        if asksValue {
            model.input = ""
            if !text.isEmpty { delegate?.panelSubmitted(text) } // the app takes it as the answer
            else if ProcessInfo.processInfo.systemUptime - confirmShownUptime >= Self.confirmReturnDelay, let guess = model.guess, !guess.isEmpty { giveValue(guess) }
            return
        }
        if confirmContinuation != nil {
            guard text.isEmpty else {
                // "Wait" leaves the question open, and "go on" agrees to a plan; to anything else it takes a click.
                if let order = SpokenOrder.written(text), order == .wait || order == .goOn {
                    model.input = ""
                    if order == .goOn, model.asksAboutPlan { resolveConfirmation(true) } else { delegate?.panelSubmitted(text) }
                    return
                }
                // Typed words answer the card as a steer, never as a yes: decline it, then send them.
                model.input = ""
                resolveConfirmation(false, restoreFocus: false)
                if model.phase.isBusy { model.append(.user, text, isSteer: true) }
                delegate?.panelSubmitted(text)
                resignKeyFocus()
                return
            }
            // Only an empty field approves (whitespace is just cleared), and not with a Return
            // that was already on its way when the card appeared.
            guard model.input.isEmpty else {
                model.input = ""
                return
            }
            guard ProcessInfo.processInfo.systemUptime - confirmShownUptime >= Self.confirmReturnDelay else { return }
            resolveConfirmation(true)
            return
        }
        guard !text.isEmpty else { return }
        model.input = ""
        // A steer joins the conversation right away (the agent reads it at its next step).
        if model.phase.isBusy { model.append(.user, text, isSteer: true) }
        model.errorDismissed = true
        delegate?.panelSubmitted(text)
        // The agent acts in the user's app next (a steer included): hand the keyboard back.
        resignKeyFocus()
    }

    /// Escape (see `CommandBarEscapeArming.handlePress`): declines a pending confirmation; two presses within
    /// 1 s stop a busy task (the first shows "Esc again to stop"); clears the field; dismisses an error; on an
    /// idle bar, hides it.
    private func handleEscape() {
        if asksValue { giveValue(nil); return }
        let result = escapeArming.handlePress(at: ProcessInfo.processInfo.systemUptime,
                                              confirming: confirmContinuation != nil,
                                              busy: model.phase.isBusy,
                                              hasInput: !model.input.isEmpty,
                                              showsError: model.surface == .error)
        if result.declineConfirmation {
            resolveConfirmation(false)
            return
        }
        if result.stopTask {
            disarmEscape()
            delegate?.panelRequestedStop()
            return
        }
        if result.consumedByStop {
            disarmEscape()
            return
        }
        if result.armStop {
            model.escapeArmed = true
            escapeDisarmTask?.cancel()
            escapeDisarmTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(CommandBarEscapeArming.window)) } catch { return }
                self?.disarmEscape()
            }
        }
        if result.clearInput {
            model.input = ""
        } else if result.dismissError {
            model.errorDismissed = true
        } else if result.hide {
            hide()
        }
    }

    private func disarmEscape() {
        escapeDisarmTask?.cancel()
        escapeDisarmTask = nil
        escapeArming.reset()
        if model.escapeArmed { model.escapeArmed = false }
    }

    /// ⌘D switches between voice and typing; the draft stays in the field either way.
    private func toggleVoiceFromKeyboard() {
        let wasListening = model.isListening
        model.onToggleVoice()
        guard wasListening else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { _ = self?.focusField() }
        }
    }

    /// Resumes the pending `agentConfirm`. With `restoreFocus`, hands the keyboard back to the
    /// frontmost app after an approval (the agent acts there next), or after a decline if the
    /// panel only became key to answer.
    private func resolveConfirmation(_ approved: Bool, restoreFocus: Bool = true) {
        guard let continuation = confirmContinuation else { return }
        confirmContinuation = nil
        confirmToken = nil
        model.confirmation = nil
        model.voiceAnswer = nil
        continuation.resume(returning: approved)
        if restoreFocus && (approved || !wasKeyBeforeConfirm) { resignKeyFocus() }
    }

    // MARK: - Hover

    private var hoverAllowed: Bool {
        isVisible && !panel.ignoresMouseEvents && ProcessInfo.processInfo.systemUptime >= hoverSuppressedUntil
    }

    private var hoverCloseTask: Task<Void, Never>?

    private static func screenKey(_ screen: NSScreen) -> String {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? screen.localizedName
    }

    /// The field (an AppKit control) follows the bubble: dark text on a light bubble, light text on a dark one.
    private func updateBubbleAppearance() {
        if CalmLook.isOn { panel.appearance = CalmLook.appearance; return }
        panel.appearance = NSAppearance(named: CommandPanelView.bubbleIsLight(model.glowColors) ? .aqua : .darkAqua)
    }

    private func setHovered(_ hovered: Bool) {
        let value = hovered && hoverAllowed
        if model.isHovered != value { model.isHovered = value }
        guard Island.enabled, !model.isCalm else { return } // the calm bar only opens for a click
        if value {
            hoverCloseTask?.cancel()
            hoverCloseTask = nil
            if !model.hoverOpen { model.hoverOpen = true }
        } else if model.hoverOpen {
            hoverCloseTask?.cancel()
            hoverCloseTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(0.7)) } catch { return }
                // Stays open while the pointer is on it, the field has the keyboard, or something is typed.
                while let self, self.model.isHovered || self.model.panelIsKey || !self.model.input.isEmpty {
                    do { try await Task.sleep(for: .seconds(0.5)) } catch { return }
                }
                self?.model.hoverOpen = false
                self?.hoverCloseTask = nil
            }
        }
    }

    // MARK: - Agent pointer

    /// The agent's pointer is heading for `point` (Quartz). Screenshots and the element list leave
    /// the panel out, so a target under it is fair game: let clicks fall through to the app below
    /// until shortly after the pointer gets there. Hover is suspended meanwhile.
    private func agentPointerWillMove(to point: CGPoint, duration: TimeInterval) {
        hoverSuppressedUntil = ProcessInfo.processInfo.systemUptime + CommandBarTiming.hoverSuppression
        host.cancelHover()
        if model.isHovered { model.isHovered = false }
        guard panel.isVisible,
              ScreenGeometry.quartzRect(fromCocoa: panel.frame).insetBy(dx: -4, dy: -4).contains(point) else { return }
        panel.ignoresMouseEvents = true
        clickThroughTask?.cancel()
        let hold = max(0, duration) + Self.clickThroughSlack
        clickThroughTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(hold)) } catch { return }
            guard let self else { return }
            self.clickThroughTask = nil
            if !self.isHiding { self.panel.ignoresMouseEvents = false }
        }
    }

    // MARK: - Geometry

    private func contentHeightChanged(_ height: CGFloat) {
        let rounded = max(model.minimumHeight, ceil(height))
        guard abs(rounded - contentHeight) > 0.5 else { return }
        contentHeight = rounded
        scheduleLayout()
    }

    /// Lays the window out after the current SwiftUI pass (and after @Published values are stored).
    private func scheduleLayout() {
        guard !layoutScheduled else { return }
        layoutScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.layoutScheduled = false
                self.layoutWindow()
            }
        }
    }

    /// Grows the window at once (the content animates inside it); shrinks it once the content has settled.
    private func layoutWindow() {
        // Mid-drag the frame belongs to the user; the drop lays the bar out (snapToAnchor or endDrag).
        guard panel.isVisible, !isDragging else { return }
        let target = targetFrame()
        shrinkTask?.cancel()
        shrinkTask = nil
        if reduceMotion {
            applyFrame(target)
        } else {
            let visible = layoutVisibleFrame()
            let plan = CommandBarLayout.plan(current: panel.frame.size, target: target.size)
            let immediate = islandFrame(size: plan.immediate, in: visible)
            if !immediate.equalTo(panel.frame) { applyFrame(immediate) }
        }
        // Once the content has settled: the exact frame (a shrink waits until now), then the shadow. The
        // window shadow follows the content's shape only when invalidated, so a grow (applied before the
        // content animates into it) needs this second pass too, or the shadow keeps the old, smaller shape.
        let settle = reduceMotion ? 0.05 : CommandBarTiming.shrinkDelay
        shrinkTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(settle)) } catch { return }
            guard let self, self.panel.isVisible, !self.isDragging else { return }
            self.shrinkTask = nil
            let settled = self.targetFrame()
            if settled.equalTo(self.panel.frame) {
                self.panel.invalidateShadow()
            } else {
                self.applyFrame(settled)
            }
        }
    }

    /// The bar's frame for the current surface and content height at the anchor.
    private func targetFrame() -> NSRect {
        let visible = layoutVisibleFrame()
        let maxWidth = max(CommandPanelView.restingSize.width, visible.width - 2 * CommandBarAnchor.sideInset)
        if model.maxWidth != maxWidth { model.maxWidth = maxWidth }
        let width = model.width + 2 * Island.glowMargin
        let maxHeight = (visible.height * CommandPanelView.maxHeightFraction).rounded(.down)
        let height = min(max(contentHeight, model.minimumHeight), maxHeight)
        return islandFrame(size: CGSize(width: width, height: height), in: visible)
    }

    /// The window frame; on a screen with a camera notch the resting icon sits just right of the notch.
    private func islandFrame(size: CGSize, in visible: CGRect) -> NSRect {
        // The calm bar hangs from the middle of the top edge, around the notch.
        if model.isCalm { return NSRect(x: (visible.midX - size.width / 2).rounded(), y: visible.maxY - size.height, width: size.width, height: size.height) }
        var frame = anchor.frame(size: size, in: visible)
        if Island.enabled, anchor == .center {
            // Where the icon was dropped on this screen; by default the middle, or just right of the camera notch.
            var iconCenter = visible.midX + (Island.hasNotch ? Island.notchWidth / 2 + 12 + 28 : 0)
            if let screen = layoutScreen ?? Self.screenWithMouse(),
               let place = (UserDefaults.standard.dictionary(forKey: "iconPlaceXY") as? [String: [Double]])?[Self.screenKey(screen)],
               place.count == 2 {
                iconCenter = visible.minX + CGFloat(place[0]) * visible.width
                // The icon can sit anywhere on the screen, not only in the menu bar; the bubble opens below it.
                let iconY = visible.maxY - CGFloat(place[1]) * visible.height
                let top = min(iconY + Island.restingHeight / 2, visible.maxY)
                frame.origin.y = max(top - size.height, visible.minY + 4)
            }
            let x = (iconCenter - size.width / 2).rounded()
            frame.origin.x = min(max(x, visible.minX + 4), visible.maxX - size.width - 4)
        }
        return frame
    }

    private func layoutVisibleFrame() -> NSRect {
        let screen = layoutScreen.flatMap { screen in NSScreen.screens.contains(screen) ? screen : nil }
            ?? Self.screenWithMouse()
        Island.update(for: screen)
        let notch = CGSize(width: Island.notchWidth, height: Island.notchHeight)
        if model.notch != notch { model.notch = notch }
        if Island.enabled, let screen { return screen.frame }
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private static func screenWithMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func applyFrame(_ frame: NSRect) {
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    /// A press on the bar that didn't move it: lay out whatever changed while the button was down.
    private func endDrag() {
        guard isDragging else { return }
        isDragging = false
        scheduleLayout()
    }

    /// With several displays the bar goes to the one the pointer is on (after the pointer has stayed there for a
    /// moment, so crossing a screen does not make it flicker).
    private func followActiveScreen() {
        guard panel.isVisible, !isHiding, !isDragging, !isSnapshotMode, AgentOptions.followScreen,
              NSScreen.screens.count > 1, let target = Self.screenWithMouse(), let current = layoutScreen,
              target != current else { pendingScreen = nil; return }
        if panel.isKeyWindow && !model.input.isEmpty { return }
        if pendingScreen == target {
            pendingScreen = nil
            moveToScreen(target)
        } else {
            pendingScreen = target
        }
    }

    /// The bar shrinks up into the top edge of its screen and pops out of the top edge of the new one with a bounce.
    private func moveToScreen(_ screen: NSScreen) {
        moveGeneration += 1
        let generation = moveGeneration
        model.glowSuppressed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, generation == self.moveGeneration else { return }
                self.model.glowSuppressed = false
            }
        }
        shrinkTask?.cancel()
        shrinkTask = nil
        guard !reduceMotion else {
            layoutScreen = screen
            applyFrame(targetFrame())
            return
        }
        withAnimation(.easeIn(duration: 0.16)) { model.presentScale = 0.55 }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            panel.animator().alphaValue = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, generation == self.moveGeneration, self.panel.isVisible, !self.isHiding else { return }
                self.layoutScreen = screen
                self.applyFrame(self.targetFrame())
                self.model.presentScale = 0.55
                self.panel.alphaValue = 0
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.12
                    self.panel.animator().alphaValue = 1
                }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.52)) { self.model.presentScale = 1 }
                self.model.gulpColor = self.model.glowColors.first ?? Color.uiAccent
                self.model.gulpTick += 1
            }
        }
    }

    /// The screen configuration changed: re-anchor on the bar's screen, or on the pointer's if it is gone.
    private func screensChanged() {
        guard panel.isVisible, !isSnapshotMode else { return }
        if let screen = layoutScreen, !NSScreen.screens.contains(screen) { layoutScreen = nil }
        if layoutScreen == nil {
            let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
            layoutScreen = NSScreen.screens.first { $0.frame.contains(center) } ?? Self.screenWithMouse()
        }
        shrinkTask?.cancel()
        shrinkTask = nil
        guard !isDragging else { return }
        applyFrame(targetFrame())
    }

    /// After a drag: the screen under the bar's center, and the third of it the bar was dropped in.
    private func snapToAnchor() {
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? panel.screen ?? Self.screenWithMouse()
        guard let screen else { return }
        layoutScreen = screen
        // The icon can be dropped anywhere along the top edge of this screen; it stays there.
        anchor = Island.enabled ? .center : CommandBarAnchor.nearest(midX: center.x, in: screen.visibleFrame)
        model.anchor = anchor
        if Island.enabled, screen.frame.width > 0, screen.frame.height > 0 {
            // Remember where the icon (not the whole window) was dropped, as fractions of this screen.
            let iconY = panel.frame.maxY - Island.restingHeight / 2
            var all = UserDefaults.standard.dictionary(forKey: "iconPlaceXY") as? [String: [Double]] ?? [:]
            all[Self.screenKey(screen)] = [Double((center.x - screen.frame.minX) / screen.frame.width),
                                           Double((screen.frame.maxY - iconY) / screen.frame.height)]
            UserDefaults.standard.set(all, forKey: "iconPlaceXY")
        }
        shrinkTask?.cancel()
        shrinkTask = nil
        let target = targetFrame()
        if reduceMotion {
            applyFrame(target)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.28
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
                panel.animator().setFrame(target, display: true)
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated { self?.panel.invalidateShadow() }
            }
        }
        if !isSnapshotMode {
            UserDefaults.standard.set(anchor.rawValue, forKey: CommandBarAnchor.defaultsKey)
        }
    }

    // MARK: - Debug (`--panel-snapshot`)

    /// Renders the panel's content over a backdrop to a PNG and describes its geometry.
    func debugSnapshot(to url: URL) -> String {
        guard let view = panel.contentView else { return "no content view" }
        model.debugBackdrop = true
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return "no bitmap" }
        view.cacheDisplay(in: view.bounds, to: rep)
        let size = view.bounds.size
        let dark = NSApp.effectiveAppearance.uiIsDark
        let colors = dark
            ? [NSColor(srgbRed: 0.10, green: 0.11, blue: 0.14, alpha: 1), NSColor(srgbRed: 0.22, green: 0.18, blue: 0.20, alpha: 1)]
            : [NSColor(srgbRed: 0.36, green: 0.42, blue: 0.52, alpha: 1), NSColor(srgbRed: 0.80, green: 0.70, blue: 0.62, alpha: 1)]
        let image = NSImage(size: size)
        image.lockFocus()
        NSGradient(colors: colors)?.draw(in: NSRect(origin: .zero, size: size), angle: -60)
        rep.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver,
                 fraction: 1, respectFlipped: false, hints: nil)
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let flattened = NSBitmapImageRep(data: tiff),
              let png = flattened.representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil else {
            return "could not write \(url.path)"
        }
        return "window \(panel.frame) visible \(layoutVisibleFrame()) surface \(model.surface) contentHeight \(contentHeight) sheet \(model.hasDetails) key \(model.panelIsKey)"
    }

    func debugSetHovered(_ hovered: Bool) {
        model.isHovered = hovered
    }

    /// Moves the bar to an anchor without saving it.
    func debugSetAnchor(_ anchor: CommandBarAnchor) {
        self.anchor = anchor
        model.anchor = anchor
        layoutScreen = panel.screen ?? layoutScreen
        applyFrame(targetFrame())
    }

    func debugDeclineConfirmation() {
        resolveConfirmation(false)
    }

    func debugSetInput(_ text: String) {
        model.input = text
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { _ = self?.focusField() }
        }
    }

    /// Back to a fresh, idle, resting bar.
    func debugReset() {
        resolveConfirmation(false, restoreFocus: false)
        collapseTask?.cancel()
        collapseTask = nil
        clearSettlingTranscript()
        disarmEscape()
        setListening(false)
        setLiveTranscript(nil)
        setSetupHint(nil)
        model.input = ""
        model.phase = .idle
        model.activity = nil
        pendingActivity = nil
        model.metrics = nil
        model.resetConversation(instruction: nil)
        model.taskErrorID = nil
        model.outcome = nil
        model.stopRequested = false
        model.errorDismissed = false
        model.isHovered = false
        model.autoShown = false
        model.taskStartedAt = nil
        model.crew = []
        model.voiceAnswer = nil
        anchor = .center
        model.anchor = .center
    }
}

/// Buttons (Stop, Continue, Cancel…) act on the first click even while the panel isn't key, which is
/// most of the time while the agent works. Tracks the pointer itself (active always, so it works while
/// the panel isn't key and Chef Driver isn't active) for hover: the minimize X and control highlights.
private final class CommandPanelHostingView: NSHostingView<CommandPanelView> {
    var onHoverChange: ((Bool) -> Void)?
    var onPointerMove: ((CGPoint?) -> Void)?
    var hoverAllowed: () -> Bool = { true }
    private var hoverArea: NSTrackingArea?
    private var dwellTask: Task<Void, Never>?
    private var isInside = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard !Self.isSynthetic(event) else { return }
        isInside = true
        pointerMoved(event)
        beginDwell()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard !Self.isSynthetic(event) else { return }
        if !isInside {
            isInside = true
            beginDwell()
        }
        pointerMoved(event)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isInside = false
        cancelHover()
    }

    /// Clears hover now (the pointer left, or the agent's pointer is about to move).
    func cancelHover() {
        dwellTask?.cancel()
        dwellTask = nil
        onPointerMove?(nil)
        onHoverChange?(false)
        isInside = false
    }

    private func beginDwell() {
        dwellTask?.cancel()
        dwellTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(CommandBarTiming.hoverDwell)) } catch { return }
            guard let self, self.isInside else { return }
            self.dwellTask = nil
            self.onHoverChange?(self.hoverAllowed())
        }
    }

    private func pointerMoved(_ event: NSEvent) {
        guard hoverAllowed() else {
            onPointerMove?(nil)
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        onPointerMove?(CGPoint(x: local.x, y: isFlipped ? local.y : bounds.height - local.y))
    }

    /// Events Chef Driver posted itself (the agent's pointer) never count as hover.
    private static func isSynthetic(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == SyntheticInput.eventTag
    }
}

/// Borderless, non-activating, key-capable panel.
private final class CommandPanelWindow: NSPanel {
    var onEscape: (() -> Void)?
    var onReturn: (() -> Void)?
    var onToggleVoice: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The icon may be dragged anywhere, also into the menu bar area (AppKit would otherwise push it below).
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// The field editor draws Chef Driver's caret and selection (not the system accent).
    private lazy var accentFieldEditor: NSTextView = {
        let editor = NSTextView()
        editor.isFieldEditor = true
        editor.insertionPointColor = Brand.accent
        editor.selectedTextAttributes = [.backgroundColor: Brand.accent.withAlphaComponent(0.28)]
        return editor
    }()

    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        if object is NSTextField { return accentFieldEditor }
        return super.fieldEditor(createFlag, for: object)
    }

    /// The agent's own keystrokes and clicks never reach the panel (they could otherwise type an
    /// instruction into it, submit it as a steer, stop the task or answer a confirmation).
    override func sendEvent(_ event: NSEvent) {
        if UISyntheticInputFilter.isSynthetic(event) { return }
        super.sendEvent(event)
    }

    /// Escape when the text field isn't first responder (NSPanel would otherwise close).
    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        // Return / keypad Enter when the text field isn't first responder.
        if event.keyCode == 36 || event.keyCode == 76 {
            onReturn?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if UISyntheticInputFilter.isSynthetic(event) { return true }
        // ⌘D: voice ⇄ typing.
        if event.type == .keyDown,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "d" {
            onToggleVoice?()
            return true
        }
        if super.performKeyEquivalent(with: event) { return true }
        return UIEditingShortcuts.perform(event)
    }
}
