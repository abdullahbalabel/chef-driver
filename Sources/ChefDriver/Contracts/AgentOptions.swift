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
        static let islandBar = "barIsland"
        static let windowGlow = "agentsWindowGlow"
        static let followScreen = "barFollowScreen"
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

    /// The bar sits in the top edge of the screen like a Dynamic Island (around the notch when there is one).
    static var islandBar: Bool { flag(Key.islandBar) }

    /// A narrow, dense glow in the agent's colour around the window it controls.
    static var windowGlow: Bool { flag(Key.windowGlow) }

    /// The bar moves to the screen the pointer is on.
    static var followScreen: Bool { flag(Key.followScreen) }

    static var connectorEnabled: Bool { flag(Key.connectorEnabled, default: false) }

    static let defaultConnectorPort = 47615
    static var connectorPort: Int {
        let port = store.integer(forKey: Key.connectorPort)
        return (1024...65535).contains(port) ? port : defaultConnectorPort
    }
}
