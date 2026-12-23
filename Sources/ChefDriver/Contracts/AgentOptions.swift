import ChefCore
import Foundation

/// The on/off choices for how agents look and behave on screen, plus the connector for other apps.
/// They live in the app's own preferences, so the Settings window, the app and `--run-task` runs all read the
/// same values. Some have an environment override for tests.
enum AgentOptions {
    static let bundleID = "app.chefdriver.mac"

    /// The app's preferences, also when read from the command line (which has no bundle of its own).
    static let store: UserDefaults = {
        if Bundle.main.bundleIdentifier == bundleID { return .standard }
        return UserDefaults(suiteName: bundleID) ?? .standard
    }()

    enum Key {
        static let splitScreen = "agentsSplitScreen"
        static let background = "agentsBackgroundMode"
        static let speechBubbles = "agentsSpeechBubbles"
        static let flyToBar = "agentsFlyToBar"
        static let playfulBar = "barPlayful"
        static let windowGlow = "agentsWindowGlow"
        static let followScreen = "barFollowScreen"
        // "teamMode" was the old name: the button switched it on for good.
        static let splitsAlone = "teamSplitsAlone"
        static let teamNext = "teamForNextTask"
        static let memory = "keepsMemory"
        static let startEarly = "voiceStartEarly"
        static let alwaysListen = "voiceAlwaysListen"
        static let understands = "voiceUnderstands"
        static let shortWay = "takesShortWay"
        static let showSteps = "barShowsSteps"
        static let goesOnAlone = "goesOnAlone"
        static let tellsSteps = "tellsSteps"
        static let saysShort = "saysShort"
        static let localHelps = "localVoiceHelps"
        static let visualAnswers = "visualAnswers"
        // The card with an answer, and what he draws on the screen. The same names as on Windows.
        static let cardStays = "cardStays"
        static let showsResults = "showsResults"
        static let showsSmallResults = "showsSmallResults"
        static let resultsInBubble = "resultsInBubble"
        static let cardSize = "cardSize"
        static let cardPlace = "cardPlace"
        static let cardFolder = "cardFolder"
        static let showDrawings = "showDrawings"
        static let drawingsStay = "drawingsStay"
        /// Older versions' switch; `drawingsStay` took its place.
        static let keepDrawings = "keepAnnotations"
        static let connectorEnabled = "connectorEnabled"
        static let connectorPort = "connectorPort"
    }

    private static func flag(_ key: String, default value: Bool = true) -> Bool {
        store.object(forKey: key) == nil ? value : store.bool(forKey: key)
    }

    /// Several agents at once share the screen (halves, quarters) instead of all using all of it.
    static var splitScreen: Bool {
        ProcessInfo.processInfo.environment["CHEF_NO_REGION"] == nil && flag(Key.splitScreen)
    }

    /// Agents drive their own app without taking over the user's mouse and keyboard.
    static var backgroundMode: Bool { flag(Key.background) }

    /// A speech bubble under the agent says what it is doing or replying.
    static var speechBubbles: Bool { flag(Key.speechBubbles) }

    /// When an agent hides, its icon flies into the command bar.
    static var flyToBar: Bool { flag(Key.flyToBar) }

    /// The command bar shows the agent's face, a coloured border and a rounded font, and gulps when an agent arrives.
    static var playfulBar: Bool { flag(Key.playfulBar) }

    /// A narrow, dense glow in the agent's colour around the window it controls.
    static var windowGlow: Bool { flag(Key.windowGlow) }

    /// The bar moves to the screen the pointer is on.
    static var followScreen: Bool { flag(Key.followScreen) }

    /// A task that can be split may go to several agents without being asked for.
    static var splitsAlone: Bool { flag(Key.splitsAlone, default: false) }

    /// The team button: only the next task.
    static var teamNext: Bool {
        get { flag(Key.teamNext, default: false) }
        set { if newValue != teamNext { store.set(newValue, forKey: Key.teamNext) } }
    }
    /// A task begins: whether the button was pressed for it. It goes off again.
    static func takeTeamNext() -> Bool { defer { teamNext = false }; return teamNext }

    /// What he remembers, the task he is at and the routines. Tests use a folder of their own.
    static let folder = ProcessInfo.processInfo.environment["CHEF_DATA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ChefDriver", isDirectory: true)

