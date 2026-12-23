import AppKit
import ChefCore

/// What the microphone does: off, waiting for his name, or listening to the user.
enum Hearing { case off, waiting, listening }

/// The open conversation on the Mac: hands what was heard to `OpenTalk` and does what it says. The speech recognizer runs on
/// this Mac; words that aren't for Chef are dropped here.
@MainActor
final class Conversation {
    let talk = OpenTalk()
    /// Decides what words are for, unless the user turned that off.
    let understanding = Understanding()

    var onAsk: (String) -> Void = { _ in }
    var onStop: () -> Void = {}
    /// Stand still and listen; go on again.
    var onHold: () -> Void = {}
    var onRelease: () -> Void = {}
    var onAnswer: (Bool) -> Void = { _ in }
    var onWrongWord: (_ clickOnly: Bool, _ heard: String) -> Void = { _, _ in }
    /// Something was said that is no answer to his open question.
    var onUnclear: () -> Void = {}
    /// What is likely to be said next.
    var onExpect: (_ words: [String], _ answer: Bool) -> Void = { _, _ in }
    var onHearing: (Hearing) -> Void = { _ in }
    var onLiveWords: (String?) -> Void = { _ in }
    var isBusy: () -> Bool = { false }
    /// Several agents work: while one asks something, the others can still be told to wait.
    var isTeam: () -> Bool = { false }
    var planIsArabic: () -> Bool = { false }
    /// He was called: by name or a click, or only told to wait.
    var onCalled: (_ byUser: Bool) -> Void = { _ in }
    /// These words were no wish.
    var onNoWish: (_ text: String, _ isStop: Bool) -> Void = { _, _ in }
    /// A clear order: "stop", "wait", "go on". `waits`: he waits now.
    var onTold: (_ order: SpokenOrder, _ waits: Bool) -> Void = { _, _ in }
    /// An order in the middle of his own words, for a voice that has to be told at once.
    var orderOver: (_ text: String, _ his: String) -> LiveOrder? = { _, _ in nil }
    /// A question is about to open, and is open.
    var onQuestion: (_ isOpen: Bool) -> Void = { _ in }
    /// He is done and quiet: what comes next needs no name.
    var onQuiet: () -> Void = {}
    /// He has something to say that isn't aloud yet.
    var saysMore: () -> Bool = { false }
    /// Something that he was called for isn't ready yet.
    var staysAwake: () -> Bool = { false }

    private let speaker: Voice
    private var clock: Task<Void, Never>?
    private(set) var microphoneIsOn = false
    private var hearing = Hearing.off
    private var heldUntil: Date?
    /// Until when more words belong to the wish he has just begun with.
    private var begunTo = Date.distantPast
    var isTellingMore: Bool { isBusy() && heldUntil == nil && Date() < begunTo }
    private var awakeUntil = Date.distantPast
    private var expected: [String] = []
    /// These words began with his name, or while he was awake.
    private var called = false, open = false
    private var soFar = ""
    /// What he was saying himself while these words came in: the microphone heard him too, so some of them are his.
    private var over: String?
    /// Somebody answered him in the middle of it: what else is in these words was his.
    private var isAnswered = false
    /// A yes or no to the plan he is still reading out, and since when. "لا" may still become "لازم".
    /// Or an order over his own words.
    private var maybe: (what: String, text: String, since: Date)?

    init(speaker: Voice) { self.speaker = speaker }

    private var last: (words: String, at: Date)?
    /// What he says now, or had just said when somebody's words begin.
    func ownWords() -> OwnWords {
        if let words = speaker.saying { last = (words, Date()); return OwnWords(now: words) }
        return OwnWords(before: last.flatMap { Date().timeIntervalSince($0.at) < OpenTalk.echoLasts(after: $0.words) ? $0.words : nil })
    }

    var isAwake: Bool { talk.isAwake() || Date() < awakeUntil || staysAwake() }
    func wakes(for seconds: TimeInterval) { awakeUntil = max(awakeUntil, Date() + seconds); show() }

