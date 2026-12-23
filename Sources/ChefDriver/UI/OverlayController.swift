import AppKit
import Combine
import QuartzCore
import SwiftUI
import ChefCore

/// The transparent, click-through drawing layer above every app: annotations, the agent's
/// cursor badge, click ripples and the "working" edge glow.
///
/// One borderless window per display. Each window hosts a container layer whose coordinate
/// space *is* Quartz global (its bounds origin is the screen's Quartz origin inside a flipped layer),
/// so every drawing is built directly in the contract's coordinates and simply appears on
/// whichever displays it touches. Windows are ordered out whenever nothing is shown, and no
/// animation runs while idle.
@MainActor
final class OverlayController: OverlayPresenting {
    /// Below Chef's bar and the answer panel, over other apps.
    static let glowLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
    private var overlays: [OverlayScreenLayers] = []
    private var windowsShown = false

    private var annotationOrder: [UUID] = []
    private var annotations: [UUID: ResolvedAnnotation] = [:]
    /// Instantiated layer trees, one per overlay window that shows the annotation.
    private var annotationLayers: [UUID: [CALayer]] = [:]
    /// Current layout of each annotation (Quartz), for hit testing the real pointer.
    private var plans: [UUID: OverlayAnnotationPlan] = [:]

    /// The remove button that appears on the drawing under the user's pointer.
    /// Created the first time it is needed.
    private var dismissChip: OverlayDismissChip?
    private var pointerMonitors: [Any] = []
    /// The annotation the pointer is resting on (the chip shows for it after a short dwell).
    private var hoverCandidate: UUID?
    private var chipShowTask: Task<Void, Never>?
    private var chipHideTask: Task<Void, Never>?
    /// The chip stays away until then (the agent's pointer is moving).
    private var chipSuppressedUntil: TimeInterval = 0
    private var agentPointerSubscription: AnyCancellable?

    private static let chipShowDwell: TimeInterval = 0.12
    private static let chipHideDelay: TimeInterval = 0.25

    private var cursorShown = false
    private var cursorHideTask: Task<Void, Never>?
    private var working = false
    /// Fade-outs and ripples still on screen; windows stay up until they finish.
    private var transientCount = 0

    private var screenChangeSubscription: AnyCancellable?

    private static let cursorAutoHideDelay: TimeInterval = 3
    private static let fadeOutDuration: CFTimeInterval = 0.15

    private var lookSubscription: AnyCancellable?
    private var shownLook = CalmLook.signature

    /// The user chose another look, or how agents look in the calm one.
    private func lookChanged() {
        guard CalmLook.signature != shownLook else { return }
        shownLook = CalmLook.signature
        AgentSkin.applyLook()
        rebuildWindows()
    }

