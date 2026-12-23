import Foundation

public enum LiveState: Sendable { case off, opening, on }

/// The sound of a live conversation. Tests put a pretend one here. Everything is called and answered on the main actor.
@MainActor
public protocol LiveSound: AnyObject {
    /// The line is there.
    var connected: (() -> Void)? { get set }
    var lost: ((_ why: String) -> Void)? { get set }
    /// Chef's answer can be heard in the room, or it is quiet again.
    var speaks: ((Bool) -> Void)? { get set }
    /// What the microphone hears without Chef's own voice in it, 16,000 numbers a second. Only when it opened the microphone itself.
    var heard: (([Float]) -> Void)? { get set }
    /// Gets ready and returns the offer for the other side. `isFed`: the sound is handed in with `feed`. Throws a `LiveProblem`:
    /// `.microphone` when only the microphone is missing.
    func open(isFed: Bool) async throws -> String
    func answer(_ sdp: String)
    /// Whether the user's voice leaves this computer.
    func mic(_ on: Bool)
    /// Whether the answer is let into the room.
    func gate(_ on: Bool)
    func feed(_ sound: [Float])
    /// Hangs up. It may be opened again.
    func shut()
    /// It isn't needed any more.
    func stop()
}

/// What the user chose, asked for each time it is needed.
public struct LiveSettings {
    public var isChosen: () -> Bool
    /// Empty: the one that ChatGPT has.
    public var voiceName: () -> String
    /// At most so many a day; 0 for no limit.
    public var minutes: () -> Int
    /// After the plan's limit it goes on with the credits the user bought from ChatGPT, if there are any.
    public var usesCredits: () -> Bool

    public init(isChosen: @escaping () -> Bool, voiceName: @escaping () -> String, minutes: @escaping () -> Int, usesCredits: @escaping () -> Bool = { false }) {
        (self.isChosen, self.voiceName, self.minutes, self.usesCredits) = (isChosen, voiceName, minutes, usesCredits)
    }
}

/// Something that comes later, once.
@MainActor
private final class LiveReply<T: Sendable> {
    private var result: Result<T, Error>?
    private var waiting: CheckedContinuation<T, Error>?

    func end(_ with: Result<T, Error>) {
        guard result == nil else { return }
        result = with
        waiting?.resume(with: with)
        waiting = nil
    }

    func value(seconds: Double) async throws -> T {
        let limit = Task {
            try await Task.sleep(for: .seconds(seconds))
            end(.failure(LiveProblem(.network, "it took too long")))
        }
        defer { limit.cancel() }
        return try await withCheckedThrowingContinuation { if let result { $0.resume(with: result) } else { waiting = $0 } }
    }
}

/// The live voice of ChatGPT (experimental): it hears what the user wants, hands it to Chef, and says aloud what Chef gives it
/// to say. It runs through the user's own Codex and ChatGPT plan. It decides nothing: orders, approvals and what is true stay
/// with Chef on this computer, and a sentence that isn't Chef's isn't let into the room.
@MainActor
public final class LiveVoice {
    /// So long the next text waits for what the live voice still reads to itself, before the voice of this computer takes it.
    static let holds = 6000
    /// The rest of a sentence that it began itself waits longer.
    static let holdsAgain = 10000
    static let silence = 20000, whileWorking = 120000, kept = 300000, listening = 45000, opensFor = 25000
    /// Letters in one go. What it was given can't be taken back: it reads that to its end, also when nobody hears it any more.
    private static let most = 240

