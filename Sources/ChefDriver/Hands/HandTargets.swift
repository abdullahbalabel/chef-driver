import AppKit
import ApplicationServices
import HandCore

/// What is under the finger. A finger in the air is not exact, so the nearest thing that can be pressed counts.
final class HandTargets {
    /// `frame` is nil when only the app and its window are known.
    struct Found {
        var frame: CGRect?
        var target: Pointing.Target
        var element: AXUIElement?, bundle = ""
        /// Only a picture on it and no word: nobody can tell what it does.
        var hasNoName = false
        var box: Magnet.Box? { frame.map { .init(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) } }
    }
    private let queue = DispatchQueue(label: "app.chefdriver.hands.targets", qos: .userInteractive)
    private let system = AXUIElementCreateSystemWide()
    private var apps: [pid_t: AXUIElement] = [:]
    private var looking = 0
    /// What it was on, and when: "ده" is said a moment before or after.
    private(set) var trail: [(target: Pointing.Target, at: Double)] = []
    private var lately: [Found] = []
    /// What the pointer holds on to now.
    func mark(_ found: Found?, now: Double) {
        guard let found else { return }
        trail.append((found.target, now)); trail.removeAll { now - $0.at > 60 }
        if lately.last?.target != found.target { lately.append(found); lately.removeFirst(max(0, lately.count - 60)) }
    }
    func found(_ target: Pointing.Target) -> Found? { lately.last { $0.target == target } }

