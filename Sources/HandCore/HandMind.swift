import Foundation

/// What the user did with a hand. Places are parts of the screen: 0 to 1 from its left and top.
public enum HandEvent: Equatable, Sendable {
    /// The finger is up and the pointer is there.
    case armed(Spot)
    case moved(Spot)
    case disarmed
    /// Thumb and finger met: what is under the pointer is held. Then `click`, or `scroll` for as long as the hand moves, or, when it keeps
    /// still for a moment first, `grabbed`.
    case pinched(Spot)
    case click(Spot)
    /// How far the hand went since the last one, in sizes of the hand; down is more.
    case scroll(Spot, at: Spot)
    case scrollEnded
    /// It has the thing and takes it along, until the fingers open. `dragLost`: the hand went away or something came in between, so it isn't dropped.
    case grabbed(Spot), dragged(Spot), dropped(Spot), dragLost
    /// Two fingers: what else can be done with it.
    case menu(Spot)
    /// Both hands pinch and go apart or together: how much larger since the last one.
    case zoom(Double), zoomEnded
    /// The open palm, and the finger on the lips. Each comes once until the hand goes away.
    case stop, hush
    /// The thumb up or down, and a hand at the ear.
    case yes, no, listen
    /// An open hand pushed through the air: 1 to the user's right, -1 to the left.
    case swipe(Int)
    /// The same up (1) or down (-1).
    case flick(Int)
    /// A fist that opened wide, and an open hand that closed, each held for a moment: the window fills the screen, or goes down.
    case maximize, minimize
}

/// Turns what the camera sees into what is meant. People talk with their hands and drink coffee, so nothing counts at once: a hand has to
/// be raised, take a shape and keep still for a moment.
public struct HandMind {
    public struct Rules: Sendable {
        /// Seconds a shape has to be held.
        public var holdPoint = 0.3, holdPalm = 0.45, holdLips = 0.45, holdThumb = 0.55, holdEar = 0.6, holdTwo = 0.3
        /// Sizes of the hand a second: faster is only a gesture in talk.
        public var stillPoint = 3.0, stillPalm = 1.2
        /// How long the shape may be unclear before the pointer goes.
        public var forgives = 0.5
        /// After a palm or a finger on the lips, the hand has to be away for this long.
        public var rests = 0.7
        /// The hand moves so many of its own sizes for the whole width of the screen.
        public var reach = 3.4
        /// How calm the pointer is: 1 as it was made, 2 twice as calm.
        public var calm = 1.0
        /// A smaller hand belongs to somebody further away.
        public var smallest = 0.07
        /// A pinch that keeps still for longer takes hold of the thing.
        public var holdGrab = 0.5
        /// Sizes of the hand a pinch has to move before it scrolls.
        public var scrollFrom = 0.3
        /// A pinch of a moving hand, or for less than this, is only fingers that touched on the way.
        public var stillPinch = 2.5, shortestClick = 0.05
        /// Sizes of the hand an open hand has to go sideways within `swipeWithin` seconds.
        public var swipeFrom = 1.4, swipeWithin = 0.4
        /// And up or down, in one stroke: how far, how fast at its best, and how long the hand stands there before the first one.
        public var flickFrom = 0.7, flickSpeed = 3.8, flickRest = 0.15
        /// The same when only the fingers go up or down and the wrist stays: the way back is as far, and a lot slower.
        public var flipFrom = 1.0, flipSpeed = 7.0
        /// How long a fist or an open hand has to be there before it opens or closes, and how long it is held after that. Back within that time: nothing.
        public var holdBefore = 0.3, holdWindow = 1.0
        public init() {}
    }
    public var rules = Rules()
    /// Gestures the user doesn't want.
    public var off: Set<Kind> = []
    public enum Kind: String, CaseIterable, Sendable { case drag, menu, zoom, thumb, swipe, ear, flick, maximize, minimize }
    /// There is something a palm stops: then it does nothing else, and at once.
    public var stopsFirst = false
    /// Width of the screen for each of its height.
    public var screen = 1.55

    public private(set) var isArmed = false
    public private(set) var shape = HandShape.other
    /// The hand that counts.
    public private(set) var hand: Hand?
    private var last: Hand?
    /// The hand that is the pointer, as it was seen last.
    public var pointing: Hand? { isArmed ? last : nil }
    /// Whether it would help to know where the face is.
    public var wantsFace: Bool { hand != nil && !isArmed && zoom == nil }
    /// How much of the time it has to be held is over, for the picture on the screen: 0 to 1. And what it would be.
    public private(set) var progress = 0.0
    public private(set) var holding: Hold?
    public enum Hold: Sendable { case point, palm, lips, thumbUp, thumbDown, ear, two, grab, maximize, minimize }
    public var isDragging: Bool { pinch?.grabs == true }

