import ChefCore
import Foundation

/// What Chef feels, from what the agent is doing.
enum ChefMood: CaseIterable {
    case happy, thinking, focused, asking, proud, sorry, talking
}

/// The mood every figure of this app shows. Set from the agent's phase; a proud or sorry face passes by itself.
@MainActor
enum ChefFeelings {
    private(set) static var mood = ChefMood.happy
    /// Figures that stand still redraw when this is posted.
    static let changed = Notification.Name("ChefFeelingsChanged")
    private static var turn = 0
    private static var worked = false
    private static var asked = false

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

    /// The face follows the conversation, not the work.
    static var isHeld = false

    static func phaseChanged(_ phase: AgentPhase) {
        guard !isHeld else { return }
        let wasAsking = asked
        asked = phase == .confirming
        switch phase {
        case .starting, .thinking: worked = true; feel(.thinking)
        case .acting: worked = true; feel(.focused)
        case .confirming: feel(.asking)
        case .paused: feel(.happy)
        case .error: worked = false; feel(.sorry)
        case .idle:
            if wasAsking { feel(.happy) } // the user said no: it stopped, nothing to celebrate
            else if worked { feel(.proud) } else if mood != .proud, mood != .sorry { feel(.happy) }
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
        case .talking: return ChefFace(eyes: 1.06, upperLid: 0.95, browLift: 0.08, round: 0.85)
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

/// What moves by itself: the face easing from one mood to the next, blinking, and everything soft. The fur is a
/// chain: the middle of each hair follows the body, the tips follow the middle, so a movement runs outwards as a
/// wave and swings out slowly. The body itself wobbles a little, like jelly.
struct ChefLife {
    /// A value on a spring.
    struct Spring {
        var at = SIMD3<Double>(), speed = SIMD3<Double>()
        mutating func step(to goal: SIMD3<Double>, stiffness: Double, damping: Double, _ h: Double) {
            speed += ((goal - at) * stiffness - speed * damping) * h
            at += speed * h
        }
        func isStill(_ size: Double) -> Bool { ChefLife.length(at) < size && ChefLife.length(speed) < size * 5 }
    }

    private(set) var face = ChefFace.of(.happy)
    /// How far the middles and the tips of the hairs are from where they rest.
    private(set) var middle = Spring(), tips = Spring()
    /// How far they lag behind a turn, in degrees around x, y and z.
    private(set) var middleTwist = Spring(), tipTwist = Spring()
    /// The body's own wobble: x leans it, y stretches it.
    private(set) var jelly = Spring()
    private(set) var clock = 0.0
    /// How ruffled the fur is, 0 to 1: small ripples run through it while it settles.
    private(set) var ruffle = 0.0

    private var mood = ChefMood.happy
    private var last = ChefPose.rest
    private var lastSpeed = SIMD3<Double>()
    private var moodAge = 100.0, nextBlink = 1.5

    var wantsBlink: Bool { clock >= nextBlink }
    /// Still enough that no frame needs drawing until the next blink or mood.
    var atRest: Bool {
        moodAge > 0.7 && middle.isStill(0.02) && tips.isStill(0.025) && middleTwist.isStill(0.4) && tipTwist.isStill(0.6)
            && jelly.isStill(0.006) && !wantsBlink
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
        // The mouth opens and closes while he talks.
        let mouthShut = mood == .talking && sin(clock * 15) + 0.5 * sin(clock * 9.3) < 0
        face.ease(to: .of(mouthShut ? .happy : mood), 1 - exp(-dt * (mood == .talking ? 26 : 13)))
        if clock > nextBlink + 0.16 { nextBlink = clock + Double.random(in: 2.2...5.6) }

        // Small steps keep the springs steady when a frame comes late.
        let steps = max(1, Int((dt / 0.006).rounded(.up)))
        let h = min(dt, 0.1) / Double(steps), rate = 1 / max(dt, 0.001)
        let turned = SIMD3(pose.pitch - last.pitch, pose.yaw - last.yaw, pose.roll - last.roll) * rate
        let bounce = (pose.squash - last.squash) * rate
        last = pose
        let wind = SIMD3(-Double(speed.dx), Double(speed.dy), 0)
        let push = Self.limit((wind - lastSpeed) * 0.00012, 0.2)
        lastSpeed = wind
        let breeze = SIMD3(sin(clock * 1.3) + 0.4 * sin(clock * 2.9), 0.35 * sin(clock * 1.9), 0) * 0.012
        let pull = Self.limit(wind * 0.00022 + SIMD3(0, bounce * 0.03, 0), 0.27) + breeze
        let drag = Self.limit(turned * -0.08, 15)
        let wobble = Self.limit(SIMD3(wind.x * 0.00005, bounce * 0.01, 0), 0.09)
        jelly.speed += push * 6
        for _ in 0..<steps {
            middle.step(to: pull, stiffness: 130, damping: 10, h)
            tips.step(to: middle.at * 1.15, stiffness: 62, damping: 4.6, h)
            middleTwist.step(to: drag, stiffness: 130, damping: 10, h)
            tipTwist.step(to: middleTwist.at * 1.1, stiffness: 62, damping: 4.6, h)
            jelly.step(to: wobble, stiffness: 210, damping: 7, h)
        }
        let stir = min(1, Self.length(tips.speed) * 0.9 + Self.length(tipTwist.speed) * 0.006)
        ruffle += (stir - ruffle) * (1 - exp(-dt * (stir > ruffle ? 14 : 2.2)))
    }

    static func length(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }
    private static func limit(_ v: SIMD3<Double>, _ most: Double) -> SIMD3<Double> {
        let size = length(v)
        return size > most ? v * (most / size) : v
    }
}
