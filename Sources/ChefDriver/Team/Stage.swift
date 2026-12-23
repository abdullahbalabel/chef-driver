import AppKit
import ApplicationServices
import ChefCore

/// Agents of a team take turns with the real keyboard and pointer. A batch of commands takes a fraction of a second and
/// thinking takes seconds, so they rarely wait; and each works the way a single agent does, with its own app in front,
/// which every app understands. Looking at the screen needs no turn.
@MainActor
enum Stage {
    static var isOn = false
    /// Nobody touches an app before the team has agreed (seconds since 1970).
    static var opensAt = 0.0
    /// This agent has used its app: the window in front is its own now.
    private(set) static var hasActed = false

    private static var file: Int32 = -1
    private static var mine = false
    static var isMine: Bool { mine }
    private static var givingBack: Task<Void, Never>?
    private static var placing: Task<Void, Never>?
    /// Also when the agent is stopped meanwhile: another window in front would be tiled instead.
    private static var isPlacing = false

    /// When the work begins each window goes to its part of the screen, also that of an agent who waits for a teammate first.
    static func place() {
        guard isOn, placing == nil, AgentRegion.current != nil else { return }
        isPlacing = true
        placing = Task {
            try? await bringForward()
            isPlacing = false
            giveBack()
        }
    }

    /// Waits for this agent's turn and brings its app to the front.
    static func take() async throws {
        guard isOn else { return }
        await placing?.value
        try Task.checkCancellation() // stopped in the meantime: the turn would be kept for nothing
        try await bringForward()
        if !hasActed { TeamLink.shared?.markUsed() }
        hasActed = true
    }

    private static func bringForward() async throws {
        givingBack?.cancel()
        let early = opensAt - Date().timeIntervalSince1970
        if early > 0 { try await Task.sleep(for: .seconds(early)) }
        // Still the same turn: a document or a question that its last step opened is its own.
        if mine, let app = TargetApp.resolve() { OwnWindow.noteFocus(in: app) }
        if !mine {
            if file < 0 {
                let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                file = open(support.appendingPathComponent("ChefDriver/stage.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            }
            while flock(file, LOCK_EX | LOCK_NB) != 0 { try await Task.sleep(for: .milliseconds(12)) }
            if Task.isCancelled { flock(file, LOCK_UN); throw CancellationError() }
            mine = true
        }
        guard let app = TargetApp.resolve() else { return }
        for attempt in 0..<40 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                if attempt > 0 { try await Task.sleep(for: .milliseconds(45)) } // the keyboard follows the menu bar
                try await OwnWindow.raise(in: app)
                await WindowPlace.arrive(in: app)
                return
            }
            if attempt % 12 == 0 {
                AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                app.activate()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The batch is over. Commands still streaming in keep the turn, and so does an open menu: it would close.
    static func giveBackSoon() {
        guard mine else { return }
        givingBack?.cancel()
        givingBack = Task {
            try? await Task.sleep(for: .milliseconds(140))
            for _ in 0..<60 where !Task.isCancelled && menuIsOpen() { try? await Task.sleep(for: .milliseconds(100)) }
            if !Task.isCancelled { giveBack() }
        }
    }

    static func giveBack() {
        givingBack?.cancel()
        guard mine, !isPlacing else { return }
        if let app = TargetApp.resolve() { OwnWindow.noteFocus(in: app) }
        flock(file, LOCK_UN)
        mine = false
        WindowPlace.letGo()
    }

    private static func menuIsOpen() -> Bool {
        guard let pid = TargetApp.resolve()?.processIdentifier else { return false }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains {
            $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow))
        }
    }
}