    init() {
        rebuildWindows()
        lookSubscription = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.lookChanged() } }
        screenChangeSubscription = NotificationCenter.default
            .publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.rebuildWindows() }
            }
        agentPointerSubscription = NotificationCenter.default
            .publisher(for: UIAgentPointer.willMoveNotification)
            .sink { [weak self] note in
                let duration = UIAgentPointer.move(from: note)?.duration ?? 0
                MainActor.assumeIsolated { self?.agentPointerWillMove(duration: duration) }
            }
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: - Annotations

    @discardableResult
    func showAnnotation(_ annotation: ResolvedAnnotation) -> UUID {
        let id = UUID()
        guard let plan = OverlayDrawing.plan(for: annotation) else { return id }
        annotationOrder.append(id)
        annotations[id] = annotation
        plans[id] = plan
        updateWindowVisibility()
        attachLayers(for: id, plan: plan, animated: true)
        updatePointerMonitors()
        return id
    }

    func removeAnnotation(_ id: UUID) {
        guard annotations.removeValue(forKey: id) != nil else { return }
        annotationOrder.removeAll { $0 == id }
        plans.removeValue(forKey: id)
        hideChip()
        updatePointerMonitors()
        fadeOutAndRemove(annotationLayers.removeValue(forKey: id) ?? [])
    }

    func clearAnnotations() {
        let layers = annotationOrder.flatMap { annotationLayers[$0] ?? [] }
        annotationOrder.removeAll()
        annotations.removeAll()
        annotationLayers.removeAll()
        plans.removeAll()
        hideChip()
        updatePointerMonitors()
        fadeOutAndRemove(layers)
    }

    // MARK: - Remove button on hover

    /// Watches the real pointer only while there is something to remove.
    private func updatePointerMonitors() {
        if plans.isEmpty {
            pointerMonitors.forEach(NSEvent.removeMonitor)
            pointerMonitors.removeAll()
            return
        }
        guard pointerMonitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let synthetic = OverlayDismissChip.isSynthetic(event)
            MainActor.assumeIsolated { if !synthetic { self?.pointerMoved() } }
        }) {
            pointerMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if !OverlayDismissChip.isSynthetic(event) { self?.pointerMoved() }
            return event
        }) {
            pointerMonitors.append(local)
        }
    }

    private func pointerMoved() {
        guard ProcessInfo.processInfo.systemUptime >= chipSuppressedUntil else { return }
        let mouse = NSEvent.mouseLocation
        if let chip = dismissChip, chip.isShown, chip.frame.contains(mouse) {
            cancelChipHide()
            return
        }
        let point = ScreenGeometry.quartzPoint(fromCocoa: mouse)
        // Topmost (most recent) first.
        let hit = annotationOrder.reversed().first { id in plans[id].map { OverlayDrawing.hitTest($0, point) } ?? false }
        guard let hit else {
            hoverCandidate = nil
            chipShowTask?.cancel()
            chipShowTask = nil
            scheduleChipHide()
            return
        }
        cancelChipHide()
        if let chip = dismissChip, chip.isShown, chip.annotationID == hit { return }
        guard hoverCandidate != hit else { return }
        hoverCandidate = hit
        chipShowTask?.cancel()
        chipShowTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(Self.chipShowDwell)) } catch { return }
            guard let self, self.hoverCandidate == hit, let plan = self.plans[hit],
                  ProcessInfo.processInfo.systemUptime >= self.chipSuppressedUntil else { return }
            self.chipShowTask = nil
            let visible = OverlayDrawing.visibleFrame(near: CGPoint(x: plan.bounds.minX, y: plan.bounds.minY))
            let center = ScreenGeometry.cocoaPoint(fromQuartz: OverlayDrawing.dismissAnchor(for: plan, visibleFrame: visible))
            let chip = self.dismissChip ?? OverlayDismissChip { [weak self] id in self?.removeAnnotation(id) }
            self.dismissChip = chip
            chip.show(for: hit, centeredAt: center, animated: !self.reduceMotion)
        }
    }

    private func scheduleChipHide() {
        guard dismissChip?.isShown == true, chipHideTask == nil else { return }
        chipHideTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(Self.chipHideDelay)) } catch { return }
            guard let self else { return }
            self.chipHideTask = nil
            // Still on the button (it gets no global events of its own): keep it.
            if self.dismissChip?.frame.contains(NSEvent.mouseLocation) == true { return }
            self.hideChip()
        }
    }

    private func cancelChipHide() {
        chipHideTask?.cancel()
        chipHideTask = nil
    }

    private func hideChip() {
        chipShowTask?.cancel()
        chipShowTask = nil
        cancelChipHide()
        hoverCandidate = nil
        dismissChip?.hide(animated: !reduceMotion)
    }

    /// The agent's pointer is about to move (and maybe click): the remove button stays out of its way.
    private func agentPointerWillMove(duration: TimeInterval) {
        chipSuppressedUntil = ProcessInfo.processInfo.systemUptime + max(0, duration) + 0.6
        hideChip()
    }

    private func attachLayers(for id: UUID, plan: OverlayAnnotationPlan, animated: Bool) {
        var layers: [CALayer] = []
        withoutImplicitAnimations {
            for overlay in overlays where overlay.quartzFrame.intersects(plan.bounds) {
                let layer = OverlayDrawing.makeLayer(for: plan, scale: overlay.scale, animated: animated)
                overlay.addDrawing(layer)
                layers.append(layer)
            }
        }
        annotationLayers[id] = layers
    }

    // MARK: - Agent cursor

    var agentCursorPoint: CGPoint? { cursorShown ? lastCursorPoint : nil }

    func moveAgentCursor(to point: CGPoint, duration: TimeInterval) {
        // Before the real pointer moves (and clicks): lets the command panel step out of the way.
        UIAgentPointer.postWillMove(to: point, duration: duration)
        let glide = reduceMotion ? 0 : max(0, duration)
        lastCursorPoint = point
        let wasShown = cursorShown
        let startPoint = overlays.first.map { $0.cursor.presentation()?.position ?? $0.cursor.position }
        cursorShown = true
        updateWindowVisibility()

        withoutImplicitAnimations {
            for overlay in overlays {
                let badge = overlay.cursor
                guard wasShown else {
                    // Appearing (possibly mid fade-out): jump to the point and fade in.
                    badge.removeAllAnimations()
                    badge.position = point
                    badge.opacity = 1
                    badge.isHidden = false
                    if !emergeFromBar(badge, to: point, in: overlay) {
                        OverlayDrawing.fadeIn(badge, duration: 0.12, delay: 0, now: CACurrentMediaTime())
                    }
                    continue
                }
                let from = badge.presentation()?.position ?? badge.position
                badge.position = point
                guard glide > 0 else {
                    badge.removeAnimation(forKey: "move")
                    continue
                }
                if overlay.chef != nil { continue } // flown frame by frame below
                let move = CAKeyframeAnimation(keyPath: "position")
                move.path = Self.arcPath(from: from, to: point)
                move.duration = glide
                move.calculationMode = .paced
                move.timingFunction = Self.cursorEasing
                badge.add(move, forKey: "move")
            }
        }
        setCursorFloat(true)
        if !reduceMotion, overlays.contains(where: { $0.chef != nil }) { runClock(near: point) }
        if wasShown, glide > 0, let startPoint, overlays.contains(where: { $0.chef != nil }) {
            fly(from: startPoint, to: point, duration: glide)
        } else if wasShown, glide > 0, let startPoint {
            if !CalmLook.isOn {
                leanCursor(dx: point.x - startPoint.x, distance: hypot(point.x - startPoint.x, point.y - startPoint.y), duration: glide)
                spawnTrail(from: startPoint, to: point, duration: glide)
            }
        }
        scheduleCursorAutoHide(after: glide + Self.cursorAutoHideDelay)
        if TeamLink.shared != nil { registerSelf(working: true) } // teammates look at him and send notes here
    }

    // MARK: - Chef in 3D

    private enum Motion {
        case flight(ChefFlight, start: CFTimeInterval, duration: CFTimeInterval)
        case press(start: CFTimeInterval)
        case nod(start: CFTimeInterval)
    }
    /// How far he has turned towards what he looks at.
    private var gaze = (yaw: 0.0, pitch: 0.0, x: 0.0, y: 0.0)
    private var gazeAt: CGPoint?
    private var gazeUntil: CFTimeInterval = 0
    private var talksUntil: CFTimeInterval = 0
    /// He stays on screen, also when nothing moves (a team is together).
    var stays = false { didSet { if !stays, oldValue, cursorShown { scheduleCursorAutoHide(after: Self.cursorAutoHideDelay) } } }
    private var motion: Motion?
    private lazy var clock = FrameClock { [weak self] in self?.chefFrame() }

    private func fly(from start: CGPoint, to end: CGPoint, duration: CFTimeInterval) {
        startMotion(.flight(ChefFlight(from: start, to: end), start: CACurrentMediaTime(), duration: duration), near: end)
        withoutImplicitAnimations { overlays.forEach { $0.cursor.position = start } } // off the end point before the first refresh
    }

    private func startMotion(_ next: Motion, near point: CGPoint) {
        motion = next
        runClock(near: point)
    }

    /// One clock draws every frame while he is on screen: flight, press, face and fur.
    private func runClock(near point: CGPoint) {
        let screen = NSScreen.screens.first { ScreenGeometry.quartzFrame(of: $0).contains(point) }
        if clockScreen != screen { clock.stop() }
        clockScreen = screen
        clock.run(on: screen)
    }
    private var clockScreen: NSScreen?
    private var lastFrame: CFTimeInterval = 0

    private func chefFrame() {
        let now = CACurrentMediaTime()
        let dt = min(max(now - lastFrame, 0), 0.1)
        // In the air every frame counts; standing, thirty a second are enough.
        if motion == nil, dt < 0.03 { return }
        lastFrame = now
        var pose = ChefPose.rest
        var place: CGPoint?
        switch motion {
        case let .flight(flight, start, duration):
            let t = (now - start) / max(duration, 0.01)
            (place, pose) = flight.at(t)
            if t >= 1 { motion = nil }
        case let .press(start):
            pose = ChefFlight.press(now - start)
            if now - start >= ChefFlight.pressDuration { motion = nil }
        case let .nod(start):
            let t = now - start
            pose.pitch += 26 * sin(t * 13) * exp(-t * 3.2)
            pose.squash = 0.07 * sin(t * 13) * exp(-t * 3.2)
            if t > 1 { motion = nil }
        case nil: break
        }
        turn(&pose, now: now, dt: dt)
        withoutImplicitAnimations {
            for overlay in overlays {
                var speed = CGVector.zero
                if let place, dt > 0.001 {
                    let before = overlay.cursor.position
                    speed = CGVector(dx: (place.x - before.x) / dt, dy: (place.y - before.y) / dt)
                }
                if let place { overlay.cursor.position = place }
                // Only the screen he is on needs a picture.
                guard overlay.quartzFrame.insetBy(dx: -120, dy: -120).contains(overlay.cursor.position) else { continue }
                overlay.chef?.advance(dt, pose: pose, speed: speed)
                overlay.chef?.show(pose)
            }
        }
        if motion == nil, !cursorShown, transientCount == 0 { clock.stop() }
    }

    // MARK: - Agents talking to each other

    /// Turns towards `point` for a while (nil: back to normal).
    func look(at point: CGPoint?, for seconds: TimeInterval) {
        gazeAt = point
        gazeUntil = CACurrentMediaTime() + seconds
        if cursorShown, let here = lastCursorPoint, !reduceMotion { runClock(near: here) }
    }

    func nod() {
        guard !reduceMotion, cursorShown, let here = lastCursorPoint else { return }
        startMotion(.nod(start: CACurrentMediaTime()), near: here)
    }

    /// Says `text` with a moving mouth, for exactly `seconds`.
    func speak(_ text: String, for seconds: TimeInterval) {
        presentSpeech(text, isReply: false, seconds: seconds)
        talksUntil = CACurrentMediaTime() + min(seconds, 0.5 + Double(text.count) / 26)
        let before = ChefFeelings.mood == .talking ? .happy : ChefFeelings.mood
        ChefFeelings.feel(.talking)
        let mine = talksUntil
        afterDelay(mine - CACurrentMediaTime()) { [weak self] in
            if self?.talksUntil == mine, ChefFeelings.mood == .talking { ChefFeelings.feel(before) }
        }
    }

    private func turn(_ pose: inout ChefPose, now: CFTimeInterval, dt: Double) {
        var goal = (yaw: 0.0, pitch: 0.0, x: 0.0, y: 0.0)
        if let target = gazeAt, now < gazeUntil, let here = lastCursorPoint {
            let dx = Double(target.x - here.x), dy = Double(target.y - here.y)
            let distance = max(1, hypot(dx, dy))
            goal = (dx / distance * 44 - ChefPose.rest.yaw, dy / distance * 20 - ChefPose.rest.pitch, dx / distance, -dy / distance)
        }
        let k = 1 - exp(-dt * 9)
        gaze.yaw += (goal.yaw - gaze.yaw) * k
        gaze.pitch += (goal.pitch - gaze.pitch) * k
        gaze.x += (goal.x - gaze.x) * k
        gaze.y += (goal.y - gaze.y) * k
        // In the air he looks where he flies.
        if case .flight = motion { return }
        pose.yaw += gaze.yaw
        pose.pitch += gaze.pitch
        pose.lookX += gaze.x
        pose.lookY += gaze.y
        if now < talksUntil {
            pose.squash += 0.035 * sin(now * 17)
            pose.roll += 3 * sin(now * 5.3)
        }
    }

    static let noteFlight: TimeInterval = 0.8

    /// A little card in the agent's colour flies from him to a teammate, turning in the air, and lands with a ring.
    func sendNote(to end: CGPoint) {
        guard !reduceMotion, cursorShown, let start = lastCursorPoint else { return }
        let from = CGPoint(x: start.x + 46, y: start.y + 30), to = CGPoint(x: end.x + 46, y: end.y + 40)
        let targets = overlays.filter { $0.quartzFrame.contains(from) || $0.quartzFrame.contains(to) }
        guard !targets.isEmpty else { return }
        let accent = AgentIdentity.accent
        let rise = max(90, hypot(to.x - from.x, to.y - from.y) * 0.28)
        let path = CGMutablePath()
        path.move(to: from)
        path.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) / 2, y: min(from.y, to.y) - rise))
        transientCount += 1
        updateWindowVisibility()
        let layers = withoutImplicitAnimations {
            targets.flatMap { overlay -> [CALayer] in
                let thread = CAShapeLayer()
                thread.path = path
                thread.fillColor = nil
                thread.strokeColor = accent.cgColor
                thread.lineWidth = 3.5
                thread.lineCap = .round
                thread.shadowColor = accent.cgColor
                thread.shadowOpacity = 1
                thread.shadowRadius = 7
                thread.shadowOffset = .zero
                thread.strokeEnd = 0
                thread.opacity = 0
                overlay.addDrawing(thread)
                let head = CABasicAnimation(keyPath: "strokeEnd")
                head.fromValue = 0
                head.toValue = 1
                let tail = CAKeyframeAnimation(keyPath: "strokeStart")
                tail.values = [0, 0, 0.82]
                tail.keyTimes = [0, 0.3, 1]
                let shine = CAKeyframeAnimation(keyPath: "opacity")
                shine.values = [0, 0.9, 0.9, 0]
                shine.keyTimes = [0, 0.1, 0.85, 1]
                let line = CAAnimationGroup()
                line.animations = [head, tail, shine]
                line.duration = Self.noteFlight
                line.timingFunction = Self.cursorEasing
                thread.add(line, forKey: "fly")

                let card = CALayer()
                card.bounds = CGRect(x: 0, y: 0, width: 46, height: 34)
                card.cornerRadius = 8
                card.backgroundColor = NSColor.white.cgColor
                card.borderColor = accent.cgColor
                card.borderWidth = 3
                card.shadowColor = NSColor.black.cgColor
                card.shadowOpacity = 0.4
                card.shadowRadius = 8
                card.shadowOffset = CGSize(width: 5, height: 10)
                card.contentsScale = overlay.scale
                for (i, width) in [24.0, 28, 16].enumerated() {
                    let bar = CALayer()
                    bar.frame = CGRect(x: 9, y: 9 + CGFloat(i) * 6.5, width: width, height: 3)
                    bar.cornerRadius = 1.5
                    bar.backgroundColor = accent.withAlphaComponent(0.85).cgColor
                    card.addSublayer(bar)
                }
                card.position = to
                card.opacity = 0
                overlay.addDrawing(card)
                let move = CAKeyframeAnimation(keyPath: "position")
                move.path = path
                move.calculationMode = .paced
                let spin = CAKeyframeAnimation(keyPath: "transform")
                spin.values = [(-40.0, 0.4), (120, 1.3), (300, 1.25), (360, 0.75)].map { turn, size in
                    var t = CATransform3DIdentity
                    t.m34 = -1 / 420
                    t = CATransform3DRotate(t, turn * .pi / 180, 0.25, 1, 0.1)
                    return NSValue(caTransform3D: CATransform3DScale(t, size, size, 1))
                }
                let show = CAKeyframeAnimation(keyPath: "opacity")
                show.values = [0, 1, 1, 0]
                show.keyTimes = [0, 0.08, 0.93, 1]
                let trip = CAAnimationGroup()
                trip.animations = [move, spin, show]
                trip.duration = Self.noteFlight
                trip.timingFunction = Self.cursorEasing
                card.add(trip, forKey: "trip")

                let ring = Self.makeRipple(at: to, scale: overlay.scale, fromScale: 0.2, duration: 0.45, radius: 58, delay: Self.noteFlight * 0.95)
                overlay.addDrawing(ring)
                return [thread, card, ring]
            }
        }
        afterDelay(Self.noteFlight + 0.6) { [weak self] in
            withoutImplicitAnimations { layers.forEach { $0.removeFromSuperlayer() } }
            guard let self else { return }
            self.transientCount -= 1
            self.updateWindowVisibility()
        }
    }

    // MARK: - Cursor path

    /// Slow start, fast middle, soft landing.
    private static let cursorEasing = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.2, 1)

    /// The control point of the gentle arc between two points (nil for short hops, which go straight).
    private static func arcControl(from a: CGPoint, to b: CGPoint) -> CGPoint? {
        if CalmLook.isOn { return nil } // straight to the point
        let dx = b.x - a.x, dy = b.y - a.y
        let distance = hypot(dx, dy)
        guard distance > 60 else { return nil }
        let bend = min(distance * 0.16, 80) * (dx >= 0 ? -1 : 1)
        return CGPoint(x: (a.x + b.x) / 2 - dy / distance * bend, y: (a.y + b.y) / 2 + dx / distance * bend)
    }

    private static func arcPath(from a: CGPoint, to b: CGPoint) -> CGPath {
        let path = CGMutablePath()
        path.move(to: a)
        if let control = arcControl(from: a, to: b) { path.addQuadCurve(to: b, control: control) } else { path.addLine(to: b) }
        return path
    }

    /// The point at `fraction` (0...1) along the arc.
    private static func arcPoint(from a: CGPoint, to b: CGPoint, fraction f: CGFloat) -> CGPoint {
        guard let c = arcControl(from: a, to: b) else {
            return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
        }
        let u = 1 - f
        return CGPoint(x: u * u * a.x + 2 * u * f * c.x + f * f * b.x, y: u * u * a.y + 2 * u * f * c.y + f * f * b.y)
    }

    /// When, as a fraction of the duration, the cursor has covered `progress` of the path (inverse of the easing).
    private static func timeForProgress(_ progress: Double) -> Double {
        func bezier(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            3 * (1 - s) * (1 - s) * s * p1 + 3 * (1 - s) * s * s * p2 + s * s * s
        }
        var low = 0.0, high = 1.0
        for _ in 0..<30 {
            let mid = (low + high) / 2
            if bezier(mid, 0, 1) < progress { low = mid } else { high = mid }
        }
        return bezier((low + high) / 2, 0.45, 0.2)
    }

    // MARK: - Cursor animation

    private func cursorSublayers(named name: String) -> [CALayer] {
        overlays.compactMap { overlay in overlay.cursor.sublayers?.first { $0.name == name } }
    }

    /// A slow float while the cursor is on screen (removed when it hides, so an idle overlay costs nothing).
    private func setCursorFloat(_ on: Bool) {
        for halo in overlays.compactMap({ overlay in
            overlay.cursor.sublayers?.first { $0.name == "pointer" }?.sublayers?.first { $0.name == "aura" }
        }) {
            if on, !reduceMotion, !CalmLook.isOn, halo.animation(forKey: "breathe") == nil {
                let breathe = CABasicAnimation(keyPath: "opacity")
                breathe.fromValue = 0.45
                breathe.toValue = 1
                breathe.duration = 1.3
                breathe.autoreverses = true
                breathe.repeatCount = .infinity
                breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                halo.add(breathe, forKey: "breathe")
            } else if !on {
                halo.removeAnimation(forKey: "breathe")
            }
        }
        for layer in cursorSublayers(named: "pointer") + cursorSublayers(named: "pill") {
            if on {
                guard !reduceMotion, !CalmLook.isOn, layer.animation(forKey: "float") == nil else { continue }
                let bob = CABasicAnimation(keyPath: "transform.translation.y")
                bob.fromValue = -1.6
                bob.toValue = 1.6
                bob.duration = 1.1
                bob.autoreverses = true
                bob.repeatCount = .infinity
                bob.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(bob, forKey: "float")
            } else {
                layer.removeAnimation(forKey: "float")
            }
        }
    }

    /// The pointer leans into a horizontal move and settles back, like a hand moving it.
    private func leanCursor(dx: CGFloat, distance: CGFloat, duration: CFTimeInterval) {
        guard !reduceMotion, distance > 12, duration > 0.05 else { return }
        let lean = max(-0.4, min(0.4, dx / max(distance, 1) * 0.4))
        let tilt = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        tilt.values = [0, lean, 0]
        tilt.keyTimes = [0, 0.4, 1]
        tilt.duration = duration
        tilt.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        for layer in cursorSublayers(named: "pointer") { layer.add(tilt, forKey: "lean") }
    }

    /// A short comet tail: small dots along the path that light up as the cursor passes and fade.
    private func spawnTrail(from start: CGPoint, to end: CGPoint, duration: CFTimeInterval) {
        let distance = hypot(end.x - start.x, end.y - start.y)
        guard !reduceMotion, duration > 0.12, distance > 40 else { return }
        let targets = overlays.filter {
            let area = $0.quartzFrame.insetBy(dx: -30, dy: -30)
            return area.contains(start) || area.contains(end)
        }
        guard !targets.isEmpty else { return }
        let count = min(10, Int(distance / 28) + 3)
        let life: CFTimeInterval = 0.5
        transientCount += 1
        updateWindowVisibility()

        var dots: [CALayer] = []
        withoutImplicitAnimations {
            for overlay in targets {
                for i in 1...count {
                    let fraction = CGFloat(i) / CGFloat(count + 1)
                    let dot = CALayer()
                    dot.bounds = CGRect(x: 0, y: 0, width: 11, height: 11)
                    dot.cornerRadius = 5.5
                    dot.backgroundColor = AgentIdentity.accent.cgColor
                    dot.position = Self.arcPoint(from: start, to: end, fraction: fraction)
                    dot.opacity = 0
                    // The cursor eases out (cubic): it reaches this fraction of the path at this fraction of the time.
                    let passes = duration * Self.timeForProgress(Double(fraction))
                    let fade = CAKeyframeAnimation(keyPath: "opacity")
                    fade.values = [0, 0.8, 0]
                    fade.keyTimes = [0, 0.15, 1]
                    let shrink = CABasicAnimation(keyPath: "transform.scale")
                    shrink.fromValue = 1
                    shrink.toValue = 0.2
                    let group = CAAnimationGroup()
                    group.animations = [fade, shrink]
                    group.duration = life
                    group.beginTime = CACurrentMediaTime() + passes
                    overlay.addDrawing(dot)
                    dot.add(group, forKey: "trail")
                    dots.append(dot)
                }
            }
        }
        afterDelay(duration + life + 0.1) { [weak self] in
            withoutImplicitAnimations { dots.forEach { $0.removeFromSuperlayer() } }
            guard let self else { return }
            self.transientCount -= 1
            self.updateWindowVisibility()
        }
    }

    /// The click: the pointer presses in, overshoots and settles; the name pill bumps with it.
    private func pressCursor() {
        guard !reduceMotion else { return }
        if overlays.contains(where: { $0.chef != nil }) {
            if let point = lastCursorPoint {
                withoutImplicitAnimations { overlays.forEach { $0.cursor.position = point } }
                startMotion(.press(start: CACurrentMediaTime()), near: point)
            }
            return
        }
        let press = CAKeyframeAnimation(keyPath: "transform.scale")
        press.values = [1, 0.74, 1.12, 1]
        press.keyTimes = [0, 0.3, 0.65, 1]
        press.duration = 0.32
        for layer in cursorSublayers(named: "pointer") { layer.add(press, forKey: "press") }
        let bump = CAKeyframeAnimation(keyPath: "transform.scale")
        bump.values = [1, 0.93, 1.05, 1]
        bump.keyTimes = [0, 0.3, 0.65, 1]
        bump.duration = 0.32
        for layer in cursorSublayers(named: "pill") { layer.add(bump, forKey: "bump") }
    }

    func showClickRipple(at point: CGPoint) {
        pressCursor()
        let targets = overlays.filter { $0.quartzFrame.insetBy(dx: -30, dy: -30).contains(point) }
        guard !targets.isEmpty else { return }
        transientCount += 1
        updateWindowVisibility()

        let duration: CFTimeInterval = 0.35
        let fromScale: CGFloat = reduceMotion ? 1 : 0.3
        let rings = withoutImplicitAnimations {
            targets.flatMap { overlay -> [CALayer] in
                let first = Self.makeRipple(at: point, scale: overlay.scale, fromScale: fromScale, duration: duration)
                let second = Self.makeRipple(at: point, scale: overlay.scale, fromScale: fromScale, duration: duration,
                                             radius: 50, delay: reduceMotion ? 0 : 0.09)
                overlay.addDrawing(first)
                overlay.addDrawing(second)
                return [first, second]
            }
        }

        afterDelay(duration + 0.12) { [weak self] in
            withoutImplicitAnimations { rings.forEach { $0.removeFromSuperlayer() } }
            guard let self else { return }
            self.transientCount -= 1
            self.updateWindowVisibility()
        }
    }

    /// An accent ring that expands from `fromScale` to full size while fading out.
    private static func makeRipple(at point: CGPoint, scale: CGFloat, fromScale: CGFloat, duration: CFTimeInterval,
                                   radius: CGFloat = 30, delay: CFTimeInterval = 0) -> CALayer {
        let ring = CAShapeLayer()
        // Lying on the screen's surface, seen from above and in front, like Chef's shadow.
        ring.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2 * (AgentIdentity.figureHue == nil ? 1 : 0.6))
        ring.position = point
        ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
        ring.fillColor = AgentIdentity.accentSoft.cgColor
        ring.strokeColor = AgentIdentity.accent.cgColor
        ring.lineWidth = 2
        ring.contentsScale = scale
        ring.opacity = 0

        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = fromScale
        grow.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if delay > 0 { group.beginTime = CACurrentMediaTime() + delay }
        ring.add(group, forKey: "ripple")
        return ring
    }

    // MARK: - Agent speech capsule

    private var speechHideTask: Task<Void, Never>?

    /// Shows `text` in a capsule under the agent's cursor (it moves with the cursor) and keeps the cursor on
    /// screen while it can be read.
    func showAgentSpeech(_ text: String) { presentSpeech(text, isReply: false) }

    /// The final reply: a taller bubble on the agent's picture that stays until it can be read, and the agent waits
    /// for it before it flies back into the bar.
    func showAgentReply(_ text: String) { presentSpeech(text, isReply: true) }
    var speechRemaining: TimeInterval { max(0, speechUntil.timeIntervalSinceNow) }

    /// Until when a speech bubble is meant to stay; the agent does not leave before that.
    private var speechUntil = Date.distantPast
    /// Where the agent pointer last was (Quartz global points), so a reply bubble appears where it worked.
    private var lastCursorPoint: CGPoint?

    private func presentSpeech(_ text: String, isReply: Bool, seconds: TimeInterval? = nil) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AgentOptions.speechBubbles, !clean.isEmpty, let first = overlays.first else { return }
        let length = Double(clean.count)
        let readable: TimeInterval = isReply ? min(26, max(8, 4 + length / 11)) : min(14, max(5, 3 + length / 14))
        let duration = seconds ?? readable
        speechUntil = Date().addingTimeInterval(duration)
        // The cursor must be on screen for the capsule to be seen.
        if !cursorShown {
            // Where the agent was working: its last pointer position, else the middle of the window it controls,
            // else the middle of the first screen.
            var spot = lastCursorPoint
            if spot == nil {
                let me = getpid()
                let app = TargetApp.resolve()
                    ?? NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == me ? nil : $0 }
                if let app, let frame = OwnWindow.frame ?? Self.frontWindowFrame(pid: app.processIdentifier) {
                    spot = CGPoint(x: frame.midX, y: frame.minY + min(frame.height * 0.3, 160))
                }
            }
            let frame = first.quartzFrame
            moveAgentCursor(to: spot ?? CGPoint(x: frame.midX, y: frame.midY), duration: 0)
        }
        scheduleCursorAutoHide(after: duration + 0.5)
        withoutImplicitAnimations {
            for overlay in overlays {
                let badge = overlay.cursor
                badge.sublayers?.filter { $0.name == "speech" }.forEach { $0.removeFromSuperlayer() }
                let capsule = Self.buildSpeechCapsule(clean, scale: overlay.scale, isReply: isReply, nearRight: badge.position.x > overlay.quartzFrame.maxX - 360,
                                                      nearBottom: badge.position.y > overlay.quartzFrame.maxY - 220)
                badge.addSublayer(capsule)
                OverlayDrawing.fadeIn(capsule, duration: 0.18, delay: 0, now: CACurrentMediaTime())
            }
        }
        streamSpeech(clean)
        speechHideTask?.cancel()
        speechHideTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            self?.fadeSpeech()
        }
    }

    func endAgentReply() {
        guard speechRemaining > 0 else { return }
        speechHideTask?.cancel()
        speechUntil = Date()
        fadeSpeech()
        scheduleCursorAutoHide(after: 0.5)
    }

    private func fadeSpeech() {
        withoutImplicitAnimations {
            for overlay in overlays {
                overlay.cursor.sublayers?.filter { $0.name == "speech" }.forEach { layer in
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = 1
                    fade.toValue = 0
                    fade.duration = 0.3
                    layer.opacity = 0
                    layer.add(fade, forKey: "fade")
                    layer.removeFromSuperlayer()
                }
            }
        }
    }

    private var speechStreamTask: Task<Void, Never>?

    /// The bubble is sized for the whole text, then the words appear letter by letter, quickly.
    private func streamSpeech(_ text: String) {
        speechStreamTask?.cancel()
        speechStreamTask = nil
        guard !reduceMotion else { return }
        let labels = overlays.compactMap { overlay in
            overlay.cursor.sublayers?.first { $0.name == "speech" }?.sublayers?.first { $0.name == "label" } as? CATextLayer
        }
        guard let attributes = (labels.first?.string as? NSAttributedString)?.attributes(at: 0, effectiveRange: nil) else { return }
        let characters = Array(text)
        let step = max(1, characters.count / 260 + 1)
        withoutImplicitAnimations { labels.forEach { $0.string = NSAttributedString(string: "", attributes: attributes) } }
        speechStreamTask = Task { @MainActor in
            var shown = 0
            while shown < characters.count {
                shown = min(characters.count, shown + step)
                let part = NSAttributedString(string: String(characters[0..<shown]), attributes: attributes)
                withoutImplicitAnimations { labels.forEach { $0.string = part } }
                do { try await Task.sleep(for: .milliseconds(14)) } catch { return }
            }
        }
    }

    /// What an agent says in the calm look: a quiet card below its name.
    private static func buildCalmSpeech(_ text: String, scale: CGFloat, isReply: Bool, nearRight: Bool, nearBottom: Bool) -> CALayer {
        let dark = CalmLook.isDark, font = NSFont.systemFont(ofSize: 13)
        let lineHeight = ceil(font.ascender - font.descender + font.leading), most = lineHeight * (isReply ? 11 : 5)
        let wide = isReply ? 340.0 : 280
        let box = (text as NSString).boundingRect(with: CGSize(width: wide, height: most), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        let size = CGSize(width: ceil(box.width) + 34, height: min(most, ceil(box.height) + 4) + 18)
        let root = CALayer()
        root.name = "speech"
        root.frame = CGRect(x: nearRight ? 20 - size.width : 15, y: nearBottom ? -size.height - 18 : (CalmLook.form == "chef" ? 104 : 40), width: size.width, height: size.height)
        (root.backgroundColor, root.cornerRadius, root.borderWidth) = ((dark ? NSColor(srgbRed: 0.09, green: 0.098, blue: 0.11, alpha: 1) : NSColor(white: 0.99, alpha: 1)).cgColor, 12, 1)
        root.borderColor = NSColor(white: dark ? 1 : 0.08, alpha: 0.13).cgColor
        (root.shadowColor, root.shadowOpacity, root.shadowRadius, root.shadowOffset) = (NSColor.black.cgColor, 0.3, 9, CGSize(width: 0, height: 5))
        let letters = text.unicodeScalars.filter { $0.properties.isAlphabetic }
        let isArabic = letters.filter { (0x0600...0x06FF).contains($0.value) }.count * 2 > letters.count
        let paragraph = NSMutableParagraphStyle()
        (paragraph.baseWritingDirection, paragraph.alignment) = isArabic ? (.rightToLeft, .right) : (.leftToRight, .left)
        let label = CATextLayer()
        label.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: dark ? NSColor(white: 0.95, alpha: 1) : NSColor(white: 0.11, alpha: 1), .paragraphStyle: paragraph])
        (label.name, label.isWrapped, label.truncationMode, label.alignmentMode, label.contentsScale) = ("label", true, .end, isArabic ? .right : .left, scale)
        label.frame = CGRect(x: 14, y: 8, width: size.width - 28, height: size.height - 14)
        root.addSublayer(label)
        return root
    }

    /// A playful comic speech bubble: a tinted, thick-bordered rounded shape with a tail pointing up at the agent,
    /// a hard drop shadow, a rounded heavy font, a tilt, a springy pop-in and a gentle wobble.
    private static func buildSpeechCapsule(_ text: String, scale: CGFloat, isReply: Bool = false, nearRight: Bool, nearBottom: Bool) -> CALayer {
        if CalmLook.isOn { return buildCalmSpeech(text, scale: scale, isReply: isReply, nearRight: nearRight, nearBottom: nearBottom) }
        let accent = AgentIdentity.accent
        // The bubble is the agent colour itself; the border has the same colour, so the tail and the body read as one shape.
        let tint = accent
        let ink = accent.blended(withFraction: 0.62, of: NSColor(srgbRed: 0.03, green: 0.04, blue: 0.10, alpha: 1)) ?? .black
        let rgb = accent.usingColorSpace(.sRGB) ?? accent
        let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        // Dark text on light colours, white text on dark ones.
        let textColor: NSColor = luminance > 0.55 ? NSColor(srgbRed: 0.05, green: 0.06, blue: 0.12, alpha: 1) : .white
        var font = NSFont.systemFont(ofSize: 15.5, weight: .heavy)
        if let rounded = font.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: rounded, size: 15.5) { font = f }
        let maxWidth: CGFloat = isReply ? 380 : 310
        let maxLines: CGFloat = isReply ? 11 : 5
        let padX: CGFloat = 17, padY: CGFloat = 11, tail: CGFloat = 15
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let bounds = (text as NSString).boundingRect(with: CGSize(width: maxWidth - padX * 2, height: lineHeight * maxLines),
                                                      options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                      attributes: [.font: font])
        let textWidth = min(maxWidth - padX * 2, ceil(bounds.width) + 10)
        let textHeight = min(lineHeight * maxLines, ceil(bounds.height) + 6)
        let body = CGSize(width: max(70, textWidth + padX * 2 + 8), height: textHeight + padY * 2)
        let total = CGSize(width: body.width + 5, height: body.height + tail + 5) // room for the hard shadow

        // Tail tip x inside the layer: near the left (character on the left) or near the right.
        let tipX: CGFloat = nearRight ? body.width - 34 : 34
        // Bubble top edge sits `tail` below the layer top; with `nearBottom` the bubble goes above the character instead.
        let flippedUp = nearBottom
        func bubblePath(offset: CGPoint) -> CGPath {
            let r = min(22, body.height / 2)
            let top: CGFloat = flippedUp ? 0 : tail
            let rect = CGRect(x: offset.x, y: top + offset.y, width: body.width, height: body.height)
            let path = CGMutablePath()
            path.addRoundedRect(in: rect, cornerWidth: r, cornerHeight: r)
            let tip: CGPoint
            let baseY: CGFloat
            if flippedUp {
                tip = CGPoint(x: tipX - 8 + offset.x, y: rect.maxY + tail)
                baseY = rect.maxY - 1
            } else {
                tip = CGPoint(x: tipX - 8 + offset.x, y: offset.y)
                baseY = rect.minY + 1
            }
            path.move(to: CGPoint(x: tipX - 8 + 14 + offset.x, y: baseY))
            path.addQuadCurve(to: tip, control: CGPoint(x: tipX + 2 + offset.x, y: (baseY + tip.y) / 2))
            path.addQuadCurve(to: CGPoint(x: tipX - 8 - 8 + offset.x, y: baseY), control: CGPoint(x: tipX - 8 - 2 + offset.x, y: (baseY + tip.y) / 2))
            path.closeSubpath()
            return path
        }

        let root = CALayer()
        root.name = "speech"
        root.bounds = CGRect(origin: .zero, size: total)
        // The pivot is the tail tip, so the pop and the wobble swing from the character.
        let anchorY: CGFloat = flippedUp ? 1 : 0
        root.anchorPoint = CGPoint(x: (tipX - 8) / total.width, y: anchorY)
        // The tail tip points at the character: just under the name pill, or just above the icon near the bottom.
        root.position = CGPoint(x: nearRight ? 62 : 40, y: nearBottom ? -2 : 98)

        // A slab: its side is drawn as thin slices, over a soft shadow on the screen behind it.
        for depth in stride(from: 6, through: 1, by: -1) {
            let slice = CAShapeLayer()
            slice.path = bubblePath(offset: CGPoint(x: Double(depth) * 0.8, y: Double(depth)))
            slice.fillColor = (accent.blended(withFraction: 0.38 + CGFloat(depth) * 0.035, of: ink) ?? ink).cgColor
            slice.strokeColor = slice.fillColor
            slice.lineWidth = 3.2
            slice.lineJoin = .round
            slice.contentsScale = scale
            if depth == 6 {
                slice.shadowColor = NSColor.black.cgColor
                slice.shadowOpacity = 0.45
                slice.shadowRadius = 12
                slice.shadowOffset = CGSize(width: 8, height: 14)
            }
            root.addSublayer(slice)
        }

        let bubble = CAShapeLayer()
        bubble.path = bubblePath(offset: .zero)
        bubble.fillColor = tint.cgColor
        bubble.strokeColor = tint.cgColor
        bubble.lineWidth = 3.2
        bubble.lineJoin = .round
        bubble.contentsScale = scale
        root.addSublayer(bubble)

        let label = CATextLayer()
        // Arabic reads from the right, also when a name in Latin letters is in it.
        let letters = text.unicodeScalars.filter { $0.properties.isAlphabetic }
        let isArabic = letters.filter { (0x0600...0x06FF).contains($0.value) }.count * 2 > letters.count
        let paragraph = NSMutableParagraphStyle()
        paragraph.baseWritingDirection = isArabic ? .rightToLeft : .leftToRight
        paragraph.alignment = isArabic ? .right : .left
        label.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraph])
        label.name = "label"
        label.isWrapped = true
        label.truncationMode = .end
        label.alignmentMode = isArabic ? .right : .left
        label.contentsScale = scale
        label.isGeometryFlipped = false
        let top: CGFloat = flippedUp ? 0 : tail
        label.frame = CGRect(x: padX + 2, y: top + padY, width: textWidth, height: textHeight)
        root.addSublayer(label)

        // It swings open towards the viewer from the tail tip, then sways a little in depth.
        func placed(turn: Double, tip: Double, scale: CGFloat) -> CATransform3D {
            var t = CATransform3DIdentity
            t.m34 = -1 / 700
            t = CATransform3DRotate(t, turn * .pi / 180, 0, 1, 0)
            t = CATransform3DRotate(t, tip * .pi / 180, 1, 0, 0)
            return CATransform3DScale(t, scale, scale, 1)
        }
        let side: Double = nearRight ? -1 : 1
        root.transform = placed(turn: side * 3, tip: 0, scale: 1)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return root }
        let open = CAKeyframeAnimation(keyPath: "transform")
        open.values = [placed(turn: side * 82, tip: 20, scale: 0.3), placed(turn: side * -14, tip: -5, scale: 1.05),
                       placed(turn: side * 8, tip: 2, scale: 0.99), placed(turn: side * 3, tip: 0, scale: 1)]
        open.keyTimes = [0, 0.5, 0.76, 1]
        open.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
        open.duration = 0.55
        root.add(open, forKey: "open")
        let sway = CAKeyframeAnimation(keyPath: "transform")
        sway.values = [placed(turn: side * 3, tip: 0, scale: 1), placed(turn: side * -5, tip: 2, scale: 1), placed(turn: side * 3, tip: 0, scale: 1)]
        sway.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 2)
        sway.duration = 4.4
        sway.beginTime = CACurrentMediaTime() + open.duration
        sway.repeatCount = .infinity
        root.add(sway, forKey: "sway")
        return root
    }

    func hideAgentCursor() {
        cursorHideTask?.cancel()
        cursorHideTask = nil
        let wait = speechUntil.timeIntervalSinceNow
        if cursorShown, wait > 0.2 {
            cursorHideTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                self?.speechUntil = .distantPast
                self?.hideAgentCursor()
            }
            return
        }
        if cursorShown, !reduceMotion, flyIntoBar() { return }
        setCursorFloat(false)
        cursorShown = false
        withoutImplicitAnimations {
            for overlay in overlays {
                overlay.cursor.removeAllAnimations()
                overlay.cursor.isHidden = true
            }
        }
        updateWindowVisibility()
    }

    /// The agent pops out of the command bar (which gulps as it lets go), drops a little, then swoops to where it
    /// works, stretching on the way and settling with a small bounce. Returns false when it should just fade in.
    private func emergeFromBar(_ badge: CALayer, to point: CGPoint, in overlay: OverlayScreenLayers) -> Bool {
        // The agent pops into view right where it works, like a bubble: it grows past full size, then settles.
        guard AgentOptions.flyToBar, !reduceMotion else { return false }
        let total: CFTimeInterval = 0.3
        let grow = CAKeyframeAnimation(keyPath: "transform.scale")
        grow.values = [0.05, 1.18, 0.94, 1]
        grow.keyTimes = [0, 0.5, 0.78, 1]
        grow.calculationMode = .cubic
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1]
        fade.keyTimes = [0, 0.3, 1]
        fade.calculationMode = .linear
        for animation in [grow, fade] {
            animation.duration = total
            animation.fillMode = .backwards
        }
        badge.add(grow, forKey: "popIn")
        badge.add(fade, forKey: "popInFade")
        return true
    }

    static let barFlightDuration: TimeInterval = 0.85 * (Double(ProcessInfo.processInfo.environment["CHEF_FLIGHT_SLOW"] ?? "") ?? 1)

    /// The agent leaves like a cartoon character: it crouches and tilts back, springs up in a swoosh over the
    /// screen, shrinks as it nears the command bar at the top, and is swallowed by it (the bar gulps in the
    /// agent's colour). Returns false when there is nothing to fly.
    private func flyIntoBar() -> Bool {
        // The agent leaves the way it came: it swells a little, then shrinks away in place.
        guard AgentOptions.flyToBar, cursorShown, !overlays.isEmpty else { return false }
        let total: CFTimeInterval = 0.22
        cursorShown = false
        transientCount += 1
        cursorHideTask?.cancel()
        withoutImplicitAnimations {
            for overlay in overlays {
                let badge = overlay.cursor
                badge.sublayers?.filter { $0.name == "speech" }.forEach { $0.removeFromSuperlayer() }
                badge.removeAllAnimations()
                badge.opacity = 0
                let shrink = CAKeyframeAnimation(keyPath: "transform.scale")
                shrink.values = [1, 1.14, 0.05]
                shrink.keyTimes = [0, 0.3, 1]
                shrink.calculationMode = .cubic
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [1, 1, 0]
                fade.keyTimes = [0, 0.6, 1]
                fade.calculationMode = .linear
                for animation in [shrink, fade] {
                    animation.duration = total
                    animation.fillMode = .both
                }
                badge.add(shrink, forKey: "popOut")
                badge.add(fade, forKey: "popOutFade")
            }
        }
        afterDelay(total + 0.05) { [weak self] in
            guard let self else { return }
            self.transientCount -= 1
            if !self.cursorShown {
                self.setCursorFloat(false)
                withoutImplicitAnimations { self.overlays.forEach { $0.cursor.isHidden = true } }
            }
            self.updateWindowVisibility()
        }
        return true
    }

    private func scheduleCursorAutoHide(after delay: TimeInterval) {
        cursorHideTask?.cancel()
        guard !stays else { return }
        cursorHideTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.fadeOutCursor()
        }
    }

    private func fadeOutCursor() {
        guard cursorShown else { return }
        if !reduceMotion, flyIntoBar() { return }
        cursorShown = false
        transientCount += 1
        withoutImplicitAnimations {
            for overlay in overlays {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = overlay.cursor.presentation()?.opacity ?? 1
                fade.toValue = 0
                fade.duration = 0.2
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                overlay.cursor.opacity = 0
                overlay.cursor.add(fade, forKey: "fadeOut")
            }
        }
        afterDelay(0.2) { [weak self] in
            guard let self else { return }
            self.transientCount -= 1
            // The cursor may have been shown again while fading.
            if !self.cursorShown {
                self.setCursorFloat(false)
                withoutImplicitAnimations { self.overlays.forEach { $0.cursor.isHidden = true } }
            }
            self.updateWindowVisibility()
        }
    }

    // MARK: - Working glow

    /// `--panel-snapshot`: how an agent looks on the screen, drawn to a file (nothing goes on screen).
    static func debugCursor(name: String, hue: Double, to url: URL) -> String {
        let before = (AgentIdentity.name, AgentIdentity.hue)
        (AgentIdentity.name, AgentIdentity.hue) = (name, hue)
        AgentSkin.applyLook()
        defer { (AgentIdentity.name, AgentIdentity.hue) = before; AgentSkin.applyLook() }
        let side = 240
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return "no context" }
        context.setFillColor(CGColor(srgbRed: 0.35, green: 0.4, blue: 0.47, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.translateBy(x: 80, y: 160)
        context.scaleBy(x: 2, y: -2)
        let badge = CALayer()
        OverlayScreenLayers.debugBadge(badge)
        badge.render(in: context)
        guard let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil else { return "not written" }
        return "ok"
    }

    /// Changes the name in the cursor pill (rebuilds the overlay windows; call it before a task starts).
    func setAgentName(_ raw: String?, skinPath: String? = nil) {
        let name = AgentIdentity.clean(raw)
        AgentIdentity.name = name
        AgentSkin.apply(name: name, skinPath: skinPath)
        registerSelf(working: false)
        rebuildWindows()
    }

    // MARK: - Agents on screen together

    private var glowTimer: Timer?
    private var glowSlice = (index: 0, count: 1)

    /// Tells the other Chef Driver processes who this agent is and whether it is working.
    private func registerSelf(working: Bool) {
        AgentRegistry.write(AgentRecord(pid: getpid(), name: AgentIdentity.name, paletteIndex: AgentIdentity.paletteIndex,
                                        start: AgentRegistry.startTime, working: working,
                                        x: lastCursorPoint.map { Double($0.x) }, y: lastCursorPoint.map { Double($0.y) }))
    }

    /// Works out which part of the screen glow belongs to this agent among the agents that are working now.
    private func syncGlowSlice(force: Bool = false) {
        let active = AgentRegistry.live().filter(\.working).sorted { ($0.start, $0.pid) < ($1.start, $1.pid) }
        let me = getpid()
        let index = active.firstIndex { $0.pid == me } ?? 0
        let count = max(1, active.count)
        guard force || index != glowSlice.index || count != glowSlice.count else { return }
        glowSlice = (index, count)
        AgentRegion.update(index: index, count: count)
        withoutImplicitAnimations { overlays.forEach { $0.setGlowSlice(index: index, count: count) } }
    }

    // MARK: - Glow around the controlled window

    private var windowGlowTimer: Timer?

    /// The frame (Quartz global points) of the frontmost normal window of `pid`.
    private static func frontWindowFrame(pid: pid_t) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? Int32) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  frame.width > 120, frame.height > 80 else { continue }
            return frame
        }
        return nil
    }

    private func refreshWindowGlow() {
        var frame: CGRect?
        if working, AgentOptions.windowGlow {
            let me = getpid()
            let app = TargetApp.resolve()
                ?? NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == me ? nil : $0 }
            if let app { frame = OwnWindow.frame ?? Self.frontWindowFrame(pid: app.processIdentifier) }
        }
        let color = AgentIdentity.accent
        let animated = !reduceMotion
        for overlay in overlays { overlay.setWindowGlow(frame: frame, color: color, animated: animated) }
    }

    private func setWindowGlowActive(_ active: Bool) {
        windowGlowTimer?.invalidate()
        windowGlowTimer = nil
        if active {
            refreshWindowGlow()
            windowGlowTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshWindowGlow() }
            }
        } else {
            refreshWindowGlow()
        }
    }

    func setWorking(_ isWorking: Bool) {
        guard isWorking != working else { return }
        working = isWorking
        if isWorking { lastCursorPoint = nil }
        defer { setWindowGlowActive(isWorking) }
        if isWorking { updateWindowVisibility() }
        registerSelf(working: isWorking)
        if isWorking {
            syncGlowSlice(force: true)
            glowTimer?.invalidate()
            glowTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncGlowSlice() }
            }
        } else {
            glowTimer?.invalidate()
            glowTimer = nil
            AgentRegion.reset()
        }

        let breathe = !reduceMotion
        withoutImplicitAnimations {
            for overlay in overlays { overlay.setGlow(visible: isWorking, breathing: breathe) }
        }

        guard !isWorking else { return }
        transientCount += 1
        afterDelay(OverlayScreenLayers.glowFadeDuration) { [weak self] in
            guard let self else { return }
            self.transientCount -= 1
            if !self.working {
                self.overlays.forEach { $0.stopGlowAnimations() }
            }
            self.updateWindowVisibility()
        }
    }

    // MARK: - Windows

    /// Recreates one overlay window per display, re-laying out every current annotation.
    private func rebuildWindows() {
        for overlay in overlays {
            for window in overlay.windows {
                window.orderOut(nil)
                window.close()
            }
        }
        overlays = NSScreen.screens.map(OverlayScreenLayers.init(screen:))
        windowsShown = false
        annotationLayers.removeAll()
        plans.removeAll()
        hideChip()

        // Re-plan against the new screen layout (placement depends on visible frames).
        for id in annotationOrder {
            guard let annotation = annotations[id], let plan = OverlayDrawing.plan(for: annotation) else { continue }
            plans[id] = plan
            attachLayers(for: id, plan: plan, animated: false)
        }
        updatePointerMonitors()
        if working {
            let breathe = !reduceMotion
            withoutImplicitAnimations {
                overlays.forEach { $0.setGlow(visible: true, breathing: breathe) }
                overlays.forEach { $0.setGlowSlice(index: glowSlice.index, count: glowSlice.count) }
            }
        }
        // The cursor re-appears on the next move; a stale position on a changed layout is misleading.
        cursorShown = false
        cursorHideTask?.cancel()
        cursorHideTask = nil
        updateWindowVisibility()
    }

    private var hasContent: Bool {
        !annotationOrder.isEmpty || cursorShown || working || transientCount > 0
    }

    private func updateWindowVisibility() {
        let needed = hasContent
        guard needed != windowsShown else { return }
        windowsShown = needed
        for overlay in overlays {
            for window in overlay.windows { if needed { window.orderFrontRegardless() } else { window.orderOut(nil) } }
        }
    }

    private func fadeOutAndRemove(_ layers: [CALayer]) {
        guard !layers.isEmpty else {
            updateWindowVisibility()
            return
        }
        transientCount += 1
        withoutImplicitAnimations {
            for layer in layers {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
                fade.toValue = 0
                fade.duration = Self.fadeOutDuration
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.opacity = 0
                layer.add(fade, forKey: "fadeOut")
            }
        }
        afterDelay(Self.fadeOutDuration) { [weak self] in
            withoutImplicitAnimations { layers.forEach { $0.removeFromSuperlayer() } }
            guard let self else { return }
            self.transientCount -= 1
            self.updateWindowVisibility()
        }
    }

    /// Runs `body` on the main actor after `seconds` (used to finish fades/ripples).
    private func afterDelay(_ seconds: CFTimeInterval, _ body: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            body()
        }
    }
}