    static let memoryFile = AgentMemory(file: folder.appendingPathComponent("memory.json"))
    /// What is kept between tasks, unless the user turned that off.
    static var memory: AgentMemory? { flag(Key.memory) ? memoryFile : nil }

    /// A short breath is enough to begin; what the user says after it is added while the agent works.
    static var startEarly: Bool { flag(Key.startEarly) }

    /// The microphone always waits for his name; otherwise it is on only after a click.
    static var alwaysListen: Bool { flag(Key.alwaysListen, default: false) }

    /// What is said while he listens goes to the model, which decides what it is for; otherwise fixed rules on this Mac do.
    static var understands: Bool { flag(Key.understands) }

    /// Files directly, without the mouse. An agent of a team stays in its own app.
    @MainActor static var shortWay: Bool {
        guard flag(Key.shortWay) else { return false }
        return TeamLink.shared == nil
    }

    /// The bar says what he does at each moment.
    static var showSteps: Bool { flag(Key.showSteps) }

    /// A longer task: begins with its plan, and goes on after a break, without asking first.
    static var goesOnAlone: Bool { flag(Key.goesOnAlone, default: false) }
    /// The plan and each finished step are read out, when replies are.
    static var tellsSteps: Bool { flag(Key.tellsSteps) }
    /// Of a long answer only the point is said aloud.
    static var saysShort: Bool { flag(Key.saysShort, default: false) }
    /// Another voice speaks when the live one can't: the one of this Mac, or the user's own server (`AppSettings.speechServerHelps`).
    static var localHelps: Bool { flag(Key.localHelps, default: false) }
    /// Answers that are easier to see come as a panel.
    static var visualAnswers: Bool { flag(Key.visualAnswers) }
    /// Whatever a task came to is shown in a card when it is over; also when that is only "I opened it".
    static var showsResults: Bool { flag(Key.showsResults) }
    static var showsSmallResults: Bool { flag(Key.showsSmallResults) }
    /// The same words stay in the speech bubble, too.
    static var resultsInBubble: Bool { flag(Key.resultsInBubble, default: false) }
    /// Seconds the card stays when nobody points at it or talks about it; 0 until it is closed.
    static var cardStays: Int { (store.object(forKey: Key.cardStays) as? Int).map { max(0, $0) } ?? 180 }
    /// small, medium or large.
    static var cardSize: String { store.string(forKey: Key.cardSize) ?? "medium" }
    static var cardScale: Double { ["small": 0.85, "large": 1.3][cardSize] ?? 1 }
    /// right, middle or left of the screen.
    static var cardPlace: String { store.string(forKey: Key.cardPlace) ?? "right" }
    /// Where a kept card is saved: the user's folder, or Pictures › Chef.
    static var cardFolder: URL { (store.string(forKey: Key.cardFolder)).flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) } ?? usualCardFolder }
    static var usualCardFolder: URL { (ProcessInfo.processInfo.environment["CHEF_DATA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]).appendingPathComponent("Chef", isDirectory: true) }
    /// Chef may circle something or point at it with an arrow.
    static var showDrawings: Bool { flag(Key.showDrawings) }
    /// Seconds the drawings stay after the task; 0 until they are cleared or another task begins.
    static var drawingsStay: Int { (store.object(forKey: Key.drawingsStay) as? Int).map { max(0, $0) } ?? drawingsStayBefore(store) }
    /// What the older switch said: kept (also when it was never touched) or gone after a moment.
    static func drawingsStayBefore(_ store: UserDefaults) -> Int { store.object(forKey: Key.keepDrawings) as? Bool == false ? 10 : 0 }
    static let placeFile = TaskPlaceFile(file: folder.appendingPathComponent("task.json"))
    /// Not one of a team: only then he plans, shows panels and keeps his place.
    @MainActor static var worksAlone: Bool { TeamLink.shared == nil }

    static var connectorEnabled: Bool { flag(Key.connectorEnabled, default: false) }

    static let defaultConnectorPort = 47615
    static var connectorPort: Int {
        let port = store.integer(forKey: Key.connectorPort)
        return (1024...65535).contains(port) ? port : defaultConnectorPort
    }
}
