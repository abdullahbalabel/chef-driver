import AppKit
import ApplicationServices
import ChefCore

/// The window an agent of a team works in. The first agent who needs a program takes the window that is open already; the
/// others get new ones, so several can work in the same browser and never take each other's.
@MainActor
enum OwnWindow {
    nonisolated private static let lock = NSLock()
    nonisolated(unsafe) private static var held: AXUIElement?
    /// Read from the accessibility queue too.
    nonisolated static var element: AXUIElement? {
        let window = lock.withLock { held }
        return window.flatMap { isThere($0) ? $0 : nil }
    }
    /// It was opened for this agent: nothing of the user's is in it.
    private(set) static var opened = false
    /// With ⌘N, in a program that ran already.
    private static var wasAskedFor = false
    private static var board: TeamBoard?
    /// A question or panel of the program that was in front when the agent let go: it stays in front.
    private static var dialog: AXUIElement?

    /// Finds a window for this agent. `launched`: the program wasn't running before.
    static func find(in app: NSRunningApplication, on board: TeamBoard, launched: Bool) async {
        self.board = board
        // A program that has just started shows its first window after a moment.
        for _ in 0..<(launched ? 40 : 1) {
            if takeOpen(app) {
                opened = launched
                if launched, let id = element.flatMap(number) { board.made(window: id) }
                return
            }
            if launched { try? await Task.sleep(for: .milliseconds(100)) }
        }
        let before = open(app)
        guard pressNew(app) else { return }
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(100))
            if takeOpen(app, before: before) { (opened, wasAskedFor) = (true, true); return }
        }
    }

    /// The first window nobody has, those in the Dock last. Of the user's own only one goes to a team; the other agents get
    /// what agents left open before (`made`), or a new one. `before`: only one that has come since.
    private static func takeOpen(_ app: NSRunningApplication, before: Set<CGWindowID>? = nil) -> Bool {
        let windows = (value(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) as? [AXUIElement] ?? []).filter(isOrdinary)
        for window in windows.filter({ !isMinimized($0) }) + windows.filter(isMinimized) {
            guard let id = number(window) else { continue }
            if let before { if !before.contains(id), take(window) { board?.made(window: id); return true }; continue }
            if board?.wasMade(window: id) == true { if take(window) { return true } } else if board?.claim(usersWindowOf: app.processIdentifier) == true { if take(window) { return true } }
        }
        return false
    }

    private static func open(_ app: NSRunningApplication) -> Set<CGWindowID> {
        Set((value(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) as? [AXUIElement] ?? []).compactMap(number))
    }

    private static func take(_ window: AXUIElement) -> Bool {
        guard let id = number(window), board?.claim(window: id) == true else { return false }
        lock.withLock { held = window }
        return true
    }

    /// Before this agent acts: its window is the one that gets the keys. Its program is in front already.
    static func raise(in app: NSRunningApplication) async throws {
        guard let board else { return }
        if element == nil { await find(in: app, on: board, launched: false) } // it was closed
        guard let window = element else { return }
        let program = AXUIElementCreateApplication(app.processIdentifier)
        func isFront() -> Bool {
            guard let front = focused(program) else { return false }
            return CFEqual(front, window) || dialog.map { CFEqual(front, $0) } ?? false
        }
        guard !isFront() else { return }
        if isMinimized(window) { AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        for attempt in 0..<30 {
            if attempt % 10 == 0 {
                AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
            try await Task.sleep(for: .milliseconds(20))
            if isFront() { try await Task.sleep(for: .milliseconds(45)); return } // the keyboard follows
        }
        throw OwnWindowError.notInFront
    }

    /// The agent lets go: what it opened in the meantime is its own, too.
    static func noteFocus(in app: NSRunningApplication) {
        guard board != nil, let front = focused(AXUIElementCreateApplication(app.processIdentifier)) else { return }
        guard isOrdinary(front) else { dialog = front; return }
        dialog = nil
        if let own = element, CFEqual(own, front) { return }
        // Only a window that is newer than its own; another one the user had open isn't its business.
        guard let id = number(front), id > (element.flatMap(number) ?? .max) else { return }
        if take(front) { board?.made(window: id) }
    }

    /// It never did anything: a window that was opened for it goes again.
    static func closeUnused() {
        guard wasAskedFor, let window = element, let button = value(window, kAXCloseButtonAttribute), CFGetTypeID(button) == AXUIElementGetTypeID() else { return }
        AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
    }

    static var frame: CGRect? {
        guard let window = element, let position = value(window, kAXPositionAttribute), let size = value(window, kAXSizeAttribute) else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(size as! AXValue, .cgSize, &frame.size), !isMinimized(window) else { return nil }
        return frame
    }

    /// Whether `element` is in this agent's window; true when that can't be known.
    nonisolated static func contains(_ inner: AXUIElement) -> Bool {
        guard let own = element, let window = value(inner, kAXWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() else { return true }
        return CFEqual(window, own)
    }

    /// The menu item with ⌘N, whatever it is called in the user's language.
    private static func pressNew(_ app: NSRunningApplication) -> Bool {
        guard let bar = value(AXUIElementCreateApplication(app.processIdentifier), kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return false }
        for title in children(bar as! AXUIElement).dropFirst() {
            for item in children(title).flatMap(children) where value(item, kAXMenuItemCmdCharAttribute) as? String == "N" && value(item, kAXMenuItemCmdModifiersAttribute) as? Int ?? 0 == 0 {
                return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
            }
        }
        return false
    }

    private static func focused(_ program: AXUIElement) -> AXUIElement? {
        guard let window = value(program, kAXFocusedWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        return (window as! AXUIElement)
    }
    private static func isOrdinary(_ window: AXUIElement) -> Bool { value(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole }
    private static func isMinimized(_ window: AXUIElement) -> Bool { value(window, kAXMinimizedAttribute) as? Bool ?? false }
    nonisolated private static func isThere(_ window: AXUIElement) -> Bool { value(window, kAXRoleAttribute) != nil }
    private static func children(_ element: AXUIElement) -> [AXUIElement] { value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    nonisolated private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var ref: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &ref) == .success ? ref : nil
    }

    private typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let windowNumber = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow").map { unsafeBitCast($0, to: WindowNumber.self) }
    private static func number(_ window: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard let windowNumber, windowNumber(window, &id) == .success, id != 0 else { return nil }
        return id
    }
}

enum OwnWindowError: LocalizedError {
    case notInFront
    var errorDescription: String? { "your window didn't come to the front, so nothing was done; try again" }
}
