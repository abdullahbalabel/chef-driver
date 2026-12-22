import AppKit
import Carbon
import CoreGraphics
import ChefCore

/// An agent can be pinned to one app (`--app <name or bundle id>`, or CHEF_APP): it reads that app and its keys go
/// to it, whichever app happens to be in front. Needed when several agents work in different apps at once.
enum TargetApp {
    nonisolated(unsafe) static var query: String?

    static func resolve() -> NSRunningApplication? { resolve(query) }

    static func resolve(_ query: String?) -> NSRunningApplication? {
        guard let query = query?.trimmingCharacters(in: .whitespaces), !query.isEmpty else { return nil }
        let apps = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && $0.activationPolicy == .regular }
        return apps.first { $0.bundleIdentifier?.caseInsensitiveCompare(query) == .orderedSame }
            ?? apps.first { $0.localizedName?.caseInsensitiveCompare(query) == .orderedSame }
            ?? apps.first { $0.localizedName?.localizedCaseInsensitiveContains(query) == true }
    }
}

/// Background mode ("two cursors"): the agent's events go to the process under its target instead of the HID tap,
/// so the user's own pointer and keyboard are never moved or captured. Set by `--background` or CHEF_BACKGROUND=1.
enum BackgroundMode {
    nonisolated(unsafe) static var enabled = false

    /// The agent works in whatever app is in front (no app was pinned with `--app`). Its keys and clicks then go
    /// the normal way, exactly where the user's would: apps handle them more reliably than events posted to a
    /// process, and the keys can never land in an app that was used earlier. The user's pointer is put back
    /// right after each click.
    /// Agents of a team work the same way, one at a time (see `Stage`).
    @MainActor static var worksInFrontApp: Bool { enabled && (Stage.isOn || (TargetApp.query ?? "").trimmingCharacters(in: .whitespaces).isEmpty) }
}

/// Posts synthetic mouse and keyboard events (`CGEvent`) for the agent.
///
/// Every event is stamped with `SyntheticInput.eventTag` and posted at the HID tap, and
/// `SyntheticInput.lastPostUptime` is updated, so the user-activity monitor can tell the
/// agent's input from the user's. All coordinates are Quartz global points.
///
/// Every loop checks for task cancellation, and presses stay balanced when cancelled:
/// a key or click press and its release are posted together without suspending, and a
/// drag always releases its button.
@MainActor
final class InputController {
    private static let glideFrame: Duration = .microseconds(8_333) // ~120 Hz
    private static let sleepTolerance: Duration = .microseconds(500)
    private static let clickPairGap: Duration = .milliseconds(25)
    private static let keyPressGap: Duration = .milliseconds(12)
    private static let typingChunkGap: Duration = .milliseconds(2)
    private static let scrollChunkGap: Duration = .milliseconds(8)
    /// Longer text is pasted instead of typed.
    private static let pasteThreshold = 400
    private static let unicodeChunkLength = 16
    private static let officeApps: Set<String> = ["com.microsoft.Word", "com.microsoft.Powerpoint", "com.microsoft.Outlook"]
    private static let officeKeyGap: Duration = .milliseconds(30)
    private static let keyboardSwitchGap: Duration = .milliseconds(80)
    private static let scrollChunkLines = 3
    /// Longest wait before the user's clipboard is restored after a paste.
    private static let pasteLandTimeout: TimeInterval = 2
    /// Extra wait after the pasted text shows up in the field.
    private static let pasteRestoreGrace: Duration = .milliseconds(100)
    /// nspasteboard.org convention: clipboard managers skip transient content.
    private static let transientPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    /// Modifier keys in the order they are pressed (released in reverse).
    private static let modifierOrder: [KeyModifier] = [.control, .option, .shift, .command]
    private static let numericPadKeys: Set<String> = ["left", "right", "up", "down", "keypadenter"]
    private static let functionFlagKeys: Set<String> = [
        "left", "right", "up", "down", "home", "end", "pageup", "pagedown", "forwarddelete", "help",
    ]

