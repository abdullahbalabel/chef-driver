import AppKit
import ChefCore

/// `ChefDriver --live-check "<line>" ["<line>" …]`: opens the live voice as the app does, lets it say each line and tells on the
/// console what happened. Nothing is taken from the microphone.
/// CHEF_MUTE=1 keeps the room quiet. It uses the user's ChatGPT plan.
@MainActor
enum LiveCheck {
    static func run(_ arguments: [String], settings: AppSettings) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        let lines = Array(arguments.drop { $0 != "--live-check" }.dropFirst().prefix { !$0.hasPrefix("--") }).map { LiveWords.aloud($0, arabic: true) } // as the app does
        let began = ContinuousClock.now
        func note(_ text: String) { print(String(format: "%.2f ", Double((ContinuousClock.now - began).components.seconds) + Double((ContinuousClock.now - began).components.attoseconds) / 1e18) + text) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chef-live-check-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let live = LiveVoice(settings: LiveSettings(isChosen: { true }, voiceName: { settings.liveVoiceName }, minutes: { 5 }), use: LiveUse(folder: folder), makeSound: { WebLiveSound() })
        live.isFed = true
        live.log = { note($0) }
        live.tellsWords = true
        var left = 0, isBroken = false
        live.unsaid = { left += 1; note("for the voice of this Mac: \($0)") }
        live.broke = { isBroken = true; note("broke: \($0) \($1)") }
        let watch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated { live.tick() } }
        live.open()
        while live.state == .opening { try? await Task.sleep(for: .milliseconds(50)) }
        for line in lines where !isBroken {
            note("text: \(line)")
            guard live.say(line) else { left += 1; continue }
            while live.isBusy { try? await Task.sleep(for: .milliseconds(50)) }
        }
        await live.shutdown()
        watch.invalidate()
        note("\(left) of \(lines.count) left to the voice of this Mac")
        return isBroken || left > 0 ? 1 : 0
    }
}
