import Foundation
import XCTest
@testable import ChefCore

/// The live voice with a pretend Codex, a pretend sound and a clock that is moved by hand: nothing goes to OpenAI.
@MainActor
final class LiveVoiceTests: XCTestCase {
    final class FakeCodex: LiveCodex {
        var asks: [(method: String, fields: [String: Any])] = []
        var answers: [String: ([String: Any]) throws -> [String: Any]] = [:]
        var voice = "orbit"
        var isStopped = false
        /// Every line is a thread of its own.
        private var threads = 0
        var heard: ((String, [String: Any]) -> Void)?
        var ended: (() -> Void)?

        func ask(_ method: String, _ fields: [String: Any], seconds: Double) async throws -> [String: Any] {
            asks.append((method, fields))
            if let own = answers[method] { return try own(fields) }
            switch method {
            case "config/read": return ["config": ["mcp_servers": ["files": [String: Any]()]]]
            case "thread/start":
                threads += 1
                return ["thread": ["id": "t\(threads)"]]
            case "account/voiceSettings/read": return ["selected": voice, "voices": [["voice": "orbit", "name": "Orbit", "accent": "English"], ["voice": "noor", "name": "Noor", "accent": "Arabic (Egypt)"]]]
            case "account/voiceSettings/write": voice = fields["voice"] as! String
            case "thread/realtime/start": says("thread/realtime/sdp", ["sdp": "answer"])
            default: break
            }
            return [:]
        }

        func says(_ method: String, _ p: [String: Any] = [:]) { heard?(method, p.merging(["threadId": "t\(threads)"]) { $1 }) }
        func speaks(_ text: String) {
            let all = Array(text.unicodeScalars)
            for from in stride(from: 0, to: all.count, by: 4) {
                var part = String.UnicodeScalarView()
                part.append(contentsOf: all[from..<min(from + 4, all.count)])
                says("thread/realtime/transcript/delta", ["role": "assistant", "delta": String(part)])
            }
        }
        func isDone() { says("thread/realtime/transcript/done", ["role": "assistant"]) }
        func speaksAll(_ text: String) { speaks(text); isDone() }
        func handsOver(_ text: String) { says("thread/realtime/itemAdded", ["item": ["type": "handoff_request", "input_transcript": text]]) }
        func all(_ method: String) -> [[String: Any]] { asks.filter { $0.method == method }.map(\.fields) }
        var read: [String] { all("thread/realtime/appendText").map { $0["text"] as! String } }
        func stop() { isStopped = true }
    }

    final class FakeSound: LiveSound {
        var connected: (() -> Void)?
        var lost: ((String) -> Void)?
        var speaks: ((Bool) -> Void)?
        var heard: (([Float]) -> Void)?
        var micOn = false, gateOn = false, isOpen = false, isFed = false, noMicrophone = false, isGone = false
        func open(isFed: Bool) async throws -> String {
            if !isFed, noMicrophone { throw LiveProblem(.microphone) }
            (isOpen, self.isFed) = (true, isFed)
            return "offer"
        }
        func answer(_ sdp: String) { connected?() }
        func mic(_ on: Bool) { micOn = on }
        func gate(_ on: Bool) { gateOn = on }
        func feed(_ sound: [Float]) {}
        func shut() { (isOpen, micOn, gateOn) = (false, false, false) }
        func stop() { isGone = true }
        /// It was heard, and it is quiet again.
        func breathes() { speaks?(true); speaks?(false) }
    }

    private struct NoFolder: Error {}

    private let done = "خلصت. لقيت اتنين مكررين، والشيت على سطح المكتب."
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chef-live-tests-" + UUID().uuidString)
    private let codex = FakeCodex()
    private let sound = FakeSound()
    private var isChosen = true, voiceName = "", minutes = 15
    private var unsaid: [String] = [], asked: [String] = [], broke: [LiveTrouble] = []
    private var now = 1_000_000
    private var isWorking = false
    private var connect: (() async throws -> any LiveCodex)?

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private var use: LiveUse { LiveUse(folder: folder) }

    private func make() -> LiveVoice {
        let live = LiveVoice(settings: LiveSettings(isChosen: { self.isChosen }, voiceName: { self.voiceName }, minutes: { self.minutes }), use: use,
                             connect: { if let connect = self.connect { try await connect() } else { self.codex } }, makeSound: { self.sound }, clock: { self.now })
        live.unsaid = { self.unsaid.append($0) }
        live.asked = { self.asked.append($0) }
        live.broke = { kind, _ in self.broke.append(kind) }
        live.isWorking = { self.isWorking }
        return live
    }

    /// Everything that can go on has gone on: nothing here waits for anything real.
    private func settle() async { for _ in 0..<60 { await Task.yield() } }

    private func openAgain(_ live: LiveVoice) async { live.open(); await settle() }

    private func opened(listens: Bool = true) async -> LiveVoice {
        let live = make()
        live.listen(listens)
        await openAgain(live)
        return live
    }

