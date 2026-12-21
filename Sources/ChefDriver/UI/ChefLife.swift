import ChefCore
import Foundation

/// What Chef feels, from what the agent is doing.
enum ChefMood: CaseIterable {
    case happy, thinking, focused, asking, proud, sorry
}

/// The mood every figure of this app shows. Set from the agent's phase; a proud or sorry face passes by itself.
@MainActor
enum ChefFeelings {
    private(set) static var mood = ChefMood.happy
    /// Figures that stand still redraw when this is posted.
    static let changed = Notification.Name("ChefFeelingsChanged")
    private static var turn = 0
    private static var worked = false

    static func feel(_ next: ChefMood) {
        turn += 1
        let mine = turn
        if next != mood {
            mood = next
            NotificationCenter.default.post(name: changed, object: nil)
        }
        guard next == .proud || next == .sorry else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(next == .proud ? 2.6 : 4.5))
            if mine == turn { feel(.happy) }
        }
    }

    static func phaseChanged(_ phase: AgentPhase) {
        switch phase {
        case .starting, .thinking: worked = true; feel(.thinking)
        case .acting: worked = true; feel(.focused)
        case .confirming: feel(.asking)
        case .paused: feel(.happy)
        case .error: worked = false; feel(.sorry)
        case .idle:
            if worked { feel(.proud) } else if mood != .proud, mood != .sorry { feel(.happy) }
            worked = false
        }
    }

    /// The user stopped the task: nothing to be proud of.
    static func stopped() {
        worked = false
        feel(.happy)
    }
}

/// One look of the face. Eyelids: 1 is wide open. Tilts in degrees; positive is stern, negative is sad.
struct ChefFace {
    var eyes = 1.0, pupils = 1.0, upperLid = 0.84, lowerLid = 1.0, lidTilt = -3.0
    var browLift = 0.02, browTilt = -5.0, browSkew = 0.0, lookX = 0.0, lookY = 0.0
    var smile = 0.0, smirk = 0.0, line = 0.0, round = 0.0, grin = 0.0, frown = 0.0, arcs = 0.0

    static func of(_ mood: ChefMood) -> ChefFace {
        switch mood {
        case .happy: return ChefFace(smile: 1)
        case .thinking: return ChefFace(upperLid: 0.6, lidTilt: 0, browLift: 0.05, browTilt: 2, browSkew: 0.11, lookX: 0.75, lookY: 0.95, smirk: 1)
        case .focused: return ChefFace(upperLid: 0.44, lowerLid: 0.6, lidTilt: 7, browLift: -0.05, browTilt: 11, line: 1)
        case .asking: return ChefFace(eyes: 1.2, pupils: 0.85, upperLid: 1, lidTilt: 0, browLift: 0.15, browTilt: -6, lookY: 0.1, round: 1)
        case .proud: return ChefFace(upperLid: 1, lidTilt: 0, browLift: 0.1, browTilt: -8, grin: 1, arcs: 1)
        case .sorry: return ChefFace(eyes: 1.04, pupils: 1.12, upperLid: 0.42, lidTilt: -17, browLift: 0.03, browTilt: -24, lookY: -0.65, frown: 1)
        }
    }

    private static let parts: [WritableKeyPath<ChefFace, Double>] = [
        \.eyes, \.pupils, \.upperLid, \.lowerLid, \.lidTilt, \.browLift, \.browTilt, \.browSkew, \.lookX, \.lookY,
        \.smile, \.smirk, \.line, \.round, \.grin, \.frown, \.arcs,
    ]

    mutating func ease(to goal: ChefFace, _ k: Double) {
        for part in Self.parts { self[keyPath: part] += (goal[keyPath: part] - self[keyPath: part]) * k }
    }
}

/// What moves by itself: the face easing from one mood to the next, blinking, and the fur, whose tips trail behind
/// every movement and swing back. Kept the same as windows/ChefDriver/ChefLife.cs.
struct ChefLife {
    private(set) var face = ChefFace.of(.happy)
    /// Where the tips of the fur are, against where they rest.
    private(set) var sway = SIMD3<Double>()
    /// How far the tips lag behind a turn, in degrees around x, y and z.
    private(set) var twist = SIMD3<Double>()

    private var mood = ChefMood.happy
    private var swaySpeed = SIMD3<Double>(), twistSpeed = SIMD3<Double>()
    private var last = ChefPose.rest
    private var clock = 0.0, moodAge = 100.0, nextBlink = 1.5

    var wantsBlink: Bool { clock >= nextBlink }
    /// Still enough that no frame needs drawing until the next blink or mood.
    var atRest: Bool {
        moodAge > 0.7 && Self.length(sway) < 0.02 && Self.length(swaySpeed) < 0.08 && Self.length(twist) < 0.4
            && Self.length(twistSpeed) < 1 && !wantsBlink
    }
    /// 0 open, 1 shut.
    var blink: Double { clock < nextBlink ? 0 : sin(.pi * min(max((clock - nextBlink) / 0.16, 0), 1)) }

    /// Time that passed without a frame.
    mutating func skip(_ dt: Double) { clock += dt }

    /// `speed`: how fast he crosses the screen, in points a second, y down.
    mutating func advance(_ dt: Double, pose: ChefPose, mood next: ChefMood, speed: CGVector = .zero) {
        clock += dt
        moodAge += dt
        if next != mood { (mood, moodAge) = (next, 0) }
        face.ease(to: .of(mood), 1 - exp(-dt * 13))
        if clock > nextBlink + 0.16 { nextBlink = clock + Double.random(in: 2.2...5.6) }

        // Small steps keep the springs steady when a frame comes late.
        let steps = max(1, Int((dt / 0.008).rounded(.up)))
        let h = min(dt, 0.1) / Double(steps), rate = 1 / max(dt, 0.001)
        let turned = SIMD3(pose.pitch - last.pitch, pose.yaw - last.yaw, pose.roll - last.roll) * rate
        let bounce = (pose.squash - last.squash) * rate
        last = pose
        let breeze = SIMD3(sin(clock * 1.7) + 0.5 * sin(clock * 3.1), 0.4 * sin(clock * 2.3), 0) * 0.012
        let pull = Self.limit(SIMD3(-Double(speed.dx) * 0.00028, Double(speed.dy) * 0.00028 + bounce * 0.035, 0), 0.34) + breeze
        let drag = Self.limit(turned * -0.13, 34)
        for _ in 0..<steps {
            swaySpeed += ((pull - sway) * 190 - swaySpeed * 9) * h
            sway += swaySpeed * h
            twistSpeed += ((drag - twist) * 170 - twistSpeed * 8) * h
            twist += twistSpeed * h
        }
    }

    static func length(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }
    private static func limit(_ v: SIMD3<Double>, _ most: Double) -> SIMD3<Double> {
        let size = length(v)
        return size > most ? v * (most / size) : v
    }
}