    private var since: (shape: Hold, at: Double)?
    private var fired: (hold: Hold, seen: Double)?
    /// The open hand that has done something counts no more, unless something comes that it can stop.
    private var stillStops = false, droppedAt: Double?
    private mutating func spend(at now: Double) { (fired, stillStops, restedAt, leaving) = ((.palm, now), true, nil, nil) }
    /// An open hand that was held up while there was nothing to stop, and a push of it that is still on its way.
    private var restedAt: Double?, leaving: (way: Int, at: Double)?
    /// When a palm stopped Chef last: the hand goes away then, and that is no push.
    private var stoppedAt = -9.0
    private var lastGood = -1.0, lastPlace: (spot: Spot, at: Double)?, speed = 0.0
    private var pointer = Spot(0.5, 0.5), aim = Aim()
    private var trail: [(spot: Spot, at: Double)] = []
    private var pinch: (from: Spot, last: Spot, held: Spot, at: Double, scrolls: Bool, counts: Bool, grabs: Bool)?
    private var two: (since: Double, seen: Double, at: Spot, isDone: Bool)?
    private var zoom: (last: Double, seen: Double)?, bothSince: Double?, bothAt: (middle: Spot, apart: Double)?, zoomed = -9.0
    /// The hand that counts when all of it was in the picture.
    private var whole: (hand: Hand, at: Double)?
    /// Hands that look pinched, and since when: one that holds a cup or a pen does all the time.
    private var pinchers: [(spot: Spot, since: Double, seen: Double)] = []
    private var pushes: [(spot: Spot, at: Double)] = [], swiped = -9.0, stood = -9.0
    private var ear: (since: Double, seen: Double, isDone: Bool)?
    /// The open hand or the fist that stands there, and what it is turning into.
    private var stand: (isOpen: Bool, held: Double, seen: Double)?, turning: (isOpen: Bool, since: Double, seen: Double, at: Spot)?, windowRests = -9.0
    /// Where the finger tips are, and the palm.
    private var lifts: [(spot: Spot, palm: Double, at: Double)] = [], ends = Spot(0, 0), rested: (since: Double, seen: Double)?, falling: (since: Double, from: Double, palm: Double, peak: Double, isFlip: Bool)?
    /// The last push up or down: how fast it was, and whether the hand is back from it. And the way the hand is on now.
    private var flicked: (way: Int, from: Double, at: Double, peak: Double, isBack: Bool)?
    private var stroke: (way: Int, from: Spot, since: Double, palm: Double, rest: Double, peak: Double, isBack: Bool, isDone: Bool)?, openAt = -9.0, restSize = 0.0
    /// Where the hand stood before it began to move.
    private var ready = (at: -9.0, y: 0.0), lost = -9.0, seenSince = -9.0
    /// Since when the fingers that hold something are clearly apart.
    private var opened: Double?

    public init() {}