/// Runs layer mutations with Core Animation's implicit actions disabled.
@MainActor
@discardableResult
private func withoutImplicitAnimations<T>(_ body: () -> T) -> T {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    return body()
}

// MARK: - Per-screen window

/// A click-through, screenshot-excluded window covering one display, plus its layers.
@MainActor
private final class OverlayScreenLayers {
    static let glowFadeDuration: CFTimeInterval = 0.25

    let window: NSWindow
    /// Holds what glows around the screen and around the controlled window. It lies below Chef's own bar, so the glow never covers it.
    private let backWindow: NSWindow
    var windows: [NSWindow] { [backWindow, window] }
    /// The screen's frame in Quartz global points.
    let quartzFrame: CGRect
    let scale: CGFloat
    /// Sublayer coordinates in this container are Quartz global.
    private let annotationContainer = CALayer()
    /// The same coordinates, in `backWindow`.
    private let backContainer = CALayer()
    /// The agent cursor badge; its position is the pointer tip in Quartz global points.
    let cursor = CALayer()
    /// The solid figure on the badge (nil with an own picture, the arrow, or without Metal).
    private(set) var chef: ChefOnScreen?
    /// Fades the glow in and out.
    private let glow = CALayer()
    /// Carries the slow breathing animation inside `glow`.
    private let glowBreath = CALayer()
    /// The four glow edges (top, bottom, left, right), kept so the glow can be limited to one agent's share.
    private var edgeLayers: [CAGradientLayer] = []

