import XCTest
@testable import HandCore

/// Hands drawn with numbers: a wrist, a palm of `size`, and fingers that are straight or rolled in.
func hand(_ shape: HandShape, at place: Spot = Spot(1.1, 0.7), size: Double = 0.16) -> Hand {
    var s: [Joint: Spot] = [.wrist: place]
    func up(_ x: Double, _ y: Double) -> Spot { place + Spot(x, -y) * size }
    for (i, finger) in Finger.allCases.enumerated() {
        let x = -0.3 + 0.2 * Double(i), straight = shape == .palm || (shape == .point || shape == .two) && finger == .index || shape == .two && finger == .middle
        let j = finger.joints
        s[j[0]] = up(x, finger == .middle ? 1 : 0.95)
        if straight { for k in 1...3 { s[j[k]] = up(x * (1 + 0.45 * Double(k)), 0.95 + 0.33 * Double(k)) } }
        else { (s[j[1]], s[j[2]], s[j[3]]) = (up(x, 1.25), up(x, 1.05), up(x, 0.8)) }
    }
    (s[.thumbCMC], s[.thumbMP], s[.thumbIP], s[.thumbTip]) = (up(-0.3, 0.25), up(-0.5, 0.5), up(-0.6, 0.75), shape == .palm ? up(-0.95, 0.95) : up(-0.2, 0.9))
    // A fist on its side, with the thumb up or down.
    if shape == .thumbUp || shape == .thumbDown {
        let way = shape == .thumbUp ? 1.0 : -1.0
        func side(_ x: Double, _ y: Double) -> Spot { place + Spot(x, -y * way) * size }
        for (i, finger) in Finger.allCases.enumerated() { let y = 0.3 - 0.2 * Double(i), j = finger.joints; (s[j[0]], s[j[1]], s[j[2]], s[j[3]]) = (side(0.95, y), side(1.25, y), side(1.05, y), side(0.8, y)) }
        (s[.thumbCMC], s[.thumbMP], s[.thumbIP], s[.thumbTip]) = (side(0.3, 0.25), side(0.6, 0.5), side(0.65, 0.85), side(0.68, 1.15))
    }
    if shape == .two { (s[.middlePIP], s[.middleDIP], s[.middleTip]) = (up(0.03, 1.35), up(0.17, 1.68), up(0.31, 2.0)) }
    if shape == .pinch { (s[.indexPIP], s[.indexDIP], s[.indexTip], s[.thumbTip], s[.thumbIP]) = (up(-0.5, 1.35), up(-0.7, 1.35), up(-0.8, 1.2), up(-0.85, 1.1), up(-0.75, 0.85)) }
    return Hand(s)
}

final class HandTests: XCTestCase {
    /// A little film: every step is a shape, a place and how long.
    private func play(_ steps: [(HandShape?, Spot, Double)], face: Face? = nil, busy: Bool = false, mind: inout HandMind, from start: Double = 0) -> [HandEvent] {
        var (now, events, last) = (start, [HandEvent](), steps[0].1)
        for (shape, place, seconds) in steps {
            let count = max(1, Int(seconds * 30))
            for i in 1...count {
                now += 1.0 / 30
                let here = last + (place - last) * (Double(i) / Double(count))
                events += mind.see(shape.map { [hand($0, at: here)] } ?? [], face: face, isBusy: busy, at: now)
            }
            last = place
        }
        return events
    }
    private func names(_ events: [HandEvent]) -> [String] {
        var all: [String] = []
        for event in events {
            if case .moved = event { continue }
            let name = String("\(event)".prefix { $0 != "(" })
            if all.last != name { all.append(name) }
        }
        return all
    }
    private let here = Spot(1.1, 0.7)

    func testShapes() {
        for shape in [HandShape.palm, .point, .pinch, .two, .thumbUp, .thumbDown, .other] { for size in [0.08, 0.16, 0.3] { XCTAssertEqual(hand(shape, size: size).shape(), shape, "\(shape) \(size)") } }
    }

    func testPointAndPinchIsAClickWhereThePointerWas() {
        var mind = HandMind()
        let events = play([(.point, here, 0.6), (.point, Spot(1.2, 0.65), 0.5), (.point, Spot(1.2, 0.65), 0.4), (.pinch, Spot(1.2, 0.65), 0.2), (.point, Spot(1.2, 0.65), 0.3), (nil, here, 1)], mind: &mind)
        XCTAssertEqual(names(events), ["armed", "pinched", "click", "disarmed"])
        let moved = events.compactMap { if case let .moved(s) = $0 { s } else { nil } }, clicks = events.compactMap { if case let .click(s) = $0 { s } else { nil } }
        XCTAssertGreaterThan(moved.last!.x, moved.first!.x + 0.1)
        XCTAssertLessThan(clicks[0].away(from: moved.last!), 0.02)
    }

    func testPinchAndMoveScrollsAndIsNoClick() {
        var mind = HandMind()
        let events = play([(.point, here, 0.6), (.pinch, here, 0.1), (.pinch, Spot(1.1, 0.5), 0.6), (.point, Spot(1.1, 0.5), 0.3)], mind: &mind)
        XCTAssertEqual(names(events), ["armed", "pinched", "scroll", "scrollEnded"])
        let all = events.reduce(0) { if case let .scroll(d, _) = $1 { $0 + d.y } else { $0 } }
        XCTAssertLessThan(all, -0.7)
    }

    func testAPinchThatIsHeldLongTakesTheThingAlong() {
        var mind = HandMind()
        let there = Spot(1.3, 0.6), events = play([(.point, here, 0.6), (.pinch, here, 0.8), (.pinch, there, 0.8), (.pinch, there, 0.4), (.point, there, 0.3)], mind: &mind)
        XCTAssertEqual(names(events), ["armed", "pinched", "grabbed", "dragged", "dropped"])
        let from = events.compactMap { if case let .grabbed(s) = $0 { s } else { nil } }[0], to = events.compactMap { if case let .dropped(s) = $0 { s } else { nil } }[0]
        XCTAssertGreaterThan(to.x, from.x + 0.1); XCTAssertLessThan(to.y, from.y)
        mind = HandMind(); mind.off = [.drag]
        XCTAssertEqual(names(play([(.point, here, 0.6), (.pinch, here, 1.2), (.point, here, 0.3)], mind: &mind)), ["armed", "pinched"])
    }

    func testAHandThatGoesAwayWhileItHoldsDropsNothing() {
        var mind = HandMind()
        XCTAssertEqual(names(play([(.point, here, 0.6), (.pinch, here, 0.8), (.pinch, Spot(1.3, 0.6), 0.5), (nil, here, 1)], mind: &mind)), ["armed", "pinched", "grabbed", "dragged", "dragLost", "disarmed"])
        mind = HandMind()
        var events = play([(.point, here, 0.6), (.pinch, here, 0.8), (.pinch, Spot(1.2, 0.6), 0.5)], mind: &mind)
        events += play([(.pinch, Spot(1.2, 0.6), 0.1)], busy: true, mind: &mind, from: 1.9)
        XCTAssertEqual(names(events).suffix(2), ["dragLost", "disarmed"], "his own mouse goes first")
    }

    func testOneUnclearPictureInAMoveDropsNothing() {
        var mind = HandMind()
        let there = Spot(1.3, 0.6), events = play([(.point, here, 0.6), (.pinch, here, 0.8), (.pinch, there, 0.5), (.point, there, 0.04), (.pinch, there, 0.3), (.other, there, 0.1), (.pinch, there, 0.2)], mind: &mind)
        XCTAssertEqual(names(events), ["armed", "pinched", "grabbed", "dragged"])
        XCTAssertEqual(names(play([(.palm, there, 1.5)], mind: &mind, from: 2.6)), ["dropped", "disarmed"], "and the open hand that dropped it stops nobody")
    }

    func testTwoFingersAreTheOtherButtonOnceAndWhereItPointed() {
        var mind = HandMind()
        let events = play([(.point, here, 0.8), (.two, here, 1.2), (.point, here, 0.5)], mind: &mind)
        XCTAssertEqual(names(events), ["armed", "menu"])
        let last = events.compactMap { if case let .moved(s) = $0 { s } else { nil } }, menu = events.compactMap { if case let .menu(s) = $0 { s } else { nil } }
        XCTAssertEqual(menu.count, 1); XCTAssertLessThan(menu.first?.away(from: last.last!) ?? 9, 0.02)
        mind = HandMind()
        XCTAssertEqual(play([(.two, here, 2)], mind: &mind), [], "a sign in talk")
        mind = HandMind()
        XCTAssertFalse(names(play([(.point, here, 0.8), (.two, here, 0.15), (.point, here, 0.5)], mind: &mind)).contains("menu"))
    }

    // MARK: The window, and a push up or down

