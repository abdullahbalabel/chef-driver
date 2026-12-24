import Foundation

/// A place in the picture as in a mirror: x to the user's right, y down, both measured in heights of the picture.
public struct Spot: Equatable, Sendable {
    public var x: Double, y: Double
    public init(_ x: Double, _ y: Double) { (self.x, self.y) = (x, y) }
    public static func + (a: Spot, b: Spot) -> Spot { Spot(a.x + b.x, a.y + b.y) }
    public static func - (a: Spot, b: Spot) -> Spot { Spot(a.x - b.x, a.y - b.y) }
    public static func * (a: Spot, k: Double) -> Spot { Spot(a.x * k, a.y * k) }
    public var length: Double { (x * x + y * y).squareRoot() }
    public func away(from other: Spot) -> Double { (self - other).length }
    /// How far it is from the line between two places.
    public func away(from a: Spot, to b: Spot) -> Double {
        let line = b - a, square = line.x * line.x + line.y * line.y
        guard square > 0 else { return away(from: a) }
        let t = max(0, min(1, ((x - a.x) * line.x + (y - a.y) * line.y) / square))
        return away(from: a + line * t)
    }
}

/// The 21 places of a hand that Vision and MediaPipe both find, in MediaPipe's order.
public enum Joint: Int, CaseIterable, Sendable {
    case wrist, thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

public enum Finger: Int, CaseIterable, Sendable {
    case index = 5, middle = 9, ring = 13, little = 17
    var joints: [Joint] { (0..<4).map { Joint(rawValue: rawValue + $0)! } }
}

public enum HandShape: String, Sendable { case palm, point, pinch, two, thumbUp, thumbDown, other }

public struct Hand: Sendable {
    public var spots: [Joint: Spot]
    public init(_ spots: [Joint: Spot]) { self.spots = spots }
    public subscript(_ joint: Joint) -> Spot? { spots[joint] }

    /// From the wrist to the middle knuckle: how large the hand is in the picture. Every other distance is measured with it.
    public var size: Double {
        guard let wrist = self[.wrist] else { return 0 }
        return max(self[.middleMCP]?.away(from: wrist) ?? 0, (self[.indexMCP]?.away(from: wrist) ?? 0) * 0.95)
    }

    public var middle: Spot? {
        guard let wrist = self[.wrist], let knuckle = self[.middleMCP] ?? self[.indexMCP] else { return nil }
        return (wrist + knuckle) * 0.5
    }

    /// Straight, and pointing away from the hand.
    func isStraight(_ finger: Finger) -> Bool {
        let all = finger.joints.compactMap { self[$0] }
        guard all.count == 4, let wrist = self[.wrist] else { return false }
        let whole = zip(all, all.dropFirst()).reduce(0) { $0 + $1.0.away(from: $1.1) }
        return whole > size * 0.45 && all[3].away(from: all[0]) > whole * 0.88 && all[3].away(from: wrist) > all[1].away(from: wrist) * 1.08
    }

    /// For tests: which fingers look straight.
    public var straight: String { Finger.allCases.filter(isStraight).map { String("\($0)".prefix(1)) }.joined() }

    /// How far the hand leans to the side, in degrees: 0 is upright, 90 flat to the user's right, -90 flat to the left.
    public var lean: Double? {
        guard let wrist = self[.wrist], let knuckle = self[.middleMCP] ?? self[.indexMCP] else { return nil }
        return atan2(knuckle.x - wrist.x, wrist.y - knuckle.y) * 180 / .pi
    }

    /// How steep it is from the wrist to the tip: 1 straight up, 0 flat, -1 straight down.
    var rise: Double {
        guard let wrist = self[.wrist], let tip = self[.indexTip] else { return -1 }
        return (wrist.y - tip.y) / max(wrist.away(from: tip), 0.0001)
    }

    /// Part of the hand is out of the picture, at an edge or a corner: the wrist is put where it has to be. `last`: the same hand when all of it
    /// was there; its palm doesn't change its form.
    func whole(like last: Hand?) -> Hand {
        guard self[.wrist] == nil else { return self }
        var made = self
        let palm: [Joint] = [.indexMCP, .middleMCP, .ringMCP, .littleMCP, .thumbCMC], both = palm.filter { self[$0] != nil && last?[$0] != nil }
        if let last, let wrist = last[.wrist], both.count >= 2 {
            let share = 1 / Double(both.count)
            let here = both.reduce(Spot(0, 0)) { $0 + self[$1]! * share }, there = both.reduce(Spot(0, 0)) { $0 + last[$1]! * share }
            var (dot, cross, square) = (0.0, 0.0, 0.0)
            for joint in both { let a = last[joint]! - there, b = self[joint]! - here; dot += a.x * b.x + a.y * b.y; cross += a.x * b.y - a.y * b.x; square += a.x * a.x + a.y * a.y }
            let turned = (dot * dot + cross * cross).squareRoot()
            guard turned > 0, square > 0 else { return self }
            let k = max(0.7, min(1.4, turned / square)), (c, s) = (dot / turned * k, cross / turned * k), arm = wrist - there
            made.spots[.wrist] = here + Spot(arm.x * c - arm.y * s, arm.x * s + arm.y * c)
        } else if let knuckle = self[.indexMCP], let joint = self[.indexPIP], let tip = self[.indexTip], tip.away(from: knuckle) > 0.92 * (tip.away(from: joint) + joint.away(from: knuckle)) {
            // A straight finger is about as long as the way from its knuckle to the wrist, and points away from it.
            made.spots[.wrist] = knuckle + (knuckle - tip) * 0.95
        }
        return made
    }