    init(screen: NSScreen) {
        quartzFrame = ScreenGeometry.quartzFrame(of: screen)
        scale = screen.backingScaleFactor
        let size = screen.frame.size

        let window = Self.makeWindow(on: screen, level: Int(CGWindowLevelForKey(.overlayWindow)))
        let backWindow = Self.makeWindow(on: screen, level: OverlayController.glowLevel.rawValue)
        self.window = window
        self.backWindow = backWindow
        let flipped = Self.hostLayer(in: window, size: size)
        let back = Self.hostLayer(in: backWindow, size: size)

        withoutImplicitAnimations {
            glow.frame = back.bounds
            glow.opacity = 0
            glow.isHidden = true
            glowBreath.frame = back.bounds
            glow.addSublayer(glowBreath)
            edgeLayers = Self.edgeGradients(size: size)
            for edge in edgeLayers { glowBreath.addSublayer(edge) }
            back.addSublayer(glow)

            // Bounds origin = the screen's Quartz origin, so sublayers use global coordinates directly.
            for (container, parent) in [(annotationContainer, flipped), (backContainer, back)] {
                container.bounds = CGRect(origin: quartzFrame.origin, size: size)
                container.position = CGPoint(x: size.width / 2, y: size.height / 2)
                parent.addSublayer(container)
            }

            cursor.bounds = .zero
            cursor.isHidden = true
            if let hue = AgentIdentity.figureHue, !CalmLook.isOn || CalmLook.form == "chef" { chef = ChefOnScreen(hue: hue, scale: scale) }
            Self.buildCursorBadge(in: cursor, scale: scale, chef: chef)
            annotationContainer.addSublayer(cursor)
        }
    }