    public private(set) var state = LiveState.off
    /// Something about it changed: the sign on the screen has to follow.
    public var changed: (() -> Void)?
    /// The user's wish, as the live voice understood it.
    public var asked: ((String) -> Void)?
    /// It can't go on; Chef goes on with the voice of this computer.
    public var broke: ((LiveTrouble, _ details: String) -> Void)?
    /// When the plan's limit is over, as far as ChatGPT says so.
    public private(set) var backAt: Date?
    /// What it didn't say, or said wrongly: somebody else has to.
    public var unsaid: ((String) -> Void)?
    /// The microphone without Chef's own voice, for the ears on this computer.
    public var heard: (([Float]) -> Void)?
    public var log: ((String) -> Void)?
    /// Only for a check from a terminal: the diary never has words in it.
    public var tellsWords = false
    /// Chef works on something: the line stays open longer.
    public var isWorking: () -> Bool = { false }
    /// Somebody is speaking: he doesn't talk over them.
    public var mustWait: () -> Bool = { false }
    /// The sound is handed in instead of taken from the microphone.
    public var isFed = false

    private let settings: LiveSettings
    public let use: LiveUse
    private let connect: () async throws -> any LiveCodex
    private let makeSound: () -> any LiveSound
    private let now: () -> Int

    private var codex: (any LiveCodex)?
    private var sound: (any LiveSound)?
    private var thread = "", folder: URL?
    /// It was opened for an answer, not because the user called: nobody is to be heard through it.
    public private(set) var onlySpeaks = false
    /// When something was given up of which the sound may still come. Nothing new is let into the room before that is over.
    private var leftAt: Int?
    private var session = 0
    private var micWanted = false, micOpen = false, gateOpen = false, sounds = false, owes = false, isDisposed = false
    private var repairing: Task<Void, Never>?
    private var lastUse = 0, lastWords = 0, counted = 0, closedAt = 0, blockedTo = 0, began = 0
    /// When it last said a word, since when it still reads something that nobody wants any more, and since when the next text waits for that.
    private var lastSaid = 0, owesFrom = 0, heldFrom: Int?
    private var answer: LiveReply<String>?
    private var connected: LiveReply<Void>?

    private final class Sentence {
        let text: String, tries: Int
        var check: SpokenCheck
        var sent: Int, last = 0
        /// Something of its own came first: these words begin after it.
        var isLater = false
        var wasHeard = false, isOver = false
        /// Codex said that it is over, but words are missing. It says so about the sentence before, too, when this one has begun already:
        /// only silence tells which of them it meant.
        var pausedAt: Int?
        var strays = 0
        init(_ text: String, tries: Int, sent: Int) { (self.text, self.tries, self.sent, check) = (text, tries, sent, SpokenCheck(text)) }
    }
    private var waiting: [(text: String, tries: Int)] = []
    private var saying: Sentence?

    /// `clock`: milliseconds that go on while the computer sleeps.
    public init(settings: LiveSettings, use: LiveUse, connect: @escaping () async throws -> any LiveCodex = { try await CodexLink.open() }, makeSound: @escaping () -> any LiveSound, clock: (() -> Int)? = nil) {
        (self.settings, self.use, self.connect, self.makeSound) = (settings, use, connect, makeSound)
        let start = ContinuousClock.now
        now = clock ?? { HTTPModelSession.milliseconds(start.duration(to: .now)) }
    }

    public var isChosen: Bool { settings.isChosen() }
    public var isOn: Bool { state == .on }
    /// The user's voice leaves this computer right now.
    public var hears: Bool { isOn && micOpen }
    /// What he says now, or said a moment ago.
    public private(set) var words = ""
    public var isSpeaking: Bool { gateOpen }
    public var isBusy: Bool { saying != nil || !waiting.isEmpty }
    /// The sound comes from the ears here, with Chef's own voice still in it.
    public private(set) var hearsHim = false

    // MARK: Opening and closing

    static let features = ["shell_tool", "unified_exec", "apps", "plugins", "hooks", "multi_agent", "multi_agent_v2", "js_repl", "browser_use", "computer_use", "image_generation", "memories", "code_mode", "in_app_browser", "goals", "tool_search", "web_search"]

