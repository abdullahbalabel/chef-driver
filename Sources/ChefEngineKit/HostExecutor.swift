import ChefCore
import Foundation

/// Runs the model's commands strictly in order through a `DesktopHost`, with the same rules as the Mac app's
/// `ActionExecutor`: live checks right before acting, questions before passwords, risky keys and programs, and
/// the rest of the batch dropped after a failure or a "no" (`BatchDrop`).
@MainActor
public final class HostExecutor: ActionExecuting {
    public weak var delegate: ActionExecutorDelegate?
    public var isPaused = false { didSet { if !isPaused { resumePauseWaiters() } } }
    public private(set) var openedAppPID: Int32?

    private let ownWork = OwnWork()
    public func beginTask() { ownWork.taskStarted() }

    private let host: DesktopHost
    private let perception: HostPerception

    private var queue: [Action] = []
    private var worker: Task<Void, Never>?
    /// Bumped by `cancelAll`; work from an older generation must not report back.
    private var generation = 0
    private var drainWaiters: [CheckedContinuation<Void, Never>] = []
    private var pauseWaiters: [CheckedContinuation<Void, Never>] = []
    private var feedback: [String] = []
    private var batchDrop = BatchDrop()
    /// What teammates said since the last look, for the next `<screen>`.
    private var inbox: [String] = []

    /// The last approved `confirm`, for the next command that touches the UI only.
    private var approvedConfirm: (text: String, at: TimeInterval)?
    /// That `confirm`, while the command right after it runs.
    private var precedingConfirm: String?
    /// The last approval of a question written by the executor; the identical question isn't asked twice.
    private var lastExactApproval: (prompt: String, at: TimeInterval)?
    /// Password fields the user approved typing into, by the host's token for the field.
    private var approvedPasswordFields: [String: TimeInterval] = [:]
    /// An `open` returned before its app came to the front: keys wait for it.
    private var keyboardHold: KeyboardTarget.Hold?

    /// Whether files and Excel may be worked on directly.
    public var shortWay = true
    /// One of several agents, whose window stays in its part of the screen.
    public var keepsPlace = false

    private static let approvalWindow: TimeInterval = 15
    private static let maxFeedbackItems = 20

    public init(host: DesktopHost, perception: HostPerception) {
        self.host = host
        self.perception = perception
    }

    // MARK: ActionExecuting

    public func enqueue(_ action: Action) {
        guard !action.isControl else { return }
        if batchDrop.isDropping {
            batchDrop.drop(action)
            return
        }
        queue.append(action)
        guard worker == nil else { return }
        let gen = generation
        worker = Task { [weak self] in await self?.runQueue(gen) }
    }

    public func drain() async {
        guard worker != nil || !queue.isEmpty else { return }
        await withCheckedContinuation { drainWaiters.append($0) }
    }

    public func cancelAll() {
        generation &+= 1
        queue.removeAll()
        if worker != nil { host.notify("cancelInput", [:]) }
        worker?.cancel()
        worker = nil
        batchDrop = BatchDrop()
        clearApprovals()
        lastExactApproval = nil
        approvedPasswordFields.removeAll()
        openedAppPID = nil
        keyboardHold = nil
        resumePauseWaiters()
        resumeDrainWaiters()
    }

    public func told(by name: String, _ text: String) { inbox.append("\(name) told you: “\(text)”") }

    public func takeFeedback() -> [String] {
        var items = feedback + inbox
        inbox.removeAll()
        if let note = batchDrop.takeNote() { items.append(note) }
        feedback.removeAll()
        keyboardHold = nil
        openedAppPID = nil
        clearApprovals()
        return items
    }

    private func clearApprovals() {
        approvedConfirm = nil
        precedingConfirm = nil
    }

    // MARK: Queue

    private func runQueue(_ gen: Int) async {
        while gen == generation, !Task.isCancelled {
            if isPaused {
                await withCheckedContinuation { pauseWaiters.append($0) }
                continue
            }
            guard !queue.isEmpty else { break }
            await perform(queue.removeFirst(), gen)
        }
        guard gen == generation else { return }
        worker = nil
        resumeDrainWaiters()
    }

