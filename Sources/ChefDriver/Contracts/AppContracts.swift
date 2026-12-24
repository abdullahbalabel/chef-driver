import AppKit
import ApplicationServices
import ChefCore

// Shared contracts between the app's components. Every component codes only against
// these declarations and ChefCore, so each can be built and checked on its own.
//
// COORDINATES: unless a name says otherwise, every CGPoint/CGRect in these contracts is in
// Quartz global display coordinates — origin at the top-left of the primary display,
// y grows downward, units are points (the space of CGEvent and the Accessibility API).
// Use `ScreenGeometry` to convert to/from Cocoa (AppKit, bottom-left origin) when drawing.

// MARK: - Geometry

enum ScreenGeometry {
    /// Height of the primary display (the one whose Cocoa origin is (0,0)); the pivot between the two spaces.
    static var primaryHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 0
    }

    static func cocoaPoint(fromQuartz p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: primaryHeight - p.y)
    }

    static func quartzPoint(fromCocoa p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: primaryHeight - p.y)
    }

    static func cocoaRect(fromQuartz r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    static func quartzRect(fromCocoa r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    /// A screen's frame in Quartz global coordinates.
    static func quartzFrame(of screen: NSScreen) -> CGRect {
        quartzRect(fromCocoa: screen.frame)
    }

    /// The screen containing a Quartz point (nil if the point is off every display).
    static func screen(containingQuartz p: CGPoint) -> NSScreen? {
        NSScreen.screens.first { quartzFrame(of: $0).insetBy(dx: -1, dy: -1).contains(p) }
    }

    /// CoreGraphics display id of an NSScreen.
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}

// MARK: - Synthetic input tagging

enum SyntheticInput {
    /// Stamped into `CGEventField.eventSourceUserData` on every event Chef Driver posts, so the
    /// user-activity monitor can tell the agent's input apart from the user's.
    static let eventTag: Int64 = 0x4652_4545 // "FREE"

    /// `ProcessInfo.processInfo.systemUptime` of the most recent synthetic event (main actor only).
    @MainActor static var lastPostUptime: TimeInterval = 0
}

// MARK: - Perception → Actuation

/// An element from the latest observation, with a live AX handle for re-reading its frame.
struct ResolvedElement {
    var info: UIElementInfo
    var axElement: AXUIElement?
    var pid: pid_t
}

/// Implemented by the perception engine; used by the executor to turn `#12` into a place on screen.
@MainActor
protocol ElementResolving: AnyObject {
    /// Element `id` from the most recent `observe` call, or nil if unknown.
    func resolve(elementID: Int) -> ResolvedElement?
    /// The canvas of the most recent observation (maps model coordinates to the screen).
    var currentCanvas: Canvas { get }
    var lastObservation: ScreenObservation? { get }
}

// MARK: - Overlay

/// A drawing request with everything resolved to Quartz global coordinates.
struct ResolvedAnnotation {
    var kind: Annotation.Kind
    /// The area the annotation refers to (circle/box/highlight around it, arrow points at it, note sits next to it).
    var rect: CGRect?
    /// Polyline points for `.path`.
    var points: [CGPoint]
    var label: String?
    /// nil = the overlay's default accent color.
    var color: NSColor?
}

/// The transparent, click-through layer above every app.
@MainActor
protocol OverlayPresenting: AnyObject {
    @discardableResult func showAnnotation(_ annotation: ResolvedAnnotation) -> UUID
    func removeAnnotation(_ id: UUID)
    func clearAnnotations()
    /// Animate the agent's cursor badge to a point (it follows the real pointer the executor moves).
    func moveAgentCursor(to point: CGPoint, duration: TimeInterval)
    /// Where the agent's cursor is, or nil while it is hidden.
    var agentCursorPoint: CGPoint? { get }
    func showClickRipple(at point: CGPoint)
    func hideAgentCursor()
    /// A subtle screen-edge glow while the agent is working.
    func setWorking(_ working: Bool)
    /// A speech capsule under the agent's cursor with what the agent says (while working, or in reply to the user).
    func showAgentSpeech(_ text: String)
    /// The agent's reply to the user: a bigger bubble that stays long enough to read, instead of the command bar.
    func showAgentReply(_ text: String)
    /// What he said is on a card now: the bubble goes.
    func endAgentReply()
    /// Seconds a speech bubble is still meant to stay on screen (0 when none).
    var speechRemaining: TimeInterval { get }
}

extension OverlayPresenting {
    func showAgentSpeech(_ text: String) {}
    func showAgentReply(_ text: String) { showAgentSpeech(text) }
    func endAgentReply() {}
}

// MARK: - Command panel

@MainActor
protocol PanelDelegate: AnyObject {
    func panelSubmitted(_ text: String)
    /// Something is being written in the bar.
    func panelTyping()
    func panelRequestedStop()
    func panelToggledVoice()
    func panelRequestedNewConversation()
    /// The answer card and the drawings go.
    func panelRequestedClearScreen()
    func panelRequestedSettings()
    func panelSelectedModel(_ modelID: String)
}

/// What the question card says about answering by voice.
struct VoiceAnswerHint: Equatable {
    var text: String
    /// Shown large; never spoken.
    var word: String?

    /// Both words are heard; the one of the interface is shown.
    static func shown(_ word: (arabic: String, english: String)) -> String { L(word.english, word.arabic) }

    /// Not the word: he shows what he heard, so it is clear whether it was the word or his ears.
    static let heardStart = "I heard: ", heardEnd = ". The word is:"
    static func heardInstead(_ heard: String, word: String) -> VoiceAnswerHint {
        let said = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = said.count > 40 ? String(said.prefix(40)) + "…" : said
        return VoiceAnswerHint(text: said.isEmpty ? "That wasn't the word. Say:" : heardStart + shown + heardEnd, word: word)
    }

    /// Heard, but no answer: he says so instead of standing there without a sign.
    static func unclear(word: String?, plan: Bool, value: Bool = false) -> VoiceAnswerHint {
        VoiceAnswerHint(text: value ? "I heard you, but that isn't what I asked for. Say just that, or “yes” or “no”." : word != nil ? "I heard you, but that wasn't the word. Say:" : plan ? "I heard you, but I'm not sure what you mean. Say “start”, or what to change." : "I heard you, but I'm not sure what you mean. Say yes or no.", word: word)
    }
}

/// The floating command bar. Also the agent loop's `AgentUI`.
@MainActor
protocol PanelPresenting: AgentUI {
    var delegate: PanelDelegate? { get set }
    var isVisible: Bool { get }
    func show()
    func hide()
    func toggle()
    /// Show (if needed) and put the caret in the text field.
    func focusInput()
    func setListening(_ listening: Bool)
    /// The microphone is on and waits for his name.
    func setWaitingForName(_ waiting: Bool)
    /// How the open question can be answered by voice; nil when it can't.
    func setVoiceAnswer(_ hint: VoiceAnswerHint?)
    /// Answers the open question, as a click on Continue or Cancel would.
    func answer(_ approved: Bool)
    /// Microphone level 0…1 for the waveform.
    func setVoiceLevel(_ level: Float)
    /// Words heard but not yet sent; nil to clear.
    func setLiveTranscript(_ text: String?)
    func setModel(_ modelID: String)
    /// Who works on a team's task and what each one does; empty when it is over.
    func setTeam(_ crew: [CalmTeammate], planning: Bool)
    /// A persistent hint such as "Claude Code isn't signed in — run `claude auth login`"; nil to clear.
    func setSetupHint(_ text: String?)
    /// Words the recognizer committed: shown while the task starts (idle), or added as a follow-up (busy).
    func voiceCommitted(_ text: String)
    /// The user asked to stop the running task (it ends as Stopped rather than Done).
    func noteStopRequested()
}

// MARK: - Voice

/// What Chef said himself while somebody's words came in. It belongs to those words, however late they are handed over.
struct OwnWords: Equatable {
    /// He was speaking while they were said.
    var now: String?
    /// He had only just finished when they began.
    var before: String?
}

@MainActor
protocol SpeechListening: AnyObject {
    var isListening: Bool { get }
    /// The current not-yet-committed transcript (replaces the previous value).
    var onPartial: ((String) -> Void)? { get set }
    /// A committed chunk of speech, sent after the user pauses.
    var onUtterance: ((String) -> Void)? { get set }
    /// Seconds of silence before the chunk that is being handed over; nil for the first one.
    var gap: TimeInterval? { get }
    /// What Chef says at this moment; asked for each time words come in.
    var own: () -> OwnWords { get set }
    /// Whether he works already on the first part of what is being said.
    var goesOn: () -> Bool { get set }
    /// What he said while the words came in that are being said, and while those did that are being handed over.
    var meanwhile: OwnWords { get }
    var during: OwnWords { get }
    /// Somebody speaks who isn't Chef himself.
    var hearsSomebody: Bool { get }
    /// What is likely to be said next, and whether a yes or no is expected.
    func expect(_ words: [String], answer: Bool)
    /// Input level 0…1, ~20×/s while listening.
    var onLevel: ((Float) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    func start() async throws
    func stop()
}

// MARK: - User activity

@MainActor
protocol UserActivityMonitoring: AnyObject {
    /// Set by the app while the agent is working; takeover detection only fires when true.
    var agentActive: Bool { get set }
    /// The user moved the mouse / clicked / typed (real input, not Chef Driver's) while the agent was active.
    var onUserTakeover: (() -> Void)? { get set }
    /// After a takeover, the user has been still for a moment.
    var onUserIdle: (() -> Void)? { get set }
    /// Escape pressed twice within one second (anywhere).
    var onDoubleEscape: (() -> Void)? { get set }
    func start()
    func stop()
}

// MARK: - Permissions

enum PermissionKind: String, CaseIterable, Identifiable {
    case screenRecording, accessibility, microphone, speechRecognition, camera

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .screenRecording: return L("Screen Recording", "تسجيل الشاشة")
        case .accessibility: return L("Accessibility", "تسهيلات الاستخدام")
        case .microphone: return L("Microphone", "الميكروفون")
        case .speechRecognition: return L("Speech Recognition", "التعرف على الكلام")
        case .camera: return L("Camera", "الكاميرا")
        }
    }

    var purpose: String {
        switch self {
        case .screenRecording: return L("See your screen (screenshots for the model).", "يشوف شاشتك (صور للموديل).")
        case .accessibility: return L("Read app controls, click and type for you.", "يقرا زراير البرامج، ويدوس ويكتب بدالك.")
        case .microphone: return L("Hear your voice instructions (optional).", "يسمع كلامك (اختياري).")
        case .speechRecognition: return L("Turn speech into text on your Mac (optional).", "يحوّل الكلام لكتابة على جهازك (اختياري).")
        case .camera: return L("See your hand while you use it in place of the mouse (optional).", "يشوف إيدك وإنت بتستخدمها بدل الماوس (اختياري).")
        }
    }

    var isRequired: Bool { self == .screenRecording || self == .accessibility }
}

enum PermissionState: Equatable {
    case granted, denied, notDetermined
}

@MainActor
protocol PermissionsProviding: AnyObject {
    func state(_ kind: PermissionKind) -> PermissionState
    /// Shows the system prompt where one exists; otherwise opens System Settings. Returns the new state.
    func request(_ kind: PermissionKind) async -> PermissionState
    func openSystemSettings(_ kind: PermissionKind)
}

// MARK: - Branding

enum Brand {
    static let name = "Chef Driver"
    /// Warm accent used for the agent cursor, drawings and the working glow.
    static let accent = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.16, alpha: 1.0)
    static let accentSoft = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.16, alpha: 0.18)
}
