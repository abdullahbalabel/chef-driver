import AppKit
import ApplicationServices

/// When several agents work at the same time the screen is shared: agent `index` of `count` (in the order they
/// started) gets the index-th vertical band of the main display, the same band as its part of the screen glow.
/// An agent's window is moved into its band, and its clicks, moves, drags and scrolls are refused outside it, so
/// the agents never get in each other's way. A single agent has the whole screen.
@MainActor
enum AgentRegion {
    private(set) static var slice = (index: 0, count: 1)
    private static var lastTiled: (index: Int, count: Int)?
    /// Bumped on every new placement so a delayed step of an older one (other agents were still joining) does nothing.
    private static var placement = 0
    /// CHEF_SLOT="i/n": this agent is column i of n from the start (a shoot that must not shuffle windows around).
    private(set) static var fixedSlot: (index: Int, count: Int)?
    /// A point on the display a team shares (Quartz), chosen by its lead.
    static var sharedPoint: CGPoint?

    /// Agent `index` of a team of `count`: its place is known from the start.
    static func fix(index: Int, count: Int) {
        fixedSlot = (index, count)
        sharedScreen = screenOfTarget()
        slice = (index, count)
        lastTiled = (index, count)
        startPlacement()
    }

    /// The display the agents share: the one with the target app's window (not always the main display).
    private static var sharedScreen: NSScreen?
    /// Centre of the target app's window (Quartz), when it is known.
    private static var targetCenter: CGPoint?
    private static var isWide: Bool {
        guard let frame = sharedScreen?.frame else { return false }
        return frame.width / max(1, frame.height) > 2
    }