    /// One HID-state source for every event. Created on first use, on the main actor.
    private lazy var source: CGEventSource? = {
        let source = CGEventSource(stateID: .hidSystemState)
        // Don't suppress the user's real input after our events: they must be able to take over instantly.
        source?.localEventsSuppressionInterval = 0
        return source
    }()
    private var layout: ActuationKeyboardLayout { .shared }
    /// Button held by an in-progress drag; pointer moves become drag events while set.
    private var heldButton: MouseButton?
    private var lastPostedLocation: CGPoint?
    private var pendingPasteboardRestore: PendingPasteboardRestore?

    // MARK: - Background mode (two cursors)

    /// The process (and window) that gets the events while `BackgroundMode.enabled`.
    private var routePid: pid_t?
    private var routeWindowNumber: Int64?

    /// Picks the topmost normal window under `point` that is not ours. Does nothing in normal mode.
    private func route(toPoint point: CGPoint) {
        guard BackgroundMode.enabled else { return }
        routePid = nil
        routeWindowNumber = nil
        guard !BackgroundMode.worksInFrontApp else { return }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []
        for info in windows { // front to back
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? Int, pid_t(pid) != getpid(),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let raw = info[kCGWindowBounds as String], CFGetTypeID(raw as CFTypeRef) == CFDictionaryGetTypeID(),
                  let bounds = CGRect(dictionaryRepresentation: raw as! CFDictionary), bounds.contains(point) else { continue }
            // Browsers and Electron apps drop events posted to a background process: use the real pointer there.
            if Self.needsRealPointer(pid: pid_t(pid)) { return }
            // A Save or Open dialog (a sheet) drops events posted to a background process: use the real pointer.
            let number = (info[kCGWindowNumber as String] as? Int)
            // Make that window the app's key window without activating the app (like cua-driver); only when that
            // is not possible does a Save or Open dialog get the real pointer.
            if Self.hasModalDialog(pid: pid_t(pid)) { Self.bringForward(pid: pid_t(pid)); return }
            KeyWindow.makeKey(pid: pid_t(pid), window: number.map { UInt32($0) })
            routePid = pid_t(pid)
            routeWindowNumber = number.map(Int64.init)
            return
        }
    }

    /// Keys follow the last pointer target; with none yet, the active app that is not ours.
    private func routeForKeyboard() {
        guard BackgroundMode.enabled else { return }
        guard !BackgroundMode.worksInFrontApp else {
            routePid = nil
            return
        }
        if let pinned = TargetApp.resolve() {
            routeWindowNumber = nil
            if Self.hasModalDialog(pid: pinned.processIdentifier) {
                // Keys for a Save or Open dialog only arrive through the real keyboard, so the app comes to the front.
                routePid = nil
                Self.bringForward(pid: pinned.processIdentifier)
                return
            }
            KeyWindow.makeKey(pid: pinned.processIdentifier)
            routePid = pinned.processIdentifier
            return
        }
        guard routePid == nil else { return }
        routePid = NSWorkspace.shared.runningApplications
            .first { $0.isActive && $0.processIdentifier != getpid() }?.processIdentifier
    }

    private static let chromiumBundles: Set<String> = [
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev", "com.google.Chrome",
        "com.google.Chrome.canary", "org.chromium.Chromium", "com.brave.Browser", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera", "company.thebrowser.Browser",
    ]

    /// True while the app shows a sheet or dialog (Save, Open, alerts) in its focused or main window.
    static func appShowsDialog(pid: pid_t) -> Bool { hasModalDialog(pid: pid) }