    /// `width`: of the picture, for a height of 1. `isBusy`: the keyboard or the mouse is used, so there is no pointer and no hush. The palm counts
    /// all the same: Chef's own work looks like that too, and a palm is there to stop it.
    public mutating func see(_ hands: [Hand], face: Face? = nil, width: Double = 16.0 / 9, isBusy: Bool = false, at now: Double) -> [HandEvent] {
        var events: [HandEvent] = []
        if let old = whole, now - old.at > 3 { whole = nil }
        let near = hands.map { one in one[.wrist] != nil ? one : one.whole(like: whole.flatMap { old in one[.indexMCP].flatMap { a in old.hand[.indexMCP].map { a.away(from: $0) < old.hand.size * 4 } } == true ? old.hand : nil }) }.filter { $0.size >= rules.smallest && $0.middle != nil }
        if seeBoth(near, isBusy: isBusy, at: now, &events) { return events }
        // The hand from before, or the nearest one.
        let kept = lastPlace.flatMap { last in now - last.at < max(0.4, rules.forgives) ? near.filter { $0.middle!.away(from: last.spot) < $0.size * 1.5 }.min { $0.middle!.away(from: last.spot) < $1.middle!.away(from: last.spot) } : nil }
        hand = kept ?? near.max { $0.size < $1.size }
        // The camera missed it for a moment and sees only another one: that is no hand at all, and what it holds stays held.
        if isArmed, kept == nil, !isBusy, now - lastGood <= rules.forgives { hand = nil }
        // Another hand never ends what the first one began.
        if isArmed, hand != nil, kept == nil || isBusy { putAway(&events) }
        if let fired, now - fired.seen > rules.rests { self.fired = nil }
        if let hand {
            if hands.contains(where: { $0[.wrist] == hand[.wrist] && $0[.indexMCP] == hand[.indexMCP] }) { whole = (hand, now) }
            // As long as it stays in the corner, it is known how it looked.
            else if isArmed { whole?.at = now }
            last = hand
        }
        guard let hand, let place = hand.middle else {
            (shape, since, progress, holding, two, leaving) = (.other, nil, 0, nil, nil, nil)
            if now - lastGood > rules.forgives { putAway(&events) }
            // Gone for longer than a blink: what it was about to do is over.
            if now - (lastPlace?.at ?? -9) > 0.25 { (turning, stand, falling, lifts, stroke, rested) = (nil, nil, nil, [], nil, nil); lost = lastPlace?.at ?? -9; if let old = flicked, old.isBack { flicked!.at = min(old.at, now - 3) } }
            // Out at the top and back in is still the way back of a push.
            if now - (lastPlace?.at ?? -9) > 2 { flicked = nil }
            return events
        }
        if let last = lastPlace, now > last.at, now - last.at < 0.4 {
            let v = place.away(from: last.spot) / hand.size / (now - last.at)
            speed += (v - speed) * 0.5
            // Another hand, and not this one that moved.
            if kept == nil, v > 20, place.away(from: last.spot) > max(restSize, hand.size) * 2.2 { (lifts, stroke, falling, rested, flicked, seenSince) = ([], nil, nil, nil, nil, now) }
        } else { (speed, pushes) = (0, []) }
        if now - (lastPlace?.at ?? -9) > 0.3 { seenSince = now }
        lastPlace = (place, now)
        shape = hand.shape(pinched: pinch != nil, follows: isArmed)

        if let done = window(hand, place, isBusy: isBusy, at: now, &events) { spend(at: now); events.append(done); return events }
        if turning != nil { spend(at: now); return events }
        if let way = flick(hand, place, isBusy: isBusy, at: now) { spend(at: now); stand = nil; events.append(.flick(way)); return events }
        // The hand that pushed is still open: neither the way back nor a stop is meant.
        if let way = push(hand, at: now), !isArmed, !isBusy { spend(at: now); stand = nil; events.append(.swipe(way)); return events }
        let isOnLips = shape == .point && !isBusy && face.map { face in
            guard let a = hand[.indexTip], let b = hand[.indexPIP] else { return false }
            return face.mouth.away(from: a, to: b) < face.width * 0.2
        } == true
        let isAtEar = hearsAt(hand, face, at: now)
        // Which of them is being held, and for how long already.
        let holds: Hold? = isOnLips ? .lips : isAtEar && !isArmed && !isBusy && !(stopsFirst && shape == .palm) ? .ear : shape == .palm ? .palm : shape == .point && !isArmed && !isBusy ? .point
            : shape == .thumbUp && !isBusy && !off.contains(.thumb) ? .thumbUp : shape == .thumbDown && !isBusy && !off.contains(.thumb) ? .thumbDown : nil
        // An open hand that did something else, or was only there: once there is something to stop, it stops that all the same.
        // The one that has just dropped something is open for that, but not for long.
        if let at = droppedAt, now - at > 1 { (stillStops, droppedAt) = (true, nil) }
        if stopsFirst, stillStops, fired?.hold == .palm { (fired, stillStops) = (nil, false) }
        // The finger may hide the mouth for a moment: it is still the same "hush".
        if let fired, holds == fired.hold || fired.hold == .lips && shape == .point || fired.hold == .ear && isAtEar { self.fired!.seen = now }
        let isStill = speed < (holds == .point ? rules.stillPoint : rules.stillPalm)
        if let holds, isStill, pinch == nil, fired == nil || fired?.hold != holds && holds != .point {
            if since?.shape != holds { since = (holds, now) }
            // A flat hand lies on a table more often than a raised one: a little longer.
            let needs = switch holds { case .point: rules.holdPoint * (hand.rise < 0.35 ? 1.6 : 1); case .palm: rules.holdPalm; case .lips: rules.holdLips; case .ear: rules.holdEar; default: rules.holdThumb }
            (progress, holding) = (min(1, (now - since!.at) / needs), holds)
            if now - since!.at >= needs {
                (since, progress, holding) = (nil, 0, nil)
                switch holds {
                case .point: arm(hand, width: width, at: now); events.append(.armed(pointer)); lastGood = now; return events
                case .palm:
                    putAway(&events); events.append(.stop)
                    // The hand that stopped him goes down again, and that is all it does.
                    if stopsFirst { (windowRests, stand, lifts, rested, stoppedAt) = (now + 1.5, nil, [], nil, now) }
                case .lips: putAway(&events); events.append(.hush)
                case .thumbUp: putAway(&events); events.append(.yes)
                case .thumbDown: putAway(&events); events.append(.no)
                case .ear: ear?.isDone = true; events.append(.listen)
                case .two, .grab, .maximize, .minimize: break
                }
                fired = (holds, now); stillStops = holds == .palm && !stopsFirst; restedAt = stillStops ? now : nil
            }
        } else { (since, progress, holding) = (nil, 0, nil) }

        guard isArmed else { return events }
        if pinch?.grabs == true, shape != .pinch {
            // One unclear picture in the middle of a move is no opened hand: it lands somewhere only when both tips are seen apart for a moment.
            if let thumb = hand[.thumbTip], let index = hand[.indexTip], thumb.away(from: index) > hand.size * 0.42 {
                opened = opened ?? now
                lastGood = now
                if now - opened! >= 0.09 { letGo(&events, at: now); (opened, fired, stand, windowRests) = (nil, (.palm, now), nil, now + 1); (stillStops, droppedAt, restedAt) = (false, now, nil) }
            } else { opened = nil; if now - lastGood > rules.forgives { putAway(&events) } }
            return events
        }
        opened = nil
        if shape != .two, let two, now - two.seen > 0.2 { self.two = nil; aim.reset() }
        switch shape {
        case .point:
            lastGood = now
            letGo(&events, at: now)
            guard two == nil else { break }
            move(hand, at: now)
            events.append(.moved(pointer))
        case .two where !off.contains(.menu) && pinch == nil:
            lastGood = now
            // The second finger moves the first one a little: what was meant is where it was just before.
            if two == nil { let meant = trail.last { now - $0.at >= 0.15 }?.spot ?? pointer; (two, pointer) = ((now, now, meant, false), meant) }
            two!.seen = now
            if !two!.isDone {
                (progress, holding) = (min(1, (now - two!.since) / rules.holdTwo), .two)
                if speed > rules.stillPalm { two!.since = now }
                if now - two!.since >= rules.holdTwo { two!.isDone = true; (progress, holding) = (0, nil); events.append(.menu(two!.at)) }
            }
        case .pinch:
            lastGood = now
            guard let a = hand[.thumbTip], let b = hand[.indexTip] else { break }
            let spot = (a + b) * 0.5
            guard var held = pinch else {
                // Closing the fingers moves the tip: what was meant is where it is just before.
                let meant = trail.last { now - $0.at >= 0.12 }?.spot ?? pointer
                (pinch, pointer) = ((spot, spot, meant, now, false, speed < rules.stillPinch, false), meant)
                if speed < rules.stillPinch { events.append(.pinched(meant)) }
                break
            }
            if held.grabs {
                move(hand, at: now)
                events.append(.dragged(pointer))
            } else if let bothSince, !held.scrolls {
                // The other hand pinches too: that is going to be larger or smaller, and never a click or a hold.
                if now - bothSince > 0.1 || spot.away(from: held.from) > hand.size * rules.scrollFrom { held.counts = false }
            }
            else if held.counts, !held.scrolls, spot.away(from: held.from) > hand.size * rules.scrollFrom { (held.scrolls, held.last) = (true, spot) }
            else if held.counts, !held.scrolls, !off.contains(.drag) {
                let part = (now - held.at) / rules.holdGrab
                if part > 0.35 { (progress, holding) = (min(1, part), .grab) }
                if part >= 1 {
                    held.grabs = true; aim.reset(); trail = []; (progress, holding) = (0, nil)
                    events.append(.grabbed(held.held))
                }
            }
            if held.scrolls {
                events.append(.scroll((spot - held.last) * (1 / hand.size), at: held.held))
                held.last = spot
            }
            pinch = held
        case .palm: putAway(&events)
        case .other, .two, .thumbUp, .thumbDown:
            if pinch != nil, let thumb = hand[.thumbTip], let index = hand[.indexTip], thumb.away(from: index) > hand.size * 0.42 { letGo(&events, at: now) }
            if now - lastGood > rules.forgives { putAway(&events) }
        }
        return events
    }