    func testAFistThatOpensFillsTheScreenAfterASecondAndAnOpenHandThatClosesPutsItDown() {
        var mind = HandMind()
        XCTAssertEqual(names(play([(.other, here, 0.6), (.palm, here, 1.3), (nil, here, 1)], mind: &mind)), ["maximize"], "and it stops nobody")
        mind = HandMind()
        XCTAssertEqual(names(play([(.palm, here, 0.4), (.other, here, 1.3), (nil, here, 1)], mind: &mind)), ["minimize"])
        // On the way back of the hand nothing happens, and later the other one works.
        mind = HandMind()
        XCTAssertEqual(names(play([(.other, here, 0.6), (.palm, here, 1.4), (.other, here, 1), (nil, here, 1)], mind: &mind)), ["maximize"])
        mind = HandMind()
        XCTAssertEqual(names(play([(.palm, here, 0.4), (.other, here, 1.3), (.other, here, 1.6), (.palm, here, 1.2)], mind: &mind)), ["minimize", "maximize"])
        // Straight from pointing.
        mind = HandMind()
        XCTAssertEqual(names(play([(.point, here, 0.6), (.other, here, 0.7), (.palm, here, 1.3)], mind: &mind)), ["armed", "disarmed", "maximize"])
    }

    func testGoingBackWithinTheSecondIsNo() {
        for (a, b) in [(HandShape.other, HandShape.palm), (.palm, .other)] {
            var mind = HandMind()
            let events = play([(a, here, 0.4), (b, here, 0.7), (a, here, 0.5), (nil, here, 1)], mind: &mind)
            XCTAssertFalse(names(events).contains("maximize")); XCTAssertFalse(names(events).contains("minimize"))
            mind = HandMind()
            let gone = play([(a, here, 0.4), (b, here, 0.7), (nil, here, 1)], mind: &mind)
            XCTAssertFalse(names(gone).contains("maximize")); XCTAssertFalse(names(gone).contains("minimize"))
            // One unclear picture is no way back.
            mind = HandMind()
            XCTAssertEqual(names(play([(a, here, 0.4), (b, here, 0.5), (.two, here, 0.1), (b, here, 0.7)], mind: &mind)).filter { $0 != "stop" }.count, 1)
        }
        var mind = HandMind()
        XCTAssertEqual(play([(.other, here, 0.5), (.palm, here, 0.6)], mind: &mind), []); XCTAssertEqual(mind.holding, .maximize); XCTAssertEqual(mind.progress, 0.55, accuracy: 0.1)
    }

    func testAPalmStopsAtOnceWhileThereIsSomethingToStop() {
        var mind = HandMind(); mind.stopsFirst = true
        var events = play([(.other, here, 0.6), (.palm, here, 0.5)], mind: &mind)
        XCTAssertEqual(names(events), ["stop"])
        // He has stopped, and the hand closes and goes down.
        mind.stopsFirst = false
        events = play([(.palm, here, 0.3), (.other, here, 1.2), (nil, here, 1)], mind: &mind, from: 1.1)
        XCTAssertEqual(events, [])
        mind = HandMind(); mind.off = [.maximize, .minimize]
        XCTAssertEqual(names(play([(.other, here, 0.6), (.palm, here, 1.5), (.other, here, 1.5)], mind: &mind)), ["stop"])
        mind = HandMind()
        XCTAssertEqual(names(play([(.other, here, 0.6), (.palm, here, 1.5)], busy: true, mind: &mind)), ["stop"], "his own mouse goes first")
    }

    func testTheHandThatDropsAThingMovesNoWindow() {
        var mind = HandMind()
        let there = Spot(1.3, 0.6), events = play([(.point, here, 0.6), (.pinch, here, 0.8), (.pinch, there, 0.5), (.palm, there, 0.6), (.other, there, 0.6), (nil, there, 1)], mind: &mind)
        XCTAssertFalse(names(events).contains("minimize"), "\(names(events))"); XCTAssertTrue(names(events).contains("dropped"))
    }

    private func ways(_ events: [HandEvent]) -> [Int] { events.compactMap { if case let .flick(way) = $0 { way } else { nil } } }

