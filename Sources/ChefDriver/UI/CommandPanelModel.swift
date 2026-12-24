import AppKit
import SwiftUI
import ChefCore

// MARK: - Surfaces, anchors and timing (pure logic, unit-tested)

/// Where the bar sits along the top of the screen. It grows away from its anchor, always downward.
enum CommandBarAnchor: String, CaseIterable {
    case leading, center, trailing

    /// The bar's top edge sits this far below the top of the visible frame.
    static var topInset: CGFloat { Island.topInset }
    /// Leading and trailing bars sit this far from the side of the visible frame.
    static let sideInset: CGFloat = 12

    /// How the content is aligned inside the (possibly larger, mid-animation) window.
    var alignment: Alignment {
        switch self {
        case .leading: return .topLeading
        case .center: return .top
        case .trailing: return .topTrailing
        }
    }

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    /// The point the show / hide scale effect is anchored at (the top edge, on the anchor's side).
    var unitPoint: UnitPoint {
        switch self {
        case .leading: return .topLeading
        case .center: return .top
        case .trailing: return .topTrailing
        }
    }

    /// The window frame (Cocoa coordinates) for a bar of `size` in `visible`.
    func frame(size: CGSize, in visible: CGRect) -> CGRect {
        let top = visible.maxY - Self.topInset
        let x: CGFloat
        switch self {
        case .leading: x = visible.minX + Self.sideInset
        case .center: x = (visible.midX - size.width / 2).rounded()
        case .trailing: x = visible.maxX - Self.sideInset - size.width
        }
        return CGRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }

    /// The anchor for a bar dropped with its center at `midX`: whichever third of `visible` holds it.
    static func nearest(midX: CGFloat, in visible: CGRect) -> CommandBarAnchor {
        guard visible.width > 0 else { return .center }
        let third = visible.width / 3
        if midX < visible.minX + third { return .leading }
        if midX >= visible.maxX - third { return .trailing }
        return .center
    }
}

/// What the bar is showing. Computed from the model's state with a fixed precedence.
enum CommandBarSurface: Equatable {
    case resting, typing, listening, transcribing, working, steering, confirming, error, finished, conversation

    static var restingWidth: CGFloat { Island.restingWidth }
    static let expandedWidth: CGFloat = 520

    var width: CGFloat { self == .resting ? Self.restingWidth : Self.expandedWidth }

    struct Inputs: Equatable {
        var confirming = false
        var listening = false
        var settling = false
        var busy = false
        var panelIsKey = false
        var hasInput = false
        var newestIsError = false
        var errorDismissed = false
        var messageCount = 0
        var hasOutcome = false
        var hoverOpen = false
    }

    static func resolve(_ s: Inputs) -> CommandBarSurface {
        if s.confirming { return .confirming }
        if s.listening { return s.busy ? .steering : .listening }
        if s.settling { return .transcribing }
        if s.busy { return (s.panelIsKey || s.hasInput) ? .steering : .working }
        if s.newestIsError && !s.errorDismissed { return .error }
        if s.panelIsKey { return s.messageCount > 1 ? .conversation : .typing }
        if s.hoverOpen, Island.enabled { return .typing }
        if s.hasOutcome { return .finished }
        if s.hasInput { return .typing }
        return .resting
    }
}

/// How a task that ended without an error ended.
enum CommandBarOutcome: Equatable {
    case done, stopped
}

/// Two Escape presses within a second stop a busy task; the first one arms it.
struct CommandBarEscapeArming {
    static let window: TimeInterval = 1
    private(set) var armedAt: TimeInterval?

    /// Records a press at `now` (seconds). Returns true when it completes a double press.
    mutating func press(at now: TimeInterval) -> Bool {
        if let armedAt, now - armedAt < Self.window, now >= armedAt {
            self.armedAt = nil
            return true
        }
        armedAt = now
        return false
    }