    // MARK: The window

    /// A fist opens wide, or an open hand closes. What it turned into is held for a second, and going back is no.
    private mutating func window(_ hand: Hand, _ place: Spot, isBusy: Bool, at now: Double, _ events: inout [HandEvent]) -> HandEvent? {
        guard !isBusy, !stopsFirst, pinch == nil, bothSince == nil, now >= windowRests else { (stand, turning) = (nil, nil); return nil }
        let isOpen: Bool? = shape == .palm ? true : hand.isFist ? false : nil
        if let turn = turning {
            let wasAway = now - turn.seen
            if isOpen == turn.isOpen { turning!.seen = now }
            let isBack = isOpen == !turn.isOpen
            guard !isBack, wasAway <= 0.25, place.away(from: turn.at) < hand.size * 1.2 else {
                (turning, stand, windowRests, progress, holding) = (nil, nil, now + (isBack ? 0.8 : 0.3), 0, nil)
                return nil
            }
            (progress, holding) = (min(1, (now - turn.since) / rules.holdWindow), turn.isOpen ? .maximize : .minimize)
            guard progress >= 1, isOpen == turn.isOpen else { return nil }
            // The way back of the hand isn't the opposite.
            (turning, stand, windowRests, progress, holding) = (nil, nil, now + 1.2, 0, nil)
            return turn.isOpen ? .maximize : .minimize
        }
        guard let isOpen else { if let stand, now - stand.seen > 0.6 { self.stand = nil }; return nil }
        if let old = stand, old.isOpen != isOpen, now - old.seen < 0.6, old.held >= rules.holdBefore, !off.contains(isOpen ? .maximize : .minimize) {
            // In the middle of a push the fingers may look rolled in: it waits until the hand is calm.
            guard speed < 2.5 else { return nil }
            putAway(&events)
            (turning, since) = ((isOpen, now, now, place), nil)
        } else if let old = stand, old.isOpen == isOpen, now - old.seen < 0.3 {
            stand = (isOpen, old.held + (speed < rules.stillPalm * 1.5 ? now - old.seen : 0), now)
        } else { stand = (isOpen, 0, now) }
        return nil
    }