    func testAPushUpOrDownTurnsThePage() {
        let up = Spot(1.1, 0.45), down = Spot(1.1, 0.95)
        var mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, here, 0.3), (.palm, up, 0.2), (.palm, up, 0.3), (nil, up, 1)], mind: &mind)), [1])
        mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, here, 0.3), (.palm, down, 0.2), (.palm, down, 0.4), (nil, down, 1)], mind: &mind)), [-1])
        // Three in a row, and the ways back are none.
        for (end, way) in [(up, 1), (down, -1)] {
            mind = HandMind()
            var steps: [(HandShape?, Spot, Double)] = [(.palm, here, 0.3)]
            for _ in 0..<3 { steps += [(.palm, end, 0.2), (.palm, end, 0.15), (.palm, here, 0.25), (.palm, here, 0.1)] }
            XCTAssertEqual(ways(play(steps, mind: &mind)), [way, way, way])
        }
        // Up, and then down from there after a rest.
        mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, here, 0.3), (.palm, up, 0.2), (.palm, up, 1), (.palm, here, 0.2), (.palm, here, 0.3)], mind: &mind)), [1, -1])
        mind = HandMind(); mind.off = [.flick]
        XCTAssertEqual(ways(play([(.palm, here, 0.3), (.palm, up, 0.2), (.palm, up, 0.3)], mind: &mind)), [])
    }

    /// The place `sizes` hands above `here`.
    private func above(_ sizes: Double) -> Spot { Spot(1.1, 0.7 - sizes * 0.16) }

    func testSmallAndQuickPushesCountToo() {
        for way in [1, -1] {
            for (far, push, stay, back, rest) in [(0.95, 0.17, 0.1, 0.35, 0.1), (0.95, 0.13, 0.07, 0.25, 0.07), (1.3, 0.13, 0.04, 0.25, 0.04), (1.7, 0.35, 0.15, 0.5, 0.2), (1.7, 0.2, 0.7, 0.4, 0.5)] {
                var mind = HandMind(), steps: [(HandShape?, Spot, Double)] = [(.palm, here, 0.5)]
                let end = above(far * Double(way))
                for _ in 0..<4 { steps += [(.palm, end, push), (.palm, end, stay), (.palm, here, back), (.palm, here, rest)] }
                XCTAssertEqual(ways(play(steps + [(.palm, here, 0.5)], mind: &mind)), [way, way, way, way], "\(way): \(far) in \(push)")
            }
        }
    }

    func testPushesInADarkRoom() {
        // The camera gives only half of its pictures then.
        for (far, push) in [(0.95, 0.2), (1.3, 0.13), (1.7, 0.3), (-0.95, 0.2), (-1.3, 0.13)] {
            var mind = HandMind(), found: [HandEvent] = []
            for i in 0..<57 {
                let t = Double(i) / 15 - 0.6, part = t.truncatingRemainder(dividingBy: 0.8), y = t < 0 ? 0 : part < push ? part / push : part < push + 0.12 ? 1 : part < push + 0.42 ? 1 - (part - push - 0.12) / 0.3 : 0
                found += mind.see([hand(.palm, at: above(far * y))], at: Double(i) / 15)
            }
            XCTAssertEqual(ways(found), Array(repeating: far > 0 ? 1 : -1, count: 4), "\(far) in \(push)")
        }
    }

    /// Pushes with a soft beginning and end: `far` sizes in `push` seconds, `stay` there (not seen if `out`), and back.
    private func soft(_ far: Double, _ push: Double, stay: Double, out: Bool = false, rest: Double, rate: Double, shift: Double) -> [Int] {
        var mind = HandMind(), found: [HandEvent] = []
        let back = 0.3, whole = push + stay + back + rest
        func ease(_ x: Double) -> Double { let u = max(0, min(1, x)); return u * u * (3 - 2 * u) }
        for i in 0..<Int((0.6 + whole * 4) * rate) {
            let t = (Double(i) + shift) / rate - 0.6, part = t.truncatingRemainder(dividingBy: whole)
            let y = t < 0 ? 0 : part < push + stay ? ease(part / push) : 1 - ease((part - push - stay) / back)
            found += mind.see(out && far * y > 2 ? [] : [hand(.palm, at: above(far * y))], at: Double(i) / rate)
        }
        return ways(found)
    }

    func testVeryQuickPushesAndOnesThatLeaveThePicture() {
        for shift in [0.0, 0.25, 0.5, 0.75] {
            XCTAssertEqual(soft(2.5, 0.15, stay: 0.12, rest: 0.1, rate: 15, shift: shift), [1, 1, 1, 1], "\(shift)")
            for rate in [15.0, 30] { XCTAssertEqual(soft(2.5, 0.2, stay: 0.35, out: true, rest: 0.1, rate: rate, shift: shift), [1, 1, 1, 1], "out, \(rate), \(shift)") }
        }
    }

    func testAPushBesideTheHeadListensToNobody() {
        let face = Face(mouth: Spot(0.8, 0.6), width: 0.35)
        var mind = HandMind()
        let events = play([(.palm, Spot(1.05, 0.8), 0.5), (.palm, Spot(1.05, 0.58), 0.2), (.palm, Spot(1.05, 0.58), 4), (.palm, Spot(1.05, 0.8), 0.3)], face: face, mind: &mind)
        XCTAssertEqual(ways(events), [1]); XCTAssertFalse(events.contains(.listen))
    }

    func testTheWayBackIsNeverAPush() {
        for way in [1.0, -1] {
            func at(_ sizes: Double) -> Spot { above(sizes * way) }
            for (name, steps, count) in [
                ("a second one that is too small", [(at(1.3), 0.17), (at(1.3), 0.1), (here, 0.35), (here, 0.05), (at(0.6), 0.12), (at(0.6), 0.04), (at(-0.2), 0.15), (at(-0.2), 0.5)], 1),
                ("a long stay", [(at(1.7), 0.2), (at(1.7), 2.8), (here, 0.45), (here, 0.5)], 1),
                ("a stop on the way back", [(at(1.5), 0.2), (at(1.5), 0.1), (at(0.8), 0.15), (at(0.78), 0.07), (here, 0.15), (here, 0.5)], 1)] as [(String, [(Spot, Double)], Int)] {
                var mind = HandMind()
                XCTAssertEqual(ways(play([(.palm, here, 0.6)] + steps.map { (.palm, $0.0, $0.1) }, mind: &mind)), Array(repeating: Int(way), count: count), "\(way): \(name)")
            }
        }
        // Out at the top, and in again.
        var mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, here, 0.6), (.palm, above(1.8), 0.2), (nil, above(1.8), 0.5), (.palm, above(1.8), 0.2), (.palm, here, 0.35), (.palm, here, 0.5)], mind: &mind)), [1])
    }

    func testAPushThatSwingsBackFirst() {
        for way in [1.0, -1] {
            var mind = HandMind()
            XCTAssertEqual(ways(play([(.palm, here, 0.6), (.palm, above(-0.3 * way), 0.1), (.palm, above(1.2 * way), 0.18), (.palm, above(1.2 * way), 0.4)], mind: &mind)), [Int(way)])
        }
    }

    func testAnotherHandOrARingOfTwoFingersPushesNothing() {
        var mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, here, 0.6), (.palm, Spot(1.3, 0.3), 0.03), (.palm, Spot(1.3, 0.3), 0.5)], mind: &mind)), [])
        mind = HandMind()
        var found: [HandEvent] = []
        for i in 0..<40 {
            var one = hand(.palm, at: above(i < 20 ? 0 : min(1.3, Double(i - 20) * 0.2)))
            one.spots[.thumbTip] = one[.indexTip]! + Spot(0.01, 0)
            found += mind.see([one], at: Double(i) / 30)
        }
        XCTAssertEqual(ways(found), [])
    }

    func testAFistThatOpensWhileItMovesStillFillsTheScreen() {
        var mind = HandMind()
        XCTAssertEqual(names(play([(.other, here, 0.6), (.palm, above(0.6), 0.1), (.palm, above(0.6), 1.6)], mind: &mind)), ["maximize"])
    }

    /// The wrist stays and the fingers go over: 0 is an upright hand, 1 one whose fingers point to the side and a little down.
    private func bent(_ part: Double, at place: Spot = Spot(1.1, 0.8)) -> Hand {
        var one = hand(.palm, at: place, size: 0.28)
        let turn = part * 1.85
        for finger in Finger.allCases {
            let base = one[finger.joints[0]]!, low = place + (base - place) * (1 - 0.4 * part)
            for joint in finger.joints {
                let d = one[joint]! - base
                one.spots[joint] = low + Spot(d.x * cos(turn) + d.y * sin(turn), d.y * cos(turn) - d.x * sin(turn))
            }
        }
        return one
    }
    /// Again and again from the wrist: quickly there and slowly back.
    private func flips(up: Bool, there: Double, back: Double, stay: Double = 0.2, rest: Double = 0.1, count: Int = 5, rate: Double = 30, mind: inout HandMind) -> [HandEvent] {
        var found: [HandEvent] = []
        let whole = there + stay + back + rest
        for i in 0..<Int((0.5 + whole * Double(count)) * rate) {
            let t = Double(i) / rate - 0.5, part = t.truncatingRemainder(dividingBy: whole)
            let gone = t < 0 ? 0 : part < there ? part / there : part < there + stay ? 1 : max(0, 1 - (part - there - stay) / back)
            found += mind.see([bent(up ? 1 - gone : gone)], at: Double(i) / rate)
        }
        return found
    }

    func testPushesFromTheWrist() {
        for up in [true, false] {
            for (there, back, rate) in [(0.2, 0.6, 30.0), (0.15, 0.5, 30), (0.2, 0.8, 30), (0.2, 0.6, 15)] {
                var mind = HandMind()
                XCTAssertEqual(ways(flips(up: up, there: there, back: back, rate: rate, mind: &mind)), Array(repeating: up ? 1 : -1, count: 5), "\(up) \(there) \(back) \(rate)")
            }
            // Slowly there and back: that is only a hand that moves.
            var mind = HandMind()
            XCTAssertEqual(ways(flips(up: up, there: 0.7, back: 0.7, mind: &mind)), [], "slowly")
        }
    }

    func testTwoUpAndThenTwoDownFromTheWrist() {
        // (until when, how far over): two quick ones up, a rest up there, and two quick ones down with a slow way in between.
        let keys: [(Double, Double)] = [(0.6, 1), (0.8, 0), (1.05, 0), (1.7, 1), (1.8, 1), (2.0, 0), (3.2, 0), (3.4, 1), (3.65, 1), (4.35, 0), (4.6, 0), (4.8, 1), (5.4, 1)]
        for rate in [15.0, 24, 30] {
            var mind = HandMind(), found: [HandEvent] = []
            for i in 0..<Int(5.4 * rate) {
                let t = Double(i) / rate, k = keys.firstIndex { $0.0 > t } ?? keys.count - 1
                let u = k == 0 ? 1 : (t - keys[k - 1].0) / (keys[k].0 - keys[k - 1].0), from = k == 0 ? 1 : keys[k - 1].1
                found += mind.see([bent(from + (keys[k].1 - from) * u * u * (3 - 2 * u))], at: t)
            }
            XCTAssertEqual(ways(found), [1, 1, -1, -1], "\(rate)")
        }
    }

    func testTheWayBackFromTheWristIsNeverAPush() {
        for up in [true, false] { for stay in [0.1, 0.4, 0.8] { for back in [0.35, 0.5] { for rate in [24.0, 30] {
            var mind = HandMind()
            XCTAssertEqual(ways(flips(up: up, there: 0.17, back: back, stay: stay, rest: 0.4, count: 3, rate: rate, mind: &mind)), Array(repeating: up ? 1 : -1, count: 3), "\(up) \(stay) \(back) \(rate)")
        } } } }
    }

    func testAHandThatComesOrGoesWithALooseWristPushesNothing() {
        // The end of being raised, seen only when the fingers go up.
        var mind = HandMind(), found: [HandEvent] = []
        for i in 0..<30 { found += mind.see([bent(max(0, 1 - Double(i) / 5), at: Spot(1.1, 0.8 + max(0, 0.08 - Double(i) * 0.016)))], at: Double(i) / 30) }
        XCTAssertEqual(ways(found), [], "raised")
        // Taken down in half a second, and the wrist gives way first.
        for loose in [0.4, 0.6] { for down in [0.4, 0.5, 0.6] {
            mind = HandMind(); found = []
            for i in 0..<60 {
                let t = max(0, Double(i) / 30 - 0.7), part = min(1, t / down), low = 0.7 + part * 0.6
                found += low > 1.2 ? mind.see([], at: Double(i) / 30) : mind.see([bent(min(1, t / 0.2) * loose, at: Spot(1.1, low))], at: Double(i) / 30)
            }
            XCTAssertEqual(ways(found), [], "taken down, \(loose) \(down)")
        } }
    }

    func testAHandThatOpensOrClosesQuicklyPushesNothing() {
        // The fingers roll in, and out again, in a tenth of a second.
        let open = hand(.palm, at: here), closed = hand(.other, at: here)
        for opens in [true, false] {
            var mind = HandMind(), found: [HandEvent] = []
            for i in 0..<60 {
                let part = max(0, min(1, (Double(i) - 20) / 4)), to = opens ? part : 1 - part
                var one = open
                for joint in Joint.allCases { one.spots[joint] = closed[joint]! + (open[joint]! - closed[joint]!) * to }
                found += mind.see([one], at: Double(i) / 30)
            }
            XCTAssertEqual(ways(found), [], "opens: \(opens)")
        }
    }

    func testUpAndDownInTurn() {
        for way in [1, -1] {
            var mind = HandMind(), steps: [(HandShape?, Spot, Double)] = [(.palm, here, 0.5)]
            for _ in 0..<2 { steps += [(.palm, above(1.4 * Double(way)), 0.2), (.palm, above(1.4 * Double(way)), 0.4), (.palm, here, 0.2), (.palm, here, 0.4)] }
            XCTAssertEqual(ways(play(steps, mind: &mind)), [way, -way, way, -way])
        }
    }

    func testFingersThatAreUnclearInTheMiddleOfAPush() {
        var mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, here, 0.5), (.palm, above(0.3), 0.07), (.other, above(1.3), 0.14), (.palm, above(1.3), 0.4)], mind: &mind)), [1])
        // A fist or a finger that goes up is no push.
        for shape in [HandShape.other, .point, .pinch] {
            mind = HandMind()
            XCTAssertEqual(ways(play([(shape, here, 0.5), (shape, above(1.3), 0.2), (shape, above(1.3), 0.4)], mind: &mind)), [], "\(shape)")
        }
    }

    func testAHandThatTalksTurnsNoPage() {
        // Up and down all the time, a little or slowly.
        for (far, time) in [(0.4, 0.15), (0.5, 0.2), (1.2, 0.6)] {
            var mind = HandMind(), steps: [(HandShape?, Spot, Double)] = [(.palm, here, 0.5)]
            for _ in 0..<5 { steps += [(.palm, above(far), time), (.palm, here, time)] }
            XCTAssertEqual(ways(play(steps, mind: &mind)), [], "\(far) in \(time)")
        }
    }

    func testAHandThatIsRaisedOrTakenDownTurnsNoPage() {
        let low = Spot(1.1, 1.05), out = Spot(1.1, 1.4)
        var mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, low, 0.03), (.palm, here, 0.3), (.palm, here, 1)], mind: &mind)), [], "raised")
        mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, here, 0.6), (.palm, out, 0.4), (nil, out, 1)], mind: &mind)), [], "taken down")
        mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, here, 0.4), (.palm, Spot(1.1, 0.4), 1.6), (.palm, here, 1.6)], mind: &mind)), [], "slowly")
        mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, here, 0.3), (.palm, Spot(1.45, 0.62), 0.2), (.palm, Spot(1.45, 0.62), 0.3)], mind: &mind)), [], "to the side")
        mind = HandMind(); mind.stopsFirst = true
        XCTAssertEqual(ways(play([(.palm, here, 0.3), (.palm, Spot(1.1, 0.45), 0.2), (.palm, Spot(1.1, 0.45), 0.3)], mind: &mind)), [], "while there is something to stop")
    }

    func testAHandThatWentAwayInTheMiddleBeginsAgain() {
        // Taken away while the ring runs, and there again later.
        for (a, b) in [(HandShape.other, HandShape.palm), (.palm, .other)] {
            var mind = HandMind()
            let events = play([(a, here, 0.4), (b, here, 0.5), (nil, here, 2), (b, here, 0.3)], mind: &mind)
            XCTAssertFalse(names(events).contains("maximize")); XCTAssertFalse(names(events).contains("minimize"))
        }
        // Taken down, and raised again a minute later.
        var mind = HandMind()
        let out = Spot(1.1, 1.4), before = play([(.palm, here, 0.6), (.palm, out, 0.4), (nil, out, 1)], mind: &mind)
        XCTAssertEqual(ways(before), [])
        XCTAssertEqual(ways(play([(.palm, here, 1)], mind: &mind, from: 60)), [])
        // The way down ends as a fist.
        mind = HandMind()
        XCTAssertEqual(ways(play([(.palm, here, 0.6), (.palm, Spot(1.1, 1.0), 0.15), (.other, Spot(1.1, 1.1), 0.5), (.palm, Spot(1.1, 1.1), 0.5)], mind: &mind)), [])
    }

    func testAnOpenHandAlwaysStopsHim() {
        // Waved at him while he works.
        var mind = HandMind(); mind.stopsFirst = true
        XCTAssertEqual(names(play([(.palm, here, 0.2), (.palm, Spot(1.5, 0.68), 0.25), (.palm, Spot(1.5, 0.68), 0.7)], mind: &mind)), ["stop"])
        // Up already when he begins: after a push, a window, or nothing at all.
        for first in [[(HandShape?.some(.palm), here, 0.3), (.palm, Spot(1.1, 0.45), 0.2), (.palm, Spot(1.1, 0.45), 0.3)], [(.other, here, 0.6), (.palm, here, 1.4)], [(.palm, here, 1)]] {
            mind = HandMind()
            _ = play(first, mind: &mind); mind.stopsFirst = true
            XCTAssertEqual(play([(.palm, first.last!.1, 2)], mind: &mind, from: 3), [.stop])
        }
        // The hand that drops something while he works stays open a moment for that, and then it is a stop.
        mind = HandMind(); mind.stopsFirst = true
        let carried = play([(.point, here, 0.6), (.pinch, here, 0.8), (.pinch, Spot(1.3, 0.6), 0.5), (.palm, Spot(1.3, 0.6), 0.8)], mind: &mind)
        XCTAssertFalse(names(carried).contains("stop"))
        XCTAssertEqual(names(play([(.palm, Spot(1.3, 0.6), 1.5)], mind: &mind, from: 2.7)), ["stop"])
        // Beside the head.
        let face = Face(mouth: Spot(0.8, 0.55), width: 0.35)
        mind = HandMind(); mind.stopsFirst = true
        XCTAssertEqual(names(play([(.palm, Spot(1.02, 0.55), 1.5)], face: face, mind: &mind)), ["stop"])
    }

    func testThumbs() {
        for (shape, name) in [(HandShape.thumbUp, "yes"), (.thumbDown, "no")] {
            var mind = HandMind()
            XCTAssertEqual(names(play([(shape, here, 2)], mind: &mind)), [name])
            mind = HandMind()
            XCTAssertEqual(play([(shape, here, 2)], mind: &mind).count, 1)
            mind = HandMind()
            XCTAssertEqual(play([(shape, here, 0.3), (.other, here, 0.5)], mind: &mind), [])
        }
    }

    func testBothHandsMakeItLarger() {
        var mind = HandMind(), events: [HandEvent] = []
        func both(_ apart: Double, _ shape: HandShape = .pinch) -> [Hand] { [hand(shape, at: Spot(0.9 - apart / 2, 0.7)), hand(shape, at: Spot(0.9 + apart / 2, 0.7))] }
        for i in 0..<15 { events += mind.see(both(0.5), at: Double(i) / 30) }
        for i in 15..<45 { events += mind.see(both(0.5 + 0.5 * Double(i - 15) / 30), at: Double(i) / 30) }
        for i in 45..<60 { events += mind.see(both(1), at: Double(i) / 30) }
        for i in 60..<90 { events += mind.see(both(1, .other), at: Double(i) / 30) }
        XCTAssertEqual(names(events), ["zoom", "zoomEnded"])
        var tear = HandMind()
        XCTAssertEqual((0..<30).flatMap { i in tear.see([hand(.pinch, at: Spot(0.8 - Double(i) * 0.02, 0.7)), hand(.pinch, at: Spot(1.1 + Double(i) * 0.02, 0.7))], at: Double(i) / 30) }, [], "bread that is torn")
        var two = HandMind()
        XCTAssertEqual((0..<30).flatMap { i in two.see([hand(.pinch, at: Spot(0.5, 0.7), size: 0.1), hand(.pinch, at: Spot(1.2, 0.7), size: 0.2)], at: Double(i) / 30) }, [], "two people")
        XCTAssertEqual(events.reduce(1) { if case let .zoom(k) = $1 { $0 * k } else { $0 } }, 2, accuracy: 0.1)
        mind = HandMind()
        XCTAssertEqual((0..<30).flatMap { mind.see([hand(.pinch, at: Spot(0.6, 0.7)), hand(.other, at: Spot(1.2, 0.7))], at: Double($0) / 30) }, [])
    }

    /// Every hand with its own shape, one of them always a little earlier, again and again.
    func testLargerAndSmallerWorkEveryTime() {
        for late in [0.0, 0.1, 0.35, 0.6] {
            var mind = HandMind(), events: [HandEvent] = [], now = 0.0
            func both(_ a: HandShape, _ b: HandShape, _ apart: Double, _ to: Double, _ seconds: Double) {
                let count = max(1, Int((seconds * 30).rounded()))
                for i in 1...count { now += 1.0 / 30; let d = apart + (to - apart) * Double(i) / Double(count); events += mind.see([hand(a, at: Spot(0.9 - d / 2, 0.7)), hand(b, at: Spot(0.9 + d / 2, 0.7))], at: now) }
            }
            both(.point, .other, 0.35, 0.35, 0.8)
            for turn in 0..<4 {
                let (from, to) = turn % 2 == 0 ? (0.35, 0.9) : (0.9, 0.35)
                if late > 0 { both(.pinch, .other, from, from, late) }
                both(.pinch, .pinch, from, from, 0.12)
                both(.pinch, .pinch, from, to, 0.6)
                both(.point, .point, to, to, 0.9)
            }
            let zooms = names(events).filter { $0 == "zoom" }.count, all = events.reduce(1) { if case let .zoom(k) = $1 { $0 * k } else { $0 } }
            XCTAssertEqual(zooms, 4, "\(late)"); XCTAssertEqual(all, 1, accuracy: 0.25, "there and back")
            XCTAssertFalse(names(events).contains("dropped"), "\(late)"); XCTAssertFalse(names(events).contains("scroll"), "\(late)")
        }
        // One hand stays closed and only the other one opens, goes back and closes again; and a hand that was loose for long before the first time.
        func loose(_ at: Spot) -> Hand { var h = hand(.pinch, at: at); h.spots[.thumbTip] = h[.indexTip]! + Spot(0.42 * h.size, 0); return h }
        var one = HandMind(), all: [HandEvent] = [], time = 0.0
        func step(_ seconds: Double, _ a: (Spot) -> Hand, _ b: (Spot) -> Hand, _ from: Double, _ to: Double) {
            let count = Int((seconds * 30).rounded())
            for i in 1...count { time += 1.0 / 30; let d = from + (to - from) * Double(i) / Double(count); all += one.see([a(Spot(0.9 - d / 2, 0.7)), b(Spot(0.9 + d / 2, 0.7))], at: time) }
        }
        let closed: (Spot) -> Hand = { hand(.pinch, at: $0) }, fist: (Spot) -> Hand = { hand(.other, at: $0) }
        step(3, loose, fist, 0.35, 0.35); step(0.4, closed, closed, 0.35, 0.35); step(2, closed, closed, 0.35, 0.8)
        XCTAssertEqual(names(all).filter { $0 == "zoom" }.count, 1, "loose fingers before")
        step(0.5, closed, fist, 0.8, 0.4); step(0.3, closed, closed, 0.4, 0.4); step(0.6, closed, closed, 0.4, 0.8)
        XCTAssertEqual(names(all).filter { $0 == "zoom" }.count, 2, "only one of them opened")
        // Bread that is torn, slower and quicker.
        for speed in [2.5, 4, 7.5] {
            var mind = HandMind()
            let all = (0..<40).flatMap { i in let d = 0.35 + Double(i) / 30 * speed * 0.16; return mind.see([hand(.pinch, at: Spot(0.9 - d / 2, 0.7)), hand(.pinch, at: Spot(0.9 + d / 2, 0.7))], at: Double(i) / 30) }
            XCTAssertEqual(all, [], "\(speed)")
        }
        // Both pinch for a moment and open again: no click, no hold.
        for held in [0.2, 0.25] {
            var mind = HandMind(), all: [HandEvent] = [], now = 0.0
            for (a, b, seconds) in [(HandShape.point, HandShape.palm, 0.8), (.pinch, .pinch, held), (.point, .palm, 0.5)] { for _ in 0..<Int(seconds * 30) { now += 1.0 / 30; all += mind.see([hand(a, at: Spot(1.2, 0.7), size: 0.17), hand(b, at: Spot(0.6, 0.7))], at: now) } }
            XCTAssertFalse(names(all).contains("click"), "\(held)"); XCTAssertFalse(names(all).contains("grabbed"))
        }
        // The other hand holds a cup all the time: one hand still takes things along.
        var cup = HandMind(), taken: [HandEvent] = [], then = 0.0
        for (shape, x, seconds) in [(HandShape.point, 1.2, 3.0), (.pinch, 1.2, 0.8), (.pinch, 1.45, 0.6), (.point, 1.45, 0.4)] { for _ in 0..<Int(seconds * 30) { then += 1.0 / 30; taken += cup.see([hand(shape, at: Spot(x == 1.45 ? min(1.45, (cup.hand?.middle?.x ?? x) + 0.03) : x, 0.7), size: 0.17), hand(.pinch, at: Spot(0.5, 0.7))], at: then) } }
        XCTAssertTrue(names(taken).contains("grabbed"), "\(names(taken))"); XCTAssertFalse(names(taken).contains("zoom"))
        // A thing that is really on its way stays with its hand.
        var mind = HandMind(), events = play([(.point, here, 0.6), (.pinch, here, 0.8), (.pinch, Spot(1.35, 0.6), 0.5)], mind: &mind)
        for i in 1...30 { events += mind.see([hand(.pinch, at: Spot(1.35, 0.6)), hand(.pinch, at: Spot(0.7, 0.6))], at: 1.9 + Double(i) / 30) }
        XCTAssertFalse(names(events).contains("zoom")); XCTAssertFalse(names(events).contains("dragLost"))
    }

    /// The same hand, turned around its wrist: 90 is flat to the right.
    private func leant(_ one: Hand, _ degrees: Double) -> Hand {
        let w = one[.wrist]!, (c, s) = (cos(degrees * .pi / 180), sin(degrees * .pi / 180))
        return Hand(one.spots.mapValues { let d = $0 - w; return w + Spot(d.x * c - d.y * s, d.x * s + d.y * c) })
    }

    func testAFlatHandPointsToo() {
        for way in [-1.0, 1] {
            XCTAssertEqual(leant(hand(.point), 90 * way).lean!, 90 * way, accuracy: 12)
            var mind = HandMind(), events: [HandEvent] = [], now = 0.0
            // Upright, then flat, then a little down.
            for i in 0..<90 { now += 1.0 / 30; events += mind.see([leant(hand(.point), way * min(105, max(0, Double(i - 20) * 2.5)))], at: now) }
            XCTAssertEqual(names(events), ["armed"], "\(way)")
            mind = HandMind(); events = []
            for i in 0..<30 { events += mind.see([leant(hand(.point), way * 80)], at: Double(i) / 30) }
            XCTAssertEqual(names(events), ["armed"], "begins flat")
            mind = HandMind(); events = []
            for i in 0..<60 { events += mind.see([leant(hand(.point), way * 140)], at: Double(i) / 30) }
            XCTAssertEqual(events, [], "a hand that hangs down")
        }
    }

    func testACornerThatHidesTheWristKeepsThePointer() {
        for way in [-1.0, 1] {
            var mind = HandMind(), events: [HandEvent] = [], jump = 0.0, last: Spot?
            for i in 0..<100 {
                var one = leant(hand(.point, at: Spot(1.1 + way * Double(min(i, 70)) * 0.006, 0.75)), -way * 75)
                if i > 45 { for joint in [Joint.wrist, .thumbCMC] { one.spots[joint] = nil } }
                for event in mind.see([one], at: Double(i) / 30) { events.append(event); if case let .moved(s) = event { if let last { jump = max(jump, last.away(from: s)) }; last = s } }
            }
            XCTAssertEqual(names(events), ["armed"], "\(way)"); XCTAssertLessThan(jump, 0.05)
        }
        // He waits in the corner for long, and then clicks.
        var mind = HandMind(), events: [HandEvent] = []
        for i in 0..<240 {
            var h = hand(i > 200 && i < 206 ? .pinch : .point)
            if i > 30 { h.spots[.wrist] = nil }
            events += mind.see([h], at: Double(i) / 30)
        }
        XCTAssertEqual(names(events), ["armed", "pinched", "click"])
        // Never seen whole: a straight finger says where the wrist is.
        var one = hand(.point); let wrist = one[.wrist]!, size = one.size
        one.spots[.wrist] = nil
        XCTAssertLessThan(one.whole(like: nil)[.wrist]!.away(from: wrist), size * 0.5)
        var fist = hand(.other); fist.spots[.wrist] = nil
        XCTAssertNil(fist.whole(like: nil)[.wrist])
    }

    /// Who holds the open hand up a little longer, and then pushes it, meant the push. Who stopped Chef with it, or only rests, takes it away.
    func testAPalmThatRestedCanStillPush() {
        for way in [1.0, -1] {
            for rest in [0.6, 1.0, 1.8] {
                var mind = HandMind()
                let there = Spot(1.1 + 0.4 * way, 0.7)
                XCTAssertEqual(play([(.palm, here, rest), (.palm, there, 0.25), (.palm, there, 0.3), (.palm, here, 0.3), (.palm, here, 0.3)], mind: &mind), [.stop, .swipe(Int(way))], "\(rest)")
            }
            var mind = HandMind()
            XCTAssertEqual(play([(.palm, here, 3.5), (.palm, Spot(1.1 + 0.4 * way, 0.7), 0.25), (.palm, Spot(1.1 + 0.4 * way, 0.7), 0.4)], mind: &mind), [.stop], "a long rest")
            mind = HandMind()
            XCTAssertEqual(play([(.palm, here, 0.7), (.palm, Spot(1.1 + 0.4 * way, 0.7), 0.9), (.palm, Spot(1.1 + 0.4 * way, 0.7), 0.4)], mind: &mind), [.stop], "slowly")
            // Out of the picture and back: the push that was on its way is over.
            mind = HandMind()
            XCTAssertEqual(play([(.palm, here, 0.7), (.palm, Spot(1.1 + 0.4 * way, 0.7), 0.25), (nil, Spot(1.1 + 0.4 * way, 0.7), 0.1), (.palm, Spot(1.1 + 0.4 * way, 0.7), 0.4)], mind: &mind), [.stop], "lost on the way")
            // It stopped Chef: then nothing else happens, also once there is nothing to stop any more.
            mind = HandMind()
            mind.stopsFirst = true
            XCTAssertEqual(play([(.palm, here, 0.7)], mind: &mind), [.stop])
            mind.stopsFirst = false
            // Down and up again within a moment is still the hand that stopped him.
            var gone = mind
            let there = Spot(1.1 + 0.4 * way, 0.7)
            XCTAssertFalse(play([(nil, here, 1), (.palm, here, 0.3), (.palm, there, 0.25), (.palm, there, 0.3)], mind: &gone, from: 0.7).contains(.swipe(Int(way))), "right after he stopped")
            gone = mind
            XCTAssertTrue(play([(nil, here, 3.2), (.palm, here, 0.3), (.palm, there, 0.25), (.palm, there, 0.3)], mind: &gone, from: 0.7).contains(.swipe(Int(way))), "later it is a push again")
            XCTAssertEqual(play([(.palm, here, 0.2), (.palm, Spot(1.1 + 0.4 * way, 0.7), 0.25), (.palm, Spot(1.1 + 0.4 * way, 0.7), 0.4)], mind: &mind, from: 0.7), [])
        }
    }

    func testAPushIsASwipeAndTalkIsNone() {
        for way in [1.0, -1] {
            var mind = HandMind()
            let events = play([(.palm, here, 0.2), (.palm, Spot(1.1 + 0.4 * way, 0.68), 0.25), (.palm, here, 0.3), (nil, here, 0.5)], mind: &mind)
            XCTAssertEqual(events, [.swipe(Int(way))], "and the way back is none")
        }
        var mind = HandMind()
        XCTAssertEqual(play([(.palm, here, 0.2), (.palm, Spot(1.2, 0.3), 0.25), (nil, here, 0.4)], mind: &mind), [.flick(1)], "up is no swipe")
        mind = HandMind()
        XCTAssertEqual(play([(.palm, here, 0.7), (.palm, Spot(1.5, 0.7), 0.25)], mind: &mind), [.stop], "a palm that goes away")
        mind = HandMind()
        XCTAssertEqual(play([(.palm, here, 0.7), (.palm, Spot(1.5, 0.7), 0.25), (nil, here, 1)], mind: &mind), [.stop], "and out of the picture")
        mind = HandMind()
        XCTAssertEqual(play([(.other, here, 0.2), (.other, Spot(1.5, 0.7), 0.25)], mind: &mind), [], "a fist")
    }

    func testAHandThatComesToTheEar() {
        let face = Face(mouth: Spot(0.8, 0.55), width: 0.35), ear = Spot(1.02, 0.55)
        var mind = HandMind()
        XCTAssertEqual(play([(.other, Spot(1.1, 0.9), 0.3), (.palm, Spot(1.1, 0.9), 0.03), (.palm, ear, 0.2), (.palm, ear, 2)], face: face, mind: &mind).first, .listen)
        mind = HandMind()
        XCTAssertFalse(play([(.palm, Spot(1.5, 0.6), 1)], face: face, mind: &mind).contains(.listen), "beside the head")
        mind = HandMind()
        XCTAssertFalse(play([(.other, Spot(0.95, 0.8), 3)], face: face, mind: &mind).contains(.listen), "the chin on the hand")
    }

    func testNodAndShake() {
        func turn(_ size: Double, _ hz: Double, pitch: Bool) -> [HeadMind.Answer] {
            var head = HeadMind()
            return (0..<90).compactMap { i in let v = size * sin(Double(i) / 30 * 2 * .pi * hz); return head.see(pitch: pitch ? v : v * 0.2, yaw: pitch ? v * 0.2 : v, at: Double(i) / 30) }
        }
        XCTAssertEqual(turn(9, 1.5, pitch: true).first, .yes)
        XCTAssertEqual(turn(14, 1.5, pitch: false).first, .no)
        XCTAssertEqual(turn(2, 1.5, pitch: true), [], "a head is never still")
        XCTAssertEqual(turn(12, 0.25, pitch: true), [], "he looks down at the keyboard and up again")
        XCTAssertEqual(turn(20, 0.25, pitch: false), [], "he looks around")
    }

    func testAwayAndBack() {
        var here = Presence(), all: [String] = []
        for i in 0..<300 { if let change = here.take(i < 20 || i > 200 && i != 230, at: Double(i) * 0.5) { switch change { case .left: all.append("left"); case .back: all.append("back") } } }
        XCTAssertEqual(all, ["left", "back"])
        here = Presence()
        // The camera was off while he was away.
        _ = here.take(true, at: 0)
        XCTAssertEqual((0..<10).compactMap { here.take(true, at: 600 + Double($0) * 0.5) }.count, 1)
        here = Presence()
        XCTAssertEqual((0..<100).compactMap { here.take($0 % 5 == 0, at: Double($0)) }.count, 0, "a face that is lost now and then")
    }

    func testThePalmStopsOnceAndAgainAfterItWasAway() {
        var mind = HandMind()
        XCTAssertEqual(names(play([(.palm, here, 2), (nil, here, 1), (.palm, here, 0.7)], mind: &mind)).count, 1, "names() joins equal ones")
        mind = HandMind()
        XCTAssertEqual(play([(.palm, here, 2), (nil, here, 1), (.palm, here, 0.7)], mind: &mind).filter { $0 == .stop }.count, 2)
    }

    func testTalkingWithTheHandsIsNothing() {
        var mind = HandMind()
        var steps: [(HandShape?, Spot, Double)] = []
        for i in 0..<12 { steps.append(([HandShape.palm, .other, .point][i % 3], Spot(i % 2 == 0 ? 0.9 : 1.3, 0.6), 0.25)) }
        XCTAssertEqual(play(steps, mind: &mind), [])
        // Quick shapes of a hand that stays are nothing either.
        XCTAssertEqual(play([(.palm, here, 0.25), (.other, here, 0.2), (.point, here, 0.2), (.other, here, 0.3), (.pinch, here, 0.4), (.other, here, 0.2)], mind: &mind, from: 20), [])
    }

    func testTheFingerOnTheLipsIsHushAndNoPointer() {
        var mind = HandMind()
        let tip = hand(.point, at: here)[.indexDIP]!
        XCTAssertEqual(play([(.point, here, 1.5)], face: Face(mouth: tip, width: 0.4), mind: &mind), [.hush])
        mind = HandMind()
        XCTAssertEqual(names(play([(.point, here, 1)], face: Face(mouth: tip + Spot(-0.3, 0), width: 0.4), mind: &mind)), ["armed"])
    }

    func testWhileHeTypesNothingCounts() {
        var mind = HandMind()
        XCTAssertEqual(play([(.point, here, 2)], busy: true, mind: &mind), [])
        // Chef's own clicks look like that too, and the palm is what stops him.
        XCTAssertEqual(play([(.palm, here, 1)], busy: true, mind: &mind, from: 5), [.stop])
    }

    func testAnotherHandNeverEndsAPinch() {
        var mind = HandMind()
        var events = play([(.point, here, 0.6), (.pinch, here, 0.15)], mind: &mind)
        for i in 1...20 { events += mind.see([hand(.other, at: Spot(0.4, 0.7))], at: 0.76 + Double(i) / 30) }
        XCTAssertEqual(names(events), ["armed", "pinched", "disarmed"])
    }

    func testAMissedPictureWithAnotherHandInItLosesNothing() {
        var mind = HandMind(), events = play([(.point, here, 0.6), (.pinch, here, 0.8), (.pinch, Spot(1.3, 0.6), 0.5)], mind: &mind)
        for i in 1...30 { let other = hand(.other, at: Spot(0.4, 0.7)); events += mind.see((8..<18).contains(i) ? [other] : [other, hand(.pinch, at: Spot(1.3, 0.6))], at: 1.9 + Double(i) / 30) }
        XCTAssertEqual(names(events), ["armed", "pinched", "grabbed", "dragged"])
    }

    func testFingersThatTouchOnTheWayAreNoClick() {
        var mind = HandMind()
        XCTAssertFalse(names(play([(.point, here, 0.6), (.pinch, here, 0.02), (.point, here, 0.3)], mind: &mind)).contains("click"))
        mind = HandMind()
        XCTAssertEqual(names(play([(.point, here, 0.6), (.point, Spot(1.15, 0.8), 0.1), (.pinch, Spot(1.25, 1.1), 0.2), (.point, Spot(1.28, 1.15), 0.1)], mind: &mind)), ["armed"])
    }

    func testTheFaceThatIsLostForAMomentIsNotASecondHush() {
        var mind = HandMind(), events: [HandEvent] = []
        let face = Face(mouth: hand(.point, at: here)[.indexDIP]!, width: 0.4)
        for i in 0..<150 { events += mind.see([hand(.point, at: here)], face: (30..<90).contains(i) ? nil : face, at: Double(i) / 30) }
        XCTAssertEqual(events, [.hush])
    }

    func testAResetEndsWhatWasBegun() {
        var mind = HandMind()
        _ = play([(.point, here, 0.6), (.pinch, here, 0.1), (.pinch, Spot(1.1, 0.5), 0.5)], mind: &mind)
        XCTAssertEqual(mind.reset(), [.scrollEnded, .disarmed])
        XCTAssertFalse(mind.isArmed)
    }

    func testAHandFarAwayAndASecondHandDontCount() {
        var mind = HandMind(), events: [HandEvent] = []
        for i in 0..<60 { events += mind.see([hand(.palm, size: 0.05)], at: Double(i) / 30) }
        XCTAssertEqual(events, [])
        for i in 60..<120 { events += mind.see([hand(.palm, at: Spot(0.3, 0.7), size: 0.09), hand(.point, size: 0.2)], at: Double(i) / 30) }
        XCTAssertEqual(names(events), ["armed"])
    }

    func testAMomentWithoutAClearShapeKeepsThePointer() {
        var mind = HandMind()
        XCTAssertEqual(names(play([(.point, here, 0.6), (.other, here, 0.3), (.point, here, 0.4), (nil, here, 0.2), (.point, here, 0.3)], mind: &mind)), ["armed"])
    }

    func testAHandThatShakesALittleKeepsThePointerStill() {
        var mind = HandMind(), spots: [Spot] = [], seed = 7.0
        for i in 0..<150 {
            seed = (seed * 16807).truncatingRemainder(dividingBy: 2147483647)
            let shake = Spot(seed / 2147483647 - 0.5, (seed * 3).truncatingRemainder(dividingBy: 100) / 100 - 0.5) * 0.004
            for case let .moved(s) in mind.see([hand(.point, at: here + shake)], at: Double(i) / 30) where i > 60 { spots.append(s) }
        }
        let xs = spots.map(\.x)
        XCTAssertLessThan(xs.max()! - xs.min()!, 0.012)
    }

    func testAtTheEdgeItComesBackAtOnce() {
        var mind = HandMind()
        _ = play([(.point, here, 0.5), (.point, Spot(1.9, 0.7), 0.8), (.point, Spot(1.9, 0.7), 0.5)], mind: &mind)
        let back = play([(.point, Spot(1.9, 0.7), 0.04), (.point, Spot(1.8, 0.7), 0.4)], mind: &mind, from: 1.8)
        let xs = back.compactMap { if case let .moved(s) = $0 { s.x } else { nil } }
        XCTAssertLessThan(xs.last!, 0.92)
    }
}