    private static func hasModalDialog(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
            var ref: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, name as CFString, &ref) == .success ? ref : nil
        }
        for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            guard let ref = attr(app, name), CFGetTypeID(ref) == AXUIElementGetTypeID() else { continue }
            let window = ref as! AXUIElement
            if let sub = attr(window, kAXSubroleAttribute) as? String, sub == "AXDialog" || sub == "AXSystemDialog" { return true }
            if let kids = attr(window, kAXChildrenAttribute) as? [AXUIElement],
               kids.contains(where: { (attr($0, kAXRoleAttribute) as? String) == "AXSheet" }) { return true }
        }
        return false
    }

    private static func bringForward(pid: pid_t) {
        NSRunningApplication(processIdentifier: pid)?.activate()
        usleep(250_000)
    }

    private static func needsRealPointer(pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        if let id = app.bundleIdentifier, chromiumBundles.contains(id) { return true }
        if let url = app.bundleURL,
           FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path) {
            return true
        }
        return false
    }

    private static func isMouseEvent(_ type: CGEventType) -> Bool {
        switch type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
             .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel:
            return true
        default:
            return false
        }
    }

    private struct PendingPasteboardRestore {
        /// The user's clipboard from before the first of possibly several consecutive pastes.
        var items: [NSPasteboardItem]
        var task: Task<Void, Never>
    }

    private enum TypingSegment {
        case unicode([UniChar])
        case key(String)
    }

    /// Nonisolated so it can serve as a default argument; it touches no main-actor state.
    nonisolated init() {}

    /// The pointer's current position in Quartz global points.
    var mouseLocation: CGPoint {
        if BackgroundMode.enabled, routePid != nil { return lastPostedLocation ?? CGEvent(source: nil)?.location ?? .zero }
        return CGEvent(source: nil)?.location ?? lastPostedLocation ?? .zero
    }

    // MARK: - Mouse

    /// Runs `body` with the real pointer and puts it back where the user left it.
    private func borrowingPointer(_ body: () async -> Void) async {
        guard BackgroundMode.worksInFrontApp, let home = CGEvent(source: nil)?.location else { return await body() }
        await body()
        try? await Task.sleep(for: .milliseconds(12)) // the app reads the last event before the pointer leaves
        CGWarpMouseCursorPosition(home)
        CGAssociateMouseAndMouseCursorPosition(1) // no pause in the user's own movement after a warp
    }

    /// Puts the real pointer on `point` and leaves it there: hovering only works while it stays.
    func hover(at point: CGPoint) async {
        await ForegroundGate.wait()
        guard !Task.isCancelled else { return }
        route(toPoint: point)
        postMouse(.mouseMoved, at: point, button: .left)
    }

    /// Glides the pointer to `point` with an ease-out curve at ~120 Hz (drag events while a
    /// button is held). A zero duration posts a single move.
    func moveMouse(to point: CGPoint, duration: TimeInterval) async {
        await ForegroundGate.wait()
        guard !Task.isCancelled else { return }
        let (type, button) = pointerMoveEvent()
        if BackgroundMode.worksInFrontApp { // only the agent's own cursor flies; the click borrows the pointer
            if duration > 0 { await pause(.seconds(duration)) }
            return
        }
        if BackgroundMode.enabled {
            route(toPoint: point)
            if routePid != nil { // background: only the agent cursor on screen moves
                if duration > 0 { guard await pause(.seconds(duration)) else { return } }
                postMouse(type, at: point, button: button)
                return
            }
        }
        let start = mouseLocation
        guard duration > 0, hypot(point.x - start.x, point.y - start.y) >= 1 else {
            postMouse(type, at: point, button: button)
            return
        }
        await glide(from: start, to: point, duration: duration, type: type, button: button)
    }

    /// Posts `count` down/up pairs (click state 1…count) at `point`, ~25 ms apart.
    func click(at point: CGPoint, button: MouseButton, count: Int, modifiers: [KeyModifier]) async {
        await ForegroundGate.wait()
        route(toPoint: point)
        let flags = KeyCodes.flags(for: modifiers)
        let (down, up, cgButton) = Self.clickEvents(for: button)
        let clicks = min(max(count, 1), 5)
        await borrowingPointer {
            if BackgroundMode.worksInFrontApp { // it didn't glide there: let the app notice where it is
                postMouse(.mouseMoved, at: point, button: .left)
                guard await pause(.milliseconds(8)) else { return }
            }
            for n in 1...clicks {
                if n > 1 {
                    guard await pause(Self.clickPairGap) else { return }
                } else if Task.isCancelled {
                    return
                }
                postMouse(down, at: point, button: cgButton, clickState: Int64(n), flags: flags)
                postMouse(up, at: point, button: cgButton, clickState: Int64(n), flags: flags)
            }
        }
    }

    /// Presses the left button at `start`, drags to `end` in steps, and releases.
    /// The button is released even if the task is cancelled mid-drag.
    func drag(from start: CGPoint, to end: CGPoint, duration: TimeInterval) async {
        await borrowingPointer { await dragNow(from: start, to: end, duration: duration) }
    }

    private func dragNow(from start: CGPoint, to end: CGPoint, duration: TimeInterval) async {
        guard !Task.isCancelled else { return }
        route(toPoint: start)
        postMouse(.mouseMoved, at: start, button: .left)
        postMouse(.leftMouseDown, at: start, button: .left, clickState: 1)
        heldButton = .left
        defer { heldButton = nil }

        // Give the app a moment to register the press before moving (Finder, sliders, window drags),
        // and drop targets a moment to react before releasing. Pauses end early on cancellation.
        await pause(.milliseconds(50))
        if !Task.isCancelled {
            await glide(from: start, to: end, duration: max(duration, 0.15), type: .leftMouseDragged, button: .left)
        }
        if !Task.isCancelled {
            await pause(.milliseconds(50))
        }
        let releasePoint = Task.isCancelled ? (lastPostedLocation ?? end) : end
        postMouse(.leftMouseUp, at: releasePoint, button: .left, clickState: 1)
    }

    /// Scrolls by lines. `dy > 0` scrolls down (content moves up), `dx > 0` scrolls right.
    /// Moves the pointer to `point` first when given; large amounts go in chunks of ≤ 3 lines.
    func scroll(at point: CGPoint?, dx: Int, dy: Int) async {
        await ForegroundGate.wait()
        await borrowingPointer { await scrollNow(at: point, dx: dx, dy: dy) }
    }

    private func scrollNow(at point: CGPoint?, dx: Int, dy: Int) async {
        guard !Task.isCancelled else { return }
        var remainingX = min(max(dx, -1_000), 1_000)
        var remainingY = min(max(dy, -1_000), 1_000)
        guard remainingX != 0 || remainingY != 0 else { return }
        if let point { route(toPoint: point) }

        if let point {
            let current = mouseLocation
            if hypot(point.x - current.x, point.y - current.y) >= 1 {
                let (type, button) = pointerMoveEvent()
                postMouse(type, at: point, button: button)
                guard await pause(Self.scrollChunkGap) else { return }
            }
        }
        var isFirst = true
        while remainingX != 0 || remainingY != 0 {
            if !isFirst {
                guard await pause(Self.scrollChunkGap) else { return }
            }
            isFirst = false
            let stepX = min(max(remainingX, -Self.scrollChunkLines), Self.scrollChunkLines)
            let stepY = min(max(remainingY, -Self.scrollChunkLines), Self.scrollChunkLines)
            remainingX -= stepX
            remainingY -= stepY
            guard let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
                                      wheel1: Int32(-stepY), wheel2: Int32(-stepX), wheel3: 0) else { continue }
            if let point { event.location = point }
            post(event)
        }
    }

    // MARK: - Keyboard

    /// Types text into the focused element. `\n` presses Return and `\t` presses Tab; other
    /// text goes in Unicode chunks of ≤ 16 UTF-16 units. Text over 400 characters is pasted.
    func type(_ text: String) async {
        await ForegroundGate.wait()
        routeForKeyboard()
        guard !text.isEmpty, !Task.isCancelled else { return }
        if willPaste(text) {
            await paste(text)
            return
        }
        var previousWasKey = false
        let isOffice = Self.frontIsOffice
        // Office marks typed text with the language of the keyboard: English typed while the Arabic keyboard is
        // on becomes right-to-left text, with its full stop at the wrong end.
        if isOffice, layout.useKeyboard(for: text) { await pause(Self.keyboardSwitchGap) }
        let isSum = Self.isSum(text)
        let segments = Self.segments(for: text, chunkLength: isSum ? 1 : Self.unicodeChunkLength)
        let keyGap = isOffice ? Self.officeKeyGap : Self.keyPressGap
        let textGap = isSum ? Self.keyPressGap : Self.typingChunkGap
        for (index, segment) in segments.enumerated() {
            let isKey: Bool
            if case .key = segment { isKey = true } else { isKey = false }
            if index > 0 {
                guard await pause(isKey || previousWasKey ? keyGap : textGap) else { return }
            }
            switch segment {
            case .unicode(let units):
                postUnicode(units)
            case .key(let name):
                pressOnce(KeyCombo(key: name)) // named keys never use the layout map
            }
            previousWasKey = isKey
        }
    }

    /// Word and its siblings handle keys a moment later: a shortcut right before typing needs a pause.
    static var frontIsOffice: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(officeApps.contains) == true
    }

    /// Whether `type` pastes `text` (over 400 characters) instead of typing it. A paste inserts
    /// Tabs and Returns as characters, so it never moves focus.
    func willPaste(_ text: String) -> Bool {
        text.count > Self.pasteThreshold
    }

    /// Presses each combo (honoring `repeatCount`) with its modifiers, ~12 ms apart.
    /// Character keys are translated through the active keyboard layout.
    func press(_ combos: [KeyCombo]) async {
        await ForegroundGate.wait()
        routeForKeyboard()
        guard !combos.isEmpty, !Task.isCancelled else { return }
        layout.refreshIfNeeded()
        var isFirst = true
        for combo in combos {
            for _ in 0..<max(1, combo.repeatCount) {
                if !isFirst {
                    guard await pause(Self.keyPressGap) else { return }
                }
                isFirst = false
                pressOnce(combo)
            }
        }
    }

    /// Keys in `combos` that have no virtual key code on any path (layout or `KeyCodes`).
    func unknownKeys(in combos: [KeyCombo]) -> [String] {
        layout.refreshIfNeeded()
        return combos.filter { layout.keyCode(for: $0) == nil }.map(\.key)
    }

    // MARK: - Private: mouse

    private func pointerMoveEvent() -> (CGEventType, CGMouseButton) {
        switch heldButton {
        case .left?: return (.leftMouseDragged, .left)
        case .right?: return (.rightMouseDragged, .right)
        case .middle?: return (.otherMouseDragged, .center)
        case nil: return (.mouseMoved, .left)
        }
    }

    private static func clickEvents(for button: MouseButton) -> (CGEventType, CGEventType, CGMouseButton) {
        switch button {
        case .left: return (.leftMouseDown, .leftMouseUp, .left)
        case .right: return (.rightMouseDown, .rightMouseUp, .right)
        case .middle: return (.otherMouseDown, .otherMouseUp, .center)
        }
    }

    /// Moves along an ease-out cubic. Progress is time-based, so sleep jitter never stretches the
    /// glide; the final event lands exactly on `end` unless cancelled.
    private func glide(from start: CGPoint, to end: CGPoint, duration: TimeInterval,
                       type: CGEventType, button: CGMouseButton) async {
        let clock = ContinuousClock()
        let begin = clock.now
        let total = Duration.seconds(duration)
        while !Task.isCancelled {
            let progress = min(1, (clock.now - begin) / total)
            let eased = CGFloat(1 - pow(1 - progress, 3))
            let point = CGPoint(x: start.x + (end.x - start.x) * eased, y: start.y + (end.y - start.y) * eased)
            postMouse(type, at: point, button: button)
            if progress >= 1 { return }
            guard await pause(Self.glideFrame) else { return }
        }
    }

    private func postMouse(_ type: CGEventType, at point: CGPoint, button: CGMouseButton,
                           clickState: Int64? = nil, flags: CGEventFlags? = nil) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: button) else { return }
        if let clickState { event.setIntegerValueField(.mouseEventClickState, value: clickState) }
        if let flags { event.flags = flags }
        post(event)
        lastPostedLocation = point
    }

    // MARK: - Private: keyboard

    /// One key press: modifier keys down, key down/up, modifier keys up — all without suspending,
    /// so cancellation can never leave a key or modifier stuck.
    private func pressOnce(_ combo: KeyCombo) {
        guard let resolved = layout.keyCode(for: combo) else { return }
        var modifiers = combo.modifiers
        if resolved.addShift, !modifiers.contains(.shift) { modifiers.append(.shift) }

        // Real arrow/navigation/F-key events carry these flags; some apps rely on them.
        var keyFlags = KeyCodes.flags(for: modifiers)
        if Self.numericPadKeys.contains(combo.key) { keyFlags.insert(.maskNumericPad) }
        if Self.functionFlagKeys.contains(combo.key) || Self.isFunctionKey(combo.key) { keyFlags.insert(.maskSecondaryFn) }

        // fn is flag-only: pressing the Globe key itself can trigger system actions.
        let held = Self.modifierOrder.filter { modifiers.contains($0) }
        var heldFlags: CGEventFlags = modifiers.contains(.function) ? .maskSecondaryFn : []
        for modifier in held {
            heldFlags.formUnion(KeyCodes.flags(for: [modifier]))
            postKey(Self.virtualKey(for: modifier), down: true, flags: heldFlags)
        }
        postKey(resolved.code, down: true, flags: keyFlags)
        postKey(resolved.code, down: false, flags: keyFlags)
        for modifier in held.reversed() {
            heldFlags.subtract(KeyCodes.flags(for: [modifier]))
            postKey(Self.virtualKey(for: modifier), down: false, flags: heldFlags)
        }
    }

    private func postKey(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        event.flags = flags
        post(event)
    }

    private func postUnicode(_ units: [UniChar]) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
            // Explicit empty flags: a physically held modifier must not turn text into shortcuts.
            event.flags = []
            units.withUnsafeBufferPointer { buffer in
                event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
            }
            post(event)
        }
    }

    private static func virtualKey(for modifier: KeyModifier) -> CGKeyCode {
        switch modifier {
        case .command: return CGKeyCode(kVK_Command)
        case .shift: return CGKeyCode(kVK_Shift)
        case .option: return CGKeyCode(kVK_Option)
        case .control: return CGKeyCode(kVK_Control)
        case .function: return CGKeyCode(kVK_Function)
        }
    }

    private static func isFunctionKey(_ key: String) -> Bool {
        key.count >= 2 && key.count <= 3 && key.hasPrefix("f") && Int(key.dropFirst()) != nil
    }

    /// "48*125=": Calculator and games read one character per key press, so a chunk would lose the rest.
    private static func isSum(_ text: String) -> Bool {
        text.count <= 40 && text.allSatisfy { "0123456789+-*/=().,%^ ".contains($0) }
    }

    /// Splits text into Unicode chunks (never splitting a grapheme cluster) and Return/Tab presses.
    private static func segments(for text: String, chunkLength: Int) -> [TypingSegment] {
        var result: [TypingSegment] = []
        var chunk: [UniChar] = []
        func flush() {
            if !chunk.isEmpty {
                result.append(.unicode(chunk))
                chunk.removeAll(keepingCapacity: true)
            }
        }
        for character in text {
            if character == "\n" || character == "\r" || character == "\r\n" {
                flush()
                result.append(.key("return"))
                continue
            }
            if character == "\t" {
                flush()
                result.append(.key("tab"))
                continue
            }
            let units = Array(String(character).utf16)
            if units.count > Self.unicodeChunkLength {
                // An unusually long cluster (e.g. tag-sequence emoji): send it scalar by scalar.
                flush()
                for scalar in character.unicodeScalars { result.append(.unicode(Array(String(scalar).utf16))) }
                continue
            }
            if chunk.count + units.count > chunkLength { flush() }
            chunk.append(contentsOf: units)
        }
        flush()
        return result
    }

    // MARK: - Private: paste

    /// Puts `text` on the pasteboard, presses ⌘V, and restores the user's clipboard once the paste
    /// has landed: when the focused field shows the text (plus a short grace), or after 2 s if
    /// that can't be seen. A fixed short delay could restore before a busy app reads the
    /// pasteboard, and the app would then paste the user's own clipboard (often a password just
    /// copied). Nothing is restored if something else writes to the pasteboard in the meantime.
    private func paste(_ text: String) async {
        // Read the focused field before ⌘V, to notice when the app has handled it.
        let probe = await ActuationAX.focusedTextProbe()
        guard !Task.isCancelled else { return }
        let pasteboard = NSPasteboard.general
        let original: [NSPasteboardItem]
        if let pending = pendingPasteboardRestore {
            // A paste is still waiting to restore: keep the user's original clipboard, not our text.
            pending.task.cancel()
            original = pending.items
        } else {
            original = Self.snapshot(of: pasteboard)
        }
        pendingPasteboardRestore = nil

        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: Self.transientPasteboardType)
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else {
            Self.restore(original, to: pasteboard, ifChangeCount: pasteboard.changeCount)
            return
        }
        let changeCount = pasteboard.changeCount
        layout.refreshIfNeeded()
        pressOnce(KeyCombo(modifiers: [.command], key: "v"))

        // Not tied to the caller's task: the clipboard is restored even if the action is cancelled.
        let insertedCount = text.utf16.count
        let task = Task { [weak self] in
            if let probe {
                if await ActuationAX.waitForInsertion(of: insertedCount, into: probe, timeout: Self.pasteLandTimeout) {
                    try? await Task.sleep(for: Self.pasteRestoreGrace)
                }
            } else {
                try? await Task.sleep(for: .seconds(Self.pasteLandTimeout))
            }
            guard !Task.isCancelled else { return }
            Self.restore(original, to: pasteboard, ifChangeCount: changeCount)
            self?.pendingPasteboardRestore = nil
        }
        pendingPasteboardRestore = PendingPasteboardRestore(items: original, task: task)
    }

    /// Deep copies of every pasteboard item (all types with readable data).
    private static func snapshot(of pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).compactMap { item in
            let copy = NSPasteboardItem()
            var hasData = false
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                    hasData = true
                }
            }
            return hasData ? copy : nil
        }
    }

    private static func restore(_ items: [NSPasteboardItem], to pasteboard: NSPasteboard, ifChangeCount expected: Int) {
        guard pasteboard.changeCount == expected else { return }
        pasteboard.clearContents()
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }

    // MARK: - Private: posting

    private func post(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.eventTag)
        if BackgroundMode.enabled, let pid = routePid {
            if let window = routeWindowNumber, Self.isMouseEvent(event.type),
               let underPointer = CGEventField(rawValue: 91), let canHandle = CGEventField(rawValue: 92) {
                event.setIntegerValueField(underPointer, value: window)
                event.setIntegerValueField(canHandle, value: window)
            }
            event.postToPid(pid)
        } else {
            event.post(tap: .cghidEventTap)
        }
        SyntheticInput.lastPostUptime = ProcessInfo.processInfo.systemUptime
    }

    /// Sleeps for `duration`; returns false (immediately) if the task is cancelled.
    @discardableResult
    private func pause(_ duration: Duration) async -> Bool {
        do {
            try await Task.sleep(for: duration, tolerance: Self.sleepTolerance)
            return true
        } catch {
            return false
        }
    }
}

