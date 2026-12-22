import AppKit
import ChefCore

/// What the microphone does: off, waiting for his name, or listening to the user.
enum Hearing { case off, waiting, listening }

/// The open conversation on the Mac: hands what was heard to `OpenTalk` and does what it says. The speech recognizer runs on
/// this Mac; words that aren't for Chef are dropped here.
@MainActor
final class Conversation {
    let talk = OpenTalk()

    var onAsk: (String) -> Void = { _ in }
    var onStop: () -> Void = {}
    /// Stand still and listen; go on again.
    var onHold: () -> Void = {}
    var onRelease: () -> Void = {}
    var onAnswer: (Bool) -> Void = { _ in }
    var onWrongWord: (_ clickOnly: Bool) -> Void = { _ in }
    var onHearing: (Hearing) -> Void = { _ in }
    var onLiveWords: (String?) -> Void = { _ in }
    var isBusy: () -> Bool = { false }

    private let speaker: ReplySpeaker
    private var clock: Task<Void, Never>?
    private var microphoneIsOn = false
    private var hearing = Hearing.off
    private var heldUntil: Date?
    private var awakeUntil = Date.distantPast
    private var lastAsked = Date.distantPast
    /// These words began with his name, or while he was awake.
    private var called = false, open = false

    init(speaker: ReplySpeaker) { self.speaker = speaker }

    var isAwake: Bool { talk.isAwake() || Date() < awakeUntil }

    func microphone(on: Bool) {
        microphoneIsOn = on
        talk.always = AgentOptions.alwaysListen
        (called, open) = (false, false)
        clock?.cancel()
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
        if isAwake { talk.sleep(); awakeUntil = .distantPast; release(); show() } else { _ = talk.hears("hey chef"); wasCalled() }
    }

    /// The words so far of what is being said.
    func partial(_ text: String) {
        guard !text.isEmpty else { (called, open) = (false, false); onLiveWords(nil); return }
        if let saying = speaker.saying {
            if talk.hears(text, chefSays: saying) { speaker.stop(); wasCalled() }
            return
        }
        if isAwake { open = true }
        if !called, !open, talk.hears(text) { called = true; wasCalled() }
        guard called || open else { return }
        onLiveWords(text)
        // Somebody speaks up while he works. In the same breath as the task it only adds to it.
        if talk.approval == nil, isBusy(), Date().timeIntervalSince(lastAsked) > 8 { hold(for: 20) }
    }

    func finished(_ text: String) {
        let order = talk.heard(text, called: called, open: open, chefSays: speaker.saying)
        (called, open) = (false, false)
        onLiveWords(nil)
        awakeUntil = Date() + talk.awakeFor()
        switch order {
        case .ignore, .goOn: release()
        case .listen: if isBusy(), talk.approval == nil { hold(for: talk.waits ? 30 : 8) }
        case .ask(let words):
            heldUntil = nil
            lastAsked = Date()
            onAsk(words)
        case .stop:
            heldUntil = nil
            onStop()
        case .approve: onAnswer(true)
        case .decline: onAnswer(false)
        case .tryAgain(let clickOnly): onWrongWord(clickOnly)
        }
        show()
    }

    /// He asks something: how it can be answered by voice, or nil while the microphone is off.
    func asks(_ question: String) -> VoiceApproval? {
        let approval = talk.asks(question)
        show()
        guard microphoneIsOn else { return nil }
        speaker.speak(question) // never the word
        return approval
    }

    func answered() { talk.askedNoMore(); show() }

    /// He needs one value: the user can say it without his name.
    func asksForValue(_ question: String) {
        guard microphoneIsOn else { return }
        speaker.speak(question)
        _ = talk.hears("hey chef")
        awakeUntil = Date() + 30
        show()
    }

    func busy(_ busy: Bool) {
        guard talk.busy != busy else { return }
        talk.busy = busy
        guard !busy else { return }
        heldUntil = nil
        Task { [weak self] in
            // Once he is done, and quiet, the user can go on without his name.
            try? await Task.sleep(for: .milliseconds(300))
            while self?.speaker.saying != nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self, !self.talk.busy else { return }
            self.talk.answered()
            self.show()
        }
    }

    private func wasCalled() {
        speaker.stop()
        awakeUntil = Date() + 8
        if isBusy(), talk.approval == nil { hold(for: 8) }
        show()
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
        if let heldUntil, Date() > heldUntil, !called, !open { release() }
        show()
    }

    private func show() {
        let now: Hearing = !microphoneIsOn ? .off : isAwake || called || open ? .listening : .waiting
        guard now != hearing else { return }
        hearing = now
        onHearing(now)
    }
}