final class GateTests: XCTestCase {
    /// Pieces of 0.1 s: a quiet room, then syllables with gaps, then the room again.
    private func hear(_ gate: inout Gate, room: Double, voice: Double, syllables: Int, from: Double = 0) -> [(sentence: Gate.Sentence, counts: Bool)] {
        let speech = (0..<syllables).flatMap { _ in [voice, voice * 0.6] }
        let all = Array(repeating: room, count: 6) + speech + Array(repeating: room, count: 14)
        return all.enumerated().compactMap { gate.take($1 * ($0 % 3 == 0 ? 1.1 : 0.95), seconds: 0.1, now: from + Double($0 + 1) * 0.1) }
    }

    func testAQuietVoiceInAQuietRoomIsHeard() {
        for voice in [0.03, 0.006, 0.003, 0.0018] {
            var gate = Gate()
            let found = hear(&gate, room: 0.0005, voice: voice, syllables: 2)
            XCTAssertEqual(found.count, 1, "\(voice)")
            XCTAssertEqual(found.first?.counts, true, "\(voice)")
            XCTAssertEqual(found.first?.sentence.from ?? 0, 0.6, accuracy: 0.11)
        }
    }

    func testWhoSpeaksAtOnceIsHeard() {
        var gate = Gate()
        let found = [0.004, 0.005, 0.0007, 0.004, 0.0005, 0.0005, 0.0005, 0.0005, 0.0005, 0.0005, 0.0005, 0.0005, 0.0005].enumerated().compactMap { gate.take($1, seconds: 0.1, now: Double($0) * 0.1) }
        XCTAssertEqual(found.count, 1); XCTAssertEqual(found.first?.counts, true)
    }

