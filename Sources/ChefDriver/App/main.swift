import AppKit

if CommandLine.arguments.contains("--version") {
    print("Chef Driver 0.1.0")
    exit(0)
}

// The speech model's own process: this app, started by itself.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == EgyptianEars.flag {
    MainActor.assumeIsolated { EgyptianEars.runHelper(folder: CommandLine.arguments[2]) }
}

// Carry settings, API keys and app files over from the old name (Glide) before anything reads them.
// `--panel-snapshot` must never touch the Keychain.
LegacyDataMigration.runIfNeeded(touchKeychain: !CommandLine.arguments.contains("--panel-snapshot"))

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // Menu-bar utility: no Dock icon, and the panel never steals focus from the app you're using.
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) {
        app.run()
    }
}
