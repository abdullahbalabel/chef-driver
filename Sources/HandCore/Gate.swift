/// Where a sentence begins and ends, from nothing but how loud each piece of sound is. Measured against the room itself and not against a
/// fixed number: how loud somebody is depends on the microphone, how far it is set up and how far away he sits. What was no speech after
/// all is found out by the speech model.
public struct Gate: Sendable {
    /// `over`: how many times louder than the room a voice is. `least`: what is never a voice, however quiet the room.
    public var over = 2.5, least = 0.0009, pause = 0.6, longest = 20.0, shortest = 0.14
    public struct Sentence: Equatable, Sendable { public var from: Double, to: Double; public init(from: Double, to: Double) { (self.from, self.to) = (from, to) } }
    public private(set) var isVoice = false, from: Double?, room = 0.0006, loudest = 0.0
    /// When the last voice was heard.
    public private(set) var last = 0.0
    private var voiced = 0.0, levels: [(level: Double, at: Double)] = []
    public init() {}

    /// The microphone opens again: what the room was like is still known.
    public mutating func open() { (from, voiced, loudest, isVoice, levels) = (nil, 0, 0, false, []) }

    /// Quiet for a moment, but not long enough yet to be sure that he is done.
    public func rests(_ seconds: Double, now: Double) -> Bool { from != nil && now - last >= seconds && voiced >= shortest && loudest > room * over }
    /// What was said so far is dealt with.
    public mutating func cut() { (from, voiced) = (nil, 0) }

    /// `now`: the end of the piece. Returns a sentence when one is over; `false` in `counts` when it was only a click or a knock.
    public mutating func take(_ level: Double, seconds: Double, now: Double) -> (sentence: Sentence, counts: Bool)? {
        // A microphone that only just opened gives pieces of nothing.
        if level > 0.00003 { levels.append((level, now)) }
        levels.removeAll { now - $0.at > 5 }
        // The quieter pieces are the room: also in the middle of speech there are gaps.
        if levels.count >= 4 { let sorted = levels.map(\.level).sorted(); room = min(0.02, sorted[sorted.count / 5]) }
        else if let quietest = levels.map(\.level).min() { room = min(room, quietest) }
        isVoice = level > max(least, room * over)
        if isVoice { if from == nil { (from, loudest) = (now - seconds, 0) }; voiced += seconds; last = now; loudest = max(loudest, level) }
        guard let began = from, now - last > pause || now - began > longest else { return nil }
        // By now the room is known, also when it was loud from the first moment.
        let ended = (Sentence(from: began, to: last), voiced >= shortest && loudest > room * over)
        (from, voiced) = (nil, 0)
        return ended
    }
}
