import Foundation

/// A nod or a shake of the head, from how the face is turned. Only asked while there is a question: people nod all day.
public struct HeadMind {
    public enum Answer: Sendable { case yes, no }
    /// Degrees a swing has to have, and in how many seconds there have to be three of them.
    public var nod = 7.0, shake = 11.0, within = 1.8
    private struct Swings {
        var low = 0.0, high = 0.0, up: Bool?, turns: [Double] = [], began = false
        /// Counts how often it turned round after going at least `least`.
        mutating func take(_ value: Double, least: Double, now: Double) {
            guard began else { (low, high, began) = (value, value, true); return }
            (low, high) = (min(low, value), max(high, value))
            if up != false, high - value >= least { (up, low) = (false, value); turns.append(now) }
            else if up != true, value - low >= least { (up, high) = (true, value); turns.append(now) }
        }
    }
    private var pitch = Swings(), yaw = Swings(), last = 0.0, quietUntil = 0.0
    public init() {}

    /// In degrees. `pitch`: up and down, `yaw`: left and right.
    public mutating func see(pitch p: Double, yaw y: Double, at now: Double) -> Answer? {
        if now - last > 0.6 { (pitch, yaw) = (Swings(), Swings()) }
        last = now
        guard now >= quietUntil else { return nil }
        pitch.take(p, least: nod, now: now); yaw.take(y, least: shake, now: now)
        pitch.turns.removeAll { now - $0 > within }; yaw.turns.removeAll { now - $0 > within }
        let (nods, shakes) = (pitch.turns.count, yaw.turns.count)
        guard max(nods, shakes) >= 3, nods != shakes else { return nil }
        (pitch, yaw, quietUntil) = (Swings(), Swings(), now + 1.5)
        return nods > shakes ? .yes : .no
    }
}

/// Whether he sits there. Gone only counts after a while, and back only when he stays.
public struct Presence {
    public enum Change: Sendable { case left, back(after: Double) }
    public var goneAfter = 45.0, backAfter = 1.5
    public private(set) var isHere = true
    private var seen: Double?, since: Double?, leftAt = 0.0
    public init() {}
    public mutating func take(_ isThere: Bool, at now: Double) -> Change? {
        guard let last = seen else { seen = now; return nil }
        if isThere {
            // The camera was off meanwhile, or nobody looked: he was away all the same.
            if isHere, now - last >= goneAfter { (isHere, leftAt, since) = (false, last, now) }
            // Something blinked past, or the camera was off meanwhile.
            if since == nil || now - last > 3 { since = now }
            seen = now
            if !isHere, now - since! >= backAfter { isHere = true; return .back(after: now - leftAt) }
        } else {
            if now - last > 3 { since = nil }
            if isHere, now - last >= goneAfter { (isHere, leftAt) = (false, last); return .left }
        }
        return nil
    }
    public mutating func reset() { (isHere, seen, since) = (true, nil, nil) }
}

/// Seconds that also go on while the Mac sleeps. The camera's own clock and `CACurrentMediaTime` stand still then.
public enum Clock {
    public static var now: Double {
        #if canImport(Darwin)
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        #else
        Date().timeIntervalSinceReferenceDate
        #endif
    }
}
