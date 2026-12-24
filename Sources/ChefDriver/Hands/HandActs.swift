import AppKit
import HandCore

/// What a gesture does to the Mac.
enum HandActs {
    /// Stamped on every event of the hand: it is the user's own doing, and no work of an agent (`UserActivityMonitor`).
    static let mark: Int64 = 0x4841_4E44 // "HAND"
    static func isHand(_ event: NSEvent?) -> Bool { event?.cgEvent?.getIntegerValueField(.eventSourceUserData) == mark }
    private static func post(_ event: CGEvent?) { event?.setIntegerValueField(.eventSourceUserData, value: mark); event?.post(tap: .cgSessionEventTap) }

    static func click(at point: CGPoint, times: Int = 1, right: Bool = false) {
        let source = CGEventSource(stateID: .privateState), button: CGMouseButton = right ? .right : .left
        post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: button))
        usleep(30000)
        for turn in 1...times {
            for kind in right ? [CGEventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
                let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: point, mouseButton: button)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(turn))
                post(event)
                usleep(kind == .leftMouseUp || kind == .rightMouseUp ? (turn < times ? 50000 : 0) : 30000)
            }
        }
    }

    /// A thing that is taken along: button down, moved, and up again.
    private static let holder = CGEventSource(stateID: .privateState)
    static func hold(_ kind: CGEventType, at point: CGPoint) { let e = CGEvent(mouseEventSource: holder, mouseType: kind, mouseCursorPosition: point, mouseButton: .left); e?.setIntegerValueField(.mouseEventClickState, value: 1); post(e) }
    /// Back to where it was. A file: Escape ends the move, and nothing is dropped. A window or a slider: the same way back.
    static func letFall(at point: CGPoint, from: CGPoint, isFile: Bool) {
        if isFile { key(53); usleep(30000); hold(.leftMouseUp, at: point); return }
        for i in 1...6 { let t = Double(i) / 6; hold(.leftMouseDragged, at: CGPoint(x: point.x + (from.x - point.x) * t, y: point.y + (from.y - point.y) * t)); usleep(8000) }
        hold(.leftMouseUp, at: from)
    }

    static func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] { let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down); e?.flags = flags; post(e); usleep(8000) }
    }

    /// Most of a view of the page, in small steps so that the eye can follow. 1 is down.
    static func page(_ way: Int, at point: CGPoint) {
        move(to: point)
        let whole = Double(NSScreen.screens.first?.frame.height ?? 900) * 0.6, steps = 14
        for i in 0..<steps {
            let part = 2 * (1 - (Double(i) + 0.5) / Double(steps)) / Double(steps)
            let event = CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: Int32(-Double(way) * whole * part), wheel2: 0, wheel3: 0)
            event?.location = point
            post(event)
            usleep(14000)
        }
    }

    /// The page goes with the hand, as if it was held.
    static func scroll(_ gone: Spot, at point: CGPoint) {
        let chosen = HandKeep.store.double(forKey: "scrollSpeed"), k = chosen > 0 ? chosen : 420.0
        let event = CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 2, wheel1: Int32(gone.y * k), wheel2: Int32(gone.x * k), wheel3: 0)
        event?.location = point
        post(event)
    }

    static func move(to point: CGPoint) { post(CGEvent(mouseEventSource: CGEventSource(stateID: .privateState), mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)) }

    /// Silence for the whole Mac, or its sound again. Returns whether it is silent now.
    static func hush() -> Bool? {
        var trouble: NSDictionary?
        let now = NSAppleScript(source: "output muted of (get volume settings)")?.executeAndReturnError(&trouble).booleanValue
        guard let now, trouble == nil else { return nil }
        NSAppleScript(source: "set volume output muted \(!now)")?.executeAndReturnError(&trouble)
        return trouble == nil ? !now : nil
    }
}

/// What the hand page keeps: in a place of its own, where the trial app kept it too.
enum HandKeep { static let store = UserDefaults(suiteName: "app.chefdriver.hands") ?? .standard }

/// Chef himself: the same few things that he offers to other apps, asked directly.
@MainActor
struct HandLink {
    /// What he asks right now: `plan` can be answered with a gesture, `risk` only in words or with the button.
    struct State { var isBusy = false, asks = "", id = "", now = "", listens = "", speaks = false; var canStop: Bool { isBusy || speaks || !asks.isEmpty } }
    let chef: ConnectorHandlers
    var speaks: () -> Bool = { false }
    /// His own microphone is on, so the speech model stays.
    var hearsHimself: () -> Bool = { false }
    /// Opens the settings.
    var showSettings: () -> Void = {}