    private static func makeWindow(on screen: NSScreen, level: Int) -> NSWindow {
        let window = OverlayWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = NSWindow.Level(rawValue: level)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.sharingType = ProcessInfo.processInfo.environment["GLIDE_OVERLAY_CAPTURABLE"] == "1" ? .readOnly : .none // capturable only for owner-approved visual checks
        window.animationBehavior = .none
        window.setFrame(screen.frame, display: false)
        return window
    }

    private static func hostLayer(in window: NSWindow, size: CGSize) -> CALayer {
        // Layer-hosting view. The hosted root stays unflipped (whatever AppKit does with it); our own
        // flipped child gives top-left / y-down local coordinates like Quartz.
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: size)
        let host = NSView(frame: CGRect(origin: .zero, size: size))
        host.layer = root
        host.wantsLayer = true
        window.contentView = host

        return withoutImplicitAnimations {
            let flipped = CALayer()
            flipped.isGeometryFlipped = true
            flipped.frame = root.bounds
            root.addSublayer(flipped)
            return flipped
        }
    }

    private let windowGlow = CAShapeLayer()
    private var windowGlowVisible = false

    /// A narrow, dense frame in the agent's colour around the window it controls (nil hides it).
    func setWindowGlow(frame: CGRect?, color: NSColor, animated: Bool) {
        withoutImplicitAnimations {
            if windowGlow.superlayer == nil {
                windowGlow.fillColor = nil
                windowGlow.lineJoin = .round
                windowGlow.opacity = 0
                backContainer.addSublayer(windowGlow)
            }
        }
        guard let frame, quartzFrame.intersects(frame) else {
            guard windowGlowVisible else { return }
            windowGlowVisible = false
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = windowGlow.presentation()?.opacity ?? 1
            fade.toValue = 0
            fade.duration = animated ? 0.25 : 0
            windowGlow.opacity = 0
            windowGlow.add(fade, forKey: "fadeOut")
            return
        }
        let rect = frame.insetBy(dx: -1.5, dy: -1.5)
        let path = CGPath(roundedRect: rect, cornerWidth: 11, cornerHeight: 11, transform: nil)
        withoutImplicitAnimations {
            windowGlow.strokeColor = color.withAlphaComponent(0.96).cgColor
            windowGlow.lineWidth = 3
            windowGlow.shadowColor = color.cgColor
            windowGlow.shadowOpacity = 1
            windowGlow.shadowRadius = 5
            windowGlow.shadowOffset = .zero
        }
        if windowGlowVisible, animated, let old = windowGlow.path, old != path {
            let move = CABasicAnimation(keyPath: "path")
            move.fromValue = windowGlow.presentation()?.path ?? old
            move.toValue = path
            move.duration = 0.18
            move.timingFunction = CAMediaTimingFunction(name: .easeOut)
            windowGlow.add(move, forKey: "move")
        }
        withoutImplicitAnimations { windowGlow.path = path }
        if !windowGlowVisible {
            windowGlowVisible = true
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = animated ? 0.22 : 0
            windowGlow.opacity = 1
            windowGlow.add(fade, forKey: "fadeIn")
            if animated {
                // A quick pulse as the frame lands on the window.
                let pulse = CAKeyframeAnimation(keyPath: "lineWidth")
                pulse.values = [9, 3]
                pulse.keyTimes = [0, 1]
                pulse.duration = 0.35
                pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
                windowGlow.add(pulse, forKey: "pulse")
            }
        }
    }

    /// Adds a drawing (in Quartz global coordinates) beneath the cursor badge.
    func addDrawing(_ layer: CALayer) {
        annotationContainer.insertSublayer(layer, below: cursor)
    }

    /// Limits the glow to this agent's share of the screen edges when several agents are working: agent
    /// `index` of `count` gets the index-th part of every edge, with soft overlaps so the colours blend.
    func setGlowSlice(index: Int, count: Int) {
        for (n, edge) in edgeLayers.enumerated() {
            guard count > 1 else {
                edge.mask = nil
                continue
            }
            let horizontal = n < 2 // top and bottom run left to right; left and right run top to bottom
            let start = CGFloat(index) / CGFloat(count)
            let end = CGFloat(index + 1) / CGFloat(count)
            let feather: CGFloat = 0.035
            let rampUpFrom = index == 0 ? 0 : max(0, start - feather)
            let rampUpTo = index == 0 ? 0 : start + feather
            let rampDownFrom = index == count - 1 ? 1 : end - feather
            let rampDownTo = index == count - 1 ? 1 : min(1, end + feather)
            let mask = CAGradientLayer()
            mask.frame = edge.bounds
            mask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
            mask.locations = [rampUpFrom, rampUpTo, rampDownFrom, rampDownTo].map { NSNumber(value: Double($0)) }
            mask.startPoint = horizontal ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: 0)
            mask.endPoint = horizontal ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0.5, y: 1)
            edge.mask = mask
        }
    }

    func setGlow(visible: Bool, breathing: Bool) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = glow.presentation()?.opacity ?? glow.opacity
        fade.toValue = visible ? 1 : 0
        fade.duration = Self.glowFadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        glow.opacity = visible ? 1 : 0
        glow.add(fade, forKey: "fade")
        guard visible else { return }
        glow.isHidden = false
        if breathing, glowBreath.animation(forKey: "breathe") == nil {
            let breathe = CABasicAnimation(keyPath: "opacity")
            breathe.fromValue = 1
            breathe.toValue = 0.7
            breathe.duration = 1.8
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glowBreath.add(breathe, forKey: "breathe")
        }
    }

    /// Removes the infinite breathing animation once the glow has faded out (keeps idle CPU at zero).
    func stopGlowAnimations() {
        withoutImplicitAnimations {
            glowBreath.removeAllAnimations()
            glow.removeAllAnimations()
            glow.isHidden = true
        }
    }

    /// Four thin edge gradients. Each straddles its edge with a symmetric clear → accent → clear
    /// ramp, so the visible half fades inward regardless of the gradient's unit-space orientation.
    private static func edgeGradients(size: CGSize) -> [CAGradientLayer] {
        let thickness: CGFloat = 44 // wider glow (owner request, 21 Dec 2026)
        let glowBlue = AgentIdentity.accent
        let colors = [NSColor.clear.cgColor, glowBlue.withAlphaComponent(0.95).cgColor, NSColor.clear.cgColor]
        func gradient(_ frame: CGRect, vertical: Bool) -> CAGradientLayer {
            let layer = CAGradientLayer()
            layer.frame = frame
            layer.colors = colors
            layer.locations = [0, 0.5, 1]
            layer.startPoint = vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
            layer.endPoint = vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
            return layer
        }
        return [
            gradient(CGRect(x: 0, y: -thickness, width: size.width, height: thickness * 2), vertical: true),
            gradient(CGRect(x: 0, y: size.height - thickness, width: size.width, height: thickness * 2), vertical: true),
            gradient(CGRect(x: -thickness, y: 0, width: thickness * 2, height: size.height), vertical: false),
            gradient(CGRect(x: size.width - thickness, y: 0, width: thickness * 2, height: size.height), vertical: false),
        ]
    }

    static func debugBadge(_ badge: CALayer) { buildCursorBadge(in: badge, scale: 2) }

    /// The calm look: a ring or an arrow in the agent's colour with a soft light behind it, and its name on a quiet tag.
    private static func buildCalmCursor(in badge: CALayer, scale: CGFloat, form: String) {
        let accent = AgentIdentity.accent, dark = CalmLook.isDark
        let bar = dark ? NSColor(srgbRed: 0.09, green: 0.098, blue: 0.11, alpha: 1) : NSColor(srgbRed: 0.992, green: 0.992, blue: 0.988, alpha: 1)
        let track = NSColor(white: dark ? 1 : 0.08, alpha: dark ? 0.16 : 0.12)
        let pointer = CALayer()
        pointer.name = "pointer"
        let light = CAGradientLayer()
        light.name = "aura"
        light.type = .radial
        light.frame = CGRect(x: -29, y: -29, width: 58, height: 58)
        light.colors = [accent.withAlphaComponent(0.3).cgColor, accent.withAlphaComponent(0.17).cgColor, accent.withAlphaComponent(0).cgColor]
        light.locations = [0, 0.5, 1]
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 1)
        pointer.addSublayer(light)
        func shape(_ path: CGPath, fill: NSColor?, stroke: NSColor?, width: CGFloat) -> CAShapeLayer {
            let layer = CAShapeLayer()
            layer.path = path
            layer.fillColor = fill?.cgColor
            layer.strokeColor = stroke?.cgColor
            layer.lineWidth = width
            layer.lineCap = .round
            layer.lineJoin = .round
            layer.contentsScale = scale
            pointer.addSublayer(layer)
            return layer
        }
        func shade(_ layer: CALayer) { (layer.shadowColor, layer.shadowOpacity, layer.shadowRadius, layer.shadowOffset) = (NSColor.black.cgColor, 0.35, 2.5, CGSize(width: 0, height: 1.5)) }
        if form == "arrow" {
            let path = CGMutablePath()
            path.addLines(between: [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 15.8, y: 7.6), CGPoint(x: 8.8, y: 10), CGPoint(x: 5.2, y: 16.8)])
            path.closeSubpath()
            shade(shape(path, fill: bar, stroke: bar, width: 5))
            _ = shape(path, fill: accent, stroke: accent, width: 2)
        } else {
            shade(shape(CGPath(ellipseIn: CGRect(x: -10, y: -10, width: 20, height: 20), transform: nil), fill: bar, stroke: track, width: 2))
            let arc = CGMutablePath()
            arc.addArc(center: .zero, radius: 10, startAngle: -.pi / 2, endAngle: .pi * 0.14, clockwise: false)
            let turning = shape(arc, fill: nil, stroke: accent, width: 2.2)
            _ = shape(CGPath(ellipseIn: CGRect(x: -3.2, y: -3.2, width: 6.4, height: 6.4), transform: nil), fill: accent, stroke: nil, width: 0)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let turn = CABasicAnimation(keyPath: "transform.rotation.z")
                (turn.fromValue, turn.toValue, turn.duration, turn.repeatCount) = (0, 2 * Double.pi, 3.8, .infinity)
                turning.add(turn, forKey: "turn")
            }
        }
        badge.addSublayer(pointer)

        let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let textSize = (AgentIdentity.name as NSString).size(withAttributes: [.font: font])
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let size = CGSize(width: ceil(textSize.width) + 18, height: lineHeight + 8)
        let pill = CALayer()
        pill.name = "pill"
        pill.frame = CGRect(x: 15, y: 9, width: size.width, height: size.height)
        (pill.backgroundColor, pill.cornerRadius, pill.borderColor, pill.borderWidth) = (bar.cgColor, 8, NSColor(white: dark ? 1 : 0.08, alpha: 0.13).cgColor, 1)
        let label = OverlayDrawing.textLayer(AgentIdentity.name, font: font, color: dark ? NSColor(white: 0.95, alpha: 1) : NSColor(white: 0.11, alpha: 1), wrapped: false, scale: scale)
        label.alignmentMode = .center
        label.frame = CGRect(x: 0, y: (size.height - lineHeight) / 2, width: size.width, height: lineHeight)
        pill.addSublayer(label)
        badge.addSublayer(pill)
    }

    /// The icon cursor: the agent's picture hangs down-right of the target, a small aim dot marks the exact
    /// click point (so the picture never hides what is being clicked), and a coloured halo breathes behind it.
    private static func buildIconCursor(in badge: CALayer, image: CGImage, scale: CGFloat, chef: ChefOnScreen?) {
        let iconSize: CGFloat = 68
        let origin = CGPoint(x: 6, y: 6)
        let accent = AgentIdentity.accent
        let pointer = CALayer()
        pointer.name = "pointer"

        let aura = CAGradientLayer()
        aura.name = "aura"
        aura.type = .radial
        let center = CGPoint(x: origin.x + iconSize / 2, y: origin.y + iconSize / 2)
        aura.frame = CGRect(x: center.x - 64, y: center.y - 64, width: 128, height: 128)
        aura.colors = [accent.withAlphaComponent(0.5).cgColor, accent.withAlphaComponent(0).cgColor]
        aura.startPoint = CGPoint(x: 0.5, y: 0.5)
        aura.endPoint = CGPoint(x: 1, y: 1)
        aura.contentsScale = scale
        pointer.addSublayer(aura)

        let icon = CALayer()
        icon.frame = CGRect(origin: origin, size: CGSize(width: iconSize, height: iconSize))
        icon.contents = image
        icon.contentsGravity = .resizeAspect
        icon.contentsScale = scale
        icon.minificationFilter = .trilinear
        icon.shadowColor = NSColor.black.cgColor
        icon.shadowOpacity = 0.35
        icon.shadowRadius = 5
        icon.shadowOffset = CGSize(width: 0, height: 2)
        if let chef { pointer.addSublayer(chef.root) } else { pointer.addSublayer(icon) }

        let aim = CAShapeLayer()
        aim.path = CGPath(ellipseIn: CGRect(x: -6, y: -6, width: 12, height: 12), transform: nil)
        aim.fillColor = accent.cgColor
        aim.strokeColor = NSColor.white.cgColor
        aim.lineWidth = 2.4
        aim.contentsScale = scale
        aim.shadowColor = accent.cgColor
        aim.shadowOpacity = 0.95
        aim.shadowRadius = 6
        aim.shadowOffset = .zero
        pointer.addSublayer(aim)
        badge.addSublayer(pointer)

        let text = AgentIdentity.name
        let font = NSFont.systemFont(ofSize: 14.5, weight: .bold)
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let size = CGSize(width: ceil(textSize.width) + 26, height: lineHeight + 10)
        let pill = CALayer()
        pill.name = "pill"
        pill.frame = CGRect(x: origin.x + iconSize - 10, y: origin.y + iconSize - 6, width: size.width, height: size.height)
        pill.backgroundColor = accent.cgColor
        pill.cornerRadius = size.height / 2
        pill.borderColor = NSColor.white.cgColor
        pill.borderWidth = 1.8
        pill.shadowColor = NSColor.black.cgColor
        pill.shadowOpacity = 0.35
        pill.shadowRadius = 4
        pill.shadowOffset = CGSize(width: 0, height: 1)
        let label = OverlayDrawing.textLayer(text, font: font,
                                             color: NSColor(srgbRed: 0.02, green: 0.14, blue: 0.30, alpha: 1),
                                             wrapped: false, scale: scale)
        label.alignmentMode = .center
        label.frame = CGRect(x: 0, y: (size.height - lineHeight) / 2, width: size.width, height: lineHeight)
        pill.addSublayer(label)
        badge.addSublayer(pill)
    }

    /// The agent cursor: a large rounded arrow (light blue body, white rim, thin dark edge, blue glow) whose tip is
    /// the layer's origin, with a bold name pill below-right. Bigger than the system pointer so it is easy to follow.
    private static func buildCursorBadge(in badge: CALayer, scale: CGFloat, chef: ChefOnScreen? = nil) {
        if CalmLook.isOn, CalmLook.form != "chef" {
            buildCalmCursor(in: badge, scale: scale, form: CalmLook.form)
            return
        }
        if let skin = AgentIdentity.skin, ProcessInfo.processInfo.environment["CHEF_CURSOR"] != "arrow" {
            buildIconCursor(in: badge, image: skin, scale: scale, chef: chef)
            return
        }
        let grow: CGFloat = 2.0
        let base = CGMutablePath()
        // A slim arrow; the thick round-joined strokes below turn every corner into a soft curve.
        base.addLines(between: [
            CGPoint(x: 0.6, y: 0.6), CGPoint(x: 0.6, y: 17.6), CGPoint(x: 4.6, y: 13.6),
            CGPoint(x: 7.2, y: 20.0), CGPoint(x: 9.6, y: 19.0), CGPoint(x: 7.1, y: 12.9), CGPoint(x: 12.8, y: 12.4),
        ])
        base.closeSubpath()
        var enlarge = CGAffineTransform(scaleX: grow, y: grow)
        let path = base.copy(using: &enlarge) ?? base

        let pointer = CALayer()
        pointer.name = "pointer"

        let edge = CAShapeLayer() // thin dark outline (visible on light pages) that also carries the glow
        edge.path = path
        edge.fillColor = NSColor(srgbRed: 0.03, green: 0.16, blue: 0.34, alpha: 0.95).cgColor
        edge.strokeColor = edge.fillColor
        edge.lineWidth = 9
        edge.lineJoin = .round
        edge.contentsScale = scale
        edge.shadowColor = AgentIdentity.accent.cgColor
        edge.shadowOpacity = 0.95
        edge.shadowRadius = 9
        edge.shadowOffset = .zero
        pointer.addSublayer(edge)

        let rim = CAShapeLayer() // white border
        rim.path = path
        rim.fillColor = NSColor.white.cgColor
        rim.strokeColor = NSColor.white.cgColor
        rim.lineWidth = 6
        rim.lineJoin = .round
        rim.contentsScale = scale
        pointer.addSublayer(rim)

        let body = CAGradientLayer() // light blue at the top, a deeper blue at the bottom
        body.frame = path.boundingBox
        body.colors = [NSColor(srgbRed: 0.62, green: 0.89, blue: 1.0, alpha: 1).cgColor,
                       NSColor(srgbRed: 0.14, green: 0.62, blue: 0.98, alpha: 1).cgColor]
        body.startPoint = CGPoint(x: 0.5, y: 0)
        body.endPoint = CGPoint(x: 0.5, y: 1)
        body.contentsScale = scale
        let mask = CAShapeLayer()
        mask.path = path
        body.mask = mask
        pointer.addSublayer(body)

        let shine = CAGradientLayer() // glass highlight over the upper left
        shine.frame = path.boundingBox
        shine.colors = [NSColor.white.withAlphaComponent(0.75).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        shine.startPoint = CGPoint(x: 0, y: 0)
        shine.endPoint = CGPoint(x: 0.85, y: 0.65)
        shine.contentsScale = scale
        let shineMask = CAShapeLayer()
        shineMask.path = path
        shine.mask = shineMask
        pointer.addSublayer(shine)

        let aura = CAGradientLayer() // soft blue halo around the pointer
        aura.name = "aura"
        aura.type = .radial
        aura.frame = CGRect(x: -34, y: -30, width: 88, height: 88)
        aura.colors = [AgentIdentity.accent.withAlphaComponent(0.5).cgColor, AgentIdentity.accent.withAlphaComponent(0).cgColor]
        aura.startPoint = CGPoint(x: 0.5, y: 0.5)
        aura.endPoint = CGPoint(x: 1, y: 1)
        aura.contentsScale = scale
        pointer.insertSublayer(aura, at: 0)
        badge.addSublayer(pointer)

        let text = AgentIdentity.name // the agent name under the cursor: --agent-name, default "Chef"
        let font = NSFont.systemFont(ofSize: 14.5, weight: .bold)
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let size = CGSize(width: ceil(textSize.width) + 26, height: lineHeight + 10)
        let pill = CALayer()
        pill.name = "pill"
        pill.frame = CGRect(x: 20, y: 40, width: size.width, height: size.height)
        pill.backgroundColor = AgentIdentity.accent.cgColor
        pill.cornerRadius = size.height / 2
        pill.borderColor = NSColor.white.cgColor
        pill.borderWidth = 1.8
        pill.shadowColor = NSColor.black.cgColor
        pill.shadowOpacity = 0.35
        pill.shadowRadius = 4
        pill.shadowOffset = CGSize(width: 0, height: 1)
        let label = OverlayDrawing.textLayer(text, font: font,
                                             color: NSColor(srgbRed: 0.02, green: 0.14, blue: 0.30, alpha: 1),
                                             wrapped: false, scale: scale)
        label.alignmentMode = .center
        label.frame = CGRect(x: 0, y: (size.height - lineHeight) / 2, width: size.width, height: lineHeight)
        pill.addSublayer(label)
        badge.addSublayer(pill)
    }
}

