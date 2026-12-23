import Foundation

/// When Chef says his answers aloud: always, only when he was spoken to, or never.
public enum Speaks: String, Sendable, CaseIterable { case always, spoken, never }

/// The live voice beside the ears and the voice of this computer: when its line opens, what it may hear, and which of two
/// readings of a wish counts. The ears here go on listening beside it. They know his name, the short orders and the approvals;
/// the live voice adds the better words for a wish, and speaks. The app says what is so and does what comes out of it.
@MainActor
public final class LiveTalk {
    /// What the app knows, asked for each time it is needed.
    public struct State {
        /// The microphone is on, and he listens to the user (not only for his name).
        public var isListening: () -> Bool = { false }
        /// Somebody is in the middle of saying something.
        public var isHearing: () -> Bool = { false }
        /// A question or a value of his is open: its answer is for the ears here.
        public var asksSomething: () -> Bool = { false }
        public var isBusy: () -> Bool = { false }
        /// It is still being found out what words are for.
        public var isWeighing: () -> Bool = { false }
        /// He may begin while the user still talks.
        public var startsEarly: () -> Bool = { false }
        public var isLocked: () -> Bool = { false }
        public var isArabic: () -> Bool = { true }
        /// When answers are said aloud, with whichever voice was chosen.
        public var speaks: () -> Speaks = { .spoken }
        /// The voice of this computer helps out when the live one can't speak. Otherwise the answer stays written: two voices are worse
        /// than one that is quiet for a while.
        public var localHelps: () -> Bool = { false }
        /// "The voice of this computer" is the user's own voice server now.
        public var usesServer: () -> Bool = { false }
        public init() {}
    }
    /// The voice of this computer, or the user's own voice server.
    public struct Here {
        public var say: (_ text: String, _ afterwards: Bool) -> Void
        public var saying: () -> String?
        public var stop: () -> Void
        /// Something is being said, or a sound for it is still being made.
        public var isBusy: () -> Bool
        public init(say: @escaping (String, Bool) -> Void, saying: @escaping () -> String?, stop: @escaping () -> Void, isBusy: (() -> Bool)? = nil) {
            (self.say, self.saying, self.stop, self.isBusy) = (say, saying, stop, isBusy ?? { saying() != nil })
        }
    }

    public var state = State()
    /// A wish, with the better words of the two.
    public var onWish: (String) -> Void = { _ in }
    /// Heard by the live voice only: whether it is a wish for him, and which, is for the conversation to say.
    /// What is one comes back with `isWish`.
    public var understand: (String) -> Void = { _ in }
    /// He was told to wait after the wish that he has only now.
    public var onWait: () -> Void = {}
    /// One line for the user: the live voice can't go on, and the voice of this computer does.
    public var onTrouble: (String) -> Void = { _ in }
    /// Why an answer is only written now, for a moment: the bar says it. nil when there is nothing to explain.
    public private(set) var silence: LiveSilence?
    /// The line, what it hears or the time used changed: the sign on the screen follows.
    public var onChange: () -> Void = {}
    public var log: (String) -> Void = { _ in }

    public let live: LiveVoice
    private let here: Here
    private let clock: () -> Int
    private var turns = LiveTurns()
    /// He was called by his name or with a click, not only told to wait; since when, and until when the live voice may hear without another word.
    private var invited = false
    private var calledAt = -100_000, hearsTo = -100_000, spokeAt = -100_000
    /// The words now being spoken began while the live voice heard them, too.
    private var inWords = false, heardLive = false, askedLive = false
    private var wasOpen = false, noticed = "", toldToday: Set<String> = []
    private var silentTo = 0, lastTrouble: LiveSilence?
    /// The last task was spoken, so the answer is, too.
    private var spokenTask = false
    /// What he said lately, with whichever voice: it comes back through the microphone.
    private var said: [(text: String, at: Int)] = []
    /// He stays awake a little after the line opened.
    public var onOpened: () -> Void = {}

    public init(live: LiveVoice, here: Here, clock: @escaping () -> Int = { Int(ProcessInfo.processInfo.systemUptime * 1000) }) {
        (self.live, self.here, self.clock) = (live, here, clock)
        live.isFed = true
        live.changed = { [weak self] in self?.changed() }
        live.asked = { [weak self] in self?.asked($0) }
        live.broke = { [weak self] kind, details in self?.broke(kind, details) }
        live.unsaid = { [weak self] in self?.unsaid($0, afterwards: false) }
        live.log = { [weak self] in self?.log($0) }
        live.isWorking = { [weak self] in self?.state.isBusy() ?? false }
        live.mustWait = { [weak self] in
            guard let self else { return false }
            return self.state.isListening() && self.state.isHearing() || self.here.isBusy()
        }
    }