    private func after(_ ms: Int, _ live: LiveVoice) async {
        for _ in 0..<((ms + 249) / 250) { now += 250; live.tick() }
        await settle()
    }

    private func say(_ text: String, _ live: LiveVoice) async {
        XCTAssertTrue(live.say(text))
        await settle()
    }

    // MARK: Opening and closing

    func testItStaysShutUnlessItIsChosen() async {
        isChosen = false
        let live = await opened()
        XCTAssertEqual(live.state, .off)
        XCTAssertTrue(codex.asks.isEmpty)
        XCTAssertFalse(live.say("أهلا"))
    }

    func testItOpensWithoutAnyToolsAndTheMicrophoneOnlyWhenHeListens() async throws {
        let live = await opened(listens: false)
        XCTAssertEqual(live.state, .on)
        XCTAssertFalse(live.hears || sound.micOn)
        XCTAssertEqual(codex.all("thread/start").count, 1)
        let start = try XCTUnwrap(codex.all("thread/start").first)
        XCTAssertEqual([start["sandbox"] as? String, start["approvalPolicy"] as? String], ["read-only", "never"])
        XCTAssertEqual(start["ephemeral"] as? Bool, true)
        XCTAssertEqual((start["dynamicTools"] as? [Any])?.count, 0)
        let config = try XCTUnwrap(start["config"] as? [String: Any])
        XCTAssertEqual(config["mcp_servers"] as? [String: [String: Bool]], ["files": ["enabled": false]])
        XCTAssertTrue(try XCTUnwrap(config["features"] as? [String: Bool]).values.allSatisfy { !$0 })
        live.listen(true)
        XCTAssertTrue(live.hears && sound.micOn)
        live.listen(false)
        XCTAssertFalse(live.hears || sound.micOn)
    }