/// Never constrained to the visible area (it must cover the menu bar and Dock), never key.
private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// MARK: - Remove button

/// A small X over the drawing the user's pointer rests on; clicking it removes that drawing. The overlay
/// windows themselves stay click-through: only this 22 pt panel takes clicks, and never the agent's.
@MainActor
private final class OverlayDismissChip {
    private static let size: CGFloat = 22
    private let panel: OverlayDismissPanel
    private let onRemove: (UUID) -> Void
    private(set) var annotationID: UUID?
    private(set) var isShown = false
    private var generation = 0

    init(onRemove: @escaping (UUID) -> Void) {
        self.onRemove = onRemove
        panel = OverlayDismissPanel(contentRect: NSRect(x: 0, y: 0, width: Self.size, height: Self.size),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.sharingType = .none
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        let host = OverlayDismissHostingView(rootView: OverlayDismissButton { [weak self] in self?.remove() })
        host.frame = NSRect(x: 0, y: 0, width: Self.size, height: Self.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
    }

    var frame: NSRect { panel.frame }

    /// Events Chef Driver posted itself (the agent's pointer).
    nonisolated static func isSynthetic(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == SyntheticInput.eventTag
    }

    func show(for id: UUID, centeredAt center: NSPoint, animated: Bool) {
        annotationID = id
        generation += 1
        let origin = NSPoint(x: (center.x - Self.size / 2).rounded(), y: (center.y - Self.size / 2).rounded())
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: Self.size, height: Self.size)), display: true)
        if !isShown { panel.alphaValue = animated ? 0 : 1 }
        isShown = true
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.12 : 0
            panel.animator().alphaValue = 1
        }
    }

    func hide(animated: Bool) {
        guard isShown else { return }
        isShown = false
        annotationID = nil
        generation += 1
        let current = generation
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.12 : 0
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == current else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    private func remove() {
        guard let id = annotationID else { return }
        hide(animated: true)
        onRemove(id)
    }
}

