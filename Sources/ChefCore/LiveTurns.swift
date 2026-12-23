/// Two readings of everything the user says: the ears on this computer, which decide whether it was for Chef and what kind of thing it
/// was, and the live voice, which usually has the words better but comes later, in pieces, or not at all. The words from here are
/// always enough: the live ones only take their place when they are the same thing as a whole. Nothing is lost and nothing is done
/// twice. Times are milliseconds.
public struct LiveTurns {
    /// How long the local words wait for the live ones; how long what was only heard live waits for silence; how long after local
    /// words the live reading of the same may still come.
    static let patience = 3500, quiet = 2500, late = 6000
    private static let useful = 10000, kept = 30000, remembered = 12000

    /// `alone`: it may be a wish of its own that the ears here missed.
    private var live: [(text: String, at: Int, alone: Bool)] = []
    /// What was done, or was no wish, a moment ago.
    private var past: [(text: String, at: Int)] = []
    private var local: (text: String, until: Int)?
    private var deafTo = 0

    public init() {}

    public var waits: Bool { local != nil }

    /// The ears here heard a wish. `heardLive`: the live voice was listening when it was said. Returns it when it can be worked on now.
    public mutating func local(_ text: String, now: Int, heardLive: Bool) -> String? {
        if let before = local { local = (before.text + " " + text, now + Self.patience) }
        else if !heardLive, !live.contains(where: { now - $0.at < Self.useful }) { return take(text, heard: text, now: now, late: Self.late) }
        else { local = (text, heardLive ? now + Self.patience : now) }
        return best(now)
    }

    /// The live voice handed something over.
    public mutating func live(_ said: String, now: Int) -> String? {
        var text = said
        past.removeAll { now - $0.at > Self.remembered }
        for done in past where !LiveWords.of(text).isEmpty { text = LiveWords.without(text, done.text) }
        if LiveWords.of(text).isEmpty { return nil }
        live.append((text, now, now >= deafTo))
        if let ready = best(now) { return ready }
        // A part of it, or not as good: the rest may follow at once.
        if let mine = local, LiveWords.share(text, mine.text) >= 0.5 { local = (mine.text, min(mine.until, now + 1500)) }
        return nil
    }

    /// The live reading of what waits, in one piece or in several.
    private mutating func best(_ now: Int) -> String? {
        guard let mine = local else { return nil }
        let known = live.filter { now - $0.at < Self.useful }.map(\.text)
        for count in stride(from: known.count, to: 0, by: -1) {
            for from in 0...(known.count - count) {
                if let better = LiveWords.better(mine.text, known[from..<(from + count)].joined(separator: " ")) { return take(better, heard: mine.text, now: now, late: 1500) }
            }
        }
        return nil
    }

    private mutating func take(_ text: String, heard: String, now: Int, late: Int) -> String {
        local = nil
        past.append((text, now))
        if heard != text { past.append((heard, now)) }
        live.removeAll { LiveWords.share($0.text, heard) >= 0.5 || LiveWords.share($0.text, text) >= 0.5 }
        deafTo = max(deafTo, now + late)
        return text
    }

    /// What has waited long enough: the local words when no better ones came (`isOrphan` false), or live ones that the ears here never
    /// heard (`isOrphan` true). Nothing goes while somebody is still speaking: it may be the rest of the same.
    /// `early`: the user talks on, and wants him to begin meanwhile. The live words would only come once they are done, so the ones from
    /// here count; and as long as they talk, what he has begun with stays known, or the live voice would hand it over once more.
    public mutating func due(_ now: Int, stillSpeaking: Bool, early: Bool = false) -> (text: String, isOrphan: Bool)? {
        if early {
            if let mine = local { return (take(mine.text, heard: mine.text, now: now, late: Self.late), false) }
            past.removeAll { now - $0.at > Self.remembered }
            for i in past.indices { past[i].at = now }
            if !past.isEmpty { deafTo = max(deafTo, now + Self.patience) }
        }
        if let mine = local {
            guard now > mine.until, !stillSpeaking || now > mine.until + Self.late else { return nil }
            return (take(mine.text, heard: mine.text, now: now, late: Self.late), false)
        }
        live.removeAll { now - $0.at > ($0.alone ? Self.kept : Self.useful) }
        let left = live.filter(\.alone)
        guard !stillSpeaking, let last = left.last, now - last.at >= Self.quiet else { return nil }
        live.removeAll()
        let text = left.map(\.text).joined(separator: " ")
        past.append((text, now))
        return (text, true)
    }

    /// It was an order, or not for Chef: what the live voice makes of the same words, now or in a moment, doesn't count. A wish that
    /// still waits for its better words goes on waiting, except when everything is to stop.
    public mutating func drop(_ now: Int, said: String = "", everything: Bool = false) {
        if !LiveWords.of(said).isEmpty { past.append((said, now)) }
        // What was stopped before it began is heard live a little later: that is no new wish.
        if everything, let mine = local { past.append((mine.text, now)) }
        live.removeAll { everything || LiveWords.share($0.text, said) >= 0.5 }
        for i in live.indices where now - live[i].at < Self.patience { live[i].alone = false }
        if everything { local = nil }
        deafTo = max(deafTo, now + (everything ? Self.late : Self.patience))
    }

    /// The live voice is gone, or a question is about to open: what waits for better words goes on without.
    public mutating func alone(_ now: Int) -> String? {
        local.map(\.text).map { take($0, heard: $0, now: now, late: Self.late) }
    }
}