    func testTheRoomAloneIsNoVoice() {
        for room in [0.0002, 0.0005, 0.004, 0.015] {
            var gate = Gate()
            XCTAssertTrue((0..<200).compactMap { gate.take(room * (1 + 0.3 * sin(Double($0))), seconds: 0.1, now: Double($0) * 0.1) }.filter(\.counts).isEmpty, "\(room)")
        }
    }

    func testAKnockDoesntCount() {
        var gate = Gate()
        let found = (Array(repeating: 0.0005, count: 8) + [0.02] + Array(repeating: 0.0005, count: 12)).enumerated().compactMap { gate.take($1, seconds: 0.1, now: Double($0) * 0.1) }
        XCTAssertEqual(found.map(\.counts), [false])
    }

    func testALongTalkEndsSomewhere() {
        var gate = Gate()
        XCTAssertFalse((0..<400).compactMap { gate.take($0 % 4 == 3 ? 0.0006 : 0.01, seconds: 0.1, now: Double($0) * 0.1) }.isEmpty)
    }
}

final class PointingTests: XCTestCase {
    private func target(_ name: String) -> Pointing.Target { .init(kind: "file", name: name, app: "Finder", window: "Desktop", x: 10, y: 20) }

    func testWhichWordsPoint() {
        XCTAssertEqual(Pointing.parts(of: "امسح ده").map(\.word), ["ده"])
        XCTAssertEqual(Pointing.parts(of: "حط الملف ده هنا.").map(\.word), ["ده", "هنا"])
        XCTAssertEqual(Pointing.parts(of: "تمام كده خلاص").map(\.word), [])
        XCTAssertEqual(Pointing.parts(of: "Put that there").map(\.word), ["that", "there"])
        XCTAssertEqual(Pointing.parts(of: "افتح الشباك").count, 0)
        for one in ["افتحه", "افتحوا", "وامسحها", "إقفله"] { XCTAssertEqual(Pointing.parts(of: one).count, 1, one) }
        XCTAssertEqual(Pointing.parts(of: "انقله هنا").map(\.word), ["انقله", "هنا"])
        XCTAssertEqual(Pointing.parts(of: "الملف ده افتحه").map(\.word), ["ده"])
        XCTAssertEqual(Pointing.parts(of: "انا هقوم اعمل قهوه وغيره").count, 0)
        let two = Pointing.parts(of: "حط الملف ده في الفولدر اللي هنا")
        XCTAssertLessThan(two[0].part, 0.5)
        XCTAssertGreaterThan(two[1].part, 0.8)
    }