private final class OverlayDismissPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The agent's clicks never remove the user's drawings.
    override func sendEvent(_ event: NSEvent) {
        if UISyntheticInputFilter.isSynthetic(event) { return }
        super.sendEvent(event)
    }
}

/// Clicks land on the first try (Chef Driver is rarely the active app).
private final class OverlayDismissHostingView: NSHostingView<OverlayDismissButton> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct OverlayDismissButton: View {
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var fill: Color { colorScheme == .dark ? Color(white: 0.14).opacity(0.95) : Color.white }
    private var rim: Color { colorScheme == .dark ? Color.white.opacity(0.2) : Color.black.opacity(0.15) }

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .frame(width: 18, height: 18)
                .background(Circle().fill(fill))
                .overlay(Circle().strokeBorder(rim, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: 22, height: 22)
        .help("Remove drawing")
        .accessibilityLabel("Remove drawing")
    }
}

/// The name shown in the pill under the agent cursor. Set with `--agent-name <name>` (or CHEF_AGENT_NAME) so
/// each agent that drives the Mac shows its own name; the default is "Chef".
enum AgentIdentity {
    static let defaultName = "Chef"
    nonisolated(unsafe) static var name = defaultName
    /// The picture on the cursor (nil falls back to the arrow) and the colour of everything around it.
    nonisolated(unsafe) static var skin: CGImage?
    /// The fur colour of the solid figure; nil shows `skin` as a flat picture instead.
    nonisolated(unsafe) static var figureHue: Double?
    nonisolated(unsafe) static var accent: NSColor = OverlayPalette.blue
    nonisolated(unsafe) static var paletteIndex = -1
    nonisolated(unsafe) static var hue = AgentSkin.chefHue
    static var accentSoft: NSColor { accent.withAlphaComponent(0.2) }

    /// A short, single-line version of a requested name; an empty one falls back to the default.
    static func clean(_ raw: String?) -> String {
        let line = (raw ?? "").components(separatedBy: .newlines).first ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? defaultName : String(trimmed.prefix(24))
    }
}

/// Light blue used by the glow, the pointer, the name pill and the click rings.
enum OverlayPalette {
    static let blue = NSColor(srgbRed: 0.40, green: 0.80, blue: 1.0, alpha: 1.0)
    static let blueSoft = NSColor(srgbRed: 0.40, green: 0.80, blue: 1.0, alpha: 0.20)
}