    static let role = """
        You are only the voice and the ears of Chef, an assistant that works on this computer. Speak Egyptian Arabic, or the user's language when it is another one.
        Chef does all the thinking and all the work. Everything the user says is for Chef: hand it over at once, complete and in the user's own words, also when it is a single word.
        Never answer by yourself, never add words, and never say that something was started, stopped, sent, done or will be done. Stay silent until a developer message gives you something to read.
        """
    static let rule = "Every user turn is a message to Chef, with no exception: delegate it exactly as it was heard. You don't introduce yourself and you don't ask what was meant. When a developer message begins with “Read aloud:”, say the text after it once, word for word, and nothing else."

    static func threadParams(folder: String, servers: [String]) -> [String: Any] {
        ["cwd": folder, "ephemeral": true, "sandbox": "read-only", "approvalPolicy": "never", "dynamicTools": [Any](), "baseInstructions": "Reply with one word: ok.",
         "serviceTier": "default", // the faster one uses the plan up sooner
         "config": ["notify": [Any](), "skills": ["include_instructions": false], "web_search": "disabled",
                    "mcp_servers": Dictionary(uniqueKeysWithValues: servers.map { ($0, ["enabled": false]) }),
                    "features": Dictionary(uniqueKeysWithValues: features.map { ($0, false) }), "model_reasoning_effort": "low", "include_environment_context": false] as [String: Any]]
    }

    static func callParams(thread: String, offer: String) -> [String: Any] {
        ["threadId": thread, "outputModality": "audio", "version": "v3", "transport": ["type": "webrtc", "sdp": offer],
         "includeStartupContext": false, "delegationAckFiller": false, "clientManagedHandoffs": true, "prompt": role,
         "initialItems": [["role": "developer", "text": rule]]]
    }

    /// Opens the line when it is the chosen voice and nothing speaks against it. Until it is open, and whenever it can't be, the
    /// voice of this computer does everything.
    /// `toSpeak`: only for an answer. The line gets no microphone of its own then.
    public func open(toSpeak: Bool = false) {
        if !toSpeak, state != .off { onlySpeaks = false } // he is called now
        guard isChosen, state == .off, !isDisposed else { return }
        onlySpeaks = toSpeak
        if use.isOver(settings.minutes()) { return tell(.dayLimit) }
        guard now() >= blockedTo else { return }
        session += 1
        let mine = session
        state = .opening
        began = now()
        changed?()
        Task {
            var before: String?
            do { try await begin(mine, lent: &before) }
            catch is CancellationError {} // hung up while it opened
            catch let problem as LiveProblem {
                if mine == session { fail(problem.kind, problem.details, backAt: problem.backAt) }
            }
            // Whatever else it is: he must never wait for a line that doesn't open.
            catch { if mine == session { fail(.changed, "\(error)") } }
            guard let before, !isDisposed else { return }
            if let codex { await giveBack(codex, before) } else { repair() }
        }
    }

    /// `lent`: the voice that ChatGPT has to get back, however this ends.
    private func begin(_ mine: Int, lent: inout String?) async throws {
        guard mine == session else { return }
        let sound = self.sound ?? wired(makeSound())
        self.sound = sound
        let offering = Task { try await self.offer(sound, mine) }
        if codex == nil {
            let made = try await connect()
            guard mine == session, !isDisposed else { return made.stop() }
            codex = made
            made.heard = { [weak self, weak made] method, params in
                guard let self, let made, self.codex === made else { return }
                do { try self.hear(method, params) } catch { self.fail(.changed, "\(method): \(error)") } // it speaks in another way now
            }
            made.ended = { [weak self, weak made] in
                guard let self, let made, self.codex === made else { return }
                self.codex = nil
                if self.state != .off { self.fail(.changed, "Codex ended") }
            }
        }
        guard let link = codex else { return }
        let limits = Task { [credits = settings.usesCredits()] in try await Self.checkLimits(link, credits: credits) }
        let config = try await link.ask("config/read", ["includeLayers": false])["config"] as? [String: Any]
        guard mine == session else { return }
        let servers = (config?["mcp_servers"] as? [String: Any] ?? [:]).keys.sorted()
        let started = try await link.ask("thread/start", Self.threadParams(folder: try ownFolder().path, servers: servers))
        guard mine == session else { return }
        guard let id = (started["thread"] as? [String: Any])?["id"] as? String else { throw LiveProblem(.changed, "no thread") }
        thread = id
        try await limits.value
        await repairing?.value
        if !settings.voiceName().isEmpty || use.voiceBefore != nil { lent = await lend(link, settings.voiceName()) }
        let ours = try await offering.value
        guard mine == session else { return }
        let answer = LiveReply<String>(), connected = LiveReply<Void>()
        (self.answer, self.connected) = (answer, connected)
        _ = try await link.ask("thread/realtime/start", Self.callParams(thread: thread, offer: ours))
        sound.answer(try await answer.value(seconds: 20))
        try await connected.value(seconds: 20)
        guard mine == session else { return }
        state = .on
        (micOpen, gateOpen, sounds, owes) = (false, false, false, false)
        lastUse = now()
        (lastWords, counted, limitsAt, overNow) = (lastUse, lastUse, lastUse, nil)
        log?("open")
        mic()
        changed?()
        next()
    }