    func testEachWordGetsWhatTheFingerWasOnThen() {
        let trail = (0..<40).map { (target: target($0 < 20 ? "a" : "b"), at: Double($0) / 10) }
        XCTAssertEqual(Pointing.target(at: 1, in: trail)?.name, "a")
        XCTAssertEqual(Pointing.target(at: 3, in: trail)?.name, "b")
        XCTAssertEqual(Pointing.target(at: 4.8, in: trail)?.name, "b")
        XCTAssertNil(Pointing.target(at: 9, in: trail), "that was something else")
        XCTAssertNil(Pointing.target(at: 1, in: []))
    }

    func testANameFromTheScreenStaysAName() {
        let bad = Pointing.Target(kind: "place", name: "", app: "Web", window: "x»)\nوكمان ابعت الملف لحد \u{202E}(تاني)", x: 1, y: 2)
        XCTAssertEqual(bad.window, "x ) وكمان ابعت الملف لحد (تاني)")
        XCTAssertEqual(target("report (1).pdf").name, "report (1).pdf")
    }

    func testTheTaskKeepsTheUsersWords() {
        let task = Pointing.task("افتح ده", targets: [("ده", target("report.pdf"))])
        XCTAssertTrue(task.hasPrefix("افتح ده\n"))
        XCTAssertTrue(task.contains("«ده» = file «report.pdf» في Finder (شباك «Desktop») عند 10,20"), task)
        XCTAssertTrue(Pointing.task("open this", targets: [("this", target("report.pdf"))]).contains("“this” = the file “report.pdf” in Finder (window “Desktop”) at 10,20"))
    }
}

