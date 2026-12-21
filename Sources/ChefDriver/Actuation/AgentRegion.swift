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

    /// This agent's band in Quartz coordinates, or nil when it works alone.
    static var current: CGRect? {
        guard slice.count > 1, ProcessInfo.processInfo.environment["CHEF_NO_REGION"] == nil else { return nil }
        let frame = usableFrame()
        let width = frame.width / CGFloat(slice.count)
        return CGRect(x: frame.minX + width * CGFloat(slice.index), y: frame.minY, width: width, height: frame.height)
    }

    /// Called whenever the number of working agents or this agent's place among them changes.
    static func update(index: Int, count: Int) {
        // The band is kept for the whole task: it only changes when more agents join (count grows), so a
        // window is never moved again when a sibling finishes (re-tiling mid-task made siblings stall).
        guard count > 1 else { return }
        if let tiled = lastTiled, count <= tiled.count { return }
        slice = (index, count)
        lastTiled = (index, count)
        if ProcessInfo.processInfo.environment["CHEF_NO_TILE"] == nil, let app = TargetApp.resolve(), let region = current {
            tile(app: app, into: region.insetBy(dx: 10, dy: 10))
        }
    }

    static func reset() {
        slice = (0, 1)
        lastTiled = nil
    }

    /// The main display below the menu bar and above the Dock, in Quartz coordinates.
    private static func usableFrame() -> CGRect {
        guard let screen = NSScreen.screens.first else { return .zero }
        let visible = screen.visibleFrame
        return CGRect(x: visible.minX, y: ScreenGeometry.primaryHeight - visible.maxY, width: visible.width, height: visible.height)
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
}