    func isArmed(at now: TimeInterval) -> Bool {
        guard let armedAt else { return false }
        return now - armedAt < Self.window && now >= armedAt
    }

    mutating func reset() { armedAt = nil }

    /// What one Escape press in the bar does, in order: decline a pending confirmation; while busy, stop on
    /// the second press within 1 s (the first arms it, and still clears the field or dismisses an error);
    /// otherwise clear the field, dismiss an error, or hide an idle bar.
    ///
    /// A press that arrives while still armed after the task ended belongs to the double press that stopped
    /// it (the app's own double-Escape monitor sees the same key first and may already have stopped the
    /// task): it is consumed, so stopping never also hides the bar.
    mutating func handlePress(at now: TimeInterval, confirming: Bool, busy: Bool, hasInput: Bool,
                              showsError: Bool) -> CommandBarEscapeResult {
        var result = CommandBarEscapeResult()
        if confirming {
            result.declineConfirmation = true
            return result
        }
        if busy {
            if press(at: now) {
                result.stopTask = true
                return result
            }
            result.armStop = true
        } else if isArmed(at: now) {
            reset()
            result.consumedByStop = true
            return result
        }
        if hasInput {
            result.clearInput = true
        } else if showsError {
            result.dismissError = true
        } else if !busy {
            result.hide = true
        }
        return result
    }
}

/// The effects of one Escape press (see `CommandBarEscapeArming.handlePress`).
struct CommandBarEscapeResult: Equatable {
    var declineConfirmation = false
    var stopTask = false
    var armStop = false
    var consumedByStop = false
    var clearInput = false
    var dismissError = false
    var hide = false
}

enum CommandBarTiming {
    /// How long the Finished state stays before collapsing: at least 8 s, about 3.5 words a second, at most 30 s.
    static func collapseDelay(words: Int) -> TimeInterval {
        min(30, max(8, Double(words) / 3.5))
    }

    /// Activity headlines change at most this often.
    static let headlineMinInterval: TimeInterval = 0.25
    /// Hover needs the pointer to rest this long before the minimize X appears.
    static let hoverDwell: TimeInterval = 0.15
    /// Hover is ignored this long after the agent's pointer starts moving.
    static let hoverSuppression: TimeInterval = 0.6
    /// The window shrinks this long after the content, once the spring has settled.
    static let shrinkDelay: TimeInterval = 0.36
    /// A committed voice transcript shows this long at most before the task picks it up.
    static let settleTimeout: TimeInterval = 3