    private var isChosen: Bool { live.isChosen }

    // MARK: The line

    /// The user called him by name or clicked the microphone: the only two things that open the line.
    public func called() {
        guard isChosen, !state.isLocked() else { return }
        (invited, calledAt) = (true, clock())
        hearsOn(20)
        live.open()
        // It was tried a moment ago: he sees why nobody answers aloud.
        if live.state != .off { endSilence() } else if !state.localHelps() { isSilent() }
    }

    /// He was woken by a "wait" or a question of his own: that opens no line to anywhere.
    public func calledByNobody() { invited = false }

    /// The line needs longer to open than he stays awake after his name alone: he waits for it, or it would open to nobody.
    public var isOpening: Bool { invited && live.state == .opening && clock() < calledAt + 18000 }

    /// He is done and quiet, and the user can go on without his name: the line is still open from when he was called.
    public func answerIsNext() {
        guard live.isOn, !live.onlySpeaks else { return }
        invited = true
        hearsOn(12)
    }

    private func hearsOn(_ seconds: Int) { hearsTo = max(hearsTo, clock() + seconds * 1000) }

    /// The user's voice leaves this computer only while he listens to them and they talk with him, never while a question is open,
    /// and not while he speaks himself: nothing takes his own voice out of the microphone here.
    private func mayHear() {
        let speaks = state.isHearing()
        let may = isChosen && invited && state.isListening() && !state.isLocked() && !state.asksSomething() && here.saying() == nil && !live.isSpeaking
            && (clock() < hearsTo || speaks && clock() < hearsTo + 15000)
        // Half a sentence is worse than none: it begins to hear before somebody speaks, not in the middle.
        live.listen(may && (live.hears || !speaks))
    }

    /// A few times a second.
    public func tick() {
        if !isChosen || live.state != .off && state.isLocked() { live.close() }
        mayHear()
        live.tick()
        if let silence, clock() >= silentTo || !isChosen && silence.why != .voiceServer { endSilence() }
        // What only the live voice heard waits until the question is answered.
        guard !state.asksSomething(), let due = turns.due(clock(), stillSpeaking: state.isHearing() || state.isWeighing(), early: state.startsEarly() && state.isHearing()) else { return }
        guard due.isOrphan else { return wish(due.text) }
        said.removeAll { clock() - $0.at > 60000 }
        if said.contains(where: { LiveWords.share(due.text, $0.text) >= 0.6 }) { log("his own words came back"); return }
        understand(due.text)
    }

    /// What only the live voice heard is a wish for him.
    public func isWish(_ text: String, thenWaits: Bool = false) { if thenWaits { heardHere(text, atOnce: true) } else { wish(text) } }

    private func changed() {
        if live.isOn, !wasOpen, invited, clock() < calledAt + 25000 { onOpened() } // a new line for an answer wakes nobody
        if live.isOn, !wasOpen { (lastTrouble, silence) = (nil, nil) }
        wasOpen = live.isOn
        if lastTrouble?.why == .planLimit { lastTrouble?.backAt = live.backAt }
        if silence?.why == .planLimit { silence?.backAt = live.backAt }
        onChange()
    }

    /// The sound of the ears here, 16,000 numbers a second.
    public func feed(_ sound: [Float]) { if live.hears { live.feed(sound) } }

    // MARK: What was said

    /// Words are coming in.
    public func words() { if !inWords { (inWords, heardLive) = (true, live.hears) } }
    /// They are complete.
    @discardableResult
    public func wordsOver() -> Bool {
        (askedLive, inWords, heardLive) = (inWords ? heardLive : live.hears, false, false)
        return askedLive
    }

    /// A wish as the ears here heard it. With the live voice listening too, its reading is waited for a moment.
    /// `heardLive`: the live voice was listening when it was said. `atOnce`: there is nothing to wait for.
    public func heardHere(_ text: String, heardLive: Bool? = nil, atOnce: Bool = false) {
        waitsAfter = false
        // What still waited for better words goes with it, or it would end the wait that comes after both.
        if atOnce, let before = turns.alone(clock()) { return wish("\(before) \(text)") }
        guard live.isOn, !state.asksSomething(), !atOnce else { return wish(text) }
        if let ready = turns.local(text, now: clock(), heardLive: heardLive ?? askedLive) { wish(ready) }
    }

    private func asked(_ text: String) {
        hearsOn(12)
        if let ready = turns.live(text, now: clock()) { wish(ready) }
    }

