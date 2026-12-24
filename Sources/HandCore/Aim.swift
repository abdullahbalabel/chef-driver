import Foundation

/// From the hand to the pointer. A finger in the air is never still, and the camera adds its own noise: so the pointer goes by several joints
/// at once, is calmer the slower the hand goes, and moves less for the same way when it goes slowly, like a good trackpad.
/// Everything is measured in sizes of the hand.
struct Aim {
    struct Rules: Sendable {
        /// The cutoff of the calming in Hz when the hand rests, and how much it opens with each size of the hand a second.
        var rest = 0.8, open = 1.6
        /// How far the pointer goes for a slow and for a quick hand, as a part of `reach`; and what is slow and quick.
        var slow = 0.3, quick = 1.25, slowBelow = 0.35, quickFrom = 2.4
    }
    var rules = Rules()
    private static let weights: [(Joint, Double)] = [(.indexTip, 0.45), (.indexDIP, 0.25), (.indexPIP, 0.2), (.indexMCP, 0.1)]
    private var before: [Joint: Spot] = [:], size = 0.0, last = 0.0
    private var raw = Spot(0, 0), calm = Spot(0, 0), slope = Spot(0, 0)

    mutating func reset() { let kept = rules; self = Aim(); rules = kept }

    /// How far the pointer should go now, in sizes of the hand.
    mutating func move(_ hand: Hand, at now: Double) -> Spot {
        size = size == 0 ? hand.size : size + (hand.size - size) * 0.12
        var (sum, weight) = (Spot(0, 0), 0.0), seen: [Joint: Spot] = [:]
        for (joint, w) in Self.weights {
            guard let spot = hand[joint] else { continue }
            seen[joint] = spot
            // Only joints that were there before: one that appears is no movement.
            if let old = before[joint] { (sum, weight) = (sum + (spot - old) * w, weight + w) }
        }
        let step = now - last
        (before, last) = (seen, now)
        guard weight > 0, size > 0, step > 0, step < 0.4 else { return Spot(0, 0) }
        var gone = sum * (1 / weight / size)
        // Further than a hand goes in one picture: the camera took something else for the finger.
        let most = 14 * step
        if gone.length > most { gone = gone * (most / gone.length) }
        raw = raw + gone
        func part(_ cutoff: Double) -> Double { let r = 2 * Double.pi * cutoff * step; return r / (r + 1) }
        slope = slope + (gone * (1 / step) - slope) * part(1.2)
        let next = calm + (raw - calm) * part(rules.rest + rules.open * slope.length)
        let moved = next - calm
        calm = next
        let t = max(0, min(1, (slope.length - rules.slowBelow) / (rules.quickFrom - rules.slowBelow)))
        return moved * (rules.slow + (rules.quick - rules.slow) * t * t * (3 - 2 * t))
    }
}

/// What the pointer holds on to. It stays with a thing until the finger clearly leaves it, and doesn't flicker between two of them.
public struct Magnet {
    public struct Box: Equatable, Sendable {
        public var x: Double, y: Double, width: Double, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { (self.x, self.y, self.width, self.height) = (x, y, width, height) }
        public func away(_ p: Spot) -> Double { Spot(max(x - p.x, 0, p.x - x - width), max(y - p.y, 0, p.y - y - height)).length }
        var middle: Spot { Spot(x + width / 2, y + height / 2) }
    }
    /// Points on the screen the finger may leave it before it lets go, and how long another one has to be meant.
    public var grip = 16.0, needs = 0.14
    public private(set) var box: Box?
    private var other: (box: Box, since: Double)?, emptySince: Double?
    public init() {}

    /// `found`: what is under the finger now, nil for nothing. Returns whether it is the thing it holds on to from now on.
    public mutating func take(_ found: Box?, at point: Spot, now: Double) -> Bool {
        if found != nil { emptySince = nil }
        guard let held = box else { (box, other) = (found, nil); return true }
        if found == held { other = nil; return true }
        guard let found else {
            // Nothing near for a while: a dialog that closed, say. Otherwise the next pinch would mean what isn't there any more.
            if emptySince == nil { emptySince = now }
            if held.away(point) > grip || now - emptySince! >= 0.3 { letGo(); return true }
            return false
        }
        // Inside something else and out of this one, or something smaller within it: for a moment, so that it isn't on the way.
        if held.away(point) > grip { (box, other) = (found, nil); return true }
        if other?.box != found { other = (found, now) }
        if now - other!.since >= needs, found.away(point) == 0 || found.away(point) < held.away(point) { (box, other) = (found, nil); return true }
        return false
    }

    /// Where the ring is drawn: drawn to the middle of a small thing.
    public func pulled(_ p: Spot) -> Spot {
        guard let box, box.width < 220, box.height < 90 || box.width < 130 else { return p }
        let pull = 0.7
        return Spot(p.x + (box.middle.x - p.x) * pull, p.y + (box.middle.y - p.y) * pull)
    }
    public mutating func letGo() { (box, other, emptySince) = (nil, nil, nil) }
}
