import AppKit
import AVFoundation
import CoreImage
import HandCore
import Vision

// Apple's frameworks have some of these names too.
typealias Joint = HandCore.Joint
typealias Hand = HandCore.Hand

/// What one picture showed. Only these numbers leave the camera's queue: pictures are looked at in memory and dropped.
struct HandSight {
    var hand: Hand?
    var shape: HandShape
    var isArmed: Bool
    var progress: Double
    var events: [HandEvent]
    var width: Double
    var face: HandCore.Face?
    var holding: HandMind.Hold?
    var head: HeadMind.Answer?
    var presence: Presence.Change?
}

/// The camera of the Mac, or a film for tests. Everything here happens on its own queue.
final class HandEyes: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    var saw: (HandSight) -> Void = { _ in }
    /// The picture for the practice window, as in a mirror. A small copy: a preview layer of the system in a window that is hidden
    /// keeps the camera's pictures to itself, and after half a second none come any more.
    var showed: (CGImage) -> Void = { _ in }
    private var isWatchedNow = false
    var isWatched: Bool { get { gate.withLock { isWatchedNow } } set { gate.withLock { isWatchedNow = newValue } } }
    private let painter = CIContext(options: [.cacheIntermediates: false])
    private var showedAt = 0.0
    private let queue = DispatchQueue(label: "app.chefdriver.hands.eyes", qos: .userInteractive)
    private var mind = HandMind()
    private var isReady = false, looked = 0.0, handSeen = 0.0, face: (HandCore.Face, Double)?, faceTurn = 0
    private let hands: VNDetectHumanHandPoseRequest = { let r = VNDetectHumanHandPoseRequest(); r.maximumHandCount = 2; return r }()
    /// While he practises, the keyboard and mouse don't make the hand count for nothing.
    var practises = false
    /// There is a question that can be answered with the head.
    var asksHead: Bool { get { gate.withLock { asksHeadNow } } set { gate.withLock { asksHeadNow = newValue } } }
    private var asksHeadNow = false, head = HeadMind(), presence = Presence(), lookedForFace = 0.0
    /// Chef does something that a palm would stop.
    var stopsFirst: Bool { get { gate.withLock { stopsFirstNow } } set { gate.withLock { stopsFirstNow = newValue } } }
    private var stopsFirstNow = false
    var off: Set<String> { get { gate.withLock { offNow } } set { gate.withLock { offNow = newValue } } }
    private var offNow: Set<String> = []
    /// A slider was moved.
    func retune() { queue.async { self.tune() } }

    enum Trouble: Error { case notAllowed, noCamera, notWanted }
    /// Set at once on the main thread: a question for permission can be open for minutes, and by then nobody may want the camera.
    private let gate = NSLock()
    private var wanted = false
    private var isWanted: Bool { get { gate.withLock { wanted } } set { gate.withLock { wanted = newValue } } }

    /// `again`: it says it runs, but nothing comes.
    func start(again: Bool = false) async throws {
        isWanted = true
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw Trouble.notAllowed }
        try queue.sync {
            // One that was unplugged is not the same when it comes back.
            if isReady, (session.inputs.first as? AVCaptureDeviceInput)?.device.isConnected != true {
                session.stopRunning()
                session.beginConfiguration(); session.inputs.forEach(session.removeInput); session.outputs.forEach(session.removeOutput); session.commitConfiguration()
                isReady = false
            }
            if !isReady {
                // The one in the lid, not the iPhone that lies on the desk.
                guard let camera = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices.first ?? AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { throw Trouble.noCamera }
                session.beginConfiguration()
                session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
                session.addInput(input)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
                output.setSampleBufferDelegate(self, queue: queue)
                session.addOutput(output)
                session.commitConfiguration()
                // Following the user around would move the hand in the picture.
                AVCaptureDevice.centerStageControlMode = .cooperative
                if AVCaptureDevice.isCenterStageEnabled { AVCaptureDevice.isCenterStageEnabled = false }
                isReady = true
            }
            guard isWanted else { throw Trouble.notWanted }
            _ = mind.reset(); head = HeadMind(); lastFace = nil
            tune()
            trace = !practises && HandKeep.store.bool(forKey: "traces") ? HandTrace() : nil
            let screen = CGDisplayBounds(CGMainDisplayID()).size
            if screen.height > 0 { mind.screen = screen.width / screen.height }
            if again, session.isRunning { session.stopRunning() }
            if !session.isRunning { session.startRunning() }
            guard session.isRunning else { throw Trouble.noCamera }
        }
    }

    /// Whoever calls this puts everything away himself: no more events come.
    func stop() { isWanted = false; queue.async { if !self.isWanted, self.session.isRunning { self.session.stopRunning() }; _ = self.mind.reset(); if !self.isWanted { self.trace = nil } } }
    private var trace: HandTrace?
    func forget() { queue.async { _ = self.mind.reset() } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard isWanted, let picture = CMSampleBufferGetImageBuffer(sample) else { return }
        let now = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        if isWatched, now - showedAt >= 1.0 / 31, let mirror = mirror(picture) { showedAt = now; DispatchQueue.main.async { self.showed(mirror) } }
        // Nobody there: a look now and then is enough, and the Mac stays cool.
        guard now - looked >= (now - handSeen < 2 ? 1.0 / 31 : asksHead ? 1.0 / 16 : 1.0 / 8) else { return }
        looked = now
        look(at: picture, now: now)
    }

    func mirror(_ picture: CVPixelBuffer) -> CGImage? {
        let whole = CIImage(cvPixelBuffer: picture), scale = min(1, 1100 / whole.extent.width)
        let small = whole.transformed(by: CGAffineTransform(a: -scale, b: 0, c: 0, d: scale, tx: whole.extent.width * scale, ty: 0))
        return painter.createCGImage(small, from: small.extent.integral)
    }

    private func look(at picture: CVPixelBuffer, now: Double) {
        let width = Double(CVPixelBufferGetWidth(picture)) / Double(CVPixelBufferGetHeight(picture))
        let looker = VNImageRequestHandler(cvPixelBuffer: picture, orientation: .up), found = find(picture, looker, width: width, now: now)
        if !found.isEmpty { handSeen = now }
        if mind.wantsFace { faceTurn += 1; if faceTurn % 3 == 1 { face = Self.face(looker, width: width).map { ($0, now) } } } else { faceTurn = 0 }
        if let face, now - face.1 > 0.6 { self.face = nil }
        // How the head is turned, and whether anybody is there at all: only when somebody wants to know.
        let off = off, asksHead = asksHead && !off.contains("nod")
        var answer: HeadMind.Answer?, change: Presence.Change?
        if asksHead || now - lookedForFace > 1 {
            lookedForFace = now
            let turned = turned(looker, at: now)
            if asksHead, let turned, let pitch = turned.pitch, let yaw = turned.yaw {
                // Another face, or two that could both be his: nobody's nod counts.
                if turned.isAnother { head = HeadMind() }
                if !turned.isUnsure { answer = head.see(pitch: pitch, yaw: yaw, at: now) }
            }
            if !practises { change = presence.take(turned != nil || !found.isEmpty, at: Clock.now) }
        }
        mind.off = Set(HandMind.Kind.allCases.filter { off.contains($0.rawValue) })
        mind.stopsFirst = !practises && stopsFirst
        let isBusy = !practises && Self.usesKeysOrMouse
        let events = mind.see(found, face: face?.0, width: width, isBusy: isBusy, at: now)
        #if DEBUG
        if trace == nil, ProcessInfo.processInfo.environment["HANDS_TRACE"] != nil { trace = HandTrace() }
        #endif
        trace?.add(found, face: face?.0, width: width, isBusy: isBusy, stops: mind.stopsFirst, shape: mind.shape, events: events, at: now)
        #if DEBUG
        if ProcessInfo.processInfo.environment["HANDS_EACH"] != nil {
            for one in found.isEmpty ? [Hand([:])] : found { print(String(format: "%.2f", now), one.spots.isEmpty ? "none" : one.shape().rawValue, "spots", one.spots.count, one[.wrist] == nil ? "NO-WRIST" : "", String(format: "size %.2f", one.size), "tip", one[.indexTip].map { String(format: "%.2f,%.2f", $0.x, $0.y) } ?? "-", "straight", one.straight, "turn", turn.rawValue, mind.isArmed ? "ARMED" : "") }
        }
        #endif
        let sight = HandSight(hand: mind.hand, shape: mind.shape, isArmed: mind.isArmed, progress: mind.progress, events: events, width: width, face: face?.0, holding: mind.holding, head: answer, presence: change)
        DispatchQueue.main.async { self.saw(sight) }
    }

    /// Vision finds a hand that stands upright, and hardly one that lies flat, as a hand does on its way to a lower corner. Such a hand it finds
    /// in the same picture turned by a quarter. So the picture is turned with the hand, and turned around once when the hand is lost.
    private var turn = CGImagePropertyOrientation.up, side = CGImagePropertyOrientation.left, tries = 0, missed = 0, pairAt = -9.0
    private func find(_ picture: CVPixelBuffer, _ upright: VNImageRequestHandler, width: Double, now: Double) -> [Hand] {
        func see(_ turn: CGImagePropertyOrientation) -> [Hand] {
            try? (turn == .up ? upright : VNImageRequestHandler(cvPixelBuffer: picture, orientation: turn)).perform([hands])
            return (hands.results ?? []).map { Self.hand($0, width: width, turn: turn) }.filter { turn == .up || $0.spots.count >= 14 }
        }
        tries += 1
        func anchor(_ hand: Hand) -> Spot? { hand[.indexMCP] ?? hand[.middleMCP] ?? hand[.wrist] }
        // The hand that is the pointer: another one in the picture is no reason to give it up.
        let mine = mind.pointing
        func isMine(_ hand: Hand) -> Bool { guard let mine, let a = anchor(mine), let b = anchor(hand) else { return false }; return a.away(from: b) < max(mine.size, hand.size) * 1.6 }
        func join(_ more: [Hand], to all: [Hand]) -> [Hand] { all + more.filter { one in !all.contains { other in anchor(one).flatMap { a in anchor(other).map { a.away(from: $0) < max(one.size, other.size) * 0.9 } } ?? true } } }
        if turn != .up { side = turn }
        var found = see(turn)
        let showsBoth = found.count > 1
        // One hand may lie flat and the other stand upright. While there are two, both ways every time: a zoom needs them in every picture.
        if found.count == 1, now - pairAt < 1 || turn != .up && tries % 4 == 0 { found = join(see(turn == .up ? side : .up), to: found) }
        if found.count > 1 { pairAt = now }
        if found.isEmpty || mine != nil && !found.contains(where: isMine) {
            missed += 1
            let others = [CGImagePropertyOrientation.up, .left, .right].filter { $0 != turn }
            // All of them while it has just gone, then one at a time: the pictures come thirty times a second.
            for other in missed <= 3 && now - handSeen < 1.5 ? others : [others[tries % 2]] {
                let more = see(other)
                if mine != nil ? more.contains(where: isMine) : !more.isEmpty { (found, turn) = (join(found, to: more), other); break }
            }
            if found.isEmpty, now - handSeen >= 1.5 { turn = .up }
        } else { missed = 0 }
        if !showsBoth, let lean = (found.first(where: isMine) ?? (found.count == 1 ? found[0] : nil))?.lean {
            // The user sees himself in a mirror, the camera doesn't.
            if lean < -55, lean > -150 { turn = .left } else if lean > 55, lean < 150 { turn = .right } else if abs(lean) < 35 { turn = .up }
        }
        return found
    }

    /// `defaults write app.chefdriver.hands reach 2.8` and so on: tried out without a new build, which would ask for every permission again.
    private func tune() {
        func number(_ key: String, _ old: Double) -> Double { let v = HandKeep.store.double(forKey: key); return v > 0 ? v : old }
        mind.rules.holdPoint = number("holdPoint", mind.rules.holdPoint); mind.rules.holdPalm = number("holdPalm", mind.rules.holdPalm); mind.rules.holdLips = number("holdLips", mind.rules.holdLips)
        mind.rules.stillPoint = number("stillPoint", mind.rules.stillPoint); mind.rules.stillPalm = number("stillPalm", mind.rules.stillPalm); mind.rules.stillPinch = number("stillPinch", mind.rules.stillPinch)
        mind.rules.reach = number("reach", mind.rules.reach); mind.rules.smallest = number("smallest", mind.rules.smallest); mind.rules.forgives = number("forgives", mind.rules.forgives)
        mind.rules.scrollFrom = number("scrollFrom", mind.rules.scrollFrom); mind.rules.holdGrab = number("holdGrab", mind.rules.holdGrab)
        mind.rules.calm = number("calm", mind.rules.calm); mind.rules.swipeFrom = number("swipeFrom", mind.rules.swipeFrom); mind.rules.flickFrom = number("flickFrom", mind.rules.flickFrom)
        mind.rules.holdWindow = number("holdWindow", mind.rules.holdWindow); mind.rules.holdBefore = number("holdBefore", mind.rules.holdBefore)
        mind.rules.holdThumb = number("holdThumb", mind.rules.holdThumb); mind.rules.holdEar = number("holdEar", mind.rules.holdEar)
    }

    /// The keyboard and the mouse, used by him or by Chef. What this app does with the pointer doesn't count.
    private static var usesKeysOrMouse: Bool {
        let since = [CGEventType.keyDown, .flagsChanged, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .rightMouseDragged, .otherMouseDown, .otherMouseDragged, .mouseMoved, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 9
        return since < 0.7
    }

    private static let names: [(VNHumanHandPoseObservation.JointName, Joint)] = [
        (.wrist, .wrist), (.thumbCMC, .thumbCMC), (.thumbMP, .thumbMP), (.thumbIP, .thumbIP), (.thumbTip, .thumbTip),
        (.indexMCP, .indexMCP), (.indexPIP, .indexPIP), (.indexDIP, .indexDIP), (.indexTip, .indexTip),
        (.middleMCP, .middleMCP), (.middlePIP, .middlePIP), (.middleDIP, .middleDIP), (.middleTip, .middleTip),
        (.ringMCP, .ringMCP), (.ringPIP, .ringPIP), (.ringDIP, .ringDIP), (.ringTip, .ringTip),
        (.littleMCP, .littleMCP), (.littlePIP, .littlePIP), (.littleDIP, .littleDIP), (.littleTip, .littleTip)]

    /// Vision counts from the lower left of the picture; the user expects a mirror.
    private static func hand(_ seen: VNHumanHandPoseObservation, width: Double, turn: CGImagePropertyOrientation = .up) -> Hand {
        var spots: [Joint: Spot] = [:]
        for (name, joint) in names {
            guard let p = try? seen.recognizedPoint(name), p.confidence > 0.3 else { continue }
            // Back to the picture as it was.
            let (x, y) = switch turn { case .left: (p.location.y, 1 - p.location.x); case .right: (1 - p.location.y, p.location.x); default: (p.location.x, p.location.y) }
            spots[joint] = Spot((1 - x) * width, 1 - y)
        }
        return Hand(spots)
    }

    /// In degrees.
    private var lastFace: CGRect?, lastFaceAt = 0.0
    private func turned(_ looker: VNImageRequestHandler, at now: Double) -> (pitch: Double?, yaw: Double?, isAnother: Bool, isUnsure: Bool)? {
        let ask = VNDetectFaceRectanglesRequest()
        ask.revision = VNDetectFaceRectanglesRequestRevision3
        try? looker.perform([ask])
        let all = (ask.results ?? []).filter { $0.boundingBox.width > 0.05 }.sorted { $0.boundingBox.width > $1.boundingBox.width }
        // One picture without it is still the same face after it: a nod goes on.
        guard let face = all.first else { if now - lastFaceAt > 0.6 { lastFace = nil }; return nil }
        let box = face.boundingBox, isAnother = lastFace.map { hypot($0.midX - box.midX, $0.midY - box.midY) > box.width * 0.6 } ?? true
        (lastFace, lastFaceAt) = (box, now)
        return (face.pitch.map { $0.doubleValue * 180 / .pi }, face.yaw.map { $0.doubleValue * 180 / .pi }, isAnother, all.count > 1 && all[1].boundingBox.width > box.width * 0.6)
    }

    private static func face(_ looker: VNImageRequestHandler, width: Double) -> HandCore.Face? {
        let ask = VNDetectFaceLandmarksRequest()
        try? looker.perform([ask])
        guard let face = ask.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }), let lips = face.landmarks?.outerLips?.normalizedPoints, !lips.isEmpty else { return nil }
        let box = face.boundingBox, n = CGFloat(lips.count)
        let x = box.minX + box.width * lips.reduce(0) { $0 + $1.x } / n, y = box.minY + box.height * lips.reduce(0) { $0 + $1.y } / n
        return HandCore.Face(mouth: Spot((1 - x) * width, 1 - y), width: box.width * width)
    }

    // MARK: Tests

    /// Looks at pictures or a film instead of the camera and prints what it sees.
    func play(_ url: URL) {
        queue.sync {
            // A folder: its pictures one after the other, thirty a second.
            if let all = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil), !all.isEmpty {
                mind = HandMind(); practises = true
                var took = 0.0, count = 0
                for file in all.sorted(by: { $0.path < $1.path }) {
                    guard let cg = NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil), let picture = Self.buffer(cg) else { continue }
                    let began = Date()
                    look(at: picture, now: Double(count) / 30)
                    took += Date().timeIntervalSince(began); count += 1
                }
                print(url.lastPathComponent, count, "pictures,", String(format: "%.1f ms each", took / Double(max(1, count)) * 1000))
                return
            }
            if let image = NSImage(contentsOf: url), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let picture = Self.buffer(cg) {
                mind = HandMind(); practises = true
                let shown = saw
                saw = { _ in }
                let looker = VNImageRequestHandler(cvPixelBuffer: picture)
                try? looker.perform([hands])
                let width = Double(cg.width) / Double(cg.height), face = Self.face(looker, width: width)
                for seen in hands.results ?? [] {
                    let hand = Self.hand(seen, width: width)
                    print(url.lastPathComponent, hand.shape().rawValue, String(format: "size %.2f, %d places, sure %.2f", hand.size, hand.spots.count, seen.confidence), face.map { String(format: "lips %.2f of the face away", $0.mouth.away(from: hand[.indexTip] ?? Spot(9, 9), to: hand[.indexPIP] ?? Spot(9, 9)) / $0.width) } ?? "no face")
                }
                if hands.results?.isEmpty != false { print(url.lastPathComponent, "no hand") }
                saw = shown
                return
            }
            let film = AVURLAsset(url: url)
            guard let track = film.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: film) else { return print("can't read", url.path) }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange])
            reader.add(output); reader.startReading()
            practises = true
            let began = Date()
            var count = 0, first: Double?
            while let sample = output.copyNextSampleBuffer(), let picture = CMSampleBufferGetImageBuffer(sample) {
                let now = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                first = first ?? now
                let wait = now - first! - Date().timeIntervalSince(began)
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                look(at: picture, now: now); count += 1
            }
            print("\(count) pictures in \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
        }
    }

    private static func buffer(_ image: CGImage) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, nil, &made)
        guard let made else { return nil }
        CVPixelBufferLockBaseAddress(made, []); defer { CVPixelBufferUnlockBaseAddress(made, []) }
        let context = CGContext(data: CVPixelBufferGetBaseAddress(made), width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(made), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return made
    }
}