    private func resumeDrainWaiters() {
        let waiters = drainWaiters
        drainWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func resumePauseWaiters() {
        let waiters = pauseWaiters
        pauseWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func addFeedback(_ text: String) {
        feedback.append(text)
        if feedback.count > Self.maxFeedbackItems { feedback.removeFirst(feedback.count - Self.maxFeedbackItems) }
    }

    // MARK: Performing

    private enum Failure: Error {
        case failed(String)
        case declined(String)
    }

    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func perform(_ action: Action, _ gen: Int) async {
        if action.touchesUI || action.isDirect {
            precedingConfirm = approvedConfirm.flatMap { Self.uptime - $0.at < Self.approvalWindow ? $0.text : nil }
            approvedConfirm = nil
        }
        do {
            try await execute(action, gen)
        } catch Failure.declined(let message) {
            guard gen == generation else { return }
            addFeedback("User declined: \(message)")
            batchDrop.start(.declined, dropping: queue)
            queue.removeAll()
        } catch is CancellationError {
            return
        } catch {
            guard gen == generation else { return }
            var message = error.localizedDescription
            if case Failure.failed(let text) = error { message = text }
            addFeedback(message)
            if BatchDrop.failureDropsRest(action) {
                batchDrop.start(.failed(action.shortDescription), dropping: queue)
                queue.removeAll()
            }
            delegate?.executorDidFail(action, error: message)
        }
    }

    /// A host call that stops here when the queue was cancelled meanwhile.
    @discardableResult
    private func call(_ method: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
        try Task.checkCancellation()
        let answer = try await host.call(method, params)
        try Task.checkCancellation()
        return answer
    }

    private func announce(_ action: Action, _ description: String) {
        delegate?.executorWillPerform(action, description: description)
    }

    private func execute(_ action: Action, _ gen: Int) async throws {
        switch action {
        case let .click(target, button, count, modifiers):
            let verb = button == .right ? "Right-click" : button == .middle ? "Middle-click"
                : count == 2 ? "Double-click" : count >= 3 ? "Triple-click" : "Click"
            let mods = modifiers.isEmpty ? "" : " with " + KeyCombo(modifiers: modifiers, key: "").displayName
            announce(action, "\(verb) \(phrase(target))\(mods)")
            let resolved = try await resolveEnabled(target)
            var params = resolved.params
            params["button"] = button.rawValue
            params["count"] = count
            params["modifiers"] = modifiers.map(\.rawValue)
            try await call("click", params)

        case .move(let target):
            announce(action, "Move to \(phrase(target))")
            try await call("move", resolve(target).params)

        case let .drag(from, to):
            announce(action, "Drag \(phrase(from)) to \(phrase(to))")
            let start = try await resolve(from)
            let end = try await resolve(to)
            try await call("drag", ["from": [Double(start.point.x), Double(start.point.y)],
                                    "to": [Double(end.point.x), Double(end.point.y)]])

        case let .scroll(target, dx, dy):
            announce(action, action.shortDescription)
            var params: [String: Any] = ["dx": dx, "dy": dy]
            if let target { params.merge(try await resolve(target).params) { a, _ in a } }
            try await call("scroll", params)

        case .type(let text):
            try await ensureKeyboardTarget()
            let field = try await focusedField()
            announce(action, Self.typeDescription(Self.focusParts(text).first ?? text, into: field))
            try await checkPassword(field, gen)
            try await typeGuarded(text, firstField: field, action: action, gen)

        case let .set(target, text):
            try await set(target, to: text, action: action, gen)

        case .key(let combos):
            announce(action, "Press " + combos.map(\.displayName).joined(separator: " "))
            if keepsPlace, combos.contains(where: { $0.rearrangesWindows(in: perception.last?.appName ?? "") }) { throw Failure.failed(KeyCombo.staysInPlace) }
            if let prompt = Self.guardedShortcut(combos, app: perception.last?.appName ?? "the app") {
                try await requireExactApproval(prompt, gen)
            }
            try await ensureKeyboardTarget()
            try await pressCheckingLiveTargets(combos, gen)
            if combos.contains(where: { $0.modifiers == [.control] && ["t", "n"].contains($0.key) }) { tabIsOwn = true }

        case .open(let target):
            announce(action, "Open \(target.truncated(48))")
            try await open(target, gen)

        case .wait(let milliseconds):
            announce(action, action.shortDescription)
            try await Task.sleep(for: .milliseconds(min(max(milliseconds, 0), 15_000)))

        case .say(let text):
            announce(action, text.truncated(60))
            delegate?.executorDidSay(text)

        case .annotate(let annotation):
            announce(action, action.shortDescription)
            try await annotate(annotation)

        case .clearAnnotations:
            announce(action, action.shortDescription)
            host.notify("clearAnnotations", [:])

        case let .tell(name, text):
            announce(action, action.shortDescription)
            if let problem = try await call("tell", ["to": name, "text": text])["problem"] as? String { throw Failure.failed(problem) }

        case .hear(let name):
            announce(action, action.shortDescription)
            if let note = try await call("hear", name.map { ["from": $0] } ?? [:])["note"] as? String { addFeedback(note) }

        case .confirm(let message):
            announce(action, action.shortDescription)
            try await ask(message, gen)
            approvedConfirm = (message, Self.uptime)
            lastExactApproval = nil

        case .direct(let job):
            announce(action, action.shortDescription)
            guard shortWay else { throw Failure.failed("the user turned the short way off; use the app's window") }
            let work = DirectWork(host: self, own: ownWork) { [weak self] question in try await self?.ask(question, gen) }
            do {
                let result = try await work.run(job)
                try Task.checkCancellation()
                addFeedback(result)
            } catch let failure as DirectFailure { throw Failure.failed(failure.message) }

        case let .finished(number, note):
            delegate?.executorDidFinishStep(number, note: note)

        case .look, .done, .remember, .forget, .plan, .show: // the agent loop did it
            return
        }
    }

    // MARK: Targets

    private struct Resolved {
        var point: CGPoint
        var id: Int?
        var params: [String: Any] {
            var p: [String: Any] = ["x": Double(point.x), "y": Double(point.y)]
            if let id { p["element"] = id }
            return p
        }
    }

    private struct DisabledTarget: Error { let message: String }

    private func seen(_ id: Int) -> UIElementInfo? { perception.last?.elements.first { $0.id == id } }

    /// Where `target` is now. Refuses `#id` when it is gone, is no longer what the model saw, is disabled, or is
    /// covered by another window: the click would land on something the model didn't choose.
    private func resolve(_ target: Target, requireEnabled: Bool = false) async throws -> Resolved {
        switch target {
        case .point(let canvasPoint):
            guard let canvas = perception.last?.canvas else { throw Failure.failed("no screen to point at yet; look again") }
            guard canvas.contains(canvasPoint: canvasPoint) else {
                throw Failure.failed("\(Self.pointText(canvasPoint)) is outside the screen")
            }
            return Resolved(point: canvas.toScreen(canvasPoint), id: nil)
        case .element(let id):
            let live = try await call("resolve", ["element": id])
            guard live["found"] as? Bool == true, let point = JSON.point(live["point"]) else {
                if live["offscreen"] as? Bool == true { throw Failure.failed("#\(id) is off screen; scroll it into view or look again") }
                throw Failure.failed("#\(id) is no longer on screen; look again")
            }
            let role = live["role"] as? String
            let label = live["label"] as? String
            let old = seen(id)
            if requireEnabled, let refusal = ElementCheck.disabledRefusal(role: role ?? old?.role, enabled: live["enabled"] as? Bool,
                                                                          id: id, label: label ?? old?.label ?? "") {
                throw DisabledTarget(message: refusal)
            }
            if let old {
                if let role, !role.isEmpty, !old.role.isEmpty, role != old.role {
                    throw Failure.failed("#\(id) changed since you looked (it is now a different kind of element); look again")
                }
                if let label, ElementCheck.labelChangeMatters(role: old.role, old: old.label, new: label) {
                    throw Failure.failed("#\(id) changed from “\(old.label.truncated(30))” to “\(label.truncated(30))”; look again")
                }
            }
            if let cover = live["coveredBy"] as? String {
                throw Failure.failed("#\(id) is covered by \(cover.isEmpty ? "another window" : "“\(cover.truncated(30))”"); look again")
            }
            return Resolved(point: point, id: id)
        }
    }

    private func resolveEnabled(_ target: Target) async throws -> Resolved {
        var refusal: String?
        let resolved = try await ElementCheck.untilEnabled { () -> Resolved? in
            do {
                return try await self.resolve(target, requireEnabled: true)
            } catch let disabled as DisabledTarget {
                refusal = disabled.message
                return nil
            }
        }
        try Task.checkCancellation()
        guard let resolved else { throw Failure.failed(refusal ?? "the target is disabled; look again") }
        return resolved
    }

    private func phrase(_ target: Target) -> String {
        switch target {
        case .point(let p): return Self.pointText(p)
        case .element(let id):
            guard let info = seen(id) else { return "#\(id)" }
            let label = info.label.trimmingCharacters(in: .whitespacesAndNewlines)
            return label.isEmpty ? "\(ObservationFormatter.roleName(info.role, subrole: info.subrole)) #\(id)" : "“\(label.truncated(32))”"
        }
    }

    private static func pointText(_ p: CGPoint) -> String { "\(Int(p.x.rounded())),\(Int(p.y.rounded()))" }

    // MARK: Keyboard

    private struct Field {
        enum Security { case secure, notSecure, unknown }
        var role: String?
        var security: Security
        /// Names the field from one reading to the next.
        var token: String?
        var inWebArea: Bool?
        var pid: Int32?
        var relation: SetFocusCheck.FocusRelation
    }

    private func field(from answer: [String: Any]) -> Field {
        let security: Field.Security
        switch answer["secure"] as? Bool {
        case true?: security = .secure
        case false?: security = .notSecure
        case nil: security = .unknown
        }
        let relation: SetFocusCheck.FocusRelation
        switch answer["relation"] as? String {
        case "same": relation = .same
        case "inside": relation = .inside
        case "around": relation = .around
        case "different": relation = .different
        default: relation = .unknown
        }
        return Field(role: answer["role"] as? String, security: security, token: answer["token"] as? String,
                     inWebArea: answer["inWebArea"] as? Bool, pid: JSON.int(answer["pid"]).map { Int32(truncatingIfNeeded: $0) },
                     relation: relation)
    }

    /// The focused control; `target` asks how it relates to that element.
    private func focusedField(relativeTo target: Int? = nil) async throws -> Field {
        field(from: try await call("focusedField", target.map { ["element": $0] } ?? [:]))
    }

    private func typeText(_ text: String) async throws { try await call("type", ["text": text]) }

    private func press(_ combos: [KeyCombo]) async throws {
        guard !combos.isEmpty else { return }
        try await call("press", ["keys": combos.map {
            ["modifiers": $0.modifiers.map(\.rawValue), "key": $0.key, "repeat": $0.repeatCount] as [String: Any]
        }])
    }

    private func set(_ target: Target, to text: String, action: Action, _ gen: Int) async throws {
        var id: Int?
        if case .element(let number) = target { id = number }
        let info = id.flatMap(seen)
        if let id, let refusal = SetFocusCheck.preflight(targetRole: info?.role, id: id) { throw Failure.failed(refusal) }
        let knownSecure = info?.isSecure ?? false
        announce(action, knownSecure ? "Fill password field \(phrase(target))"
                 : "Set \(phrase(target)) to “\((Self.focusParts(text).first ?? text).truncated(32))”")
        let resolved = try await resolveEnabled(target)
        try await ensureKeyboardTarget()

        // Ask the app to focus the field; click it only when the focus doesn't land.
        var focused: Field?
        if let id {
            let reading = field(from: try await call("focusElement", ["element": id]))
            if SetFocusCheck.focusLanded(focusedRole: reading.role, relation: reading.relation) { focused = reading }
        }
        if focused == nil {
            var params = resolved.params
            params["button"] = "left"
            params["count"] = 1
            params["pointer"] = true
            try await call("click", params)
            focused = try await focusAfterClick(id: id, name: id.map { "#\($0)" } ?? phrase(target))
        }
        guard var field = focused else { return }
        if knownSecure { field.security = .secure }
        try await checkPassword(field, gen)
        try await press([KeyCombo(modifiers: [.control], key: "a")])
        if text.isEmpty {
            try await press([KeyCombo(key: "delete")])
        } else {
            try await typeGuarded(text, firstField: field, action: action, gen)
        }
    }

    private func focusAfterClick(id: Int?, name: String) async throws -> Field {
        let deadline = ContinuousClock.now + .milliseconds(400)
        while true {
            let passed = ContinuousClock.now >= deadline
            let field = try await focusedField(relativeTo: id)
            switch SetFocusCheck.decide(targetIsElement: id != nil, focusedRole: field.role, relation: field.relation,
                                        deadlinePassed: passed, targetName: name) {
            case .proceed: return field
            case .wait: try await Task.sleep(for: .milliseconds(25))
            case .refuse(let message): throw Failure.failed(message)
            }
        }
    }

    /// Types in parts that end after Tabs or Returns: those keys can move the focus (from a user name to a
    /// password field), so the new focus is checked before the next part, and what a Return would press is
    /// checked right before it.
    private func typeGuarded(_ text: String, firstField: Field, action: Action, _ gen: Int) async throws {
        var field = firstField
        let parts = Self.focusParts(text)
        for (index, part) in parts.enumerated() {
            if index > 0 {
                field = try await focusedField(after: parts[index - 1], previous: field)
                announce(action, Self.typeDescription(part, into: field))
                try await checkPassword(field, gen)
            }
            guard let newline = part.firstIndex(where: \.isNewline) else {
                try await typeText(part)
                continue
            }
            let before = String(part[..<newline])
            if !before.isEmpty { try await typeText(before) }
            try await checkLiveKey("return", gen)
            try await typeText(String(part[newline...]))
        }
    }

    private func focusedField(after part: String, previous: Field) async throws -> Field {
        let mayMove = previous.role != "AXTextArea" && (part.contains("\t") || previous.role == "AXTextField" || previous.role == "AXComboBox")
        let deadline = ContinuousClock.now + .milliseconds(mayMove ? 250 : 0)
        while true {
            let field = try await focusedField()
            if field.token != previous.token || ContinuousClock.now >= deadline { return field }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func pressCheckingLiveTargets(_ combos: [KeyCombo], _ gen: Int) async throws {
        var pending: [KeyCombo] = []
        for combo in combos {
            if LiveKeyCheck.isGuarded(combo) {
                try await press(pending)
                pending.removeAll()
                try await checkLiveKey(combo.key, gen)
                // Each press of a repeated Return could meet a new button.
                for _ in 1..<max(1, combo.repeatCount) {
                    try await press([KeyCombo(modifiers: combo.modifiers, key: combo.key)])
                    try await checkLiveKey(combo.key, gen)
                }
                pending.append(KeyCombo(modifiers: combo.modifiers, key: combo.key))
            } else if LiveDeleteCheck.isGuarded(combo) {
                try await press(pending)
                pending.removeAll()
                for _ in 0..<max(1, combo.repeatCount) {
                    try await checkLiveDelete(combo, gen)
                    try await press([KeyCombo(modifiers: combo.modifiers, key: combo.key)])
                }
            } else {
                pending.append(combo)
            }
        }
        try await press(pending)
    }

    /// Asks before Return or Space when what it would press right now sends, pays or deletes.
    private func checkLiveKey(_ key: String, _ gen: Int) async throws {
        let answer = try await call("keyTarget", ["key": key])
        let target = LiveKeyCheck.Target(focused: JSON.element(answer["focused"]), defaultButton: JSON.element(answer["defaultButton"]),
                                         containerText: answer["containerText"] as? String)
        guard let question = LiveKeyCheck.question(key: key, target: target, appName: answer["app"] as? String ?? "the app") else { return }
        if let confirm = precedingConfirm, question.isCovered(byConfirm: confirm) {
            precedingConfirm = nil // One approval, one press.
            return
        }
        try await ask(question.text, gen)
        lastExactApproval = nil
    }

    /// Asks before Delete when it would remove files or messages, and names them.
    private func checkLiveDelete(_ combo: KeyCombo, _ gen: Int) async throws {
        try await Task.sleep(for: .milliseconds(80)) // a click right before needs a moment to select
        let answer = try await call("keyTarget", ["key": combo.key])
        let question = LiveDeleteCheck.question(combo: combo, bundle: answer["bundle"] as? String, focused: JSON.element(answer["focused"]),
                                                selected: answer["selected"] as? [String] ?? [], confirm: precedingConfirm)
        precedingConfirm = nil // One approval, one deletion.
        if let question { try await ask(question, gen) }
    }

    /// Refuses keys while an opened app hasn't come to the front, so they don't land in the previous one.
    private func ensureKeyboardTarget() async throws {
        guard var hold = keyboardHold else { return }
        if hold.isStale(observationStamp: perception.last?.timestamp, generation: generation, now: Self.uptime) {
            keyboardHold = nil
            return
        }
        let deadline = ContinuousClock.now + (hold.refused ? .zero : .milliseconds(800))
        while true {
            let front = try await call("frontApp")
            let pid = JSON.int(front["pid"]).map { Int32(truncatingIfNeeded: $0) }
            switch KeyboardTarget.verdict(pending: hold.pid, front: pid, ownPID: -1, deadlinePassed: ContinuousClock.now >= deadline) {
            case .proceed:
                keyboardHold = nil
                return
            case .wait:
                try await Task.sleep(for: .milliseconds(40))
            case .refuse:
                hold.refused = true
                keyboardHold = hold
                throw Failure.failed(KeyboardTarget.refusalMessage(front: front["app"] as? String, expected: hold.name))
            }
        }
    }

    /// `"user\tpass\n"` → `["user\t", "pass\n"]`.
    static func focusParts(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var endsWithKey = false
        for character in text {
            let isKey = character == "\t" || character.isNewline
            if !isKey, endsWithKey {
                parts.append(current)
                current = ""
            }
            current.append(character)
            endsWithKey = isKey
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    private static func typeDescription(_ text: String, into field: Field) -> String {
        switch field.security {
        case .secure: return "Type into a password field"
        case .unknown: return "Type into the focused field"
        case .notSecure: return "Type “\(text.truncatedForDisplay(40))”"
        }
    }

    // MARK: Open

    private func open(_ raw: String, _ gen: Int) async throws {
        let target = OpenTarget.parse(raw)
        if let question = target.question { try await requireExactApproval(question, gen) }
        if case .web(let url) = target, keyboardHold == nil, try await openInCurrentTab(url) {
            addFeedback("opened \(url.absoluteString.truncated(80)) in the browser that was open")
            return
        }
        let params: [String: Any]
        switch target {
        case .web(let url): params = ["kind": "url", "target": url.absoluteString]
        case .path(let path): params = ["kind": "path", "target": path]
        case .scheme(let link): params = ["kind": "url", "target": link]
        case .app(let name): params = ["kind": "app", "target": name]
        }
        let answer = try await call("open", params)
        if case .web = target { tabIsOwn = true } else { tabIsOwn = false }
        var message = answer["message"] as? String ?? "opened \(raw.truncated(60))"
        openedAppPID = JSON.int(answer["pid"]).map { Int32(truncatingIfNeeded: $0) }
        if answer["front"] as? Bool == false, let pid = openedAppPID {
            keyboardHold = KeyboardTarget.Hold(pid: pid, name: answer["app"] as? String ?? raw,
                                               observationStamp: perception.last?.timestamp, generation: generation, setAt: Self.uptime)
            message += "; keys wait for it and are refused if another app stays in front"
        } else {
            keyboardHold = nil
        }
        addFeedback(message)
    }

    /// Whether the browser's tab in front is one he opened in this task. The user's own page never makes room for his.
    private var tabIsOwn = false
    public func taskStarted() { tabIsOwn = false }

    /// Loads `url` in the front browser: in his own tab, or in a new one. False (nothing typed) unless the address bar took the focus.
    private func openInCurrentTab(_ url: URL) async throws -> Bool {
        let front = try await call("frontApp")
        guard let bundle = front["bundle"] as? String, KnownApps.browserBundleIDs.contains(bundle),
              let pid = JSON.int(front["pid"]).map({ Int32(truncatingIfNeeded: $0) }) else { return false }
        try await press([KeyCombo(modifiers: [.control], key: tabIsOwn || front["fresh"] as? Bool == true ? "l" : "t")])
        let deadline = ContinuousClock.now + .milliseconds(400)
        while true {
            let field = try await focusedField()
            if AddressBarCheck.accepts(role: field.role, inWebArea: field.inWebArea, pidMatches: field.pid == pid) { break }
            guard ContinuousClock.now < deadline else { return false }
            try await Task.sleep(for: .milliseconds(25))
        }
        try await press([KeyCombo(modifiers: [.control], key: "a")])
        try await typeText(url.absoluteString)
        // Delete drops the browser's inline completion, which would change the address.
        try await press([KeyCombo(key: "forwarddelete"), KeyCombo(key: "return")])
        tabIsOwn = true
        return true
    }

    // MARK: Drawings

    private func annotate(_ annotation: Annotation) async throws {
        guard let canvas = perception.last?.canvas else { return }
        var params: [String: Any] = ["kind": annotation.kind.rawValue]
        if let rect = annotation.rect {
            params["rect"] = JSON.array(canvas.toScreen(rect.standardized))
        } else if case .element(let id)? = annotation.target {
            let live = try await call("resolve", ["element": id])
            guard live["found"] as? Bool == true, let frame = JSON.rect(live["frame"]) else {
                throw Failure.failed("#\(id) is no longer on screen; look again")
            }
            params["rect"] = JSON.array(frame)
        } else if case .point(let point)? = annotation.target {
            let p = canvas.toScreen(point)
            params["rect"] = [Double(p.x) - 22, Double(p.y) - 22, 44, 44]
        }
        if !annotation.points.isEmpty {
            params["points"] = annotation.points.map { p -> [Double] in
                let q = canvas.toScreen(p)
                return [Double(q.x), Double(q.y)]
            }
        }
        if let label = annotation.label { params["label"] = label }
        if let color = annotation.color { params["color"] = color }
        host.notify("annotate", params)
    }

    // MARK: Questions

    private func ask(_ message: String, _ gen: Int) async throws {
        let approved = await delegate?.executorNeedsConfirmation(message) ?? false
        guard gen == generation, !Task.isCancelled else { throw CancellationError() }
        guard approved else { throw Failure.declined(message) }
    }

    private func requireExactApproval(_ prompt: String, _ gen: Int) async throws {
        if let last = lastExactApproval, last.prompt == prompt, Self.uptime - last.at < Self.approvalWindow { return }
        try await ask(prompt, gen)
        lastExactApproval = (prompt, Self.uptime)
    }

    private func checkPassword(_ field: Field, _ gen: Int) async throws {
        if field.security == .notSecure { return }
        if let confirm = precedingConfirm, PasswordCheck.confirmCovers(confirm) { return }
        if field.security == .secure, let token = field.token, let at = approvedPasswordFields[token],
           Self.uptime - at < Self.approvalWindow { return }
        try await ask(field.security == .secure ? "Type into a password field?" : "Type into a field that may be a password field?", gen)
        lastExactApproval = nil
        if field.security == .secure, let token = field.token { approvedPasswordFields[token] = Self.uptime }
    }

    /// Shortcuts that close, lock or sign out.
    static func guardedShortcut(_ combos: [KeyCombo], app: String) -> String? {
        for combo in combos {
            switch (combo.key, Set(combo.modifiers)) {
            case ("f4", [.option]): return "Close \(app) (Alt+F4)?"
            case ("l", [.command]): return "Lock the PC (Win+L)?"
            case ("escape", [.control, .shift]): return "Open Task Manager (Ctrl+Shift+Esc)?"
            case ("x", [.command]): return "Open the power user menu (Win+X)?"
            default: continue
            }
        }
        return nil
    }
}

extension HostExecutor: DirectHost {
    public func trash(_ path: String) async throws { try await call("trash", ["path": path]) }
    public func documentText(_ path: String) async throws -> String { try await call("documentText", ["path": path])["text"] as? String ?? "" }
    public func readCells(_ path: String, range: String) async throws -> String { try await call("readCells", ["path": path, "range": range])["text"] as? String ?? "" }
    public func writeCells(_ path: String, at: String, text: String, onlyCount: Bool) async throws -> (filled: Int, note: String) {
        let answer = try await call("writeCells", ["path": path, "at": at, "text": text, "onlyCount": onlyCount, "task": ownWork.task])
        return (JSON.int(answer["filled"]) ?? 0, answer["note"] as? String ?? "done")
    }
}
