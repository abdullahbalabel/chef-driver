import AppKit
import AVFoundation
import ChefCore
import HandCore
import QuartzCore

/// The user's hand in front of the camera in place of the mouse: from what the camera saw to what is done with it. The camera is on only
/// while this is switched on, or while he practises on its page in the settings.
@MainActor
final class Hands: NSObject {
    private(set) static var shared: Hands?
    private let eyes = HandEyes(), overlay = HandOverlay(), targets = HandTargets(), ears = HandEars(), diary = HandDiary(), model = HandModel.shared, link: HandLink
    private var lookedAt = 0.0, scrolls = false
    /// What was under the finger when it closed, and a click that waits until that is known.
    private var held: HandTargets.Found??, holding: (() -> Void)?, pinches = 0
    private var armed = false, seenAt = 0.0, guards: Timer?
    /// What the pointer holds on to, and where the pointer is.
    private var magnet = Magnet(), current: HandTargets.Found?, currentAt = 0.0, pointer = CGPoint.zero
    /// A thing that is taken along: where it was taken hold of, and where it is now.
    private var carried: (from: CGPoint, last: CGPoint, isFile: Bool, isDown: Bool)?
    private var grown = 0.0, question = "", chef = HandLink.State(), busy: (what: String, at: Double)?, looks: Timer?, ends: DispatchSourceSignal?
    private let kept = HandKeep.store
    /// Until he switches it on nothing on the Mac is touched.
    private var practises: Bool { !model.isOn }
    private var hotKey: GlobalHotKey?
    /// Kept together in a line of Arabic.
    static let keys = "\u{2066}Control+Option+H\u{2069}"

    /// `rehearses`: tests, without a camera.
    init(link: HandLink, rehearses: Bool = false) {
        self.link = link
        super.init()
        Self.shared = self
        model.today = diary.today
        model.usesVoice = kept.bool(forKey: "usesVoice") && HandEars.isReady && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        model.turn = { [weak self] in self?.turn(on: $0) }
        model.practise = { [weak self] in self?.practise($0) }
        model.wrong = { [weak self] in self?.wrong() }
        model.voice = { [weak self] in self?.voice($0) }
        eyes.saw = { [weak self] in self?.see($0) }
        eyes.showed = { [weak self] in if let self, self.wantsCamera { self.model.mirror.show($0) } }
        ears.said = { [weak self] text, from, to in DispatchQueue.main.async { self?.heard(text, from, to) } }
        ears.voice = { [weak self] speaks in DispatchQueue.main.async { self?.overlay.voice(speaks) } }
        // The model goes some time after he pointed last, unless Chef listens with it.
        ears.hears = { [weak self] hears in DispatchQueue.main.async { if !hears { self?.releaseModel() } } }
        ears.fate = { [weak self] what, loudest, room, seconds in DispatchQueue.main.async {
            HandDiary.note(["heard": what.rawValue, "loudest": String(format: "%.4f", loudest), "room": String(format: "%.4f", room), "seconds": String(format: "%.1f", seconds)])
            guard let self, self.model.isOn, self.rests.isEmpty else { return }
            if what == .unsure, seconds > 0.4, loudest > room * 6 { self.overlay.say(L("I heard you, but not clearly. Say it again", "سمعتك بس الكلام مش واضح. قولها تاني"), sign: "ear", seconds: 3) }
            if what == .noModel || what == .late, seconds > 0.4, loudest > room * 6 { self.overlay.say(L("I was still getting ready to listen. Say it again", "السمع كان لسه بيجهز. قولها تاني"), sign: "ear", seconds: 3) }
        } }
        for name in Self.reasons.keys {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(changed), name: name, object: nil)
            if name.rawValue.hasPrefix("com.apple") { DistributedNotificationCenter.default().addObserver(self, selector: #selector(changed), name: name, object: nil, suspensionBehavior: .deliverImmediately) }
        }
        checkLock()
        NotificationCenter.default.addObserver(forName: .AVCaptureSessionRuntimeError, object: eyes.session, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self, self.wantsCamera { self.failed(L("The camera stopped. Try again.", "الكاميرا وقفت. جرّب تاني.")) } } }
        for name in [NSWindow.willCloseNotification, NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] { NotificationCenter.default.addObserver(self, selector: #selector(pageChanged), name: name, object: nil) }
        // Also when the system ends it: no button of the mouse stays down.
        signal(SIGTERM) { _ in } // caught and not ignored: what Chef starts would inherit that, and couldn't be ended
        ends = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        ends?.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.quit() }; signal(SIGTERM, SIG_DFL); kill(getpid(), SIGTERM) }
        ends?.resume()
        (model.off, model.speed, model.calm, model.scrollsBack) = (Set(kept.stringArray(forKey: "off") ?? []), kept.object(forKey: "speed") as? Double ?? 1, kept.object(forKey: "calm") as? Double ?? 1, kept.bool(forKey: "scrollsBack"))
        model.changed = { [weak self] in self?.settings() }
        settings()
        if !rehearses { listenForKeys() }
    }

    func quit() { putAway(); eyes.stop() }

    /// Works in every app and needs no permission. Another app may have it already: then nothing is promised.
    private func listenForKeys() {
        guard hotKey == nil else { return }
        hotKey = GlobalHotKey(keyCode: 4, modifiers: 0x1000 | 0x0800) { Hands.shared?.toggle() } // H, Control, Option
        model.hasKeys = hotKey != nil
    }
    func toggle() { turn(on: !model.isOn) }

    // MARK: The camera is on only while it is needed: in use, or while he practises on the page.