    /// An open hand pushed up or down, with the whole arm or only from the wrist: so it is the finger tips that count. What counts is one stroke,
    /// from where it began to where the hand turns or rests, however short the time between two of them is. The way back of a push is none: it
    /// comes at once, or more slowly than the push itself.
    private mutating func flick(_ hand: Hand, _ palm: Spot, isBusy: Bool, at now: Double) -> Int? {
        let isOpen = shape == .palm || hand.isOpen && shape != .pinch
        if isOpen { openAt = now }
        // In the middle of a push the fingers may be unclear or out of the picture for a moment.
        guard !off.contains(.flick), !stopsFirst, !isBusy, !isArmed, now >= windowRests, pinch == nil, stroke != nil || shape != .point, now - openAt <= (stroke == nil ? 0.12 : 0.3) else {
            (stroke, falling, lifts, rested) = (nil, nil, [], nil)
            // No open hand for a second: nothing is on its way back any more.
            if now - openAt > 1 { flicked = nil }
            return nil
        }
        let tips = Finger.allCases.compactMap { hand[$0.joints[3]] }
        // Fingers that aren't seen, or that are rolled in, are where they were on the hand.
        if tips.count >= 3, !hand.isFist || lifts.isEmpty { ends = tips.reduce(Spot(0, 0), +) * (1 / Double(tips.count)) - palm } else if lifts.isEmpty { return nil }
        let place = palm + ends
        // The hand looks smaller while it swings: the size of the resting hand is the measure.
        if lifts.isEmpty { restSize = hand.size }
        let size = max(restSize, hand.size)
        if let last = lifts.last, now - last.at > 0.3 { (stroke, falling, rested) = (nil, nil, nil) }
        lifts.append((place, palm.y, now))
        lifts.removeAll { now - $0.at > 0.3 }
        guard let old = lifts.last(where: { now - $0.at >= 0.06 }) else { return nil }
        let v = (old.spot.y - place.y) / size / (now - old.at), way = v > 0 ? 1 : -1, isMoving = abs(v) > 1.4
        // A hand that is taken down doesn't stop on its way: only one that ends its push still open, and in the picture, has pushed.
        if let down = falling {
            // From the wrist: the palm has to stay where it is.
            if now - down.since > 0.45 || down.isFlip && abs(palm.y - down.palm) >= size * 0.65 { falling = nil } else if v > -1.8 || down.isFlip && now - down.since >= 0.09, isOpen || down.isFlip, palm.y < 1 {
                (falling, flicked) = (nil, (-1, down.from, now, max(down.peak, stroke?.way == -1 ? stroke!.peak : 0), false))
                if stroke?.way == 1 { stroke!.isBack = true }
                return -1
            }
        }
        if isMoving, stroke?.way != way {
            // It began at the last place before it moved this way.
            let from = lifts.filter { now - $0.at < 0.2 }.max { ($0.spot.y - $1.spot.y) * Double(way) < 0 } ?? old
            stroke = (way, from.spot, now, from.palm, rested.map { now - $0.seen < 0.25 ? $0.seen - $0.since : 0 } ?? 0, 0, flicked.map { $0.way == -way && !$0.isBack } == true, false)
            rested = nil
            if stroke!.rest >= rules.flickRest { ready = (now, from.spot.y) }
        }
        // Back where the push began.
        if let old = flicked, now - old.at > 10 || (place.y - old.from) * Double(old.way) > -size * 0.4 { flicked!.isBack = true }
        guard isMoving else {
            // A hand that rests bent over looks small: that is no measure for the way back.
            if flicked?.isBack != false || hand.size > restSize { restSize = hand.size }
            rested = rested.map { now - $0.seen < 0.12 ? ($0.since, now) : (old.at, now) } ?? (old.at, now)
            if let rested, now - rested.since > 0.05 { stroke = nil }
            return nil
        }
        stroke!.peak = max(stroke!.peak, abs(v))
        if stroke!.isDone, flicked?.way == way { flicked!.peak = max(flicked!.peak, stroke!.peak) }
        guard !hand.isFist, let one = stroke, !one.isDone else { return nil }
        let gone = (place - one.from) * (1 / size), isFlip = abs(palm.y - one.palm) < size * 0.5
        if isFlip {
            // The hand goes nowhere, so no rest is needed. But it was there before, and the fingers are still straight.
            guard isOpen, one.since - seenSince >= 0.2, one.peak >= rules.flipSpeed, abs(gone.y) >= rules.flipFrom, abs(gone.x) < abs(gone.y) * 1.15 else { return nil }
        } else { guard one.peak >= rules.flickSpeed, abs(gone.y) >= rules.flickFrom, abs(gone.x) < abs(gone.y) * 0.6 else { return nil } }
        stroke!.isDone = true
        if one.isBack, let last = flicked, one.rest < 0.33 || one.peak < last.peak * (isFlip ? 0.6 : 0.75) { flicked!.isBack = true; return nil }
        // The first one of the whole arm is by a hand that stood there, not one that is just raised. It may swing back a little before. In a row
        // it needs no rest.
        guard isFlip || one.rest >= rules.flickRest || flicked.map({ $0.way == way && now - $0.at < 2.5 && ($0.isBack || $0.at > lost) }) == true || now - ready.at < 0.35 && abs(one.from.y - ready.y) < size * 0.5 else { return nil }
        since = nil
        if way < 0 { falling = (now, one.from.y, one.palm, one.peak, isFlip); return nil }
        flicked = (way, one.from.y, now, one.peak, false)
        return way
    }

