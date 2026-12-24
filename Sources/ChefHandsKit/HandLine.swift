import Foundation
import HandCore

/// HandCore for an app that isn't written in Swift. One JSON object a line comes in, with what it asks for in `do`, and one goes out with the
/// same `id`. Only numbers and names: no picture ever gets here. The rules, the times and the order of things are HandCore's, the same as on
/// the Mac, and none of them is known to the app.
///
/// - `rules`: what the user chose. `off`: gestures he doesn't want; `screen`: [width, height] in points; and any rule by its name (`reach`, `calm`…)
/// - `see`: one picture. `at`, `width`, `hands`: each 21 places [x, y] or null, as in a mirror and in heights of the picture; `face`: [mouth x, y,
///   width]; `busy`, `stops`; `turn`: [pitch, yaw] while a nod counts, with `another` and `unsure`; `there`: whether anybody is; `clock`
/// - `reset`; `look`, `hold`, `free`: what the pointer holds on to; `mark`, `heard`, `task`, `risky`: words and what the finger was on;
///   `gate`, `open`, `cut`: where a sentence begins and ends
public final class HandLine {
    private var mind = HandMind(), head = HeadMind(), presence = Presence(), magnet = Magnet(), gate = Gate()
    private var screen = Spot(1919, 1079)
    private var trail: [(key: Int, target: Pointing.Target, at: Double)] = []
    public init() {}

    public func answer(_ line: String) -> Data {
        let asked = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
        var said = answer(asked)
        said["id"] = asked["id"] as? Int ?? 0
        return ((try? JSONSerialization.data(withJSONObject: said)) ?? Data("{}".utf8)) + Data("\n".utf8)
    }

    public func answer(_ asked: [String: Any]) -> [String: Any] {
        func number(_ key: String) -> Double? { Self.number(asked[key]) }
        func flag(_ key: String) -> Bool { asked[key] as? Bool ?? false }
        func text(_ key: String) -> String { asked[key] as? String ?? "" }
        let at = number("at") ?? 0
        switch text("do") {
        case "rules":
            rules(asked)
            return [:]
        case "see": return see(asked, at: at)
        case "reset":
            head = HeadMind(); magnet.letGo()
            return ["events": mind.reset().map(Self.words)]
        case "look":
            // What is under the finger now, or nothing. Is it what he holds on to from now on?
            let isTaken = magnet.take(Self.box(asked["box"]), at: Spot(number("x") ?? 0, number("y") ?? 0), now: at)
            return ["takes": isTaken].merging(held) { $1 }
        case "hold": return held
        case "free": magnet.letGo(); return [:]
        case "mark":
            if let key = asked["key"] as? Int, let target = Self.target(asked) { trail.append((key, target, at)); trail.removeAll { at - $0.at > 60 } }
            return [:]
        case "heard": return heard(text("text"), from: number("from") ?? 0, to: number("to") ?? 0)
        case "task":
            let targets = (asked["words"] as? [[String: Any]] ?? []).compactMap { one in Self.target(one).map { (word: one["word"] as? String ?? "", target: $0) } }
            return ["text": Pointing.task(text("text"), targets: targets)]
        case "risky": return ["risky": Quick.isRisky(text("name"))]
        case "gate":
            var said: [String: Any] = [:]
            if let (sentence, counts) = gate.take(number("level") ?? 0, seconds: number("seconds") ?? 0, now: at) { said = ["from": sentence.from, "to": sentence.to, "counts": counts] }
            (said["voice"], said["room"], said["loudest"], said["last"]) = (gate.isVoice, gate.room, gate.loudest, gate.last)
            if let began = gate.from { said["began"] = began; said["rests"] = gate.rests(0.28, now: at) }
            return said
        case "open": gate.open(); return [:]
        case "cut": gate.cut(); return [:]
        default: return ["problem": "unknown"]
        }
    }

    private func rules(_ asked: [String: Any]) {
        if let off = asked["off"] as? [String] { mind.off = Set(HandMind.Kind.allCases.filter { off.contains($0.rawValue) }) }
        if let size = Self.numbers(asked["screen"]), size.count == 2, size[0] > 1, size[1] > 1 { screen = Spot(size[0] - 1, size[1] - 1); mind.screen = size[0] / size[1] }
        for (name, rule) in Self.names { if let value = Self.number(asked[name]), value > 0 { mind.rules[keyPath: rule] = value } }
    }
    private static let names: [String: WritableKeyPath<HandMind.Rules, Double>] = ["holdPoint": \.holdPoint, "holdPalm": \.holdPalm, "holdLips": \.holdLips, "holdThumb": \.holdThumb, "holdEar": \.holdEar, "stillPoint": \.stillPoint, "stillPalm": \.stillPalm, "stillPinch": \.stillPinch, "reach": \.reach, "smallest": \.smallest, "forgives": \.forgives, "scrollFrom": \.scrollFrom, "holdGrab": \.holdGrab, "calm": \.calm, "swipeFrom": \.swipeFrom, "flickFrom": \.flickFrom, "holdWindow": \.holdWindow, "holdBefore": \.holdBefore]