    /// Why it rests: each reason ends by itself. A display that wakes up may still be locked.
    private var rests: Set<String> = []
    private var page: NSWindow? { model.mirror.view?.window }
    private var pageIsSeen: Bool { page.map { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) } == true }
    private var wantsCamera: Bool { rests.isEmpty && (model.isOn || model.practises) }

    /// The page was closed or left: he practises no more.
    @objc private func pageChanged(_ note: Notification) {
        guard let window = note.object as? NSWindow, window === page || note.name == NSWindow.willCloseNotification else { return }
        // A closing window is still there when this comes.
        DispatchQueue.main.async { self.pageMoved() }
    }
    func pageMoved() {
        eyes.isWatched = pageIsSeen
        if model.practises, page?.isVisible != true || page?.isMiniaturized == true { practise(false) }
    }

    private func practise(_ on: Bool) {
        guard model.practises != on else { return }
        (model.practises, model.trouble, model.help) = (on, nil, nil)
        if !model.isOn { look() }
    }

    /// Nothing that was begun goes on: no pointer, no microphone, no sentence on its way.
    private func putAway() {
        letFall()
        overlay.away(); ears.drop(); magnet.letGo(); current = nil
        pinches += 1
        (scrolls, held, holding, armed) = (false, nil, nil, false)
    }

    private func look(again: Bool = false) {
        checkLock()
        (eyes.practises, eyes.isWatched, eyes.stopsFirst, beganAt) = (practises, pageIsSeen, false, nil)
        stayAwake()
        putAway(); eyes.forget()
        eyes.asksHead = practises || !question.isEmpty
        watch()
        guard wantsCamera else { model.sight = nil; model.mirror.show(nil); return eyes.stop() }
        Task {
            do {
                try await eyes.start(again: again)
                guard wantsCamera else { return eyes.stop() }
                beganAt = CACurrentMediaTime()
                (model.trouble, model.help) = (nil, nil)
                if model.isOn, !greeted { greeted = true; overlay.say(L("Your hand is on. To turn it off: \(model.hasKeys ? Self.keys : "the hand in Chef's bar")", "إيدك شغّالة. عشان توقفها: \(model.hasKeys ? Self.keys : "علامة الإيد في شريط شيف")"), sign: "hand.point.up.left.fill", seconds: 4) }
            }
            catch HandEyes.Trouble.notWanted {}
            catch HandEyes.Trouble.notAllowed { failed(L("Chef may not use the camera.\nAllow it in System Settings: Privacy & Security, then Camera.", "الكاميرا مقفولة على شيف.\nافتحها من إعدادات النظام: الخصوصية والأمان، ثم الكاميرا."), help: (L("Open the page", "افتح الصفحة"), "Privacy_Camera")) }
            catch { failed(L("I find no camera. If the laptop is closed, open it and try again.", "مش لاقي كاميرا. لو الجهاز مقفول، افتحه وجرّب تاني.")) }
        }
    }
    private var greeted = false, beganAt: Double?, againAt = -100.0, work: NSObjectProtocol?

    /// Only while there is something to look after.
    private func watch() {
        guard model.isOn || model.practises else { guards?.invalidate(); looks?.invalidate(); (guards, looks) = (nil, nil); lookAtChef(); return }
        guard guards == nil else { return }
        // A camera that sends nothing more says no goodbye.
        let guards = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self else { return }
            let now = CACurrentMediaTime()
            if self.armed || self.carried != nil, now - self.seenAt > 1 { self.putAway(); self.eyes.forget() }
            if self.wantsCamera, let began = self.beganAt, now - max(began, self.seenAt) > 3 {
                // Once more from the beginning, before he is bothered with it.
                if now - self.againAt > 60 { self.againAt = now; return self.look(again: true) }
                self.failed(L("The camera sends no picture. See that nothing covers it and no other app holds it, and try again.", "الكاميرا مش بتبعت صورة. اتأكد إن مفيش حاجة مغطياها أو برنامج تاني ماسكها، وجرّب تاني."))
            }
        } }
        let looks = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.lookAtChef() } }
        // Also while one of Chef's own menus or sliders is held.
        for timer in [guards, looks] { RunLoop.main.add(timer, forMode: .common) }
        (self.guards, self.looks) = (guards, looks)
    }

    /// Without a window the Mac would slow this app down.
    private func stayAwake() {
        if model.isOn, work == nil { work = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Follows the hand") }
        if !model.isOn, let done = work { ProcessInfo.processInfo.endActivity(done); work = nil }
    }

    /// Asked again each time: a notice that never came would keep it off for good, or on.
    private func checkLock() {
        let isLocked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
        if isLocked { rests.insert("lock") } else { rests.remove("lock") }
    }

    /// It doesn't look as if it worked when it doesn't. `help`: a page of the system's settings that he needs.
    private func failed(_ why: String, help: (title: String, page: String)? = nil) {
        targets.callOff()
        (model.isOn, model.practises, model.trouble) = (false, false, why)
        model.help = help.map { help in (help.title, { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(help.page)")!) }) }
        putAway(); model.mirror.show(nil); model.sight = nil; eyes.stop(); stayAwake(); watch(); releaseModel()
        if !pageIsSeen { model.wantsPage = true; link.showSettings() }
    }

    private static let reasons: [Notification.Name: (String, Bool)] = [
        NSWorkspace.screensDidSleepNotification: ("screen", true), NSWorkspace.screensDidWakeNotification: ("screen", false),
        NSWorkspace.willSleepNotification: ("sleep", true), NSWorkspace.didWakeNotification: ("sleep", false),
        NSWorkspace.sessionDidResignActiveNotification: ("user", true), NSWorkspace.sessionDidBecomeActiveNotification: ("user", false),
        .init("com.apple.screenIsLocked"): ("lock", true), .init("com.apple.screenIsUnlocked"): ("lock", false)]
    @objc private func changed(_ note: Notification) {
        guard let (why, begins) = Self.reasons[note.name] else { return }
        if begins { rests.insert(why); targets.callOff() } else { rests.remove(why) }
        look()
        // The lock notice comes a moment before the system itself says so.
        if why == "lock", begins { rests.insert(why); putAway(); eyes.stop() }
        if why == "lock", !begins { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.look() } }
    }

    private func turn(on: Bool) {
        listenForKeys()
        if on {
            guard HandTargets.isAllowed(asks: false) else { return failed(L("Chef needs the Accessibility permission first.\nTurn it on under Permissions here in Settings.", "شيف محتاج إذن التحكم في الجهاز الأول.\nشغّله من صفحة الأذونات هنا في الإعدادات.")) }
            // The trial app from before: two of them would do everything twice.
            NSRunningApplication.runningApplications(withBundleIdentifier: "app.chefdriver.hands").forEach { $0.terminate() }
        }
        (model.isOn, model.practises, model.trouble, model.help, greeted, lowered) = (on, false, nil, nil, false, nil)
        if on, model.usesVoice { VoiceModelStore.shared.prepare() }
        if !on { targets.callOff(); releaseModel() }
        look()
        if !on { overlay.say(model.hasKeys ? L("Gestures are off. \(Self.keys) turns them on again", "الإشارات وقفت. \(Self.keys) يشغّلها تاني") : L("Gestures are off", "الإشارات وقفت"), sign: "hand.raised.slash.fill", seconds: 3) }
    }

    /// The speech model goes after a while, unless Chef listens with it himself.
    private func releaseModel() { if !link.hearsHimself() { VoiceModelStore.shared.releaseLater() } }

    private func voice(_ on: Bool) {
        guard on else { model.usesVoice = false; kept.set(false, forKey: "usesVoice"); ears.drop(); releaseModel(); return }
        guard HandEars.isReady else { model.trouble = L("The voice model isn't on this Mac yet.\nDownload it under Voice here in Settings.", "موديل السمع لسه مش على الجهاز.\nنزّله من صفحة الصوت هنا في الإعدادات."); return }
        Task {
            let may = await HandEars.allowed()
            model.usesVoice = may
            kept.set(may, forKey: "usesVoice")
            if !may { model.trouble = L("Chef may not use the microphone.\nAllow it in System Settings: Privacy & Security, then Microphone.", "الميكروفون مقفول على شيف.\nافتحه من إعدادات النظام: الخصوصية والأمان، ثم الميكروفون.") } else if model.isOn { VoiceModelStore.shared.prepare() }
        }
    }

    private func settings() {
        eyes.off = model.off
        kept.set(Array(model.off), forKey: "off"); kept.set(model.speed, forKey: "speed"); kept.set(model.calm, forKey: "calm"); kept.set(model.scrollsBack, forKey: "scrollsBack")
        // Quicker is less way for the hand.
        kept.set(3.4 / max(0.4, model.speed), forKey: "reach")
        eyes.retune()
    }

    // MARK: Chef's questions, and what he did meanwhile

    /// While it is on: is there something a palm would stop, and does he ask something that a thumb or a nod can answer?
    private func lookAtChef() {
        guard model.isOn else { (question, chef, eyes.stopsFirst) = ("", .init(), false); return }
        chef = link.state()
        eyes.stopsFirst = chef.canStop
        if !chef.id.isEmpty, chef.id == answered { chef.asks = "" }
        if chef.isBusy { busy = (chef.now, Clock.now) }
        guard chef.asks != question else { return }
        question = chef.asks
        eyes.asksHead = !question.isEmpty
        if question == "plan", !model.off.contains("thumb") || !model.off.contains("nod") { overlay.say(L("Is the plan right? Thumb up, or nod", "موافق على الخطة؟ إبهام لفوق أو هزّ راسك"), sign: "hand.thumbsup.fill", seconds: 4.5) }
        if question == "risk", !model.off.contains("thumb") { overlay.say(L("Chef asks you. Approve by voice or mouse; a thumb down refuses", "شيف بيسألك. الموافقة بصوتك أو بالماوس، وإبهام لتحت يلغيها"), sign: "hand.thumbsdown.fill", seconds: 4.5) }
    }

    /// The question that has its answer: a thumb and a nod together are one.
    private var answered = ""

    private func answer(_ yes: Bool, withHead: Bool) {
        if practises { return overlay.say(yes ? withHead ? L("Yes: this approves", "أيوه: كده توافق") : L("Thumb up: this approves", "إبهام لفوق: كده توافق") : withHead ? L("No: this refuses", "لأ: كده ترفض") : L("Thumb down: this refuses", "إبهام لتحت: كده ترفض"), sign: yes ? "hand.thumbsup.fill" : "hand.thumbsdown.fill") }
        // The question he saw, by its number: another one may have come since.
        guard model.isOn, !chef.asks.isEmpty else { return }
        // What can't be undone is never agreed to with a gesture. Called off, it can be.
        guard chef.asks == "plan" || chef.asks == "risk" && !yes else { return overlay.say(L("This step is a risky one: approve it by voice or mouse", "دي خطوة مهمة: وافق عليها بصوتك أو بالماوس"), sign: "hand.raised.fill", seconds: 3.5) }
        let id = chef.id
        (answered, question, chef.asks, eyes.asksHead) = (id, "", "", false)
        guard link.chef.answer(yes, id) else { answered = ""; return overlay.say(L("Chef didn't get the answer. Say it, or use the button", "شيف ما استلمش الرد. قوله بصوتك أو من الزرار"), sign: "exclamationmark.triangle.fill", seconds: 3) }
        overlay.say(yes ? L("Good, Chef has started", "تمام، شيف بدأ") : L("Good, Chef won't do it", "تمام، شيف مش هيعملها"), sign: yes ? "hand.thumbsup.fill" : "hand.thumbsdown.fill"); HandDiary.note(["answer": yes ? "yes" : "no", "with": withHead ? "head" : "thumb"])
    }

    private func gone(_ change: Presence.Change) {
        guard model.isOn, !model.off.contains("away"), case .back(let after) = change else { return }
        // Something that ran when he left, or after it.
        guard let busy, busy.at > Clock.now - after - 3 else { return }
        self.busy = nil
        let state = link.state(), name = busy.what.prefix(60)
        if !state.asks.isEmpty { overlay.say(L("Welcome back. Chef waits for your answer", "أهلًا. شيف مستني ردك"), sign: "questionmark.circle.fill", seconds: 6) }
        else if state.isBusy { overlay.say(state.now.isEmpty ? L("Welcome back. Chef is still working", "أهلًا. شيف لسه شغال") : L("Welcome back. Chef is still at: \(state.now.prefix(60))", "أهلًا. شيف لسه شغال على: \(state.now.prefix(60))"), sign: "clock.fill", seconds: 6) }
        else { overlay.say(name.isEmpty ? L("Welcome back. Chef is done", "أهلًا. شيف خلّص") : L("Welcome back. Chef is done: \(name)", "أهلًا. شيف خلّص: \(name)"), sign: "checkmark.circle.fill", seconds: 7) }
    }

    /// When the palm stopped him last.
    private var stoppedAt = -9.0
    /// A push through the air: the next slide while something is shown on the whole screen, or else Chef's card goes.
    private func pushed(_ way: Int) {
        if practises { return overlay.say(way > 0 ? L("Push to the right", "زقة لليمين") : L("Push to the left", "زقة للشمال"), sign: way > 0 ? "arrow.right" : "arrow.left") }
        if Self.shows { HandActs.key(way < 0 ? 124 : 123); return overlay.say(way < 0 ? L("Next", "اللي بعدها") : L("Previous", "اللي قبلها"), sign: way < 0 ? "arrow.left" : "arrow.right", seconds: 1) }
        _ = link.chef.closeCard()
    }

    // MARK: The page up and down, and the window

    private static let pages = DispatchQueue(label: "app.chefdriver.hands.pages", qos: .userInteractive)

    /// The page goes with the hand, as on a phone: pushed up it goes on, and the other way around for whoever likes that.
    private func turnPage(_ way: Int) {
        let isDown = (way > 0) != model.scrollsBack
        overlay.say(isDown ? L("Down", "لتحت") : L("Up", "لفوق"), sign: isDown ? "arrow.down" : "arrow.up", seconds: 0.8)
        guard !practises, model.isOn, rests.isEmpty, !Self.shows else { return }
        // Where the mouse is, when that is on the window in front, or else its middle.
        let mouse = CGEvent(source: nil)?.location ?? .zero, front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let window = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).first { $0[kCGWindowOwnerPID as String] as? pid_t == front && $0[kCGWindowLayer as String] as? Int == 0 }
            .flatMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        let at = window.map { $0.contains(mouse) ? mouse : CGPoint(x: $0.midX, y: $0.midY) } ?? mouse
        Self.pages.async { HandActs.page(isDown ? 1 : -1, at: at) }
    }

    /// The window that a hand put down last: the opposite brings it back.
    private var lowered: (window: AXUIElement, at: Double)?
    private func window(_ grows: Bool) {
        guard !practises else { return overlay.say(grows ? L("A fist that opened: this fills the screen with the window", "قبضة واتفتحت: كده الشباك يملا الشاشة") : L("A palm that closed: this puts the window away", "كف واتقفل: كده الشباك ينزل تحت"), sign: grows ? Self.signs.grows : Self.signs.lowers) }
        guard model.isOn, rests.isEmpty, !link.state().canStop else { return }
        let last = lowered.flatMap { CACurrentMediaTime() - $0.at < 20 ? $0.window : nil }
        lowered = nil
        let screens = NSScreen.screens.map { (whole: ScreenGeometry.quartzRect(fromCocoa: $0.frame), free: ScreenGeometry.quartzRect(fromCocoa: $0.visibleFrame)) }
        var how = HandTargets.Moved.none, isBack = false, down: AXUIElement?
        targets.move { [targets] in
            if grows, let last, targets.bringBack(last) { isBack = true } else if grows { how = targets.fill(screens) } else { (how, down) = targets.lower() }
        } then: { [weak self] in
            guard let self else { return }
            if let down { self.lowered = (down, CACurrentMediaTime()) }
            if isBack { return self.overlay.say(L("The window is back", "رجّعت الشباك"), sign: "arrow.up", seconds: 1.4) }
            switch how {
            case .done: self.overlay.say(grows ? L("The window fills the screen", "الشباك ملا الشاشة") : L("The window is down. Open your fist to bring it back", "نزّلت الشباك. افتح قبضتك يرجع"), sign: grows ? Self.signs.grows : Self.signs.lowers, seconds: grows ? 1.4 : 2.2)
            case .already: self.overlay.say(L("The window fills the screen already", "الشباك مالي الشاشة أصلًا"), sign: Self.signs.grows, seconds: 1.8)
            case .fixed: self.overlay.say(grows ? L("This window has a fixed size", "الشباك ده مقاسه ثابت") : L("This window can't be put away", "الشباك ده ما بينزلش"), sign: "exclamationmark.triangle.fill", seconds: 2.4)
            case .none: self.overlay.say(L("No window is in front. Click one first", "مفيش شباك قدامي. دوس على واحد الأول"), sign: "macwindow", seconds: 2.4)
            }
        }
    }
    private static let signs = (grows: "arrow.up.left.and.arrow.down.right", lowers: "arrow.down.to.line")

    /// Slides on the whole screen: only programs that show slides, so that a film or a game gets no keys.
    private static var shows: Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, ["com.apple.iWork.Keynote", "com.microsoft.Powerpoint", "com.apple.Preview"].contains(front.bundleIdentifier ?? ""), let screen = NSScreen.screens.first?.frame.size else { return false }
        return HandTargets.frontIsBare() && (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).contains { one in
            one[kCGWindowOwnerPID as String] as? pid_t == front.processIdentifier && (one[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }.map { $0.width >= screen.width && $0.height >= screen.height } == true
        }
    }

    /// A pinch on the button of a risky step: that button is for the mouse. A finger in the air may have meant something else.
    func refuseRisk() { overlay.say(L("This step is a risky one: approve it by voice or mouse", "دي خطوة مهمة: وافق عليها بصوتك أو بالماوس"), sign: "hand.raised.fill", seconds: 3.5) }

    // MARK: Taking something along

    private func grab(at point: CGPoint) {
        guard armed else { return }
        // Not known yet what it is: once that is seen, and only if the hand still holds.
        if !practises, held == nil { holding = { [weak self] in self?.grab(at: point) }; return }
        let thing = held ?? nil
        // Down and up again on a button is a click, and nobody can take a button along.
        if let kind = thing?.target.kind, ["button", HandTargets.windowButton, "link", "menu item", "menu", "menu button", "checkbox", "tab or choice", "Dock icon"].contains(kind) { return overlay.say(L("That is a button, it can't be moved", "ده زرار، ما بيتنقلش"), sign: "hand.raised.slash.fill") }
        overlay.say(L("I have it. Move your hand and open your fingers where you want it", "ماسكها. حرّك إيدك وافتح صوابعك مكان ما تحب"), sign: "hand.draw.fill", seconds: 2)
        guard !practises, model.isOn, rests.isEmpty else { return }
        // A file by its middle; a window or a slider exactly where the finger is.
        let isFile = thing?.bundle == "com.apple.finder" && thing?.frame != nil || ["row", "item", "picture"].contains(thing?.target.kind ?? "")
        let start = isFile ? thing.flatMap { targets.handle(of: $0) } ?? thing?.frame.map { Self.press($0, near: point) } ?? point : point
        carried = (start, start, isFile, false)
        held0 = point
        overlay.glow(nil, name: "")
    }
    /// Where the finger was when it took hold.
    private var held0 = CGPoint.zero
    @discardableResult private func carry(to point: CGPoint, drops: Bool = false) -> Bool {
        guard let now = carried else { return false }
        // It comes to the finger: where the finger is, it lands.
        let next = point
        // The button goes down only once it really moves: held and let go again in the same place is nothing.
        if !now.isDown {
            guard hypot(next.x - held0.x, next.y - held0.y) > 12 else { if drops { carried = nil }; return false }
            carried!.isDown = true
            HandActs.hold(.mouseMoved, at: now.from); usleep(15000); HandActs.hold(.leftMouseDown, at: now.from); usleep(15000)
        }
        HandActs.hold(.leftMouseDragged, at: next)
        carried!.last = next
        if drops { usleep(60000); HandActs.hold(.leftMouseUp, at: next); carried = nil }
        return true
    }
    /// It never lands somewhere by accident.
    private func letFall() { guard let now = carried else { return }; carried = nil; if now.isDown { HandActs.letFall(at: now.last, from: now.from, isFile: now.isFile) } }

    // MARK: Quick commands

    /// Returns whether it was one and is dealt with here.
    private func acts(_ quick: Quick, _ text: String, _ target: Pointing.Target?) -> Bool {
        let began = CACurrentMediaTime()
        func done(_ what: String, _ sign: String = "bolt.fill") { overlay.say(what, sign: sign, seconds: 1.8); diary.add("said"); model.today = diary.today; HandDiary.note(["said": "done at once", "ms": String(Int((CACurrentMediaTime() - began) * 1000))]) }
        func orChef() { if let target { giveChef(text, [(word: Pointing.parts(of: text).first?.word ?? "ده", target: target)]) } }
        if quick == .handsOff { diary.add("said"); model.today = diary.today; turn(on: false); return true }
        guard carried == nil else { overlay.say(L("Let go of what you hold first", "سيب اللي في إيدك الأول"), sign: "hand.draw.fill"); return true }
        if case .scroll(let way) = quick {
            guard armed else { return false }
            let point = pointer
            DispatchQueue.global(qos: .userInitiated).async { HandActs.page(way, at: point) }
            done(way > 0 ? L("Scrolled down", "نزلت") : L("Scrolled up", "طلعت"), way > 0 ? "arrow.down" : "arrow.up")
            return true
        }
        guard let target, let found = targets.found(target), target.app != "ChefDriver", target.app != "Chef Driver" else { return false }
        let name = target.name.isEmpty ? target.app : String(target.name.prefix(36))
        switch quick {
        case .open, .press:
            guard found.element != nil, target.kind != HandTargets.windowButton, !found.hasNoName, found.bundle == "com.apple.finder" && ["item", "row", "picture"].contains(target.kind) || !Quick.isRisky(target.name), quick == .press || found.bundle == "com.apple.finder" || !["text", "field", "place", "checkbox"].contains(target.kind) else { return false }
            targets.act { [targets] _ in targets.press(found, opens: quick == .open) } then: { $0 ? done(quick == .open ? L("Opened \(name)", "فتحت \(name)") : L("Clicked \(name)", "دوست على \(name)")) : orChef() }
        case .closeWindow, .minimize:
            guard !["Dock icon", "menu item", "menu", "menu button", "button", "checkbox", "tab or choice"].contains(target.kind) else { return false }
            var asks = false, isSure = true
            targets.act { [targets] isWanted in
                guard let (window, bundle) = targets.window(of: found) else { return false }
                if quick == .minimize { return targets.pressButton(kAXMinimizeButtonAttribute, of: window) }
                func keys() -> Bool {
                    targets.raise(window); usleep(200000)
                    guard isWanted(), NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundle, targets.isFocused(window) else { return false }
                    HandActs.key(13, .maskCommand)
                    return true
                }
                // A browser: the page, not all of them.
                // Whether it went shows in the title. A page or a program that runs may ask first.
                if Self.tabbed.contains(bundle) {
                    let before = targets.title(window)
                    guard keys() else { return false }
                    let how = targets.isGone(window, within: 0.6) { targets.title(window) != before }
                    (asks, isSure) = (how == .asks, how != .no)
                    return true
                }
                _ = targets.pressButton(kAXCloseButtonAttribute, of: window)
                var how = targets.isGone(window, within: 0.7)
                if how == .no, keys() { how = targets.isGone(window, within: 0.7) }
                asks = how == .asks
                return how != .no
            } then: { $0 ? done(quick == .minimize ? L("The window is down", "نزّلت الشباك") : asks ? L("The app asks you before it closes", "البرنامج بيسألك الأول قبل ما يقفل") : isSure ? L("Closed", "قفلتها") : L("I asked it to close. Have a look", "طلبت قفلها. بص عليها")) : orChef() }
        case .scroll, .handsOff: return false
        }
        return true
    }
    private static let grows: Set<String> = ["com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "org.mozilla.firefox", "company.thebrowser.Browser", "com.brave.Browser", "com.openai.atlas", "com.apple.Preview", "com.apple.Photos", "com.apple.Maps", "com.microsoft.VSCode", "com.tinyspeck.slackmacgap", "com.microsoft.teams2", "com.anthropic.claudefordesktop"]
    private static let tabbed: Set<String> = ["com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "org.mozilla.firefox", "company.thebrowser.Browser", "com.brave.Browser", "com.apple.Terminal", "com.googlecode.iterm2", "com.apple.finder", "com.openai.atlas"]

    private func wrong() {
        guard let last = diary.last else { return overlay.say(L("No gesture yet", "لسه مفيش إشارة"), sign: "hand.raised") }
        diary.add("wrong"); model.today = diary.today
        let names = ["click": L("a click", "ضغطة"), "scroll": L("scrolling", "تمرير"), "stop": L("the palm", "كف"), "hush": L("the sound", "سكوت"), "said": L("words", "كلام"), "drag": L("carrying", "مسك ونقل"), "menu": L("two fingers", "صباعين"), "zoom": L("zoom", "تكبير"), "thumb": L("a thumb", "إبهام"), "listen": L("the hand beside your ear", "إيد جنب الودن"), "flick": L("a push", "زقة لفوق أو لتحت"), "maximize": L("the larger window", "تكبير الشباك"), "minimize": L("the window put away", "تنزيل الشباك")]
        overlay.say(L("Noted as wrong: \(names[last.what] ?? last.what)", "اتسجلت غلط: \(names[last.what] ?? last.what)"), sign: "xmark.circle.fill")
    }

    // MARK: What the hand says

    private func place(_ spot: Spot) -> CGPoint { let s = NSScreen.screens.first?.frame.size ?? .zero; return CGPoint(x: spot.x * (s.width - 1), y: spot.y * (s.height - 1)) }

    private func see(_ sight: HandSight) {
        guard wantsCamera else { return }
        seenAt = CACurrentMediaTime()
        if pageIsSeen { model.sight = sight }
        // A thumb or a hand at the ear is often nothing: no sign of it while there is no question.
        let isShown = switch sight.holding { case .thumbUp, .thumbDown: practises || !question.isEmpty; case .palm: practises || chef.canStop; default: true }
        overlay.hold(isShown ? sight.progress : 0, sign: sight.holding == .maximize ? Self.signs.grows : sight.holding == .minimize ? Self.signs.lowers : nil)
        if let head = sight.head, practises || !question.isEmpty { model.done.insert(.nod); answer(head == .yes, withHead: true) }
        if let change = sight.presence { gone(change) }
        for event in sight.events { act(event) }
        // A picture from before a new beginning: nobody would end what it began.
        if armed, !sight.isArmed { putAway() }
    }

    private func pulled(_ point: CGPoint) -> CGPoint { let p = magnet.pulled(Spot(point.x, point.y)); return CGPoint(x: p.x, y: p.y) }
    private var zooms = false
    /// Many of them in a row are one.
    private func note2(_ what: String, _ lesson: HandLesson) { if what == "zoom" { guard !zooms else { return }; zooms = true } else if !practises, question.isEmpty { return }; note(what, lesson) }
    private func note(_ what: String, _ lesson: HandLesson) { model.done.insert(lesson); if !practises { diary.add(what); model.today = diary.today } }

    private func act(_ event: HandEvent) {
        let now = CACurrentMediaTime()
        switch event {
        case .armed(let spot):
            model.done.insert(.point)
            armed = true
            overlay.point(place(spot), holds: false)
            if model.isOn, model.usesVoice { VoiceModelStore.shared.prepare(); ears.open() }
        case .moved(let spot):
            let point = place(spot)
            pointer = point
            overlay.point(pulled(point), holds: false)
            if holding == nil { held = nil }
            if !practises, now - lookedAt > 0.07 { lookedAt = now; targets.look(at: point, now: now) { [weak self] found in
                guard let self, self.armed, self.holding == nil, self.held == nil else { return }
                if self.magnet.take(found?.box, at: Spot(self.pointer.x, self.pointer.y), now: CACurrentMediaTime()) { self.current = found }
                self.currentAt = CACurrentMediaTime()
                self.targets.mark(self.current, now: self.currentAt)
                self.overlay.glow(self.current?.frame, name: self.current?.target.name ?? "")
            } }
        case .pinched(let spot):
            let point = place(spot)
            overlay.point(point, holds: true)
            (held, holding, pinches) = (nil, nil, pinches + 1)
            let mine = pinches
            // What glows is what he means. Without that it is looked at once more, exactly there.
            if !practises, let current, current.frame != nil, now - currentAt < 0.4, magnet.box.map({ $0.away(Spot(point.x, point.y)) <= magnet.grip + 6 }) == true { held = .some(current); overlay.point(pulled(point), holds: true) }
            else if !practises { targets.look(at: point, now: now, matters: true) { [weak self] found in guard let self, self.armed, mine == self.pinches else { return }; self.held = .some(found); self.overlay.glow(found?.frame, name: found?.target.name ?? ""); self.holding?(); self.holding = nil } }
        case .click(let spot):
            note("click", .click)
            let point = place(spot)
            overlay.point(point, holds: false)
            guard !practises else { break }
            let press = { [weak self] in
                guard let self, self.model.isOn, self.rests.isEmpty else { return }
                HandActs.click(at: (self.held ?? nil)?.frame.map { Self.press($0, near: point) } ?? point)
                self.held = nil
            }
            if held != nil { press(); break }
            holding = press
            // An app that answers late has changed by then: better no click.
            let mine = pinches
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in if let self, mine == self.pinches, self.holding != nil { self.holding = nil; self.pinches += 1 } }
        case .grabbed(let spot): note("drag", .drag); grab(at: place(spot))
        case .dragged(let spot): overlay.point(place(spot), holds: true); carry(to: place(spot))
        case .dropped(let spot):
            let landed = carry(to: place(spot), drops: true)
            (held, holding) = (nil, nil); magnet.letGo(); current = nil
            overlay.point(place(spot), holds: false); if landed || practises { overlay.say(L("Left here", "سيبتها هنا"), sign: "hand.raised.fingers.spread.fill", seconds: 1.4) }
        case .dragLost: holding = nil; if let now = carried { letFall(); if now.isDown { overlay.say(L("Your hand was gone, so I put it back", "إيدك اختفت، فرجّعتها مكانها"), sign: "arrow.uturn.backward", seconds: 3) } }
        case .menu(let spot):
            guard armed else { break }
            note("menu", .menu)
            guard !practises else { return overlay.say(L("Two fingers: this opens the menu of choices", "صباعين: كده تفتح قايمة الاختيارات"), sign: "contextualmenu.and.cursorarrow") }
            let point = place(spot), at = current?.frame.flatMap { magnet.box != nil ? Self.press($0, near: point) : nil } ?? point
            HandActs.click(at: at, right: true)
        case .zoom(let k):
            // Only where these keys make things larger: in a table, say, they delete a row.
            guard practises || Self.grows.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "") else { if !zooms { zooms = true; overlay.say(L("This app can't be zoomed by hand", "البرنامج ده ما بيكبرش بالإيد"), sign: "plus.magnifyingglass") }; break }
            note2("zoom", .zoom)
            grown += log(k)
            let step = log(1.16)
            while abs(grown) >= step {
                let isLarger = grown > 0
                grown -= isLarger ? step : -step
                overlay.say(isLarger ? L("Zooming in", "بكبّر") : L("Zooming out", "بصغّر"), sign: isLarger ? "plus.magnifyingglass" : "minus.magnifyingglass", seconds: 1)
                if !practises { HandActs.key(isLarger ? 24 : 27, .maskCommand) }
            }
        case .zoomEnded: grown = 0; zooms = false
        case .yes, .no: note2("thumb", .thumb); if practises || !question.isEmpty { answer(event == .yes, withHead: false) }
        case .swipe(let way):
            // The hand that stopped him goes away: it closes no card and turns no slide. HandCore can't always know that it did.
            guard Clock.now - stoppedAt > 3 else { break }
            model.done.insert(.swipe); pushed(way)
        case .flick(let way): note("flick", .flick); turnPage(way)
        case .maximize: note("maximize", .maximize); window(true)
        case .minimize: note("minimize", .minimize); window(false)
        case .listen:
            note("listen", .ear)
            guard !practises else { return overlay.say(L("Hand beside your ear: this makes Chef listen", "إيد جنب الودن: كده شيف يسمعك"), sign: "ear.fill") }
            if link.chef.listen() { overlay.say(L("Chef opens the microphone. Tell him", "شيف بيفتح المايك. قول له"), sign: "ear.fill", seconds: 3) }
        case .scroll(let gone, let spot):
            if !scrolls { scrolls = true; note("scroll", .scroll); overlay.glow(nil, name: ""); if !practises { HandActs.move(to: place(spot)) } }
            if !practises { HandActs.scroll(gone, at: place(spot)) }
        case .scrollEnded: (scrolls, held) = (false, nil)
        case .disarmed: overlay.away(); magnet.letGo(); current = nil; (armed, held, holding, pinches) = (false, nil, nil, pinches + 1); ears.close()
        case .stop:
            model.done.insert(.palm)
            targets.callOff()
            ears.drop() // also what he was just saying
            guard !practises else { return overlay.say(L("Palm: this stops Chef", "كف: كده شيف يقف"), sign: "hand.raised.fill") }
            // An open hand with nothing to stop is only an open hand.
            guard link.state().canStop else { break }
            note("stop", .palm)
            link.chef.stop()
            stoppedAt = Clock.now
            overlay.say(L("Chef is stopped", "وقّفت شيف"), sign: "hand.raised.fill")
        case .hush:
            note("hush", .lips)
            guard !practises else { return overlay.say(L("Shh: this turns the sound off", "ششش: كده الصوت يتقفل"), sign: "speaker.slash.fill") }
            switch HandActs.hush() {
            case true?: overlay.say(L("The sound is off. Repeat it to turn it on", "الصوت مقفول. كرّرها يرجع"), sign: "speaker.slash.fill")
            case false?: overlay.say(L("The sound is on again", "الصوت رجع"), sign: "speaker.wave.2.fill")
            case nil: overlay.say(L("This speaker can't be turned off from here", "السماعة دي ما بتتقفلش من هنا"), sign: "exclamationmark.triangle.fill")
            }
        }
    }

    /// Said while pointing. Only words that point ("ده", "هنا") make it a task: other talk in the room is none.
    private func heard(_ text: String, _ from: Double, _ to: Double) {
        guard model.isOn, model.usesVoice, rests.isEmpty, to > ears.droppedAt else { return }
        let words = Pointing.parts(of: text), quick = Quick.of(text)
        // For this app alone, also while Chef listens.
        if quick == .handsOff { _ = acts(.handsOff, text, nil); return }
        guard quick != nil || !words.isEmpty else { return hear(text, from, to) }
        chef = link.state()
        hear(text, from, to)
    }
    private func hear(_ text: String, _ from: Double, _ to: Double) {
        guard model.isOn, model.usesVoice, rests.isEmpty, to > ears.droppedAt else { return }
        // He listens himself: then the same words would be done twice.
        if chef.listens == "awake" || chef.listens == "name" && (text.contains("شيف") || text.lowercased().contains("chef")) { HandDiary.note(["said": "Chef hears it himself"]); return }
        let words = Pointing.parts(of: text), quick = Quick.of(text)
        if case .scroll? = quick, acts(quick!, text, nil) { return }
        guard !words.isEmpty else {
            HandDiary.note(["said": "no word that points"])
            // What was heard is shown, so that he knows what is missing. A longer talk in the room is none of his business.
            if text.split(separator: " ").count <= 5 { overlay.say(L("I heard “\(text)”. Say “this” or “here” while you point", "سمعت «\(text)». قول «ده» أو «هنا» وإنت بتشاور"), sign: "ear", seconds: 3.5) }
            return
        }
        var found = words.compactMap { word, part in Pointing.target(at: from + (to - from) * part, in: targets.trail).map { (word: word, target: $0) } }
        guard found.count == words.count else { HandDiary.note(["said": "nothing under the finger"]); return overlay.say(L("I heard “\(text.prefix(40))”, but find nothing under your finger", "سمعت «\(text.prefix(40))»، بس مش لاقي حاجة تحت صباعك"), sign: "questionmark.circle.fill", seconds: 3.5) }
        if let quick, found.count == 1, acts(quick, text, found[0].target) { return }
        // "This" is never one of the three small buttons of a window, but the window.
        found = found.map { $0.target.kind == HandTargets.windowButton ? (word: $0.word, target: .init(kind: "place", name: "", app: $0.target.app, window: $0.target.window, x: $0.target.x, y: $0.target.y + 60)) : $0 }
        giveChef(text, found)
    }

    private func giveChef(_ text: String, _ found: [(word: String, target: Pointing.Target)]) {
        diary.add("said"); model.today = diary.today
        let name = found[0].target.name.isEmpty ? found[0].target.app : found[0].target.name
        overlay.say(L("“\(text)”, that is \(name.prefix(40))", "«\(text)»، يعني \(name.prefix(40))"), sign: "waveform", seconds: 3.5)
        let isTaken = link.chef.submit(Pointing.task(text, targets: found)) != nil
        HandDiary.note(["said": "to Chef: \(isTaken ? "done" : "busy")"])
        if !isTaken { overlay.say(L("Chef is still busy with something else", "شيف لسه شغال على حاجة تانية"), sign: "clock.fill", seconds: 3) }
    }

    /// The middle of a button. In something large, like a text or a row of a table, the place in it that was meant.
    nonisolated static func press(_ frame: CGRect, near point: CGPoint) -> CGPoint {
        func inside(_ v: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat { to - from < 160 ? (from + to) / 2 : max(from + 12, min(to - 12, v)) }
        return CGPoint(x: inside(point.x, frame.minX, frame.maxX), y: inside(point.y, frame.minY, frame.maxY))
    }

    #if DEBUG
    // MARK: Rehearsal

    /// Tests: the whole app with written gestures instead of a camera. Lines like "move 700 400", "say افتح ده", "click", "grab", "drop",
    /// "lose", "menu", "zoom 1.6", "push -1", "yes", "wait 1".
    func rehearse(_ lines: [String]) {
        let size = NSScreen.screens.first?.frame.size ?? .zero
        model.isOn = true
        var at = CGPoint(x: size.width / 2, y: size.height / 2)
        func spot(_ p: CGPoint) -> Spot { Spot(p.x / (size.width - 1), p.y / (size.height - 1)) }
        func rest(_ seconds: Double) { RunLoop.main.run(until: Date() + seconds) }
        act(.armed(spot(at)))
        for line in lines {
            let words = line.split(separator: " ", maxSplits: 1).map(String.init), rest1 = words.count > 1 ? words[1] : "", numbers = rest1.split(separator: " ").compactMap { Double($0) }
            seenAt = CACurrentMediaTime()
            switch words[0] {
            case "move":
                let from = at, to = CGPoint(x: numbers[0], y: numbers[1])
                for i in 1...20 { let t = Double(i) / 20; at = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t); act(carried == nil ? .moved(spot(at)) : .dragged(spot(at))); rest(0.033) }
                for _ in 0..<8 { act(carried == nil ? .moved(spot(at)) : .dragged(spot(at))); rest(0.033) }
                print("on:", current?.target.said(arabic: false) ?? "nothing")
            case "say": let now = CACurrentMediaTime(); heard(rest1, now - 0.5, now - 0.05)
            case "click": act(.pinched(spot(at))); rest(0.12); act(.click(spot(at)))
            case "grab": act(.pinched(spot(at))); rest(0.5); act(.grabbed(spot(at)))
            case "drop": act(.dropped(spot(at)))
            case "lose": act(.dragLost); act(.disarmed); act(.armed(spot(at)))
            case "menu": act(.menu(spot(at)))
            case "zoom": for _ in 0..<20 { act(.zoom(pow(numbers[0], 0.05))); rest(0.02) }; act(.zoomEnded)
            case "push": act(.swipe(Int(numbers[0])))
            case "flick": act(.flick(Int(numbers[0])))
            case "maximize": act(.maximize); rest(1.2)
            case "minimize": act(.minimize); rest(1.6)
            case "yes": act(.yes)
            case "no": act(.no)
            case "listen": act(.listen)
            case "wait": rest(numbers[0])
            default: print("?", line)
            }
            rest(0.25)
            print(line, "|", overlay.said)
        }
        putAway()
        print("button held:", CGEventSource.buttonState(.combinedSessionState, button: .left))
    }
    #endif
}