    func microphone(on: Bool) {
        microphoneIsOn = on
        talk.always = AgentOptions.alwaysListen
        (called, open, over, maybe, isAnswered) = (false, false, nil, nil, false)
        understanding.use(on && AgentOptions.understands)
        clock?.cancel()
        clock = nil
        if on {
            clock = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(300))
                    self?.tick()
                }
            }
        } else {
            release()
            talk.sleep()
            awakeUntil = .distantPast
        }
        show()
    }

    /// The microphone button while he always listens: call him, or let him go again.
    func toggleAwake() {
        if isAwake { onCalled(false); talk.sleep(); awakeUntil = .distantPast; release(); show() } else { _ = talk.hears("hey chef"); wasCalled() }
    }

    /// The microphone was switched on with a click: that calls him, too.
    func clicked() { onCalled(true) }

    /// The words so far of what is being said.
    /// `own`: what he said himself meanwhile, from whoever listens; nil: it is looked up here.
    func partial(_ text: String, own: OwnWords? = nil) {
        guard !text.isEmpty else { (called, open, over, maybe, isAnswered) = (false, false, nil, nil, false); onLiveWords(nil); return }
        guard !isAnswered else { return }
        over = own.map(\.now) ?? speaker.saying ?? over
        if !called, let saying = over {
            if let yes = talk.answers(text, chefSays: saying) {
                if maybe?.what != "\(yes)" { maybe = ("\(yes)", text, Date()) }
            } else if talk.hears(text, chefSays: saying) {
                (maybe, called) = (nil, true)
                wasCalled()
            } else if !talk.asksAboutPlan, let order = orderOver(text, saying) {
                if maybe?.what != "\(order)" { maybe = ("\(order)", text, Date()) }
            } else { maybe = nil }
            return
        }
        if isAwake { open = true }
        if !called, !open, talk.hears(text) { called = true; wasCalled() }
        guard called || open else { return }
        soFar = text
        onLiveWords(text)
        // Somebody speaks up while he works, or goes on with the task he has just begun: nothing happens until they are done.
        // With "start while I'm still talking" the rest of the same wish doesn't stop him: it is added while he works.
        guard talk.approval == nil, isBusy() else { return }
        // However long the rest takes: he doesn't stop in the middle of it.
        if AgentOptions.startEarly, isTellingMore { begunTo = max(begunTo, Date() + 5) } else { hold(for: 20) }
    }

    /// `gap`: seconds of silence since the words before.
    /// `whileLive`: the live voice heard them, too.
    func finished(_ text: String, gap: TimeInterval? = nil, whileLive: Bool = false, own: OwnWords? = nil) {
        if isAnswered { isAnswered = false } else { finished(text, during: own.map(\.now) ?? speaker.saying ?? over, before: own?.before, gap: gap, whileLive: whileLive) }
    }

    private func finished(_ text: String, during saying: String?, before: String? = nil, gap: TimeInterval? = nil, whileLive: Bool = false) {
        if let saying, !called, !talk.asksAboutPlan, let order = orderOver(text, saying) { return obey(order, text) }
        // Only his name was said, and the second reading made something else of it ("Is she?"): that is no task.
        let isName = called && saying == nil && ChefName.isAlone(soFar) && text.split(separator: " ").count < 3
        soFar = ""
        let heard = OpenTalk.Heard(isName ? "يا شيف" : text, called: called, open: open, chefSays: saying, justSaid: before, gap: gap)
        (called, open, over, maybe) = (false, false, nil, nil)
        // While it is decided what they are for, the words stay on the screen and he stands still.
        let told = talk.clearOrder(in: heard)
        weighing += 1
        understanding.hear(heard, talk: talk) { [weak self] in self?.weighing -= 1; self?.act(on: $0, heard: heard.text, told: told, whileLive: whileLive) }
    }

    private var weighing = 0
    var isWeighing: Bool { weighing > 0 }
    /// The live voice heard the words of the wish that is handed over now, too.
    private(set) var askedLive = false

    /// Only the live voice heard this. Whether it is for him is found out the same way, and only a wish can come of it.
    func heardLive(_ text: String, then: @escaping (String) -> Void) {
        weighing += 1
        understanding.hear(OpenTalk.Heard(text, open: true), talk: talk) { [weak self] in
            guard let self else { return }
            self.weighing -= 1
            guard case .ask(let words) = $0, !self.talk.wantsValue else { return }
            then(words)
            self.holdOn()
        }
    }

    /// `told`: a clear order was in it, also when there was nothing for it to be about.
    private func act(on order: OpenTalk.Order, heard: String, told: SpokenOrder?, whileLive: Bool) {
        if !called, !open { onLiveWords(nil) }
        awakeUntil = Date() + talk.awakeFor()
        // Only his name: the live voice may have what came with it.
        var isWish = order == .listen && !talk.waits
        defer { if !isWish { onNoWish(heard, order == .stop) } }
        askedLive = whileLive
        // A clear wish may still wait for its better words.
        if order == .listen, talk.waits { onTold(told ?? .wait, true) } else if [.ignore, .listen].contains(order), let told { onTold(told, false) } else if [.goOn, .approve].contains(order) { onTold(.goOn, false) }
        switch order {
        case .goOn: release()
        // Somebody may be saying more by now, or what they said is still being weighed.
        case .ignore: if !called, !open, weighing == 0 { release() }
        case .listen: if microphoneIsOn, isBusy(), talk.approval == nil || isTeam() { hold(for: talk.waits ? talk.waitsFor : 8) }
        case .ask(let words):
            isWish = true
            heldUntil = nil
            if !isBusy() || Date() < begunTo { begunTo = Date() + 15 }
            onAsk(words)
            holdOn()
        case .stop:
            heldUntil = nil
            onStop()
        case .approve: speaker.stop(); onAnswer(true); release()
        case .decline: speaker.stop(); onAnswer(false); release(); holdOn()
        case .tryAgain(let clickOnly): onWrongWord(clickOnly, heard)
        case .unclear: onUnclear()
        }
        show()
    }

    /// He was told to wait after these words, while they were still being weighed: they count, and he waits.
    private func holdOn() { if talk.waits, microphoneIsOn, isBusy() { hold(for: talk.waitsFor) } }

    /// An order over his own words: he is quiet at once, and it counts.
    private func obey(_ order: LiveOrder, _ text: String) {
        (called, open, over, maybe) = (false, false, nil, nil)
        soFar = ""
        onLiveWords(nil)
        speaker.stop()
        understanding.obey(order == .stop || order == .no && talk.approval != nil ? .stop : order == .goOn ? .goOn : .wait)
        onNoWish(text, order == .stop || order != .goOn && !isBusy())
        onTold(order == .goOn ? .goOn : .wait, order != .goOn)
        awakeUntil = Date() + 8
        // "Stop" is for the work, also while he asks something in the middle of it.
        if order == .stop, isBusy() {
            heldUntil = nil
            onStop()
        } else if talk.approval != nil {
            if order == .no || order == .stop { onAnswer(false) }
        } else if order == .goOn {
            release()
        } else if order != .stop, isBusy() {
            hold(for: 30)
        }
        show()
    }

    /// He asks something: how it can be answered by voice, or nil while the microphone is off.
    func asks(_ question: String) -> VoiceApproval? {
        onQuestion(false)
        let approval = talk.asks(question)
        onQuestion(true)
        show()
        guard microphoneIsOn else { return nil }
        // A word has to be read on the screen, and is said the moment it is seen: while he read a whole question out, he wouldn't hear it.
        if approval.word != nil {
            speaker.speak(CalmLook.speaksArabic ? "بص على الشاشة." : "Look at the screen.", afterwards: false)
            return approval
        }
        // Never the word. The plan's question is said without anything that could be taken for its answer.
        speaker.speak(question == OpenTalk.planQuestion ? OpenTalk.planQuestionAloud(arabic: planIsArabic()) : CalmLook.speaksArabic ? InArabic.of(question) ?? question : question, afterwards: question == OpenTalk.planQuestion)
        return approval
    }

    func answered() { talk.askedNoMore(); show() }

    /// He needs one value: the user can say it without his name.
    func asksForValue(_ question: String, guess: String) {
        guard microphoneIsOn else { return }
        onQuestion(false)
        speaker.speak(guess.isEmpty ? question : "\(question) \(guess)؟", afterwards: false)
        (talk.valueQuestion, talk.suggestion) = (question, guess)
        _ = talk.hears("hey chef")
        talk.wantsValue = true
        onQuestion(true)
        awakeUntil = Date() + 30
        show()
    }

    func gotValue() { talk.wantsValue = false }

    func busy(_ busy: Bool) {
        guard talk.busy != busy else { return }
        talk.busy = busy
        guard !busy else { return }
        heldUntil = nil
        Task { [weak self] in
            // Once he is done, and quiet, the user can go on without his name.
            try? await Task.sleep(for: .milliseconds(300))
            while self?.speaker.saying != nil || self?.saysMore() == true { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self, !self.talk.busy else { return }
            self.talk.answered()
            self.onQuiet()
            self.show()
        }
    }

    private func wasCalled() {
        speaker.stop()
        awakeUntil = Date() + 8
        if isBusy(), talk.approval == nil { hold(for: 8) }
        show()
        onCalled(!talk.wokeWithoutName)
    }

    /// The user begins to write to him while he works: he waits for the rest.
    func typing() { if isBusy(), talk.approval == nil, !talk.wantsValue { hold(for: 20); if clock == nil { releaseLater() } } }
    func waits() { if isBusy(), talk.approval == nil || isTeam() { hold(for: 30); if clock == nil { releaseLater() } } }
    func goesOn() { release() }
    /// What was written is here.
    func wrote() { heldUntil = nil }
    /// Without the microphone nobody looks at the clock.
    private func releaseLater() {
        Task { [weak self] in
            while let until = self?.heldUntil, Date() < until { try? await Task.sleep(for: .milliseconds(300)) }
            if self?.clock == nil { self?.release() }
        }
    }

    private func hold(for seconds: TimeInterval) {
        if heldUntil == nil { onHold() }
        heldUntil = max(heldUntil ?? .distantPast, Date() + seconds)
    }

    private func release() {
        guard heldUntil != nil else { return }
        heldUntil = nil
        onRelease()
    }

    private func tick() {
        _ = ownWords()
        if let heldUntil, Date() > heldUntil, !called, !open, weighing == 0 { release() }
        if let maybe, Date().timeIntervalSince(maybe.since) > 0.6, let saying = over { finished(maybe.text, during: saying); isAnswered = true }
        show()
    }

    /// Paying or deleting waits for the word on the screen.
    var wantsWord: Bool { talk.approval?.word != nil }

    private func show() {
        if talk.expected != expected { expected = talk.expected; onExpect(expected, talk.expectsAnswer) }
        let now: Hearing = !microphoneIsOn ? .off : isAwake || called || open ? .listening : .waiting
        guard now != hearing else { return }
        hearing = now
        onHearing(now)
    }
}