    static func wordCount(_ text: String?) -> Int {
        guard let text else { return 0 }
        return text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    /// "m:ss" for an elapsed time.
    static func elapsedText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Window sizing: grow at once, shrink once the content animation has settled.
enum CommandBarLayout {
    /// The size to apply right away (the union of current and target when either grows), and whether the
    /// exact target still has to be applied later.
    static func plan(current: CGSize, target: CGSize) -> (immediate: CGSize, needsDeferred: Bool) {
        let grows = target.width > current.width + 0.5 || target.height > current.height + 0.5
        let immediate = grows
            ? CGSize(width: max(current.width, target.width), height: max(current.height, target.height))
            : current
        let needsDeferred = abs(immediate.width - target.width) > 0.5 || abs(immediate.height - target.height) > 0.5
        return (immediate, needsDeferred)
    }
}

/// The voice waveform: 13 bars mirrored around the center bar.
enum CommandBarWaveform {
    static let barCount = 13
    static let center = 6
    static let historyLength = 7

    /// Bar heights (4…20 pt) for meter `history` (newest first).
    static func heights(history: [CGFloat]) -> [CGFloat] {
        (0..<barCount).map { index in
            let distance = abs(index - center)
            let sample = distance < history.count ? history[distance] : 0
            let d = CGFloat(distance) / CGFloat(center)
            return 4 + 16 * min(1, max(0, sample) * (1 - 0.5 * d * d))
        }
    }
}

extension CommandBarAnchor {
    static let defaultsKey = "CommandBarAnchor"
}

// MARK: - Model

/// State behind the command panel's SwiftUI content. Owned and driven by `CommandPanelController`.
@MainActor
final class CommandPanelModel: ObservableObject {
    struct Message: Identifiable, Equatable {
        enum Role: Equatable { case user, agent, error }
        let id = UUID()
        let role: Role
        let text: String
        /// A follow-up instruction sent while the task was running.
        var isSteer = false
        /// Shown in the agent's speech bubble on screen, so the bar's reply sheet leaves it out.
        var inBubble = false
    }

    @Published var input = "" { didSet { refreshSurface() } }
    @Published var phase: AgentPhase = .idle { didSet { refreshSurface() } }
    @Published var isListening = false { didSet { refreshSurface() } }
    /// The microphone is on and waits for his name: a small sign on his face shows it.
    @Published var waitsForName = false
    @Published var voiceAnswer: VoiceAnswerHint?
    /// The live voice, for as long as its line is open.
    @Published var live: LiveSign?
    @Published var liveTranscript: String?
    @Published private(set) var messages: [Message] = [] { didSet { refreshSurface() } }
    @Published var activity: String?
    /// The pending confirmation question, if any.
    @Published var confirmation: String? { didSet { refreshSurface() } }
    /// The panel has keyboard focus, so Return / Escape reach it (the confirm card shows those keys only then).
    @Published var panelIsKey = false { didSet { refreshSurface() } }
    @Published var metrics: TurnMetrics?
    @Published var setupHint: String?
    @Published var modelID: String

    /// The pointer has rested on the bar (minimize X shows in the glyph column).
    @Published var isHovered = false
    /// The island icon opens into the text box while the pointer is on it (and while it is being used).
    @Published var hoverOpen = false { didSet { refreshSurface() } }
    /// The outer glow is hidden while the bar moves or resizes, so it never shows the edge of its window.
    @Published var glowSuppressed = false
    /// Words just committed by voice while idle, shown dimmed until the task picks them up.
    @Published var settlingTranscript: String? { didSet { refreshSurface() } }
    /// How the last task ended (Finished state); nil once it collapses.
    @Published var outcome: CommandBarOutcome? { didSet { refreshSurface() } }
    @Published var anchor: CommandBarAnchor = .center
    /// One Escape was pressed while busy; a second within 1 s stops.
    @Published var escapeArmed = false
    /// The newest error was dismissed (typing, Try Again, Esc).
    @Published var errorDismissed = false { didSet { refreshSurface() } }
    @Published var taskStartedAt: Date?
    @Published var hotKeyName = ""
    /// Scale for the show / hide animation.
    @Published var presentScale: CGFloat = 1
    /// An agent has just flown into the bar: the bar gulps (squash and stretch) and flashes in the agent's colour.
    @Published var gulpTick = 0
    @Published var gulpColor: Color = .clear
    /// Colours of the agents that recently flew into or out of the bar (newest first); the island glow wears them.
    @Published var glowColors: [Color] = []

    func noteAgentColor(_ color: Color) {
        glowColors.removeAll { $0 == color }
        glowColors.insert(color, at: 0)
        if glowColors.count > 4 { glowColors.removeLast() }
    }
    /// The bar is on screen: looping animations (the acting arc, breathing ember, dots) only run then.
    @Published var isOnScreen = false
    /// The bar is never wider than the screen allows (visible width minus margins).
    @Published var maxWidth: CGFloat = .greatestFiniteMagnitude
    /// Snapshot mode: an opaque stand-in for the material, which can't be captured offscreen.
    @Published var debugBackdrop = false

    // The calm look
    @Published var isCalm = false
    @Published var isArabic = false
    /// The camera notch of the screen the bar is on; zero when there is none.
    @Published var notch: CGSize = .zero
    /// Who works on a team's task; empty when it is one agent.
    @Published var crew: [CalmTeammate] = []
    /// The team still agrees on who does what.
    @Published var isPlanning = false

    // Longer tasks and routines
    /// The steps of the task he is at, or of one that was interrupted.
    @Published var place: TaskPlace?
    /// He goes on by himself after the break.
    @Published var goesOn = false
    /// He told the plan and goes on without asking; it can be read for a moment.
    @Published var showsPlan = false
    /// He asks for one value, and what it probably is.
    @Published var guess: String?
    /// The last task can be kept as a routine.
    @Published var canKeep = false
    var hasSteps: Bool { (place?.steps.count ?? 0) > 1 }
    var asksAboutPlan: Bool { confirmation == AgentController.planQuestion && place?.steps.isEmpty == false }
    /// Something came in between, and he can go on from there.
    var isBroken: Bool { !phase.isBusy && place?.interrupted != nil && place?.interrupted != .stopped }

    /// What the confirm card of the first look says: the question, with the plan or the guess it is about.
    var question: String? {
        guard let confirmation else { return nil }
        if asksAboutPlan, let place { return CalmWords.of(confirmation, isArabic) + "\n" + place.steps.enumerated().map { "\($0 + 1). \(isArabic ? InArabic.named($1.text) : $1.text)" }.joined(separator: "\n") }
        return confirmation + (guess.map { $0.isEmpty ? "" : "\n\($0)" } ?? "")
    }

    /// Where he stopped and why, in a sentence or two.
    var breakText: String? {
        guard let place, let why = place.interrupted else { return nil }
        return [CalmWords.stoppedAt(place, isArabic) + ".", CalmWords.why(why, isArabic), CalmWords.of(goesOn ? "I'll go on by myself in a moment." : "I'll look at the screen first, so nothing is done twice.", isArabic)].joined(separator: " ")
    }
    var onGoOn: () -> Void = {}
    var onLeaveIt: () -> Void = {}
    var onWidthChange: () -> Void = {}

    @Published private(set) var surface: CommandBarSurface = .resting

    /// A stop was requested during the current task (it ends as Stopped, not Done).
    var stopRequested = false
    /// The bar appeared by itself while minimized; it hides again when Finished collapses.
    var autoShown = false

    /// Callbacks wired by the controller (all invoked on the main actor).
    var onReturn: () -> Void = {}
    var onEscape: () -> Void = {}
    var onStop: () -> Void = {}
    var onToggleVoice: () -> Void = {}
    var onNewConversation: () -> Void = {}
    var onClearScreen: () -> Void = {}
    var onSettings: () -> Void = {}
    var onSelectModel: (String) -> Void = { _ in }
    var onConfirm: (Bool) -> Void = { _ in }
    var onRetry: () -> Void = {}
    var onContentHeightChange: (CGFloat) -> Void = { _ in }
    var onMinimize: () -> Void = {}
    var onRowClicked: () -> Void = {}
    var onDragStarted: () -> Void = {}
    var onDragEnded: () -> Void = {}
    var onTextEdited: () -> Void = {}
    var onFieldCreated: () -> Void = {}

    /// The live text field, so the controller can focus it.
    weak var textField: NSTextField?

    /// Older messages are dropped beyond this to keep the view cheap.
    private static let messageLimit = 200

    init(modelID: String) {
        self.modelID = modelID
    }

    func append(_ role: Message.Role, _ text: String, isSteer: Bool = false, inBubble: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        messages.append(Message(role: role, text: trimmed, isSteer: isSteer, inBubble: inBubble))
        if messages.count > Self.messageLimit {
            messages.removeFirst(messages.count - Self.messageLimit)
        }
        if role == .error { errorDismissed = false }
    }

    func resetConversation(instruction: String?) {
        messages.removeAll()
        if let instruction { append(.user, instruction) }
    }

    /// The model menu: Claude Code, then each usable API provider (rebuilt by the controller when a
    /// key, base URL or the model changes).
    @Published var modelSections: [ModelMenuSection] = []

    var latencyText: String? {
        guard let metrics else { return nil }
        func seconds(_ ms: Int) -> String { String(format: L("%.1f s", "%.1f ث"), Double(ms) / 1000) }
        if let ms = metrics.firstActionMs { return L("first action \(seconds(ms))", "أول خطوة \(seconds(ms))") }
        if let ms = metrics.firstTokenMs { return L("first token \(seconds(ms))", "أول كلمة \(seconds(ms))") }
        if let ms = metrics.turnMs { return L("turn \(seconds(ms))", "الدور \(seconds(ms))") }
        return nil
    }

    /// The error message that ended the current task (set when the phase turns to `.error`). Other errors,
    /// shown while idle (voice, shortcut), get no Try Again.
    var taskErrorID: UUID?

    /// The instruction to run again from the error card: the task's instruction, while the task has just
    /// ended with an error that is still the newest message. Nil otherwise. (Steers sent during the task
    /// are not included: Try Again repeats the original instruction.)
    var retryInstruction: String? {
        guard case .error = phase, let last = messages.last, last.role == .error, last.id == taskErrorID else { return nil }
        return messages.last(where: { $0.role == .user && !$0.isSteer })?.text
    }

    /// The newest reply of the current task.
    var latestReply: Message? { messages.last(where: { $0.role == .agent && !$0.inBubble }) }

    /// The newest message when it is an error (the Error surface shows it).
    var newestError: Message? { messages.last.flatMap { $0.role == .error ? $0 : nil } }

    /// The activity without element ids: `Click #12 “Send”` reads `Click “Send”`.
    var displayActivity: String? {
        guard let activity = activity?.trimmingCharacters(in: .whitespacesAndNewlines), !activity.isEmpty else { return nil }
        return Self.strippingElementIDs(activity)
    }

    static func strippingElementIDs(_ text: String) -> String {
        text.replacingOccurrences(of: #"#\d+\s*(?=“)"#, with: "", options: .regularExpression)
    }

    /// The row's headline and whether it is emphasized (primary, medium) or quiet (secondary, regular).
    var headline: (text: String, emphasized: Bool) {
        switch surface {
        case .confirming:
            return (L("Needs your OK", "مستني موافقتك"), true)
        case .error:
            return (isBroken ? L("Something came in between", "حصلت حاجة في النص") : newestError?.id == taskErrorID && taskErrorID != nil ? L("Couldn't finish", "ما عرفتش أكمّل") : L("Something needs attention", "فيه حاجة محتاجاك"), true)
        case .finished:
            return (outcome == .stopped ? L("Stopped", "وقفت") : L("Done", "خلصت"), true)
        default:
            if phase == .paused { return (L("Paused while you use the mouse", "مستني لحد ما تخلّص"), false) }
            if hasSteps, let place { return ("\(min(place.current + 1, place.steps.count))/\(place.steps.count)  " + (displayActivity.map { CalmWords.step($0, CalmLook.isArabic) } ?? shownStep(place)), true) }
            if let activity = displayActivity { return (CalmWords.step(activity, CalmLook.isArabic), true) }
            return (phase == .starting ? L("Starting…", "ببدأ") : L("Thinking…", "بفكّر"), false)
        }
    }

    private func shownStep(_ place: TaskPlace) -> String {
        let text = place.steps[min(place.current, place.steps.count - 1)].text
        return CalmLook.isArabic ? InArabic.named(text) : text
    }

    /// Whether the history (rather than a single reply) shows under the rows.
    var showsHistory: Bool {
        surface == .conversation || (surface == .steering && panelIsKey && messages.count > 1)
    }

    /// Whether anything shows below the rows.
    var sheetIsVisible: Bool {
        switch surface {
        case .resting, .listening, .transcribing: return false
        case .typing: return setupHint != nil
        case .working, .finished: return latestReply != nil
        case .steering: return showsHistory || latestReply != nil
        case .confirming, .conversation: return true
        case .error: return newestError != nil
        }
    }

    /// Kept for snapshot printing.
    var hasDetails: Bool { sheetIsVisible }

    var width: CGFloat { min(isCalm ? calmMoment.width(notch: notch.width, isLive: live != nil) : surface.width, maxWidth) }
    var minimumHeight: CGFloat { isCalm ? 34 + Island.glowMargin : CommandPanelView.minimumHeight(for: surface) }

    private func refreshSurface() {
        let next = CommandBarSurface.resolve(.init(
            confirming: confirmation != nil,
            listening: isListening,
            settling: settlingTranscript != nil,
            busy: phase.isBusy,
            panelIsKey: panelIsKey,
            hasInput: !input.isEmpty,
            newestIsError: messages.last?.role == .error,
            errorDismissed: errorDismissed,
            messageCount: messages.count,
            hasOutcome: outcome != nil,
            hoverOpen: hoverOpen))
        if next != surface { surface = next }
    }
}

/// Microphone level for the waveform, kept separate so ~20 Hz updates only redraw the waveform.
@MainActor
final class CommandPanelVoiceMeter: ObservableObject {
    @Published private(set) var level: CGFloat = 0
    /// Smoothed levels, newest first (one per bar distance from the center).
    @Published private(set) var history: [CGFloat] = Array(repeating: 0, count: CommandBarWaveform.historyLength)

    func update(_ raw: Float) {
        let clamped = CGFloat(min(max(raw, 0), 1))
        // Rise fast, fall a little slower, so the bars read as speech rather than flicker.
        let next = clamped > level ? clamped : level * 0.55 + clamped * 0.45
        if abs(next - level) > 0.01 || (next == 0 && level != 0) { level = next }
        var shifted = history
        shifted.insert(next, at: 0)
        shifted.removeLast(shifted.count - CommandBarWaveform.historyLength)
        if shifted != history { history = shifted }
    }

    func reset() {
        if level != 0 { level = 0 }
        if history.contains(where: { $0 != 0 }) {
            history = Array(repeating: 0, count: CommandBarWaveform.historyLength)
        }
    }
}

/// Where the pointer is over the bar (in the root's coordinate space), from the hosting view's own
/// tracking: the panel is rarely key and Chef Driver rarely active, so SwiftUI hover alone misses it.
/// Separate from the model so pointer moves only redraw the controls that read it.
@MainActor
final class CommandBarPointer: ObservableObject {
    nonisolated static let space = "commandBar"
    @Published var location: CGPoint?
}

// MARK: - Command-like text

/// Splits text into plain and command-like runs: anything in backticks, plus a few known
/// Claude Code / npm commands, so they can be shown in selectable monospace.
enum CommandPanelCommandText {
    private static let commandPattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\bclaude (?:auth (?:login|logout|status)|login|logout|update|doctor|setup-token)\b|\bnpm (?:install|i) -g @anthropic-ai/claude-code\b"#)

    static func attributed(_ text: String, baseSize: CGFloat) -> AttributedString {
        var result = AttributedString()
        for (index, part) in text.components(separatedBy: "`").enumerated() {
            if index % 2 == 1 {
                result += code(part, size: baseSize)
            } else {
                result += highlightingKnownCommands(in: part, size: baseSize)
            }
        }
        return result
    }

    private static func highlightingKnownCommands(in text: String, size: CGFloat) -> AttributedString {
        guard let regex = commandPattern else { return AttributedString(text) }
        let ns = text as NSString
        var result = AttributedString()
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if match.range.location > cursor {
                result += AttributedString(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            }
            result += code(ns.substring(with: match.range), size: size)
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length { result += AttributedString(ns.substring(from: cursor)) }
        return result
    }

    private static func code(_ text: String, size: CGFloat) -> AttributedString {
        var run = AttributedString(text)
        run.font = .system(size: size - 0.5, design: .monospaced)
        run.backgroundColor = Color.primary.opacity(0.08)
        return run
    }
}