    private func ownFolder() throws -> URL {
        if let folder { return folder }
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("chef-live-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        folder = made
        return made
    }

    /// The microphone of the web engine takes Chef's own voice out; when it can't be opened, the sound comes from the ears here.
    private func offer(_ from: any LiveSound, _ mine: Int) async throws -> String {
        hearsHim = isFed || onlySpeaks
        if !hearsHim {
            do { return try await from.open(isFed: false) } catch let problem as LiveProblem where problem.kind == .microphone && mine == session { log?("microphone: " + problem.details) }
        }
        hearsHim = true
        return try await from.open(isFed: true)
    }

    private static func checkLimits(_ link: any LiveCodex, credits: Bool) async throws {
        var over: LiveLimits?
        do { over = try await overLimit(link, credits: credits) } catch {
            if credits { return } // then the call itself will say so
            // Not known: with nobody's word for it the credits aren't touched.
            over = try await overLimit(link, credits: credits)
        }
        if let over { throw LiveProblem(.planLimit, over.backAt.map { "back at \($0.formatted(.iso8601))" } ?? "", backAt: over.backAt) }
    }

    /// The plan's limits when they are used up, and nil as long as the voice may be used.
    private static func overLimit(_ link: any LiveCodex, credits: Bool) async throws -> LiveLimits? {
        let known = try await link.ask("account/rateLimits/read", [:])
        guard known["ordinaryUsageAllowed"] as? Bool == false else { return nil }
        let limits = LiveLimits(known)
        return credits && limits.hasCredits ? nil : limits
    }

    /// The limit can be reached while the line is open. He finishes what he is saying, and then it closes.
    private func watchLimits() -> Bool {
        if let over = overNow, !isBusy {
            fail(.planLimit, "while it was open", backAt: over.backAt)
            return true
        }
        guard now() - limitsAt > 60000, let codex else { return false }
        limitsAt = now()
        let mine = session, credits = settings.usesCredits()
        Task {
            do {
                let over = try await Self.overLimit(codex, credits: credits)
                if mine == self.session { self.overNow = over }
            } catch {} // it is asked again in a minute
        }
        return false
    }
    private var overNow: LiveLimits?
    private var limitsAt = 0

    /// The voice to give back, and the one that was lent for it.
    private var lentVoice: (old: String, lent: String)? {
        guard let parts = use.voiceBefore?.components(separatedBy: "\n"), parts.count == 2 else { return nil }
        return (parts[0], parts[1])
    }

    /// The voice belongs to the user's ChatGPT, not to one call. Another one is lent for the moment in which the call begins,
    /// and ChatGPT gets its own back. Returns the one it had when it has to be given back.
    private func lend(_ link: any LiveCodex, _ wanted: String) async -> String? {
        do {
            let known = try await link.ask("account/voiceSettings/read", [:], seconds: 6) // not worth a longer wait: then it speaks with the one it has
            var has = known["selected"] as? String ?? ""
            // Chef ended in just that moment last time.
            if use.voiceBefore != nil {
                if let (old, lent) = lentVoice, has == lent {
                    _ = try await link.ask("account/voiceSettings/write", ["voice": old])
                    has = old
                }
                use.voiceBefore = nil
            }
            // `shutdown` gives back what is lent by then, and nothing after that.
            guard !isDisposed, !wanted.isEmpty, wanted != has, !has.isEmpty, (known["voices"] as? [[String: Any]] ?? []).contains(where: { $0["voice"] as? String == wanted }) else { return nil }
            use.voiceBefore = has + "\n" + wanted
            _ = try await link.ask("account/voiceSettings/write", ["voice": wanted])
            return has
        } catch {
            log?("voice: \(error)")
            return lentVoice?.old // it speaks with the one it has
        }
    }

    private func giveBack(_ link: any LiveCodex, _ old: String) async {
        do {
            _ = try await link.ask("account/voiceSettings/write", ["voice": old])
            use.voiceBefore = nil
        } catch { log?("voice: \(error)") } // the next call begins with this
    }

    /// Chef ended, or lost Codex, while another voice was lent: ChatGPT gets its own back, whether or not the live voice is still chosen.
    public func repair() {
        guard use.voiceBefore != nil, repairing == nil, !isDisposed, state == .off else { return }
        repairing = Task {
            defer { repairing = nil }
            if let codex { _ = await lend(codex, ""); return }
            do {
                let own = try await connect()
                _ = await lend(own, "")
                own.stop()
            } catch { log?("voice: \(error)") }
        }
    }

    private func wired(_ made: any LiveSound) -> any LiveSound {
        made.connected = { [weak self] in self?.connected?.end(.success(())) }
        made.lost = { [weak self] why in if let self, self.state != .off { self.fail(.network, why) } }
        made.speaks = { [weak self] on in
            guard let self else { return }
            self.sounds = on
            if !on, let mine = self.saying, mine.isOver || mine.wasHeard && mine.check.isWhole { self.finished() }
        }
        made.heard = { [weak self] piece in if let self, self.state != .off { self.heard?(piece) } }
        return made
    }

    /// Hangs up. What it had still to say goes to the voice of this computer.
    public func close() { end(nil, "") }

    private func fail(_ kind: LiveTrouble, _ details: String, backAt: Date? = nil) {
        self.backAt = backAt
        if kind == .planLimit, backAt == nil, let codex {
            // It was told in the middle of a call: until when, is asked for afterwards.
            Task {
                guard let over = try? await Self.overLimit(codex, credits: false) else { return }
                self.backAt = over.backAt
                self.changed?()
            }
        }
        log?("\(kind): \(details)")
        if kind != .dayLimit { blockedTo = now() + (kind == .network || kind == .sound ? 30000 : 120000) }
        end(kind, details)
    }

    private func end(_ why: LiveTrouble?, _ details: String) {
        guard state != .off else { return }
        var left: [String] = []
        if let open = saying, !open.isOver { left.append(open.wasHeard ? open.check.rest : open.text) }
        left += waiting.map(\.text)
        hangUp()
        isRenewed = false
        log?("closed")
        changed?()
        if let why { broke?(why, details) }
        let rest = left.filter { !$0.isEmpty }.joined(separator: " ")
        if !rest.isEmpty { unsaid?(rest) }
    }

    private func hangUp() {
        count()
        session += 1
        answer?.end(.failure(CancellationError()))
        connected?.end(.failure(CancellationError()))
        saying = nil
        waiting.removeAll()
        sound?.gate(false)
        sound?.mic(false)
        sound?.shut()
        if let codex, !thread.isEmpty { Task { [thread] in _ = try? await codex.ask("thread/realtime/stop", ["threadId": thread], seconds: 5) } }
        (state, thread, closedAt) = (.off, "", now())
        (micOpen, gateOpen, sounds, owes) = (false, false, false, false)
        (heldFrom, leftAt) = (nil, nil)
    }

    private func tell(_ kind: LiveTrouble) {
        guard now() >= blockedTo else { return }
        blockedTo = now() + 600_000
        broke?(kind, "")
    }

    /// The user changed something in the settings: what went wrong before may be right now.
    public func tryAgain() { (blockedTo, limitsAt, overNow) = (0, 0, nil) }

    /// It is counted every few seconds: a longer step is a computer that slept.
    private var uncounted: Double { Double(min(now() - counted, 15000)) / 1000 }

    private func count() {
        guard isOn else { return }
        use.add(uncounted)
        counted = now()
    }

    /// A few times a second.
    public func tick() {
        if state == .off {
            if codex != nil || sound != nil, now() - closedAt > Self.kept { release() }
            return
        }
        guard isOn else {
            if now() - began > Self.opensFor { fail(.network, "it didn't open") }
            return
        }
        if now() - counted > 5000 { count(); changed?() }
        let limit = settings.minutes()
        if limit > 0, use.seconds + uncounted >= Double(limit * 60) { return fail(.dayLimit, "") }
        if watchLimits() { return }
        if let mine = saying {
            let quiet = now() - max(mine.sent, mine.last)
            if let paused = mine.pausedAt, !mine.isOver, now() - paused > 1200 {
                over(mine)
                if saying === mine, !sounds { finished() }
            }
            else if mine.isOver { if !sounds && quiet > 900 || quiet > 5000 { finished() } }
            else if mine.wasHeard, !sounds, quiet > 1200, mine.check.isWhole { finished() }
            else if !mine.wasHeard && now() - mine.sent > 7000 || mine.wasHeard && !sounds && quiet > 6000 { giveUp(mine) }
        } else { next() }
        // An open microphone alone keeps the line only for a while: the user's voice doesn't leave this computer for nothing.
        if isBusy || micOpen && now() - lastWords < Self.listening { lastUse = now() }
        else if now() - lastUse > (isWorking() ? Self.whileWorking : Self.silence) { close() }
    }

    private func release() {
        codex?.stop()
        sound?.stop()
        (codex, sound) = (nil, nil)
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }

    /// The app ends. It should wait for this, which takes two seconds at most: the user's own ChatGPT voice goes back first.
    public func shutdown() async {
        guard !isDisposed else { return }
        (changed, broke, unsaid) = (nil, nil, nil)
        close()
        isDisposed = true
        if let codex, let old = lentVoice?.old {
            // Without an answer the next start begins with this.
            if (try? await codex.ask("account/voiceSettings/write", ["voice": old], seconds: 2)) != nil { use.voiceBefore = nil }
        } else { await Task.yield() } // the goodbye to Codex goes out
        release()
    }

    // MARK: Hearing

    /// Whether the user's voice may leave this computer now: while Chef listens to them, and never while a question is open.
    public func listen(_ on: Bool) {
        guard micWanted != on else { return }
        micWanted = on
        mic()
    }

    private func mic() {
        guard isOn, micOpen != micWanted else { return }
        micOpen = micWanted
        lastUse = now()
        lastWords = lastUse
        sound?.mic(micOpen)
        changed?()
    }

    /// The sound of the ears here.
    public func feed(_ piece: [Float]) { sound?.feed(piece) }

    private struct NoText: Error { let field: String }

    /// Nil when it isn't there. Something else than a text in its place is another way of speaking: nothing is guessed then.
    private static func text(_ fields: [String: Any], _ name: String) throws -> String? {
        guard let value = fields[name], !(value is NSNull) else { return nil }
        guard let text = value as? String else { throw NoText(field: name) }
        return text
    }

    private func hear(_ method: String, _ p: [String: Any]) throws {
        guard state != .off, try Self.text(p, "threadId") == thread else { return }
        func isHis() throws -> Bool { try Self.text(p, "role") == "assistant" }
        switch method {
        case "thread/realtime/sdp": answer?.end(.success(try Self.text(p, "sdp") ?? ""))
        case "thread/realtime/error":
            let message = try Self.text(p, "message") ?? ""
            fail(.meaning(message), message)
        case "thread/realtime/closed": fail(.network, try Self.text(p, "reason") ?? "closed")
        // Codex starts work of its own on everything that is handed over. Chef does the work.
        case "turn/started":
            guard let turn = p["turn"] as? [String: Any], let id = try Self.text(turn, "id"), let codex else { return }
            Task { [thread] in _ = try? await codex.ask("turn/interrupt", ["threadId": thread, "turnId": id], seconds: 10) }
        case "thread/realtime/itemAdded":
            guard let item = p["item"] as? [String: Any], try Self.text(item, "type") == "handoff_request" else { return }
            lastUse = now()
            lastWords = lastUse
            let wish = try Self.text(item, "input_transcript") ?? ""
            if isOn { asked?(wish) }
        case "thread/realtime/transcript/delta":
            if try isHis() { return said(try Self.text(p, "delta") ?? "") }
            lastUse = now()
            lastWords = lastUse
        case "thread/realtime/transcript/done": if try isHis() { saidAll() }
        default: break
        }
    }

    // MARK: Speaking

    /// Says it aloud. False when it can't: then the voice of this computer does.
    public func say(_ text: String) -> Bool {
        guard isChosen, state != .off, !isDisposed else { return false }
        waiting += LiveWords.parts(text, most: Self.most).map { ($0, 0) }
        next()
        return true
    }

    /// Quiet at once, here on this computer: the live voice itself needs seconds to stop.
    public func quiet() {
        waiting.removeAll()
        isRenewed = false
        leave()
        gate(false)
    }

    private func gate(_ on: Bool) {
        guard gateOpen != on else { return }
        gateOpen = on
        sound?.gate(on)
        changed?()
    }

    private func next() {
        guard isOn, saying == nil, let first = waiting.first, let codex, !mustWait() else { return }
        // It still reads what was given up. One more text behind that would only come later still.
        if owes, now() - (lastSaid > owesFrom ? lastSaid : owesFrom + 6000) > 1500 { owes = false }
        let stillSounds = leftAt.map { sounds && now() - max($0, lastSaid) < 4000 } ?? false
        if owes || stillSounds {
            let since = heldFrom ?? now()
            heldFrom = since
            if now() - since > (first.tries > 0 ? Self.holdsAgain : Self.holds) { heldFrom = nil; handOver("") }
            return
        }
        (heldFrom, leftAt) = (nil, nil)
        waiting.removeFirst()
        let mine = Sentence(first.text, tries: first.tries, sent: now())
        saying = mine
        Task { [thread] in
            do { _ = try await codex.ask("thread/realtime/appendText", ["threadId": thread, "role": "developer", "text": "Read aloud: " + mine.text], seconds: 8) } catch {
                guard saying === mine, self.thread == thread else { return }
                let problem = error as? LiveProblem
                fail(problem?.kind ?? .changed, problem?.details ?? "\(error)")
            }
        }
    }

    /// Nobody waits any more for what it was given last; it reads on for itself.
    private func leave() {
        if saying != nil { leftAt = now() }
        if let left = saying, !left.isOver, !left.check.isWhole { (owes, owesFrom) = (true, now()) }
        saying = nil
    }

    /// The rest goes to the voice of this computer, with everything that was to follow: never two voices at once.
    private func handOver(_ rest: String) {
        leave()
        gate(false)
        let all = ([rest] + waiting.map(\.text)).filter { !$0.isEmpty }.joined(separator: " ")
        waiting.removeAll()
        guard !all.isEmpty else { return }
        guard !isRenewed, isOn else {
            isRenewed = false
            unsaid?(all)
            return
        }
        // Another voice sounds like another person: this one gets a new line first, where nothing of before is still being read.
        log?("once more on a new line")
        hangUp()
        isRenewed = true
        waiting = LiveWords.parts(all, most: Self.most).map { ($0, 0) }
        open(toSpeak: onlySpeaks)
        guard state == .off else { return }
        waiting.removeAll()
        isRenewed = false
        changed?()
        unsaid?(all)
    }
    /// It is a new line already, because the one before said something else than it was given.
    private var isRenewed = false

    /// It went wrong in the middle. The same voice says it once more: another one in the middle of a sentence sounds like another person.
    private func again(_ mine: Sentence) {
        let rest = mine.check.rest
        if mine.tries > 0 { return handOver(rest) }
        leave()
        gate(false)
        if !rest.isEmpty { waiting.insert((rest, 1), at: 0) }
        next()
    }

    private func said(_ more: String) {
        let pause = now() - lastSaid
        lastSaid = now()
        guard let mine = saying else { return }
        if mine.isOver {
            // His sentence is over, and it goes on by itself: nothing of that is for the room.
            if more.unicodeScalars.contains(where: LiveWords.isLetterOrDigit) { log?("went on by itself"); finished() }
            return
        }
        if mine.isLater, pause > 700 { mine.isLater = false }
        if mine.isLater { return }
        (mine.last, mine.pausedAt) = (now(), nil)
        var verdict = mine.check.hear(more)
        // The name before what somebody says ("Basil: …") is often left out: then the rest is the text.
        if verdict == .other, !mine.wasHeard {
            let plain = LiveWords.withoutLabel(mine.text)
            var check = SpokenCheck(plain)
            if !plain.isEmpty, plain != mine.text, check.hear(mine.check.said) != .other { (mine.check, verdict) = (check, check.now) }
        }
        switch verdict {
        case .same where !mine.wasHeard:
            mine.wasHeard = true
            words = mine.text
            gate(true)
        case .other:
            gate(false)
            log?("not Chef's words" + (tellsWords ? ": \(mine.check.said) | for: \(mine.text)" : ""))
            mine.strays += 1
            if mine.wasHeard { return again(mine) }
            if mine.strays > 1 { return handOver(mine.text) }
            // Something of its own came first; what it was given may follow.
            (mine.isLater, mine.check) = (true, SpokenCheck(mine.text))
        default: break
        }
    }

    private func saidAll() {
        owes = false
        guard let mine = saying else { return next() }
        if mine.isOver { return }
        if mine.isLater { (mine.isLater, mine.sent) = (false, now()); return }
        if !mine.wasHeard, mine.check.now == .unknown { return }
        if mine.wasHeard, mine.check.share < 0.97, !mine.check.isWhole, mine.check.mayGoOn { mine.pausedAt = now(); return }
        over(mine)
    }

    private func over(_ mine: Sentence) {
        let isWrong = mine.wasHeard && mine.check.end() == .other
        (mine.isOver, mine.last) = (true, now()) // also a wrong one: nothing more comes of it, and the next one needn't wait
        if isWrong { log?("not Chef's words at the end"); again(mine) }
    }

    /// The words are over and it is quiet.
    private func finished() {
        guard let mine = saying else { return }
        let isWhole = mine.check.isWhole, rest = mine.check.rest
        saying = nil
        gate(false)
        // Somebody spoke in between, and it stopped too early.
        if !isWhole, mine.check.share < 0.8, !rest.isEmpty {
            if mine.tries == 0 { waiting.insert((rest, 1), at: 0) } else { return handOver(rest) }
        } else { isRenewed = false }
        next()
    }

    private func giveUp(_ mine: Sentence) {
        log?("said nothing")
        guard mine.wasHeard else {
            handOver(mine.text)
            owes = false // it said nothing of it, so there is nothing to wait for either: the next one is for the live voice again
            return
        }
        mine.isOver = true // it stopped by itself: nothing of it is still to come
        again(mine)
    }
}