    /// It was no wish: what the live voice still says about it isn't either.
    public func wasNoWish(_ text: String, everything: Bool = false) {
        turns.drop(clock(), said: text, everything: everything)
        if everything { waitsAfter = false }
    }

    /// A clear order came while a wish still waits for its better words: he doesn't begin with it, or waits again once he has it.
    public func told(_ order: SpokenOrder, waits: Bool) {
        guard turns.waits else { return }
        switch order {
        case .stop, .no, .wait: if state.isBusy() { waitsAfter = waits } else { wasNoWish("", everything: true) }
        case .goOn, .yes: waitsAfter = false
        }
    }
    private var waitsAfter = false

    /// An order in the middle of his words. It is done here and now; the live voice would need seconds to hear it.
    public func order(_ text: String, over his: String) -> LiveOrder? { isChosen ? LiveWords.order(text, chefSays: his) : nil }

    /// A question opens. What still waits for better words was said before it, and is no answer to it.
    public func beforeQuestion() { if let text = turns.alone(clock()) { wish(text) } }
    /// It is open now: the user's voice stays here.
    public func questionIsOpen() { mayHear() }

    private func wish(_ text: String) {
        let waits = waitsAfter
        waitsAfter = false
        spokenTask = true
        onWish(text)
        if waits { onWait() }
    }

    /// A task that wasn't spoken is answered in writing.
    public func wrote() { spokenTask = false }

    // MARK: What he says

    /// What he says aloud now, or said just before, with whichever voice.
    public var saying: String? {
        if live.isSpeaking { spokeAt = clock() }
        if let words = here.saying() { return words }
        return clock() - spokeAt < 1000 && !live.words.isEmpty ? live.words : nil
    }

    public func speak(_ text: String, afterwards: Bool) {
        let text = LiveWords.aloud(text, arabic: state.isArabic())
        guard !text.isEmpty, state.speaks() == .always || state.speaks() == .spoken && spokenTask else { return }
        remember(text)
        // The line may have been closed meanwhile (a long task), or he was asked in writing: it opens again for the answer. The user's
        // voice still goes nowhere before he is called.
        if isChosen, !state.isLocked() {
            if live.state == .off { invited = false } // the call of before is over with its line
            live.open(toSpeak: true)
        }
        guard isChosen else { return sayHere(text, afterwards: afterwards) }
        if live.say(text) { endSilence() } else { unsaid(text, afterwards: afterwards) }
    }

    /// The live voice was chosen and can't say this. The words are on the screen already; another voice comes in only when the user
    /// wants that.
    private func unsaid(_ text: String, afterwards: Bool) {
        if state.localHelps() { return sayHere(text, afterwards: afterwards) }
        log("only written")
        isSilent()
        mayHear()
    }

    /// The user's own voice server can't speak. No other voice does it instead.
    public func serverFailed(_ why: String) {
        log("voice server: \(why)")
        isSilent(LiveSilence(why: .voiceServer))
    }

    /// A sound of it begins: the live voice doesn't hear it.
    public func serverSounds() { mayHear() }

    /// Somebody is in the middle of saying something to him.
    public var isSpokenTo: Bool { state.isListening() && state.isHearing() }

    private func isSilent(_ why: LiveSilence? = nil) {
        (silence, silentTo) = (why ?? lastTrouble ?? LiveSilence(), clock() + 20000)
        onChange()
    }

    private func endSilence() {
        guard silence != nil else { return }
        silence = nil
        onChange()
    }

    /// Quiet at once, with both voices.
    public func stop() {
        here.stop()
        live.quiet()
    }

    private func sayHere(_ text: String, afterwards: Bool) {
        remember(text)
        endSilence()
        here.say(text, afterwards)
        mayHear()
    }

    private func remember(_ text: String) {
        said.append((text, clock()))
        if said.count > 20 { said.removeFirst() }
    }

    /// One line, and on with the voice of this computer. What was already heard isn't lost.
    private func broke(_ kind: LiveTrouble, _ details: String) {
        lastTrouble = LiveSilence(why: kind, backAt: kind == .planLimit ? live.backAt : nil)
        beforeQuestion()
        guard state.localHelps() else { return isSilent() }
        let line = LiveTexts.why(kind, arabic: state.isArabic(), now: true, withServer: state.usesServer())
        if case .dayLimit = kind {
            let today = Date().formatted(.iso8601.year().month().day())
            if noticed == today { return }
            noticed = today
        }
        // He only wanted to answer: once a day is enough.
        if live.onlySpeaks, !toldToday.insert("\(Date().formatted(.iso8601.year().month().day())) \(kind)").inserted { return }
        onTrouble(line)
        sayHere(line, afterwards: false)
    }
}