    /// Codex takes exactly these: another field, or one less, is another interface.
    func testTheCallsAreTheSameAsOnWindows() async throws {
        _ = await opened()
        func same(_ method: String, _ json: String, line: UInt = #line) throws {
            var fields = try XCTUnwrap(codex.all(method).first, line: line)
            if method == "thread/start" { XCTAssertTrue((fields.removeValue(forKey: "cwd") as? String ?? "").contains("chef-live-"), line: line) }
            let wanted = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary, line: line)
            let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: fields)) as? NSDictionary, line: line)
            XCTAssertEqual(sent, wanted, line: line)
        }
        try same("config/read", #"{"includeLayers":false}"#)
        try same("thread/start", """
            {"ephemeral":true,"sandbox":"read-only","approvalPolicy":"never","dynamicTools":[],"baseInstructions":"Reply with one word: ok.","serviceTier":"default",
             "config":{"notify":[],"skills":{"include_instructions":false},"web_search":"disabled","mcp_servers":{"files":{"enabled":false}},"model_reasoning_effort":"low","include_environment_context":false,
              "features":{"shell_tool":false,"unified_exec":false,"apps":false,"plugins":false,"hooks":false,"multi_agent":false,"multi_agent_v2":false,"js_repl":false,"browser_use":false,"computer_use":false,
               "image_generation":false,"memories":false,"code_mode":false,"in_app_browser":false,"goals":false,"tool_search":false,"web_search":false}}}
            """)
        let role = String(decoding: try JSONEncoder().encode(LiveVoice.role), as: UTF8.self), rule = String(decoding: try JSONEncoder().encode(LiveVoice.rule), as: UTF8.self)
        try same("thread/realtime/start", """
            {"threadId":"t1","outputModality":"audio","version":"v3","transport":{"type":"webrtc","sdp":"offer"},"includeStartupContext":false,"delegationAckFiller":false,"clientManagedHandoffs":true,
             "prompt":\(role),"initialItems":[{"role":"developer","text":\(rule)}]}
            """)
        XCTAssertEqual(LiveVoice.role.split(separator: "\n").count, 3)
    }

    func testWorkThatCodexBeginsByItselfIsStopped() async {
        let live = await opened()
        codex.says("turn/started", ["turn": ["id": "x7"]])
        codex.says("turn/started", ["turn": ["id": "x8"]])
        await settle()
        XCTAssertEqual(codex.all("turn/interrupt").map { $0["turnId"] as? String }, ["x7", "x8"])
        XCTAssertEqual(codex.all("turn/interrupt").first?["threadId"] as? String, "t1")
        XCTAssertTrue(live.isOn)
    }

    func testItClosesAfterASilenceAndLaterWhileHeWorks() async {
        let live = await opened()
        await after(40000, live)
        XCTAssertTrue(live.isOn) // he listens: the ears here say when that ends
        live.listen(false)
        await after(LiveVoice.silence - 1000, live)
        XCTAssertTrue(live.isOn)
        await after(2000, live)
        XCTAssertEqual(live.state, .off)
        XCTAssertFalse(sound.isOpen)
        XCTAssertEqual(codex.all("thread/realtime/stop").count, 1)
        XCTAssertTrue(broke.isEmpty)

        isWorking = true
        await openAgain(live)
        live.listen(true)
        live.listen(false)
        await after(LiveVoice.silence + 5000, live)
        XCTAssertTrue(live.isOn)
        await after(LiveVoice.whileWorking, live)
        XCTAssertFalse(live.isOn)
    }

    func testTodaysTimeIsCountedKeptAndTheEnd() async {
        minutes = 5
        let live = await opened()
        for _ in 0..<8 { await after(30000, live); codex.handsOver("كمان حاجة") }
        XCTAssertEqual(asked.count, 8)
        XCTAssertTrue((230...241).contains(live.use.seconds))
        XCTAssertTrue((230...241).contains(use.seconds))
        await say(done, live)
        codex.speaksAll(done)
        await after(61000, live)
        XCTAssertEqual(live.state, .off)
        XCTAssertEqual(broke, [.dayLimit])
        await openAgain(live)
        XCTAssertEqual(live.state, .off)
        minutes = 15
        live.tryAgain()
        await openAgain(live)
        XCTAssertTrue(live.isOn)
    }

    // MARK: Trouble

    func testWithoutCodexItSaysWhyOnceAndTheTextIsSaidHere() async {
        for kind in [LiveTrouble.noCodex, .oldCodex, .notSignedIn] {
            (broke, unsaid) = ([], [])
            connect = { await Task.yield(); throw LiveProblem(kind) }
            let live = make()
            live.open()
            XCTAssertTrue(live.say(done))
            await settle()
            XCTAssertEqual(live.state, .off)
            XCTAssertEqual(broke, [kind])
            XCTAssertEqual(unsaid, [done])
            await openAgain(live)
            XCTAssertEqual(broke, [kind])
            XCTAssertFalse(live.say("كمان"))
        }
    }

    func testThePlansLimitIsToldBeforeTheLineOpens() async {
        codex.answers["account/rateLimits/read"] = { _ in ["ordinaryUsageAllowed": false] }
        let live = await opened()
        XCTAssertEqual(live.state, .off)
        XCTAssertEqual(broke, [.planLimit])
        XCTAssertTrue(codex.all("thread/realtime/start").isEmpty)
    }

    func testWhenTheLineBreaksInTheMiddleTheRestIsSaidHere() async {
        let live = await opened()
        await say(done, live)
        await say("تحب أفتحه؟", live)
        codex.speaks("خلصت. لقيت اتنين مكررين، ")
        XCTAssertTrue(sound.gateOn)
        sound.lost?("failed")
        XCTAssertEqual(live.state, .off)
        XCTAssertEqual(broke, [.network])
        XCTAssertFalse(sound.gateOn)
        XCTAssertEqual(unsaid, ["والشيت على سطح المكتب. تحب أفتحه؟"])
    }

    func testAnInterfaceThatChangedAndACodexThatEndsAreSurvived() async {
        codex.answers["thread/realtime/start"] = { _ in throw LiveProblem(.changed, "unknown field") }
        let live = await opened()
        XCTAssertEqual(live.state, .off)
        XCTAssertEqual(broke, [.changed])
        codex.answers = [:]
        live.tryAgain()
        await openAgain(live)
        XCTAssertTrue(live.isOn)
        codex.ended?()
        XCTAssertEqual(live.state, .off)
        XCTAssertEqual(broke, [.changed, .changed])
    }

    func testAnotherKindOfAnswerIsNotGuessedAt() async {
        let live = await opened()
        await say(done, live)
        codex.says("thread/realtime/transcript/delta", ["role": "assistant", "delta": ["text": "خلصت."]])
        XCTAssertEqual(live.state, .off)
        XCTAssertEqual(broke, [.changed])
        XCTAssertEqual(unsaid, [done])
    }

    func testWithoutItsOwnMicrophoneItTakesTheSoundOfTheEarsHere() async {
        sound.noMicrophone = true
        let live = await opened()
        XCTAssertEqual(live.state, .on)
        XCTAssertTrue(sound.isFed && live.hearsHim)
        XCTAssertTrue(broke.isEmpty)
    }

    func testErrorsAreUnderstood() {
        let cases: [(String, LiveTrouble)] = [
            ("unexpected status 401 Unauthorized", .notSignedIn), ("You've hit your usage limit", .planLimit), ("stream disconnected before completion", .network),
            ("Invalid request: unknown field `transport`", .changed), ("something new", .changed),
        ]
        for (error, kind) in cases { XCTAssertEqual(LiveTrouble.meaning(error), kind, error) }
    }

    // MARK: Speaking

    func testOnlyWhatChefGaveItIsLetIntoTheRoom() async {
        let live = await opened()
        codex.speaksAll("تمام، وقفت دلوقتي.")
        XCTAssertFalse(sound.gateOn)
        await say(done, live)
        XCTAssertEqual(codex.read, ["Read aloud: " + done])
        codex.speaks(done)
        XCTAssertTrue(sound.gateOn && live.isSpeaking)
        XCTAssertEqual(live.words, done)
        codex.isDone()
        sound.breathes()
        XCTAssertFalse(sound.gateOn || live.isBusy)
        XCTAssertTrue(unsaid.isEmpty)
    }

    func testSomethingElseIsNeverHeardAndChefSaysHisOwn() async {
        for wrong in ["مش لاقي فولدر فواتير أكتوبر هنا. ممكن تبعتهولي؟", "تمام، مسحت الملفات كلها زي ما طلبت مني."] {
            unsaid = []
            let live = await opened()
            await say(done, live)
            for _ in 0..<2 { codex.speaksAll(wrong); await settle(); XCTAssertFalse(sound.gateOn) }
            // The same voice gets a new line first.
            XCTAssertTrue(unsaid.isEmpty && live.isOn)
            for _ in 0..<2 { codex.speaksAll(wrong); await settle(); XCTAssertFalse(sound.gateOn) }
            XCTAssertEqual(unsaid, [done])
        }
    }

    /// As it happened: the voice came to an address, spelled it, and the rest was said by the voice of the Mac.
    func testAddressesAreNotReadAloud() {
        for (text, said) in [
            ("أرشّح الواحة على Airbnb https://ar.airbnb.com/rooms/1753 لأنه أرخص، مقابل تاج على أجودا https://www.agoda.com/ar-ae/h9/mecca-sa.html.", "أرشّح الواحة على Airbnb لأنه أرخص، مقابل تاج على أجودا."),
            ("## النتيجة\n- **الأول:** [دار هالة](https://a.b/c_(1)) (https://a.b/c)، بـ2,006 ريال", "النتيجة\nالأول: دار هالة، بـ2,006 ريال"),
            ("Saved as report_final.xlsx, 8.1/10, 2**10 = 1024.", "Saved as report_final.xlsx, 8.1/10, 2**10 = 1024."),
            ("تحب أفتح www.bank.com؟", "تحب أفتح اللينك؟"),
            ("افتح https://example.com وسجل الدخول", "افتح اللينك وسجل الدخول"),
            ("https://example.com/a", "اللينك"),
            ("نزّله من https://www.agoda.com/x دلوقتي", "نزّله من اللينك دلوقتي"), ("Delete https://a.b/c?", "Delete اللينك?"), ("(https://a.b/c)", "اللينك"),
            ("| المكان | السعر |\n|---|---|\n| الواحة | 963 |", "المكان، السعر\nالواحة، 963"),
            ("الرابط: https://a.b/c", "الرابط:"),
        ] {
            XCTAssertEqual(LiveWords.aloud(text, arabic: true), said)
        }
    }

    /// As it happened: the voice left out who says it, and the whole answer went to the voice of the Mac.
    func testWhoSaysItMayBeLeftOut() async {
        for (said, heard) in [("لأربعة في مكة أرشّح استوديو الواحة، وتقييمه 5 من 5.", true), ("بازل: لأربعة في مكة أرشّح استوديو الواحة، وتقييمه 5 من 5.", true), ("تمام، مسحت الملفات كلها زي ما طلبت مني.", false)] {
            let live = await opened(), read = codex.read.count
            await say("Basil: لأربعة في مكة أرشّح استوديو الواحة، وتقييمه 5/5.", live)
            codex.speaks(said)
            XCTAssertEqual(sound.gateOn, heard)
            if heard {
                sound.breathes()
                await after(1500, live)
                XCTAssertFalse(live.isBusy)
                XCTAssertEqual(codex.read.count, read + 1)
            }
            XCTAssertTrue(unsaid.isEmpty)
        }
    }

    func testOnlyANameMayBeLeftOut() async {
        let live = await opened()
        await say("Not sent: the invoice for December is on the desktop.", live)
        codex.speaks("The invoice for December is on the desktop. ")
        XCTAssertFalse(sound.gateOn)
    }

    func testAWordOfItsOwnBeforeTheTextDoesNoHarm() async {
        let live = await opened()
        await say(done, live)
        codex.speaksAll("ماشي يا فندم.")
        codex.speaks(done)
        XCTAssertTrue(sound.gateOn)
        XCTAssertTrue(unsaid.isEmpty)
    }

    func testAClaimInTheMiddleIsCutOff() async {
        let live = await opened()
        await say("هراجع الفواتير كلها الأول، وبعدها أقول لك النتيجة.", live)
        codex.speaks("هراجع الفواتير كلها الأول، ")
        XCTAssertTrue(sound.gateOn)
        codex.speaks("ومسحت المكرر خلاص. ")
        XCTAssertFalse(sound.gateOn)
        XCTAssertTrue(unsaid.isEmpty)
        XCTAssertEqual(codex.read.count, 1)
        // The same voice goes on once it has come to its end, and another one only when it is wrong again.
        codex.isDone()
        await settle()
        XCTAssertEqual(codex.read.last, "Read aloud: وبعدها أقول لك النتيجة.")
        codex.speaks("وبعدها أقول ")
        XCTAssertTrue(sound.gateOn)
        codex.speaks("ومسحت المكرر خلاص. ")
        XCTAssertFalse(sound.gateOn)
        await settle()
        XCTAssertEqual(codex.read.count, 3) // on a new line
        codex.speaksAll(String(codex.read.last?.dropFirst("Read aloud: ".count) ?? ""))
        XCTAssertTrue(sound.gateOn)
        XCTAssertTrue(unsaid.isEmpty)
    }

    func testQuietIsQuietAtOnceAndForGood() async {
        let live = await opened()
        await say(done, live)
        await say("تحب أفتحه؟", live)
        codex.speaks("خلصت. لقيت ")
        live.quiet()
        XCTAssertFalse(sound.gateOn || live.isBusy)
        codex.speaksAll("اتنين مكررين، والشيت على سطح المكتب.")
        XCTAssertFalse(sound.gateOn)
        XCTAssertTrue(unsaid.isEmpty)
        // What comes next is heard again.
        await say("حاضر، مستنيك.", live)
        codex.speaks("حاضر، مستنيك.")
        XCTAssertTrue(sound.gateOn)
    }

    func testWhatIsNeverSaidIsSaidHere() async {
        let live = await opened()
        await say(done, live)
        await after(8000, live)
        XCTAssertTrue(unsaid.isEmpty)
        XCTAssertEqual(codex.read.count, 2)
        await after(8000, live)
        XCTAssertEqual(unsaid, [done])
        XCTAssertTrue(live.isOn)
    }

    func testHeDoesNotTalkOverAnybody() async {
        let live = await opened()
        var isSomebody = true
        live.mustWait = { isSomebody }
        await say(done, live)
        XCTAssertTrue(codex.read.isEmpty)
        isSomebody = false
        await after(250, live)
        XCTAssertEqual(codex.read.count, 1)
    }

    func testWhileItStillReadsToItselfTheAnswerIsSaidOnANewLine() async {
        let live = await opened()
        await say(done, live)
        codex.speaks("خلصت. لقيت ")
        sound.speaks?(true) // measured before the gate: also what nobody hears
        live.quiet()
        await say("حاضر، مستنيك.", live)
        for more in ["اتنين ", "مكررين، ", "والشيت ", "على ", "سطح ", "المكتب، ", "وكمان ", "حاجة ", "تانية "] where codex.read.count == 1 { codex.speaks(more); await after(800, live) }
        XCTAssertTrue(unsaid.isEmpty)
        XCTAssertEqual(codex.read.count, 2)
        XCTAssertEqual(codex.read.last, "Read aloud: حاضر، مستنيك.")
        codex.speaksAll("حاضر، مستنيك.")
        XCTAssertTrue(sound.gateOn)
        // Once it is quiet, it reads the next thing.
        codex.speaks("سطح المكتب.")
        sound.speaks?(false)
        await after(1750, live)
        await say("خلاص، كملت.", live)
        XCTAssertEqual(codex.read.count, 3)
        codex.speaks("خلاص، كملت.")
        XCTAssertTrue(sound.gateOn)
    }

    /// As it really is: Codex says that a sentence is over only when somebody else speaks.
    func testPartsAreReadOneAfterTheOtherWithoutAnyWordFromCodex() async {
        let live = await opened()
        for text in ["الميعاد 10:30 الصبح يوم 15/1/2027.", "المبلغ 1,250.75 جنيه، والخصم 15%.", "رقمه 01012345678."] { await say(text, live) }
        codex.speaks("الميعاد عشرة ونص الصبح يوم خمستاشر")
        sound.breathes() // before the month
        await settle()
        XCTAssertEqual(codex.read.count, 1)
        codex.speaks(" يناير ألفين سبعة وعشرين.")
        sound.breathes()
        await settle()
        XCTAssertEqual(codex.read.count, 2)
        codex.speaks(" المبلغ ألف ومتين وخمسين جنيه وخمسة وسبعين قرش، والخصم خمستاشر في المية.")
        XCTAssertTrue(sound.gateOn)
        await after(1500, live) // the end of the sound was missed
        XCTAssertEqual(codex.read.count, 3)
        codex.speaks(" رقمه صفر واحد صفر واحد اتنين تلاتة أربعة خمسة ستة سبعة تمانية.")
        XCTAssertTrue(sound.gateOn)
        await after(1500, live)
        XCTAssertFalse(live.isBusy)
        XCTAssertTrue(unsaid.isEmpty)
    }

    func testTheNextPartFollowsAsSoonAsItIsQuiet() async {
        let live = await opened()
        await say(done, live)
        await say("تحب أفتحه؟", live)
        codex.speaks(done)
        sound.breathes()
        await settle()
        XCTAssertEqual(codex.read.count, 2)
        codex.isDone()
        codex.speaks("تحب أفتحه؟")
        XCTAssertTrue(sound.gateOn)
        XCTAssertTrue(unsaid.isEmpty)
    }

    func testASentenceThatWasCutShortGoesOnOnceMore() async {
        let live = await opened()
        await say(done, live)
        codex.speaksAll("خلصت. لقيت اتنين")
        await after(1500, live)
        XCTAssertEqual(codex.read.count, 2)
        XCTAssertEqual(codex.read.last, "Read aloud: مكررين، والشيت على سطح المكتب.")
    }

    // MARK: The voice of the account

    func testTheEgyptianVoiceIsLentForACallAndGivenBack() async throws {
        voiceName = "noor"
        var kept: [String?] = []
        codex.answers["account/voiceSettings/write"] = { [codex] in
            codex.voice = $0["voice"] as! String
            kept.append(self.use.voiceBefore)
            return [:]
        }
        _ = await opened()
        XCTAssertEqual(codex.all("account/voiceSettings/write").map { $0["voice"] as? String }, ["noor", "orbit"])
        XCTAssertEqual(kept.first, "orbit\nnoor", "it is on the disk before it is lent")
        let methods = codex.asks.map(\.method)
        XCTAssertLessThan(try XCTUnwrap(methods.firstIndex(of: "account/voiceSettings/write")), try XCTUnwrap(methods.firstIndex(of: "thread/realtime/start")))
        XCTAssertNil(use.voiceBefore)
    }

    func testAVoiceThatWasNeverGivenBackIsGivenBackNextTime() async {
        use.voiceBefore = "orbit\nnoor"
        codex.voice = "noor"
        _ = await opened()
        XCTAssertEqual(codex.voice, "orbit")
        XCTAssertNil(use.voiceBefore)
    }

    func testTheVoiceIsGivenBackWhenTheCallFails() async {
        voiceName = "noor"
        codex.answers["thread/realtime/start"] = { _ in throw LiveProblem(.network) }
        _ = await opened()
        XCTAssertEqual(codex.voice, "orbit")
        XCTAssertEqual(codex.all("account/voiceSettings/write").count, 2)
    }

    func testQuittingInTheMiddleGivesTheVoiceBack() async {
        voiceName = "noor"
        codex.answers["thread/realtime/start"] = { _ in [:] } // no answer yet
        let live = await opened()
        XCTAssertEqual(live.state, .opening)
        XCTAssertEqual(codex.voice, "noor")
        await live.shutdown()
        XCTAssertEqual(codex.voice, "orbit")
        XCTAssertTrue(codex.isStopped && sound.isGone)
        await settle()
        XCTAssertNil(use.voiceBefore)
        XCTAssertEqual(codex.voice, "orbit")
        live.open()
        XCTAssertEqual(live.state, .off)
    }

    func testAVoiceThatWasLentIsGivenBackWithoutACall() async {
        use.voiceBefore = "orbit\nnoor"
        (codex.voice, isChosen) = ("noor", false)
        make().repair()
        await settle()
        XCTAssertEqual(codex.voice, "orbit")
        XCTAssertTrue(codex.isStopped)
        XCTAssertNil(use.voiceBefore)
    }

    func testARepairAndACallAtTheSameTimeLeaveTheVoiceAsItWas() async {
        use.voiceBefore = "orbit\nnoor"
        (codex.voice, voiceName) = ("noor", "noor")
        let live = make()
        live.repair()
        await openAgain(live)
        XCTAssertEqual(live.state, .on)
        XCTAssertEqual(codex.voice, "orbit")
        XCTAssertNil(use.voiceBefore)
    }

    // MARK: What the review found

    func testAMicrophoneThatNobodyTalksIntoDoesNotKeepTheLine() async {
        let live = await opened()
        await after(LiveVoice.listening + LiveVoice.silence + 1000, live)
        XCTAssertEqual(live.state, .off)
        XCTAssertFalse(sound.micOn)
    }

    func testWhateverGoesWrongWhileItOpensHeDoesNotWaitForIt() async {
        connect = { await Task.yield(); throw NoFolder() }
        let live = make()
        live.open()
        XCTAssertTrue(live.say(done))
        await settle()
        XCTAssertEqual(live.state, .off)
        XCTAssertFalse(live.isBusy)
        XCTAssertEqual(unsaid, [done])
        // Or it never comes to an end.
        connect = { try await Task.sleep(for: .seconds(3600)); throw NoFolder() }
        live.tryAgain()
        live.open()
        XCTAssertTrue(live.say(done))
        await after(LiveVoice.opensFor + 1000, live)
        XCTAssertEqual(live.state, .off)
        XCTAssertEqual(unsaid.count, 2)
    }

    func testALineThatIsShutWhileItOpensStaysShut() async {
        codex.answers["thread/realtime/start"] = { _ in [:] }
        let live = await opened()
        live.close()
        codex.says("thread/realtime/sdp", ["sdp": "answer"])
        await settle()
        XCTAssertEqual(live.state, .off)
        XCTAssertFalse(sound.isOpen)
        XCTAssertTrue(broke.isEmpty)
        XCTAssertEqual(codex.all("thread/realtime/stop").count, 1)
    }

    func testSoundThatStillComesAfterTheLineIsShutReachesNobody() async {
        var pieces = 0
        let live = await opened()
        live.heard = { _ in pieces += 1 }
        sound.heard?([1])
        live.close()
        sound.heard?([1])
        XCTAssertEqual(pieces, 1)
    }

    func testTheWebEngineIsLetGoAlsoWithoutCodex() async {
        connect = { await Task.yield(); throw LiveProblem(.noCodex) }
        let live = await opened()
        XCTAssertFalse(sound.isGone)
        await after(LiveVoice.kept + 1000, live)
        XCTAssertTrue(sound.isGone)
    }

    func testWhatItAddsAfterTheSentenceIsCutOff() async {
        let live = await opened()
        await say(done, live)
        codex.speaksAll(done)
        XCTAssertTrue(sound.gateOn)
        codex.speaks("تمام مسحت كل الملفات")
        XCTAssertFalse(sound.gateOn || live.isBusy)
        XCTAssertTrue(unsaid.isEmpty)
    }

    func testANoThatWasLeftOutIsPutRightAndNeverTwoVoicesAtOnce() async {
        let live = await opened()
        await say("I could not find the file on the desktop.", live)
        await say("Shall I look in Downloads?", live)
        codex.speaksAll("I could find the file on the desktop.")
        await settle()
        XCTAssertFalse(sound.gateOn)
        XCTAssertTrue(unsaid.isEmpty)
        XCTAssertEqual(codex.read, Array(repeating: "Read aloud: I could not find the file on the desktop.", count: 2))
        codex.speaksAll("I could find the file on the desktop.")
        await settle()
        XCTAssertFalse(sound.gateOn)
        XCTAssertTrue(unsaid.isEmpty)
        XCTAssertEqual(codex.read.last, "Read aloud: I could not find the file on the desktop. Shall I look in Downloads?")
        for _ in 0..<2 { codex.speaksAll("I could find the file on the desktop. Shall I look in Downloads?"); await settle() }
        XCTAssertEqual(unsaid, ["I could not find the file on the desktop. Shall I look in Downloads?"])
    }

    /// As it happened: the sentence was right to the last word, and the voice of this computer said it again and two more after it.
    func testAHalfHourInWordsIsNoMistakeAndTheNextOnesStayInTheSameVoice() async {
        let live = await opened()
        let texts = ["النوتباد مفتوح قدامك، وكتبت فيه: اجتماع بكرة الساعة عشرة ونص.", "لسه ما خلصتش، فاضل خطوتين: التنسيق والحفظ.", "الميعاد تلاتة إلا ربع، والكل موافق إلا محمد."]
        for text in texts { await say(text, live) }
        for text in texts {
            XCTAssertEqual(codex.read.last, "Read aloud: " + text)
            codex.speaks(text)
            XCTAssertTrue(sound.gateOn)
            sound.breathes()
            await after(1500, live)
        }
        XCTAssertFalse(live.isBusy)
        XCTAssertTrue(unsaid.isEmpty)
        XCTAssertEqual(codex.read.count, 3)
    }

    /// The sound comes after its words: what was wrong has to be over before the same voice says it again.
    func testWhatWasWrongIsOverBeforeItIsSaidAgain() async {
        let live = await opened()
        await say("I could not find the file on the desktop.", live)
        codex.speaks("I could find the file on ")
        sound.speaks?(true)
        codex.speaksAll("the desktop.")
        await after(1000, live)
        XCTAssertEqual(codex.read.count, 1)
        sound.speaks?(false)
        await after(250, live)
        XCTAssertEqual(codex.read.count, 2)
        XCTAssertTrue(unsaid.isEmpty)
    }

    /// As it happened: the "done" of the sentence before came when this one had begun already.
    func testALateDoneCutsNothing() async {
        let live = await opened()
        await say("آسف، ماسمعتش آخر كلمة. ممكن تعيدها؟", live)
        codex.speaksAll("آسف، ماسمعتش آخر")
        await after(250, live)
        codex.speaks(" كلمة. ممكن تعيدها؟")
        XCTAssertTrue(sound.gateOn)
        sound.breathes()
        await after(1500, live)
        XCTAssertFalse(live.isBusy)
        XCTAssertTrue(unsaid.isEmpty)
        XCTAssertEqual(codex.read.count, 1)
    }

    func testAFalseLastWordIsCutAtOnce() async {
        let live = await opened()
        await say("الملف اتحفظ على المكتب، وتحب أفتحه؟", live)
        codex.speaksAll("الملف اتمسح")
        XCTAssertFalse(sound.gateOn)
    }

    func testASentenceThatItNeverSaidTakesNoOtherWithIt() async {
        let live = await opened()
        await say(done, live)
        await after(7500, live)
        await after(7500, live)
        XCTAssertEqual(unsaid, [done])
        await say("تمام يا باشا.", live)
        codex.speaks("تمام يا باشا.")
        XCTAssertTrue(sound.gateOn)
        XCTAssertEqual(unsaid.count, 1)
    }

    func testAVoiceThatStopsInTheMiddleIsAskedForTheRestAtOnce() async {
        let live = await opened()
        await say(done, live)
        codex.speaks("خلصت. لقيت اتنين مكررين، ")
        await after(6500, live)
        XCTAssertEqual(codex.read.last, "Read aloud: والشيت على سطح المكتب.")
        XCTAssertTrue(unsaid.isEmpty)
    }

    func testTheDiaryIsShort() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<205 { use.note("open \(i)") }
        let lines = try String(contentsOf: folder.appendingPathComponent("live-log.txt"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 200)
        XCTAssertTrue(lines.last?.hasSuffix("open 204") == true)
    }

    func testSleepIsNotUse() async {
        let live = await opened()
        now += 8 * 3600 * 1000
        live.tick()
        XCTAssertTrue((0...16).contains(live.use.seconds))
        XCTAssertTrue(broke.isEmpty)
    }

    // MARK: The real link, with a pretend program behind it

    private final class Pretend: CodexPipe {
        var asked: [String] = [], refused = 0
        var onLine: ((String) -> Void)?, onEnd: (() -> Void)?
        var isStopped = false, account = "chatgpt"
        var errors: [String: String] = [:]

        func write(_ line: String) {
            let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
            guard let method = message["method"] as? String else { refused += 1; return }
            asked.append(method)
            guard let id = message["id"] else { return }
            if let error = errors[method] { return say(["id": id, "error": ["code": -32000, "message": error]]) }
            say(["id": id, "result": method == "account/read" ? ["account": ["type": account]] : ["ok": true]])
        }
        func stop() { isStopped = true }
        func say(_ message: [String: Any]) {
            let line = String(decoding: try! JSONSerialization.data(withJSONObject: message), as: UTF8.self)
            Task { @MainActor in self.onLine?(line) }
        }
    }

    private func link(_ pipe: Pretend) async throws -> CodexLink {
        try await CodexLink.open(path: { "codex" }) { _, onLine, onEnd in
            (pipe.onLine, pipe.onEnd) = ({ onLine($0) }, { onEnd() })
            return pipe
        }
    }

    private func trouble(_ work: () async throws -> Void) async -> LiveTrouble? {
        do { try await work(); return nil } catch { return (error as? LiveProblem)?.kind }
    }

    func testTheRealLinkAsksHearsAndEnds() async throws {
        let pipe = Pretend()
        let codex = try await link(pipe)
        XCTAssertEqual(pipe.asked, ["initialize", "initialized", "account/read"])
        var heard: [String] = [], ends = 0
        codex.heard = { method, params in heard.append(method + " " + (params["threadId"] as? String ?? "")) }
        codex.ended = { ends += 1 }
        let answer = try await codex.ask("thread/start", [:])
        XCTAssertEqual(answer["ok"] as? Bool, true)
        pipe.say(["method": "turn/started", "params": ["threadId": "t1"]])
        pipe.say(["id": 9, "method": "item/tool/call", "params": [:]])
        await settle()
        XCTAssertEqual(heard, ["turn/started t1"])
        XCTAssertEqual(pipe.refused, 1)
        pipe.errors["thread/realtime/start"] = "Invalid request: unknown field `transport`, sign in"
        pipe.errors["turn/start"] = "You've hit your usage limit"
        let first = await trouble { _ = try await codex.ask("thread/realtime/start", [:]) }
        let second = await trouble { _ = try await codex.ask("turn/start", [:]) }
        XCTAssertEqual([first, second], [.changed, .planLimit])
        pipe.onEnd?()
        XCTAssertEqual(ends, 1)
        let gone = await trouble { _ = try await codex.ask("thread/start", [:]) }
        XCTAssertEqual(gone, .changed)
    }

    func testTheRealLinkNeedsASignInWithChatGPT() async {
        let pipe = Pretend()
        pipe.account = "apiKey"
        let kind = await trouble { _ = try await self.link(pipe) }
        XCTAssertEqual(kind, .notSignedIn)
        XCTAssertTrue(pipe.isStopped)
        let none = await trouble { _ = try await CodexLink.open(path: { "codex" }) { _, _, _ in throw CodexError.failed("it didn't start") } }
        XCTAssertEqual(none, .noCodex)
    }

    func testTheVersionIsRead() {
        XCTAssertEqual(CodexVersion(in: "codex-cli 0.180.0")?.description, "0.180.0")
        XCTAssertEqual(CodexVersion(in: "codex-cli 0.166.0-alpha.5.1")?.description, "0.166.0")
        XCTAssertNil(CodexVersion(in: "nothing"))
    }

    func testTheNewestCodexThatStartsIsTaken() async throws {
        let versions = ["a": CodexVersion(0, 99, 9), "b": CodexVersion(0, 180, 0), "c": CodexVersion(0, 166, 0)]
        let best = try await CodexLink.newest(of: { ["broken", "a", "b", "c"] }, version: { versions[$0] })
        XCTAssertEqual(best, "b")
        let old = await trouble { _ = try await CodexLink.newest(of: { ["a"] }, version: { versions[$0] }) }
        let none = await trouble { _ = try await CodexLink.newest(of: { ["broken"] }, version: { versions[$0] }) }
        XCTAssertEqual([old, none], [.oldCodex, .noCodex])
    }
}