    /// The macOS window-tiling item for this agent and its part of the screen. Two agents: left and right half.
    /// Three: the first takes the left half, the others the right quarters. Four or more: the four quarters.
    private static func layout(index: Int, count: Int) -> (menu: String, unit: CGRect) {
        // An ultrawide screen is better cut into vertical columns than into halves and quarters.
        if isWide, count >= 2 {
            let n = min(count, 4)
            let i = index % n
            return ("", CGRect(x: CGFloat(i) / CGFloat(n), y: 0, width: 1 / CGFloat(n), height: 1))
        }
        switch count {
        case ...1: return ("", CGRect(x: 0, y: 0, width: 1, height: 1))
        case 2: return index == 0 ? ("Left", CGRect(x: 0, y: 0, width: 0.5, height: 1)) : ("Right", CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        case 3:
            switch index {
            case 0: return ("Left", CGRect(x: 0, y: 0, width: 0.5, height: 1))
            case 1: return ("Top Right", CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5))
            default: return ("Bottom Right", CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
            }
        default:
            let names = ["Top Left", "Top Right", "Bottom Left", "Bottom Right"]
            let i = index % 4
            return (names[i], CGRect(x: i % 2 == 0 ? 0 : 0.5, y: i < 2 ? 0 : 0.5, width: 0.5, height: 0.5))
        }
    }

    /// This agent's part of the screen in Quartz coordinates, or nil when it works alone.
    static var current: CGRect? {
        guard slice.count > 1, AgentOptions.splitScreen else { return nil }
        let frame = usableFrame()
        let u = layout(index: slice.index, count: slice.count).unit
        return CGRect(x: frame.minX + frame.width * u.minX, y: frame.minY + frame.height * u.minY, width: frame.width * u.width, height: frame.height * u.height)
    }

    /// Called whenever the number of working agents or this agent's place among them changes.
    /// Applies CHEF_SLOT (once, at launch): the column is known before any agent has started working.
    static func applyEnvironment() {
        guard let raw = ProcessInfo.processInfo.environment["CHEF_SLOT"] else { return }
        let parts = raw.split(separator: "/").compactMap { Int($0) }
        guard parts.count == 2, parts[1] > 1, parts[0] >= 0, parts[0] < parts[1] else { return }
        fixedSlot = (parts[0], parts[1])
        sharedScreen = screenOfTarget()
        slice = (parts[0], parts[1])
        lastTiled = (parts[0], parts[1])
        if isWide { startPlacement() }
    }

    /// With a fixed slot, actions wait (a few seconds at most) until the window has landed in its column.
    static func waitUntilPlaced() async {
        guard fixedSlot != nil, isWide, !Stage.isOn else { return }
        var waited = 0.0
        while waited < 4 {
            if !sliding, placedWindow != nil, let column = current?.insetBy(dx: 12, dy: 12), placedFor == column { return }
            try? await Task.sleep(for: .milliseconds(60))
            waited += 0.06
        }
    }

    static func update(index: Int, count: Int) {
        if fixedSlot != nil { return }
        // The band is kept for the whole task: it only changes when more agents join (count grows), so a
        // window is never moved again when a sibling finishes (re-tiling mid-task made siblings stall).
        guard count > 1 else { return }
        if let tiled = lastTiled, count <= tiled.count { return }
        sharedScreen = screenOfTarget()
        var index = index
        // On a wide screen each agent takes the column its own window is in, so it does not have to move it.
        if isWide, let column = windowColumn(of: count) { index = column }
        slice = (index, count)
        lastTiled = (index, count)
        if isWide, ProcessInfo.processInfo.environment["CHEF_NO_TILE"] == nil {
            startPlacement()
            return
        }
        if ProcessInfo.processInfo.environment["CHEF_NO_TILE"] == nil, let app = TargetApp.resolve(), let region = current {
            let name = layout(index: index, count: count).menu
            // The macOS tiling items only work for the front app, so bring it forward for a moment first.
            placement += 1
            let mine = placement
            // Wait a moment first: agents that start together register one after the other, and the place
            // of each depends on how many there are.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                MainActor.assumeIsolated {
                    guard mine == placement else { return }
                    app.activate()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
                MainActor.assumeIsolated {
                    guard mine == placement else { return }
                    let usedMenu = pressTilingItem(app: app, name: name)
                    // Fall back to placing the window by hand when the app has no tiling menu or the item did nothing.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        MainActor.assumeIsolated {
                            guard mine == placement else { return }
                            // On a wide screen a window that already sits in its column stays exactly as it is (the columns
                            // change when agents join, and resizing it would cover its neighbours).
                            if isWide, let center = targetCenter, region.contains(center) { return }
                            if !usedMenu || !windowMatches(app: app, region: region) {
                                tile(app: app, into: region.insetBy(dx: 10, dy: 10))
                            }
                        }
                    }
                }
            }
        }
    }

    static func reset() {
        if fixedSlot != nil { return }
        slice = (0, 1)
        lastTiled = nil
        sharedScreen = nil
        targetCenter = nil
        placementTimer?.invalidate()
        placementTimer = nil
        placedFor = nil
        placedWindow = nil
    }

    /// The shared display below the menu bar and above the Dock, in Quartz coordinates.
    private static func usableFrame() -> CGRect {
        guard let screen = sharedScreen ?? NSScreen.screens.first else { return .zero }
        return ScreenGeometry.quartzRect(fromCocoa: screen.visibleFrame)
    }

    private static func windowColumn(of count: Int) -> Int? {
        guard let center = targetCenter, count > 1 else { return nil }
        let n = min(count, 4)
        let frame = usableFrame()
        guard frame.width > 0, frame.contains(center) else { return nil }
        return min(n - 1, max(0, Int((center.x - frame.minX) / frame.width * CGFloat(n))))
    }

    /// The display that holds the target app's main window; the display under the pointer if that is unknown.
    private static func screenOfTarget() -> NSScreen? {
        if let sharedPoint, let screen = ScreenGeometry.screen(containingQuartz: sharedPoint) { return screen }
        // CHEF_SCREEN=widest pins the shared display to the widest one (an ultrawide), wherever the apps open.
        if ProcessInfo.processInfo.environment["CHEF_SCREEN"] == "widest" {
            return NSScreen.screens.max { $0.frame.width < $1.frame.width }
        }
        if let app = TargetApp.resolve() {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &ref) == .success, let ref,
               CFGetTypeID(ref) == AXUIElementGetTypeID() {
                let window = ref as! AXUIElement
                var posRef: CFTypeRef?, sizeRef: CFTypeRef?
                var origin = CGPoint.zero, size = CGSize.zero
                if AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
                   AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
                   AXValueGetValue(posRef as! AXValue, .cgPoint, &origin), AXValueGetValue(sizeRef as! AXValue, .cgSize, &size),
                   let screen = ScreenGeometry.screen(containingQuartz: CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)) {
                    targetCenter = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
                    return screen
                }
            }
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
    }

    /// Window > Move & Resize > `name` (the same tiling macOS offers), pressed through accessibility.
    private static func pressTilingItem(app: NSRunningApplication, name: String) -> Bool {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        func children(_ e: AXUIElement) -> [AXUIElement] {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &ref) == .success else { return [] }
            return ref as? [AXUIElement] ?? []
        }
        func title(_ e: AXUIElement) -> String? {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(e, kAXTitleAttribute as CFString, &ref) == .success else { return nil }
            return ref as? String
        }
        func child(_ e: AXUIElement, titled t: String) -> AXUIElement? {
            for c in children(e) {
                if title(c) == t { return c }
                if let inner = children(c).first, title(inner) == nil || true, let hit = children(c).first(where: { title($0) == t }) { return hit }
            }
            return nil
        }
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &bar) == .success, let bar else { return false }
        guard let windowMenu = children(bar as! AXUIElement).first(where: { title($0) == "Window" }),
              let moveResize = child(windowMenu, titled: "Move & Resize"),
              let item = child(moveResize, titled: name) else { return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    private static func windowMatches(app: NSRunningApplication, region: CGRect) -> Bool {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &ref) == .success, let ref,
              CFGetTypeID(ref) == AXUIElementGetTypeID() else { return false }
        let window = ref as! AXUIElement
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              AXValueGetValue(posRef as! AXValue, .cgPoint, &origin), AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else { return false }
        return abs(origin.x - region.minX) < 40 && abs(origin.y - region.minY) < 40
            && abs(size.width - region.width) < 80 && abs(size.height - region.height) < 80
    }

    /// Moves and resizes the app's main window into `region` (windows that cannot be resized only move).
    private static func tile(app: NSRunningApplication, into region: CGRect) {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var ref: CFTypeRef?
        let found = AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &ref) == .success
            || AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &ref) == .success
        guard found, let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return }
        let window = ref as! AXUIElement
        var origin = region.origin
        var size = region.size
        if let value = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
        if let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
        if let value = AXValueCreate(.cgPoint, &origin) { // some apps shift the window while resizing
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
    }

    // MARK: - Placing the window in the agent's column (wide screens)

    private static var placementTimer: Timer?
    private static var placedFor: CGRect?
    private static var placedWindow: AXUIElement?
    private static var sliding = false

    private static func startPlacement() {
        placementTimer?.invalidate()
        placedFor = nil
        // The agent may still be opening its app: look for the window every moment until it is in its column.
        placementTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            MainActor.assumeIsolated { placementTick() }
        }
    }

    private static func mainWindow(of app: NSRunningApplication) -> AXUIElement? {
        if let own = OwnWindow.element { return own }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var ref: CFTypeRef?
        let found = AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &ref) == .success
            || AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &ref) == .success
        guard found, let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              AXValueGetValue(posRef as! AXValue, .cgPoint, &origin), AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func set(_ window: AXUIElement, frame: CGRect) {
        var origin = frame.origin, size = frame.size
        if let v = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, v) }
        if let v = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v) }
    }

    private static func placementTick() {
        // In a team: the user's window stays where it is until the agent has used its app (and opened its own).
        guard !Stage.isOn || Stage.hasActed else { return }
        guard !sliding, slice.count > 1, let column = current?.insetBy(dx: 12, dy: 12) else { return }
        guard let app = TargetApp.resolve(), let window = mainWindow(of: app), let now = frame(of: window),
              now.width > 80, now.height > 60 else { return }
        // Already placed: only a different window (the agent opened a new document) or a changed column places again.
        if let done = placedFor, done == column, let placed = placedWindow, CFEqual(placed, window) { return }
        let center = CGPoint(x: now.midX, y: now.midY)
        if column.insetBy(dx: -30, dy: -30).contains(center), abs(now.width - column.width) < 60 {
            placedFor = column
            placedWindow = window
            return
        }
        // Start just inside the column, a little smaller, and grow into place: it looks like the window lands there.
        // A tidy window (not edge to edge): the column's width, at most 1000 pt tall, centred in the column.
        let height = min(column.height, 1000)
        let end = CGRect(x: column.minX, y: column.midY - height / 2, width: column.width, height: height)
        let start = end.insetBy(dx: end.width * 0.06, dy: end.height * 0.06).offsetBy(dx: 0, dy: 24)
        set(window, frame: start)
        sliding = true
        let steps = 22
        var step = 0
        Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { timer in
            MainActor.assumeIsolated {
                step += 1
                let t = min(1, Double(step) / Double(steps))
                let e = CGFloat(1 - pow(1 - t, 3)) // ease-out
                let f = CGRect(x: start.minX + (end.minX - start.minX) * e, y: start.minY + (end.minY - start.minY) * e,
                               width: start.width + (end.width - start.width) * e, height: start.height + (end.height - start.height) * e)
                set(window, frame: f)
                if step >= steps {
                    timer.invalidate()
                    // A window that keeps its own size (it cannot be resized) is centred in the column, near the top.
                    if let actual = frame(of: window), actual.width < column.width * 0.9 {
                        var origin = CGPoint(x: column.midX - actual.width / 2, y: column.minY + 30)
                        if let v = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v) }
                    }
                    sliding = false
                    placedFor = column
                    placedWindow = window
                }
            }
        }
    }
}