    // MARK: Both hands, a push, and the ear

    /// Returns whether both hands are at it, and nothing else counts.
    private mutating func seeBoth(_ near: [Hand], isBusy: Bool, at now: Double, _ events: inout [HandEvent]) -> Bool {
        guard !off.contains(.zoom) else { return false }
        followPinches(near, at: now)
        let pinching = near.filter { $0.isPinching(within: zoom != nil || bothSince != nil ? 0.5 : 0.34) }
        // One hand is always a little earlier, and has the thing already: only what is really on its way stays with it.
        if let pinch, pinch.grabs, bothSince == nil {
            guard now - pinch.at < rules.holdGrab + 1, let hand, let a = hand[.thumbTip], let b = hand[.indexTip], ((a + b) * 0.5).away(from: pinch.from) < hand.size * 0.45 else { return false }
        }
        let places = pinching.compactMap { h in h[.thumbTip].flatMap { a in h[.indexTip].map { (a + $0) * 0.5 } } }
        if places.count == 2, !isBusy {
            let apart = max(places[0].away(from: places[1]), 0.02)
            if let old = zoom {
                let next = old.last + (apart - old.last) * 0.5
                if abs(next / old.last - 1) > 0.002 { events.append(.zoom(next / old.last)) }
                zoom = (next, now)
                return true
            }
            // Both of one person, side by side in the air and still: not bread that is torn, or two people.
            let sizes = pinching.map(\.size), middle = (places[0] + places[1]) * 0.5
            guard max(sizes[0], sizes[1]) < min(sizes[0], sizes[1]) * 1.6, abs(places[0].y - places[1].y) < sizes[0] * 2, apart > sizes[0] * 0.7 else { bothSince = nil; return false }
            // Both are still for a moment, which bread that is torn never is. From then on only the middle between them stays.
            let isAgain = now - zoomed < 4
            if let began = bothSince, let was = bothAt, was.middle.away(from: middle) > sizes[0] * 0.6 || now - began < 0.13 && abs(was.apart - apart) > sizes[0] * (isAgain ? 0.5 : 0.2) {
                bothSince = nil
                // What it carries is looked at afresh.
                if pinch?.grabs == true { return false }
            }
            if bothSince == nil {
                // Both closed at about the same time.
                let since = pinching.compactMap { h in pinchers.first { p in h.middle.map { $0.away(from: p.spot) < 0.001 } == true }?.since }
                guard isAgain || since.count == 2 && abs(since[0] - since[1]) < 1.5 else { return false }
                (bothSince, bothAt) = (now, (middle, apart))
            }
            // Again and again, as on a trackpad: the next time it begins sooner.
            let needs = isAgain ? 0.14 : 0.28
            (progress, holding) = (min(1, (now - bothSince!) / needs), .grab)
            if now - bothSince! >= needs {
                putAway(&events)
                // What they did while it waited counts too.
                (zoom, bothSince, since, progress, holding, hand, lastPlace) = ((bothAt!.apart, now), nil, nil, 0, nil, nil, nil)
                return true
            }
            return false
        }
        guard let old = zoom else {
            // One picture in which a finger is hidden doesn't begin it all over.
            if bothSince != nil, near.count < 2 || isBusy || pinching.isEmpty { bothSince = nil } else if let began = bothSince, now - began > 0.6 { bothSince = nil }
            return false
        }
        // Fingers that open end it; a hand the camera lost for a moment doesn't.
        if now - old.seen > (near.count >= 2 ? 0.2 : 0.6) || isBusy { (zoom, zoomed) = (nil, now); events.append(.zoomEnded); fired = near.isEmpty ? nil : (.grab, now); return false }
        return true
    }