    /// Thumb and finger are together. `within`: sizes of the hand.
    func isPinching(within: Double) -> Bool {
        guard size > 0, let thumb = self[.thumbTip], let index = self[.indexTip], let knuckle = self[.indexMCP] else { return false }
        return index.away(from: knuckle) > size * 0.4 && thumb.away(from: index) < size * within
    }

    /// `pinched`: it was a pinch a moment ago. It takes less to stay one than to become one, so it doesn't flicker. `follows`: it is the pointer
    /// already, and may point flat or a little down on its way to a corner.
    public func shape(pinched: Bool = false, follows: Bool = false) -> HandShape {
        let size = self.size
        guard size > 0, let wrist = self[.wrist], let index = self[.indexTip] else { return .other }
        if isPinching(within: pinched ? 0.42 : 0.26) { return .pinch }
        let straight = Finger.allCases.filter(isStraight)
        if straight.count == 4 {
            guard let little = self[.littleTip], let middle = self[.middleTip], let thumb = self[.thumbTip], let knuckle = self[.indexMCP] else { return .other }
            let isUp = wrist.y - middle.y > size * 1.2, isOpen = index.away(from: little) > size * 0.6 && thumb.away(from: knuckle) > size * 0.45
            return isUp && isOpen ? .palm : .other
        }
        if straight == [.index], rise > (follows ? -0.6 : -0.25) { return .point }
        // Two fingers, clearly apart: a middle finger that is only half rolled in is still pointing.
        if straight == [.index, .middle], rise > -0.2, let middle = self[.middleTip], index.away(from: middle) > size * 0.3 { return .two }
        return straight.isEmpty ? thumb() : .other
    }

    /// A fist with the thumb straight up or down, away from everything else.
    private func thumb() -> HandShape {
        guard let base = self[.thumbMP], let joint = self[.thumbIP], let tip = self[.thumbTip], let knuckle = self[.indexMCP] else { return .other }
        let others = spots.filter { ![.thumbCMC, .thumbMP, .thumbIP, .thumbTip].contains($0.key) }.values.map(\.y)
        guard others.count >= 9, let top = others.min(), let bottom = others.max(), tip.away(from: base) > size * 0.4, tip.away(from: base) > 0.9 * (tip.away(from: joint) + joint.away(from: base)), tip.away(from: knuckle) > size * 0.4 else { return .other }
        let steep = abs(tip.y - base.y) > 0.75 * tip.away(from: base)
        return !steep ? .other : tip.y < top - size * 0.2 ? .thumbUp : tip.y > bottom + size * 0.2 ? .thumbDown : .other
    }

    /// All fingers rolled in, the hand upright and the thumb on them: the index for certain, and one of the others may be hidden.
    var isFist: Bool {
        guard size > 0, let wrist = self[.wrist], let lean, abs(lean) < 60 else { return false }
        func isIn(_ finger: Finger) -> Bool {
            let j = finger.joints
            guard let base = self[j[0]], let bend = self[j[1]], let tip = self[j[3]] else { return false }
            return tip.away(from: base) < size * 0.5 && tip.away(from: wrist) < bend.away(from: wrist) - size * 0.08
        }
        return isIn(.index) && Finger.allCases.filter(isIn).count >= 3 && !Finger.allCases.contains(where: isStraight) && thumb() == .other
    }

    /// Open to the side or upwards, for a push through the air.
    var isOpen: Bool { Finger.allCases.filter(isStraight).count >= 3 }
}

public struct Face: Sendable {
    public var mouth: Spot, width: Double
    /// How the head is turned, in degrees.
    public var pitch: Double?, yaw: Double?
    public init(mouth: Spot, width: Double, pitch: Double? = nil, yaw: Double? = nil) { (self.mouth, self.width, self.pitch, self.yaw) = (mouth, width, pitch, yaw) }
}
