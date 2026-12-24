import AppKit
import ApplicationServices
import ChefCore

/// Puts the window of an agent of a team into its part of the screen, and keeps it there. For halves and quarters it uses
/// the tiling of macOS itself (Window > Move & Resize), found by what the items do and not by their names, so in every
/// language. Where macOS has none (thirds, an older system, a program without that menu) the frame is set directly.
@MainActor
enum WindowPlace {
    private static var window: AXUIElement?
    private static var keeper: WindowKeeper?
    /// The one that macOS was asked to tile.
    private static var tiled: AXUIElement?
    private static var isArriving = false
    private static var timer: Timer?
    /// When this agent let go of the keyboard and pointer.
    private static var actedAt = -Double.infinity
    static func letGo() { actedAt = ProcessInfo.processInfo.systemUptime }

    /// As soon as the agent has a window: behind the others, while they still talk. So what he sees first is right already.
    static func start() {
        guard timer == nil, AgentRegion.current != nil else { return }
        _ = keep()
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in MainActor.assumeIsolated { _ = keep() } }
    }

    /// With this agent's turn, and its window in front: that is when macOS tiles it, once for each window.
    static func arrive(in app: NSRunningApplication) async {
        guard timer != nil, !isArriving, let own = OwnWindow.element, let area = AgentRegion.current, tiled.map({ !CFEqual($0, own) }) ?? true else { return }
        isArriving = true
        defer { isArriving = false }
        (window, tiled) = (own, own)
        keeper = WindowKeeper(area: area, on: AgentRegion.usableFrame())
        if value(own, "AXFullScreen") as? Bool == true {
            // A desktop of its own: nobody would see the others beside it.
            AXUIElementSetAttributeValue(own, "AXFullScreen" as CFString, kCFBooleanFalse)
            await wait(2) { value(own, "AXFullScreen") as? Bool != true }
            await wait(0.6) { false }
        }
        func isThere() -> Bool { frame(of: own).map { WindowKeeper.isNear($0, area) } ?? false }
        if let item = AgentRegion.tilingItem, press(item, in: app) {
            await wait(0.15) { false } // it starts to move after a moment
            await wait(0.7, isThere)
        }
        if !isThere() { put(own, area); await wait(0.4, isThere) }
    }

    /// Before the agent looks: what he sees is the window in its part.
    static func settle() async {
        guard timer != nil else { return }
        await wait(1.8) { !isArriving && keep() }
    }

    /// Whether it is where it belongs. When it isn't, it is on its way.
    private static func keep() -> Bool {
        guard !isArriving, let own = OwnWindow.element, let area = AgentRegion.current else { return true }
        if window.map({ !CFEqual($0, own) }) ?? true { // its first one, or a new document
            window = own
            keeper = WindowKeeper(area: area, on: AgentRegion.usableFrame())
        }
        guard !CGEventSource.buttonState(.combinedSessionState, button: .left), let frame = frame(of: own) else { return true } // somebody drags it
        let state = WindowKeeper.State(frame: frame, isMinimized: value(own, kAXMinimizedAttribute) as? Bool ?? false, isFullScreen: value(own, "AXFullScreen") as? Bool ?? false)
        let now = ProcessInfo.processInfo.systemUptime
        switch keeper?.step(state, at: now, actedAt: Stage.isMine ? now : actedAt, touchedAt: UserActivityMonitor.pressedAt) ?? .fine {
        case .fine: return true
        case .wait: break
        case .leaveFullScreen: AXUIElementSetAttributeValue(own, "AXFullScreen" as CFString, kCFBooleanFalse)
        case .unminimize: AXUIElementSetAttributeValue(own, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        case .put(let place): put(own, place)
        }
        return false
    }

    /// Browsers animate a change of their frame, and end up elsewhere, while they think that a screen reader is on (which
    /// `PerceptionAXReader` asks for): it is off for that moment.
    nonisolated static func put(_ window: AXUIElement, _ place: CGRect) {
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        let program = AXUIElementCreateApplication(pid), reader = "AXEnhancedUserInterface" as CFString
        let isOn = value(program, "AXEnhancedUserInterface") as? Bool == true
        if isOn { AXUIElementSetAttributeValue(program, reader, kCFBooleanFalse) }
        defer { if isOn { AXUIElementSetAttributeValue(program, reader, kCFBooleanTrue) } }
        var (origin, size) = (place.origin, place.size)
        // The size twice: at the old position the screen may leave no room for all of it.
        for name in [kAXSizeAttribute, kAXPositionAttribute, kAXSizeAttribute] {
            guard let new = name == kAXSizeAttribute ? AXValueCreate(.cgSize, &size) : AXValueCreate(.cgPoint, &origin) else { continue }
            AXUIElementSetAttributeValue(window, name as CFString, new)
        }
    }

    /// Presses an item of the Window menu that macOS adds to every program: `_zoomLeft:`, `_zoomTopRight:`…
    static func press(_ action: String, in app: NSRunningApplication) -> Bool {
        guard let bar = value(AXUIElementCreateApplication(app.processIdentifier), kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return false }
        func items(_ menu: AXUIElement) -> [AXUIElement] { children(menu).flatMap(children) }
        func name(_ item: AXUIElement) -> String { value(item, kAXIdentifierAttribute) as? String ?? "" }
        // The Window menu is one of the last, and "Fill" stands in the menu itself.
        for menu in children(bar as! AXUIElement).dropFirst().reversed() {
            let first = items(menu)
            guard first.contains(where: { name($0) == "_zoomFill:" }) else { continue }
            guard let item = first.flatMap(items).first(where: { name($0) == action }), value(item, kAXEnabledAttribute) as? Bool == true else { return false }
            return [.success, .cannotComplete].contains(AXUIElementPerformAction(item, kAXPressAction as CFString))
        }
        return false
    }

    private static func wait(_ seconds: Double, _ isDone: () -> Bool) async {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while !isDone(), ProcessInfo.processInfo.systemUptime < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(40)) }
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let position = value(window, kAXPositionAttribute), let size = value(window, kAXSizeAttribute) else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }
    private static func children(_ element: AXUIElement) -> [AXUIElement] { value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    nonisolated private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var ref: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &ref) == .success ? ref : nil
    }
}