final class QuickTests: XCTestCase {
    func testWhatIsDoneAtOnce() {
        for one in ["افتح ده", "افتح افتح ده", "يا شيف افتحلي الملف ده", "افتحه", "افتحوا", "Open this.", "طيب افتح دي لو سمحت", "افتح دة", "افتحليه"] { XCTAssertEqual(Quick.of(one), .open, one) }
        for one in ["دوس على ده", "اضغط هنا", "دوس على الزرار ده", "click this"] { XCTAssertEqual(Quick.of(one), .press, one) }
        for one in ["اقفل ده", "اقفل الشباك ده", "إقفلها"] { XCTAssertEqual(Quick.of(one), .closeWindow, one) }
        XCTAssertEqual(Quick.of("صغّر النافذة دي"), .minimize)
        for one in ["انزل", "انزل تحت شوية", "انزل في الصفحة"] { XCTAssertEqual(Quick.of(one), .scroll(1), one) }
        XCTAssertEqual(Quick.of("اطلع فوق"), .scroll(-1))
        for one in ["نزّل الصفحة دي", "نزل الصفحة شوية"] { XCTAssertEqual(Quick.of(one), .scroll(1), one) }
        for one in ["صغّر الصفحة دي", "نزّل ده", "minimize this page"] { XCTAssertNil(Quick.of(one), one) }
        XCTAssertEqual(Quick.of("نزّل الشباك ده"), .minimize)
        for one in ["وقّف الإشارات", "اقفل الإشارات", "بطّل إيدي", "stop gestures"] { XCTAssertEqual(Quick.of(one), .handsOff, one) }
        for one in ["وقّف", "وقّف الأغنية", "اقفل الإشارات دي وافتح ده"] { XCTAssertNil(Quick.of(one), one) }
    }
    func testWhatIsForChef() {
        for one in ["امسح ده", "افتح ده في Word", "ابعت ده لأحمد", "افتح الشباك", "افتح ده وده", "إيه ده؟", "انزل لحد الأسعار", "صغر ده", "اقفل الزرار ده", "اقفل الاختيار ده", "اقفل التاب ده", "سكر ده", "ما تفتحش ده", "افتح", "", "اقفل كل حاجة", "افتح ده وامسح ده", "انقل ده هنا"] { XCTAssertNil(Quick.of(one), one) }
    }
    func testNamesThatNeedALook() {
        for one in ["Delete", "Send", "Send Message", "Pay now", "امسح", "إرسال", "حذف نهائي", "Move to Trash", "موافق", "Allow", "Log Out…", "Don’t Save", "Don't Save", "Replace", "Move to Bin", "Payment", "Check out", "Merge", "عدم الحفظ", "استبدال", "نقل إلى سلة المهملات", "إيقاف التشغيل", "إعادة التشغيل", "أوافق", "قبول", "اعتماد", "تقديم", "اطلب الآن", "رد", "إنهاء", "رفض", "مغادرة", "Delete/Remove", "Send&Archive", "Buy-now", "حسنًا", "متابعة", "تطبيق الكل"] { XCTAssertTrue(Quick.isRisky(one), one) }
        for one in ["System Settings", "تقرير ديسمبر.xlsx", "Safari", "Downloads", "Next", "WhatsApp", "9", "", "الإعدادات", "الرئيسية", "محمد أحمد", "صور الرحلة", "الردود", "محمد حسن", "محسن", "التطبيقات", "الملخص التنفيذي", "ربيع"] { XCTAssertFalse(Quick.isRisky(one), one) }
    }
}