    func state() -> State {
        let all = chef.status()
        func text(_ key: String) -> String { (all[key] as? String ?? "").components(separatedBy: "\n\n")[0].trimmingCharacters(in: .whitespacesAndNewlines) }
        return State(isBusy: all["busy"] as? Bool ?? false, asks: text("asks"), id: text("ask_id"), now: text("now"), listens: text("listens"), speaks: speaks())
    }
}

/// Where the fingers were, as numbers and never a picture, to find out why a gesture isn't seen. Off, unless it is asked for:
/// `defaults write app.chefdriver.hands traces -bool true`. It stays on this Mac, and begins again each time the hand is switched on.
final class HandTrace {
    static let file = HandDiary.folder.appendingPathComponent("trace.txt")
    private var lines: [String] = [], size = 0, to: FileHandle?
    init?() {
        try? FileManager.default.removeItem(at: Self.file)
        guard FileManager.default.createFile(atPath: Self.file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return nil }
        to = try? FileHandle(forWritingTo: Self.file)
    }
    deinit { write(); try? to?.close() }
    private func write() { guard !lines.isEmpty else { return }; try? to?.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8)); lines = [] }

    /// Time | width | busy, stops | mouth and width of the face | shape | events | each hand: joint:x,y
    func add(_ hands: [Hand], face: HandCore.Face?, width: Double, isBusy: Bool, stops: Bool, shape: HandShape, events: [HandEvent], at now: Double) {
        guard size < 8_000_000 else { return }
        func short(_ v: Double) -> String { String(format: "%.4f", v) }
        let all = hands.map { one in one.spots.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue):\(short($0.value.x)),\(short($0.value.y))" }.joined(separator: " ") }
        let names = events.compactMap { event -> String? in if case .moved = event { return nil }; return String("\(event)".prefix(24)) }.joined(separator: ";")
        let line = [String(format: "%.3f", now), short(width), (isBusy ? "b" : "") + (stops ? "s" : ""), face.map { "\(short($0.mouth.x)),\(short($0.mouth.y)),\(short($0.width))" } ?? "", shape.rawValue, names].joined(separator: "|") + "|" + all.joined(separator: "|")
        size += line.utf8.count + 1
        lines.append(line)
        if lines.count >= 15 { write() }
    }
}

/// How often each gesture came, and which of them were wrong. Times and names only: no pictures and no words.
final class HandDiary {
    /// A rehearsal is not a day of his.
    static let isRehearsal: Bool = {
        #if DEBUG
        CommandLine.arguments.contains("--hands-rehearse")
        #else
        false
        #endif
    }()
    static let folder = isRehearsal ? FileManager.default.temporaryDirectory.appendingPathComponent("ChefHandsRehearsal") : AgentOptions.folder.appendingPathComponent("Hands", isDirectory: true)
    private let file = HandDiary.folder.appendingPathComponent("diary.jsonl")
    private(set) var today: [String: Int] = [:]
    private(set) var last: (what: String, at: Date)?
    private var day = ""

    init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        roll()
        for line in ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n") {
            guard let one = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String], let at = one["at"], at.hasPrefix(day), let what = one["what"] else { continue }
            today[what, default: 0] += 1
        }
    }

    private static let clock: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()
    private func roll() { let now = String(Self.clock.string(from: Date()).prefix(10)); if now != day { (day, today) = (now, [:]) } }

    /// Why a sentence did or didn't reach Chef: numbers and reasons, never the words.
    static func note(_ what: [String: String]) {
        let file = folder.appendingPathComponent("ears.jsonl")
        guard let line = try? JSONSerialization.data(withJSONObject: what.merging(["at": clock.string(from: Date())]) { $1 }, options: [.sortedKeys]) else { return }
        if let to = try? FileHandle(forWritingTo: file), (try? to.seekToEnd()) ?? 0 < 500_000 { try? to.write(contentsOf: line + Data("\n".utf8)); try? to.close() } else { try? (line + Data("\n".utf8)).write(to: file) }
    }

    func add(_ what: String) {
        roll()
        today[what, default: 0] += 1
        if what != "wrong" { last = (what, Date()) }
        guard let line = try? JSONSerialization.data(withJSONObject: ["at": Self.clock.string(from: Date()), "what": what, "of": what == "wrong" ? last?.what ?? "" : ""], options: [.sortedKeys]) else { return }
        if let to = try? FileHandle(forWritingTo: file) { to.seekToEndOfFile(); to.write(line + Data("\n".utf8)); try? to.close() } else { try? (line + Data("\n".utf8)).write(to: file) }
    }
}