    private func see(_ asked: [String: Any], at now: Double) -> [String: Any] {
        let hands = (asked["hands"] as? [[Any]] ?? []).map(Self.hand), width = Self.number(asked["width"]) ?? 16.0 / 9
        let face = Self.numbers(asked["face"]).flatMap { $0.count == 3 ? Face(mouth: Spot($0[0], $0[1]), width: $0[2]) : nil }
        var said: [String: Any] = [:]
        if let turn = Self.numbers(asked["turn"]), turn.count == 2 {
            // Another face, or two that could both be his: nobody's nod counts.
            if asked["another"] as? Bool == true { head = HeadMind() }
            if asked["unsure"] as? Bool != true, let answer = head.see(pitch: turn[0], yaw: turn[1], at: now) { said["nod"] = answer == .yes }
        }
        if let isThere = asked["there"] as? Bool, case .back(let after)? = presence.take(isThere, at: Self.number(asked["clock"]) ?? now) { said["back"] = after }
        mind.stopsFirst = asked["stops"] as? Bool ?? false
        let events = mind.see(hands, face: face, width: width, isBusy: asked["busy"] as? Bool ?? false, at: now)
        said["events"] = events.map(Self.words)
        (said["shape"], said["armed"], said["progress"], said["wantsFace"]) = (mind.shape.rawValue, mind.isArmed, mind.progress, mind.wantsFace)
        if let holding = mind.holding { said["holding"] = "\(holding)" }
        if let hand = mind.hand { said["hand"] = Joint.allCases.map { joint -> Any in hand[joint].map { [$0.x, $0.y] } ?? NSNull() } }
        // Where the ring is drawn: at the thing the pointer holds on to.
        for event in events { if case .moved(let spot) = event { let p = magnet.pulled(place(spot)); said["ring"] = [p.x, p.y] } }
        return said
    }
    private func place(_ spot: Spot) -> Spot { Spot(spot.x * screen.x, spot.y * screen.y) }
    private var held: [String: Any] { magnet.box.map { ["box": [$0.x, $0.y, $0.width, $0.height], "grip": magnet.grip] } ?? [:] }

    /// The name of an event, and its numbers.
    static func words(_ event: HandEvent) -> [Any] {
        func at(_ name: String, _ s: Spot) -> [Any] { [name, s.x, s.y] }
        switch event {
        case .armed(let s): return at("armed", s)
        case .moved(let s): return at("moved", s)
        case .disarmed: return ["disarmed"]
        case .pinched(let s): return at("pinched", s)
        case .click(let s): return at("click", s)
        case .scroll(let gone, let s): return ["scroll", gone.x, gone.y, s.x, s.y]
        case .scrollEnded: return ["scrollEnded"]
        case .grabbed(let s): return at("grabbed", s)
        case .dragged(let s): return at("dragged", s)
        case .dropped(let s): return at("dropped", s)
        case .dragLost: return ["dragLost"]
        case .menu(let s): return at("menu", s)
        case .zoom(let k): return ["zoom", k]
        case .zoomEnded: return ["zoomEnded"]
        case .stop: return ["stop"]
        case .hush: return ["hush"]
        case .yes: return ["yes"]
        case .no: return ["no"]
        case .listen: return ["listen"]
        case .swipe(let way): return ["swipe", way]
        case .flick(let way): return ["flick", way]
        case .maximize: return ["maximize"]
        case .minimize: return ["minimize"]
        }
    }

    // MARK: Words

    private func heard(_ text: String, from: Double, to: Double) -> [String: Any] {
        var said: [String: Any] = [:]
        switch Quick.of(text) {
        case .open?: said["quick"] = "open"
        case .press?: said["quick"] = "press"
        case .closeWindow?: said["quick"] = "closeWindow"
        case .minimize?: said["quick"] = "minimize"
        case .scroll(let way)?: (said["quick"], said["way"]) = ("scroll", way)
        case .handsOff?: said["quick"] = "handsOff"
        case nil: break
        }
        let seen = trail.map { (target: $0.target, at: $0.at) }
        said["words"] = Pointing.parts(of: text).map { word, part -> [String: Any] in
            guard let target = Pointing.target(at: from + (to - from) * part, in: seen), let key = trail.last(where: { $0.target == target })?.key else { return ["word": word] }
            return ["word": word, "key": key]
        }
        return said
    }

    // MARK: Reading

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    private static func numbers(_ value: Any?) -> [Double]? { (value as? [Any])?.compactMap(number) }
    private static func box(_ value: Any?) -> Magnet.Box? { numbers(value).flatMap { $0.count == 4 ? .init(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil } }
    private static func hand(_ places: [Any]) -> Hand {
        var spots: [Joint: Spot] = [:]
        for joint in Joint.allCases where joint.rawValue < places.count { if let p = numbers(places[joint.rawValue]), p.count == 2 { spots[joint] = Spot(p[0], p[1]) } }
        return Hand(spots)
    }
    private static func target(_ one: [String: Any]) -> Pointing.Target? {
        guard let x = number(one["x"]), let y = number(one["y"]) else { return nil }
        func text(_ key: String) -> String { one[key] as? String ?? "" }
        return .init(kind: text("kind"), name: text("name"), app: text("app"), window: text("window"), x: Int(x), y: Int(y))
    }
}