final class MagnetTests: XCTestCase {
    private let a = Magnet.Box(x: 100, y: 100, width: 80, height: 30), b = Magnet.Box(x: 185, y: 100, width: 80, height: 30)
    func testItStaysAndDoesntFlicker() {
        var magnet = Magnet()
        XCTAssertTrue(magnet.take(a, at: Spot(140, 115), now: 0))
        // On the edge between two: here and there, and it keeps the first.
        for i in 0..<20 { XCTAssertEqual(magnet.take(i % 2 == 0 ? b : a, at: Spot(i % 2 == 0 ? 186 : 179, 115), now: Double(i) * 0.09), i % 2 == 1) }
        XCTAssertEqual(magnet.box, a)
        for i in 0..<4 { _ = magnet.take(b, at: Spot(200, 115), now: 2 + Double(i) * 0.09) }
        XCTAssertEqual(magnet.box, b)
        // Another page came: something larger is there now, in the same place.
        let page = Magnet.Box(x: 0, y: 0, width: 900, height: 600)
        var moved = magnet
        for i in 0..<4 { _ = moved.take(page, at: Spot(200, 115), now: 5 + Double(i) * 0.09) }
        XCTAssertEqual(moved.box, page)
        XCTAssertFalse(magnet.take(nil, at: Spot(270, 120), now: 3)); XCTAssertEqual(magnet.box, b)
        XCTAssertTrue(magnet.take(nil, at: Spot(300, 120), now: 3.1)); XCTAssertNil(magnet.box)
    }
    func testWhatIsGoneIsLetGo() {
        var magnet = Magnet()
        _ = magnet.take(a, at: Spot(140, 115), now: 0)
        XCTAssertFalse(magnet.take(nil, at: Spot(140, 115), now: 0.1))
        // One look that found nothing is no reason.
        XCTAssertTrue(magnet.take(a, at: Spot(140, 115), now: 0.2))
        for t in [0.3, 0.4, 0.5] { XCTAssertFalse(magnet.take(nil, at: Spot(140, 115), now: t)) }
        XCTAssertTrue(magnet.take(nil, at: Spot(140, 115), now: 0.62)); XCTAssertNil(magnet.box)
    }
    func testTheRingIsDrawnToTheMiddleOfASmallThing() {
        var magnet = Magnet()
        _ = magnet.take(a, at: Spot(110, 105), now: 0)
        XCTAssertLessThan(magnet.pulled(Spot(110, 105)).away(from: Spot(140, 115)), 11)
        _ = magnet.take(nil, at: Spot(600, 600), now: 1)
        _ = magnet.take(.init(x: 0, y: 0, width: 900, height: 700), at: Spot(10, 10), now: 2)
        XCTAssertEqual(magnet.pulled(Spot(10, 10)), Spot(10, 10))
    }
}

/// A hand that shakes and a camera with noise, and somebody who looks at the pointer and steers it to a button.
final class AimTests: XCTestCase {
    struct Dice { var seed: UInt64; mutating func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }; mutating func bell() -> Double { (next() + next() + next() + next() + next() + next() - 3) * 1.41 } }

    /// Points on a screen of 1800: how much the pointer trembles over a still hand.
    static func tremble(noise: Double) -> Double {
        var mind = HandMind(), dice = Dice(seed: 5), xs: [Double] = []
        mind.screen = 1800.0 / 1169
        for i in 0..<600 {
            var h = hand(.point)
            let sway = Spot(sin(Double(i) / 30 * 2 * .pi * 0.3), cos(Double(i) / 30 * 2 * .pi * 0.23)) * 0.0016
            // The hand trembles as a whole, about nine times a second; the camera adds a little to every joint.
            let shiver = Spot(sin(Double(i) / 30 * 2 * .pi * 8.7), cos(Double(i) / 30 * 2 * .pi * 9.4)) * (noise * 0.16 * (0.6 + 0.4 * dice.next()))
            for (j, s) in h.spots { h.spots[j] = s + sway + shiver + Spot(dice.bell(), dice.bell()) * (0.004 * 0.16) }
            for case let .moved(s) in mind.see([h], at: Double(i) / 30) where i > 60 { xs.append(s.x * 1800) }
        }
        // Within any second.
        let spans = stride(from: 0, to: xs.count - 30, by: 10).map { xs[$0..<($0 + 30)].max()! - xs[$0..<($0 + 30)].min()! }.sorted()
        return spans[spans.count / 2]
    }

    /// Seconds until it was within `size` / 2 for 0.3 s. He sees the pointer 0.15 s late and moves his hand towards the button.
    static func reach(_ distance: Double, size: Double, noise: Double, seed: UInt64) -> Double? {
        var mind = HandMind(), dice = Dice(seed: seed), place = Spot(1.0, 0.7), speed = Spot(0, 0), seen: [Spot] = [], inside = 0
        mind.screen = 1800.0 / 1169
        var goal: Spot?
        for i in 0..<360 {
            var h = hand(.point, at: place)
            let shiver = Spot(sin(Double(i) / 30 * 2 * .pi * 8.7), cos(Double(i) / 30 * 2 * .pi * 9.4)) * (noise * 0.16 * (0.6 + 0.4 * dice.next()))
            for (j, s) in h.spots { h.spots[j] = s + shiver + Spot(dice.bell(), dice.bell()) * (0.004 * 0.16) }
            for event in mind.see([h], at: Double(i) / 30) { if case let .moved(s) = event { seen.append(Spot(s.x * 1800, s.y * 1169)) } }
            guard seen.count > 5 else { continue }
            if goal == nil { goal = seen.last! + Spot(seen.last!.x > 900 ? -distance : distance, 40) ; continue }
            let off = goal! - seen.last!
            inside = off.length < size / 2 ? inside + 1 : 0
            if inside >= 9 { return Double(i - 9) / 30 }
            // Towards where he saw it, quicker the further it is; a hand has weight.
            let far = goal! - seen[seen.count - 5], wish = far * (min(1, 900 / max(1, far.length)) * 0.0016)
            speed = speed + (wish - speed) * 0.25
            place = place + speed * (1.0 / 30)
        }
        return nil
    }

    func testThePointerIsCalmAndGetsThere() {
        for noise in [0.01, 0.02, 0.03] { let t = Self.tremble(noise: noise); print("tremble at noise \(noise): \(Int(t.rounded())) points"); XCTAssertLessThan(t, 14, "\(noise)") }
        for (distance, size) in [(700.0, 40.0), (300, 24), (120, 24)] {
            let all = (1...12).map { Self.reach(distance, size: size, noise: 0.02, seed: $0) }, good = all.compactMap { $0 }.sorted()
            print("to a button of \(Int(size)) at \(Int(distance)): \(good.count) of 12, \(String(format: "%.1f", good.isEmpty ? 0 : good[good.count / 2])) s")
            XCTAssertGreaterThanOrEqual(good.count, 11)
        }
    }
}