    private mutating func followPinches(_ near: [Hand], at now: Double) {
        var next: [(spot: Spot, since: Double, seen: Double)] = []
        for hand in near {
            let spot = hand.middle!, old = pinchers.firstIndex { $0.spot.away(from: spot) < hand.size * 1.2 }, before = old.map { pinchers.remove(at: $0) }
            // Loose fingers are no pinch yet; one that has begun takes more to end.
            if hand.isPinching(within: before == nil ? 0.34 : 0.5) { next.append((spot, before?.since ?? now, now)) }
        }
        // One that the camera lost for a moment.
        pinchers = next + pinchers.filter { now - $0.seen < 0.4 }
    }

    private mutating func push(_ hand: Hand, at now: Double) -> Int? {
        // One that was only held up before may still push, but not after a longer rest.
        let hasRested = fired?.hold == .palm && restedAt.map { now - $0 < 2 } == true
        guard !off.contains(.swipe), !stopsFirst, fired == nil || hasRested || leaving != nil, now - swiped > 0.9, now - stoppedAt > 3, hand.isOpen || hand.shape() == .palm, let place = hand.middle else {
            if let last = pushes.last, now - last.at > 0.12 || fired != nil && !hasRested { pushes = [] }
            leaving = nil
            return nil
        }
        // A hand that rested and is taken away goes sideways too. It has pushed only when it stops there, still open and in the picture.
        if let push = leaving {
            guard now - push.at < 0.5 else { leaving = nil; return nil }
            guard speed < 1.6 else { return nil }
            (leaving, pushes, swiped, since) = (nil, [], now, nil)
            return push.way
        }
        // Raised first and then pushed: a hand that only flies by in talk never stood anywhere.
        if speed < 1.6, pushes.count >= 2 { stood = now }
        pushes.append((place, now))
        pushes.removeAll { now - $0.at > rules.swipeWithin }
        guard now - stood < 0.6, pushes.count >= 4, let first = pushes.first, now - first.at >= 0.09 else { return nil }
        let gone = (place - first.spot) * (1 / hand.size)
        guard abs(gone.x) >= rules.swipeFrom, abs(gone.y) < abs(gone.x) * 0.5 else { return nil }
        let way = gone.x > 0 ? 1 : -1
        if hasRested { (leaving, pushes) = ((way, now), []); return nil }
        (pushes, swiped, since) = ([], now, nil)
        return way
    }