/// A Save or Open dialog only takes the real keyboard and pointer, which belong to one app at a time. The agent
/// that has such a dialog holds a lock file while it works in it; the other agents wait for it (their own
/// windows are fed in the background, so they only need to pause, not to get the screen).
@MainActor
enum ForegroundGate {
    private static var fd: Int32 = -1
    private static var held = false

    private static func open() -> Int32 {
        if fd >= 0 { return fd }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ChefDriver")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fd = Darwin.open(dir.appendingPathComponent("foreground.lock").path, O_CREAT | O_RDWR, 0o600)
        return fd
    }

    static func wait() async {
        guard BackgroundMode.enabled, !Stage.isOn else { return }
        let descriptor = open()
        guard descriptor >= 0 else { return }
        let dialog = TargetApp.resolve().map { InputController.appShowsDialog(pid: $0.processIdentifier) } ?? false
        if dialog {
            if held { return }
            for _ in 0..<300 { // up to 60 s
                if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { held = true; return }
                try? await Task.sleep(for: .milliseconds(200))
            }
            return
        }
        if held { flock(descriptor, LOCK_UN); held = false }
        for _ in 0..<300 {
            if flock(descriptor, LOCK_SH | LOCK_NB) == 0 { flock(descriptor, LOCK_UN); return }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}