    static func isAllowed(asks: Bool) -> Bool { AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: asks] as CFDictionary) }

    /// `point`: from the top left of the main screen. Skipped while the last look isn't done, unless it `matters`.
    func look(at point: CGPoint, now: Double, matters: Bool = false, then: @escaping (Found?) -> Void) {
        guard looking == 0 || matters else { return }
        looking += 1
        queue.async { [self] in
            let found = nearest(to: point)
            DispatchQueue.main.async { [self] in
                looking -= 1
                then(found)
            }
        }
    }

    /// Done on this queue: an app that is slow to answer holds nothing up.
    /// What was called off meanwhile (Stop, the palm, the lock screen) isn't begun, and what is under way sends no more keys.
    func act(_ work: @escaping (_ isWanted: () -> Bool) -> Bool, then: @escaping (Bool) -> Void) {
        let mine = gate.withLock { era }
        let isWanted = { [self] in gate.withLock { era } == mine }
        queue.async { guard isWanted() else { return }; let done = work(isWanted); DispatchQueue.main.async { if isWanted() { then(done) } } }
    }
    /// A window that is on its way: what is called off meanwhile is something else.
    func move(_ work: @escaping () -> Void, then: @escaping () -> Void) { queue.async { work(); DispatchQueue.main.async(execute: then) } }
    func callOff() { gate.withLock { era += 1 } }
    private let gate = NSLock()
    private var era = 0

    /// Where a file in a list is taken hold of: its picture or its name. Beside them a drag only draws a frame around files.
    func handle(of found: Found) -> CGPoint? {
        guard found.bundle == "com.apple.finder", let one = found.element else { return nil }
        func look(_ one: AXUIElement, _ depth: Int) -> CGPoint? {
            let role = text(one, kAXRoleAttribute)
            if [kAXImageRole, kAXTextFieldRole, kAXStaticTextRole].contains(role), let f = frame(one), f.width > 8, f.height > 8 { return CGPoint(x: role == kAXImageRole ? f.midX : f.minX + min(12, f.width / 2), y: f.midY) }
            guard depth < 3 else { return nil }
            for child in (value(one, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(6) { if let p = look(child, depth + 1) { return p } }
            return nil
        }
        return look(one, 0)
    }

    /// Whether a click there would reach it, and not something that lies over it.
    private func isOnTop(_ one: AXUIElement, at point: CGPoint) -> Bool {
        guard var there = hit(point) else { return false }
        for _ in 0..<10 {
            if CFEqual(there, one) { return true }
            guard let parent = value(there, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            there = parent as! AXUIElement
        }
        // The text of a row stands in it: then the row was hit through its parent.
        var above = one
        for _ in 0..<3 { guard let parent = value(above, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }; above = parent as! AXUIElement; if CFEqual(there, above) || hit(point).map({ CFEqual($0, above) }) == true, text(above, kAXRoleAttribute) != kAXWindowRole { return frame(above).map { $0.height < 200 } ?? false } }
        return false
    }

    /// Presses it, or opens it when it is a file. False: it isn't there any more, or it can't be done like this.
    func press(_ found: Found, opens: Bool) -> Bool {
        guard let one = found.element, let now = frame(one), Pointing.Target(kind: "", name: name(one, text(one, kAXRoleAttribute)), app: "", window: "", x: 0, y: 0).name == found.target.name else { return false }
        AXUIElementSetMessagingTimeout(one, 1.5)
        defer { AXUIElementSetMessagingTimeout(one, 0) }
        var list: CFArray?
        AXUIElementCopyActionNames(one, &list)
        let can = list as? [String] ?? []
        // It was there a moment ago. It may be gone once it did what was asked, or answer too late: only a clear "I can't" means that nothing happened.
        func perform(_ action: String) -> Bool { let r = AXUIElementPerformAction(one, action as CFString); return ![.actionUnsupported, .notImplemented, .apiDisabled, .illegalArgument].contains(r) }
        if found.bundle == "com.apple.finder" {
            if opens { if can.contains("AXOpen"), perform("AXOpen") { return true } }
        } else if can.contains(kAXPressAction) { return perform(kAXPressAction) }
        let point = handle(of: found) ?? Hands.press(now, near: CGPoint(x: now.midX, y: now.midY))
        guard isOnTop(one, at: point) else { return false }
        HandActs.click(at: point, times: opens && found.bundle == "com.apple.finder" ? 2 : 1)
        return true
    }

    /// The window it is in: what is behind another window is still meant.
    func window(of found: Found) -> (window: AXUIElement, bundle: String)? {
        guard let one = found.element else { 
            // Another window may have come up there since he said it.
            let point = CGPoint(x: found.target.x, y: found.target.y)
            guard let now = owner(of: point), now.app == found.target.app, now.window == found.target.window else { return nil }
            return window(at: point)
        }
        return value(one, kAXWindowAttribute).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement, found.bundle) : nil }
    }
    func title(_ window: AXUIElement) -> String { text(window, kAXTitleAttribute) }
    func isFocused(_ window: AXUIElement) -> Bool { value(owner(window), kAXFocusedWindowAttribute).map { CFEqual($0, window) } ?? false }
    /// The front window has no close button: it is a show, and no window that somebody works in.
    static func frontIsBare() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var window: CFTypeRef?, button: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success, let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
        return AXUIElementCopyAttributeValue(window as! AXUIElement, kAXCloseButtonAttribute as CFString, &button) != .success || button == nil
    }

    /// The window that is there.
    func window(at point: CGPoint) -> (window: AXUIElement, bundle: String)? {
        guard let one = hit(point) else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(one, &pid)
        let whole = text(one, kAXRoleAttribute) == kAXWindowRole ? one : value(one, kAXWindowAttribute).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
        guard pid != getpid(), let whole else { return nil }
        return (whole, NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
    }
    /// One of the small buttons of a window. An app that has something unsaved asks for itself.
    func pressButton(_ key: String, of window: AXUIElement) -> Bool {
        guard let button = value(window, key), CFGetTypeID(button) == AXUIElementGetTypeID() else { return false }
        let r = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
        if HandDiary.isRehearsal { print("press", key, r.rawValue) }
        return r == .success || r == .cannotComplete
    }
    // MARK: The window in front

    enum Moved { case done, already, fixed, none }

    /// The window he works in: the one in front, or, when that program has none on the screen, the topmost one of another.
    private func inFront() -> AXUIElement? {
        // A program that is slow to answer still does what it is asked.
        func isThere(_ window: AXUIElement) -> Bool { AXUIElementSetMessagingTimeout(window, 1.5); return text(window, kAXRoleAttribute) == kAXWindowRole && value(window, kAXMinimizedAttribute) as? Bool != true }
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            for key in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
                if let one = value(app, key), CFGetTypeID(one) == AXUIElementGetTypeID(), isThere(one as! AXUIElement) { return (one as! AXUIElement) }
            }
        } else { return nil }
        for one in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard one[kCGWindowLayer as String] as? Int == 0, let pid = one[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(), one[kCGWindowAlpha as String] as? Double ?? 1 > 0.05,
                  let place = (one[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }), place.width > 100, place.height > 80 else { continue }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            if let window = (value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).first(where: { isThere($0) && frame($0).map { Self.isSame($0, place) } == true }) { return window }
        }
        return nil
    }
    private static func isSame(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) < 6 && abs(a.minY - b.minY) < 6 && abs(a.width - b.width) < 6 && abs(a.height - b.height) < 6 }

    /// As large as the screen leaves room for. `screens`: the whole of each and what is free of it, from the top left.
    func fill(_ screens: [(whole: CGRect, free: CGRect)]) -> Moved {
        guard let window = inFront(), let before = frame(window) else { return .none }
        let middle = CGPoint(x: before.midX, y: before.midY)
        guard let free = (screens.first { $0.whole.contains(middle) } ?? screens.first)?.free else { return .none }
        // Some windows only have whole lines of text, and end a little earlier.
        if value(window, "AXFullScreen") as? Bool == true || abs(before.minX - free.minX) < 6 && abs(before.minY - free.minY) < 6 && abs(before.width - free.width) < 30 && abs(before.height - free.height) < 30 { return .already }
        WindowPlace.put(window, free)
        for _ in 0..<8 { usleep(60000); if let now = frame(window), !Self.isSame(now, before) { return .done } }
        return .fixed
    }

    /// Down to the Dock. Returns the window too, to bring it back.
    func lower() -> (Moved, AXUIElement?) {
        guard let window = inFront() else { return (.none, nil) }
        func isDown() -> Bool { value(window, kAXMinimizedAttribute) as? Bool == true }
        if value(window, "AXFullScreen") as? Bool == true {
            AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanFalse)
            for _ in 0..<30 where value(window, "AXFullScreen") as? Bool == true { usleep(80000) }
            usleep(700_000) // it is still on its way out
        }
        if ![.success, .cannotComplete].contains(AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)) { _ = pressButton(kAXMinimizeButtonAttribute, of: window) }
        for _ in 0..<14 { if isDown() { return (.done, window) }; usleep(80000) }
        return (.fixed, nil)
    }

    /// False: it isn't there any more, or he brought it back himself.
    func bringBack(_ window: AXUIElement) -> Bool {
        guard value(window, kAXMinimizedAttribute) as? Bool == true, [.success, .cannotComplete].contains(AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)) else { return false }
        raise(window)
        return true
    }

    enum Closed { case gone, asks, no }
    /// Whether it really went, or the app asks first what to do with something unsaved. It isn't believed just because the button was pressed.
    func isGone(_ window: AXUIElement, within seconds: Double, or isOther: () -> Bool = { false }) -> Closed {
        let until = Date() + seconds
        while true {
            var role: CFTypeRef?
            let r = AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &role)
            if r == .invalidUIElement || r == .success && !((value(owner(window), kAXWindowsAttribute) as? [AXUIElement])?.contains { CFEqual($0, window) } ?? true) { return .gone }
            if (value(window, kAXChildrenAttribute) as? [AXUIElement] ?? []).contains(where: { text($0, kAXRoleAttribute) == kAXSheetRole }) { return .asks }
            if isOther() { return .gone }
            if Date() > until { return .no }
            usleep(60000)
        }
    }
    private func owner(_ one: AXUIElement) -> AXUIElement { var pid: pid_t = 0; AXUIElementGetPid(one, &pid); return AXUIElementCreateApplication(pid) }

    func raise(_ window: AXUIElement) {
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: pid)?.activate(options: [])
    }

    private func nearest(to point: CGPoint) -> Found? {
        // On this app's own window or menu the place itself is meant.
        if isOwn(point) { return nil }
        var best: (found: Found, away: CGFloat)?
        for (dx, dy) in [(0, 0), (0, -22), (0, 22), (-26, 0), (26, 0), (-34, -30), (34, -30), (-34, 30), (34, 30)] as [(CGFloat, CGFloat)] {
            guard let found = thing(at: CGPoint(x: point.x + dx, y: point.y + dy)) else { continue }
            guard let f = found.frame else { continue }
            // They are tiny and next to each other, and close things: only for a finger that is right on them.
            if found.target.kind == Self.windowButton, !f.insetBy(dx: -2, dy: -2).contains(point) { continue }
            let away = hypot(max(f.minX - point.x, 0, point.x - f.maxX), max(f.minY - point.y, 0, point.y - f.maxY))
            if away == 0 { return found }
            if away < 44, away < best?.away ?? .infinity { best = (found, away) }
        }
        if let best { return best.found }
        // Nothing that can be pressed: a place in a page or a picture is still something to talk about.
        guard let owner = owner(of: point) else { return nil }
        return Found(frame: nil, target: .init(kind: "place", name: "", app: owner.app, window: owner.window, x: Int(point.x), y: Int(point.y)))
    }

    struct Layer { var pid: pid_t, level: Int, app = "", window = "", isWhole = false }
    /// The windows that are there, from the top. Up to the menu bar, and open menus (101): what is above lies over everything and only shows
    /// something, like the ring of the hand.
    private func layers(at point: CGPoint) -> [Layer] {
        var display = CGDirectDisplayID(), count: UInt32 = 0
        let screen = CGGetDisplaysWithPoint(point, 1, &display, &count) == .success && count > 0 ? CGDisplayBounds(display) : nil
        return (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { one in
            guard let pid = one[kCGWindowOwnerPID as String] as? pid_t, let level = one[kCGWindowLayer as String] as? Int, level < 26 || level == 101,
                  pid == getpid() || one[kCGWindowAlpha as String] as? Double ?? 1 > 0.05,
                  let frame = (one[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }), frame.contains(point) else { return nil }
            return Layer(pid: pid, level: level, app: one[kCGWindowOwnerName as String] as? String ?? "", window: one[kCGWindowName as String] as? String ?? "", isWhole: screen.map(frame.contains) ?? false)
        }
    }
    /// The Dock has a clear window over the whole screen, and the menu bar is one of the system: neither is what somebody works in.
    private static func isCover(_ one: Layer) -> Bool { NSRunningApplication(processIdentifier: one.pid).map { $0.bundleIdentifier == "com.apple.dock" } ?? true }

    /// The app whose window is on top there. None on this app's own.
    private func owner(of point: CGPoint) -> Layer? { layers(at: point).first { !Self.isCover($0) }.flatMap { $0.pid == getpid() ? nil : $0 } }
    private func isOwn(_ point: CGPoint) -> Bool { Self.isOwn(layers(at: point), me: getpid(), isCover: Self.isCover) }
    /// Also under a clear window that another app keeps over the whole screen, but not under a menu or a small window of another app.
    static func isOwn(_ layers: [Layer], me: pid_t, isCover: (Layer) -> Bool) -> Bool { layers.first { $0.pid == me || !($0.level > 0 && $0.isWhole) && !isCover($0) }?.pid == me }

    private func ask(_ pid: pid_t, _ point: CGPoint) -> (found: AXUIElement?, isSlow: Bool) {
        // This app never asks itself from here: its windows are locked while they are drawn, and both sides would wait for each other for good.
        guard pid != getpid() else { return (nil, false) }
        if apps[pid] == nil {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            apps[pid] = app
        }
        var found: AXUIElement?
        let r = AXUIElementCopyElementAtPosition(apps[pid]!, Float(point.x), Float(point.y), &found)
        return (r == .success ? found : nil, r == .cannotComplete)
    }

    /// The signs in the menu bar belong to many apps, and one to this app: only the system knows whose they are. It is asked where this app
    /// draws, and what is this app's own never comes back here.
    private func inMenuBar(_ point: CGPoint) -> AXUIElement? {
        guard CACurrentMediaTime() > menuRests else { return nil }
        let (found, isSlow) = DispatchQueue.main.sync { [system] in
            var found: AXUIElement?, pid: pid_t = 0
            let began = CACurrentMediaTime(), r = AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found)
            let isOther = r == .success && found.map { AXUIElementGetPid($0, &pid) == .success && pid != getpid() } == true
            return (isOther ? found : nil, CACurrentMediaTime() - began > 0.1)
        }
        // An app that doesn't answer must not hold up this one again and again.
        if isSlow { menuRests = CACurrentMediaTime() + 2 }
        return found
    }
    private var menuRests = 0.0

    /// Asked directly, an app answers also where the system as a whole says nothing. Browsers and their like only begin to tell what is in
    /// their pages once somebody wants to know.
    private func hit(_ point: CGPoint) -> AXUIElement? {
        var asked = Set<pid_t>()
        for one in layers(at: point) {
            if one.pid == getpid() { return nil }
            let isCover = Self.isCover(one)
            if one.level == 24, isCover { return inMenuBar(point) }
            if asked.insert(one.pid).inserted {
                let (found, isSlow) = ask(one.pid, point)
                if let found { return found }
                if isSlow, !isCover { return nil }
            }
            // An ordinary window that says nothing: what is behind it isn't meant.
            if one.level <= 0, !isCover { return nil }
        }
        // Nothing but the desktop: its files are the Finder's.
        return NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first.flatMap { ask($0.processIdentifier, point).found }
    }

    private static let pressed: Set<String> = [kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole, kAXMenuItemRole, kAXMenuBarItemRole, kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, kAXSliderRole, kAXDisclosureTriangleRole, kAXCellRole, kAXRowRole, kAXImageRole, "AXLink", "AXDockItem", "AXTab"]
    static let windowButton = "window button"
    private static let small: Set<String> = [kAXCloseButtonSubrole, kAXMinimizeButtonSubrole, kAXZoomButtonSubrole, "AXFullScreenButton"]
    private static let words = ["AXCell": "item", "AXRow": "row", "AXTextField": "field", "AXTextArea": "text", "AXImage": "picture", "AXLink": "link", "AXButton": "button", "AXDockItem": "Dock icon", "AXMenuItem": "menu item", "AXMenuBarItem": "menu", "AXCheckBox": "checkbox", "AXPopUpButton": "menu button", "AXRadioButton": "tab or choice", "AXTab": "tab or choice", "AXMenuButton": "menu button", "AXDisclosureTriangle": "button", "AXComboBox": "field", "AXSlider": "slider"]

    private func thing(at point: CGPoint) -> Found? {
        guard var one = hit(point) else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(one, &pid)
        guard pid != getpid() else { return nil }
        let app = NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
        for _ in 0..<6 {
            let role = text(one, kAXRoleAttribute)
            if role == kAXWindowRole || role == kAXApplicationRole { return nil }
            if Self.pressed.contains(role), let frame = frame(one), frame.width > 4, frame.height > 4, frame.width * frame.height < 700_000 {
                let kind = Self.small.contains(text(one, kAXSubroleAttribute)) ? Self.windowButton : Self.words[role] ?? ""
                let called = name(one, role)
                return Found(frame: frame, target: .init(kind: kind, name: called, app: app, window: window(of: one), x: Int(frame.midX), y: Int(frame.midY)), element: one, bundle: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "", hasNoName: called.isEmpty || called == text(one, kAXRoleDescriptionAttribute))
            }
            guard let parent = value(one, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            one = parent as! AXUIElement
        }
        return nil
    }

    /// Its title, or what stands in it. Never what somebody typed into a field.
    private func name(_ one: AXUIElement, _ role: String) -> String {
        guard text(one, kAXSubroleAttribute) != kAXSecureTextFieldSubrole else { return "" }
        for key in [kAXTitleAttribute, kAXDescriptionAttribute, "AXFilename"] + ([kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role) ? [] : [kAXValueAttribute]) { let t = text(one, key); if !t.isEmpty { return t.replacingOccurrences(of: "\n", with: " ") } }
        if [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role) { return "" }
        for child in (value(one, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(8) {
            for key in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] { let t = text(child, key); if !t.isEmpty { return t.replacingOccurrences(of: "\n", with: " ") } }
        }
        return role == kAXButtonRole ? text(one, kAXRoleDescriptionAttribute) : ""
    }

    private func window(of one: AXUIElement) -> String {
        guard let window = value(one, kAXWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() else { return "" }
        return text(window as! AXUIElement, kAXTitleAttribute)
    }

    private func value(_ one: AXUIElement, _ key: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(one, key as CFString, &v) == .success ? v : nil }
    private func text(_ one: AXUIElement, _ key: String) -> String { (value(one, key) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private func frame(_ one: AXUIElement) -> CGRect? {
        guard let p = value(one, kAXPositionAttribute), let s = value(one, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size), [point.x, point.y, size.width, size.height].allSatisfy({ $0.isFinite && abs($0) < 100_000 }) else { return nil }
        return CGRect(origin: point, size: size)
    }
}