    /// An open hand that has just come to the ear. One that is leant on, or that stays there, isn't meant.
    private mutating func hearsAt(_ hand: Hand, _ face: Face?, at now: Double) -> Bool {
        guard !off.contains(.ear), let face, let place = hand.middle, shape != .point, shape != .pinch, shape != .two else {
            if let old = ear, now - old.seen > 0.5 { ear = nil }
            return false
        }
        let tips = Finger.allCases.compactMap { hand[$0.joints[2]] }
        let out = abs(place.x - face.mouth.x) / face.width, isThere = out > 0.38 && out < 1.15 && place.y < face.mouth.y + face.width * 0.15 && place.y > face.mouth.y - face.width * 1.1
        guard isThere, hand.isOpen, hand[.wrist].map({ w in tips.allSatisfy { $0.y < w.y } }) == true, tips.count >= 3 else {
            if let old = ear, now - old.seen > 0.5 { ear = nil }
            return false
        }
        // The hand that pushes up and down beside the head listens to nobody.
        if let flicked, now - flicked.at < 2 { ear = (now, now, true); return false }
        if ear == nil { ear = (now, now, false) }
        ear!.seen = now
        return !ear!.isDone && now - ear!.since < 1.6 || fired?.hold == .ear
    }

    // MARK: The pointer

    private mutating func arm(_ hand: Hand, width: Double, at now: Double) {
        guard let spot = hand[.indexTip] else { return }
        // A hand raised on the right begins on the right.
        func part(_ x: Double, _ from: Double, _ to: Double) -> Double { max(0, min(1, (x - from) / (to - from))) }
        pointer = Spot(part(spot.x / width, 0.2, 0.8), part(spot.y, 0.2, 0.75))
        (isArmed, trail, two) = (true, [], nil)
        aim.reset()
        move(hand, at: now)
    }

    /// From there on it follows the hand, and at an edge it waits for it: coming back begins at once.
    private mutating func move(_ hand: Hand, at now: Double) {
        var calm = Aim.Rules()
        calm.rest /= max(0.3, rules.calm); calm.slow /= max(0.3, rules.calm)
        aim.rules = calm
        let gone = aim.move(hand, at: now) * (1 / rules.reach)
        pointer = Spot(max(0, min(1, pointer.x + gone.x)), max(0, min(1, pointer.y + gone.y * screen)))
        trail.append((pointer, now))
        trail.removeAll { now - $0.at > 0.5 }
    }

    /// Thumb and finger are apart again.
    private mutating func letGo(_ events: inout [HandEvent], at now: Double) {
        guard let held = pinch else { return }
        if held.grabs {
            // Opening the fingers moves the hand: it lands where it was just before.
            let meant = trail.last { now - $0.at >= 0.1 }?.spot ?? pointer
            pointer = meant
            events.append(.dropped(meant))
        } else if held.scrolls { events.append(.scrollEnded) }
        else if held.counts, now - held.at >= rules.shortestClick, now - held.at <= 0.7 { events.append(.click(held.held)) }
        // The finger goes back to where it was, and the pointer stays.
        (pinch, trail) = (nil, [])
        aim.reset()
    }

    /// The camera goes, or he pressed Stop.
    public mutating func reset() -> [HandEvent] {
        var events: [HandEvent] = []
        putAway(&events)
        if zoom != nil { events.append(.zoomEnded) }
        let (rules, screen, off, stopsFirst) = (rules, screen, off, stopsFirst)
        self = HandMind()
        (self.rules, self.screen, self.off, self.stopsFirst) = (rules, screen, off, stopsFirst)
        return events
    }

    /// The pointer goes. A pinch that was never opened again is no click.
    private mutating func putAway(_ events: inout [HandEvent]) {
        if pinch?.scrolls == true { events.append(.scrollEnded) }
        if pinch?.grabs == true { events.append(.dragLost) }
        if isArmed { events.append(.disarmed) }
        (isArmed, pinch, two, trail) = (false, nil, nil, [])
        aim.reset()
    }
}
