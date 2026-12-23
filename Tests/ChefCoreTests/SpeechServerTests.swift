import XCTest
@testable import ChefCore

/// The user's own voice server, with a pretend one and a pretend loudspeaker.
@MainActor
final class SpeechServerTests: XCTestCase {
    /// Makes sounds when it is told to, and keeps what it was asked.
    private actor Maker {
        private(set) var asked: [String] = []
        var fails = false
        var isSlow = false
        func set(fails: Bool = false, isSlow: Bool = false) { (self.fails, self.isSlow) = (fails, isSlow) }
        func make(_ text: String) async throws -> Data {
            asked.append(text)
            if isSlow { try await Task.sleep(nanoseconds: 5_000_000_000) }
            if fails { throw SpeechServer.Problem("it answered 500") }
            return Data(text.utf8)
        }
    }
    @MainActor private final class Loudspeaker {
        var played: [String] = [], canPlay = true
        private var done: CheckedContinuation<Bool, Never>?
        var isPlaying: Bool { done != nil }
        func play(_ data: Data) async -> Bool {
            played.append(String(decoding: data, as: UTF8.self))
            guard canPlay else { return false }
            return await withCheckedContinuation { done = $0 }
        }
        func end() { done?.resume(returning: true); done = nil }
    }
    private let maker = Maker(), loud = Loudspeaker()
    private var failed: [String] = []

    private func make() -> ServerVoice {
        let maker = maker, loud = loud
        let voice = ServerVoice(server: { SpeechServer(address: "home:8000", model: "m", voice: "v") }, sound: .init(play: { await loud.play($0) }, stop: { loud.end() }), make: { try await maker.make($1) })
        voice.failed = { self.failed.append($0) }
        return voice
    }
    private func until(_ so: () async -> Bool) async { for _ in 0..<300 { if await so() { return }; try? await Task.sleep(nanoseconds: 10_000_000) } }

    func testAnAddressIsMadeWhole() {
        for (typed, whole) in [("", ""), (" 127.0.0.1:8000 ", "http://127.0.0.1:8000/v1"), ("home:8000/", "http://home:8000/v1"), ("https://voice.example.org/v1/", "https://voice.example.org/v1"),
                               ("https://voice.example.org/v1/audio/speech", "https://voice.example.org/v1"), ("https://voice.example.org/tts/api", "https://voice.example.org/tts/api"), ("ftp://home", ""), ("not an address", "")] {
            XCTAssertEqual(SpeechServer.whole(typed), whole, typed)
        }
    }

    func testTheFirstSentenceComesAlone() {
        let pieces = SpeechServer.pieces("خلصت الجدول وبعته على الإيميل. فيه سبع صفوف. وكل صف ليه لون. " + String(repeating: "دي جملة طويلة شوية عشان تملا المكان كله لحد الآخر. ", count: 9))
        XCTAssertEqual(pieces[0], "خلصت الجدول وبعته على الإيميل.")
        XCTAssertTrue(pieces[1].hasPrefix("فيه سبع صفوف. وكل صف ليه لون."))
        XCTAssertTrue(pieces.allSatisfy { $0.count <= 300 })
        XCTAssertEqual(SpeechServer.pieces("تمام. فتحت لك الملف."), ["تمام. فتحت لك الملف."])
    }

    func testListsAreReadInEveryForm() throws {
        func list(_ text: String) throws -> [String] { SpeechServer.list(try JSONSerialization.jsonObject(with: Data(text.utf8)), "voices").map { $0.id + "/" + $0.name } }
        XCTAssertEqual(try list(#"["a",{"id":"b","name":"B"},"a",3]"#), ["a/a", "b/B"])
        XCTAssertEqual(try list(#"{"voices":[{"name":"nova"},{"voice_id":"x","name":"X"}]}"#), ["nova/nova", "x/X"])
        XCTAssertEqual(try list(#"{"error":"no"}"#), [])
    }

    func testTheNextPieceIsMadeWhileHeSpeaks() async {
        let voice = make()
        voice.speak("دي أول جملة في الكلام اللي هيتقال. ودي التانية.")
        XCTAssertTrue(voice.isBusy)
        await until { await self.maker.asked.count == 2 && self.loud.isPlaying }
        XCTAssertEqual(loud.played, ["دي أول جملة في الكلام اللي هيتقال."])
        XCTAssertTrue(voice.saying?.contains("التانية") == true)
        voice.speak("وده بعده.", afterwards: true)
        loud.end()
        await until { self.loud.played.count == 2 && self.loud.isPlaying }
        loud.end()
        await until { self.loud.played.count == 3 && self.loud.isPlaying }
        XCTAssertEqual(loud.played, ["دي أول جملة في الكلام اللي هيتقال.", "ودي التانية.", "وده بعده."])
        loud.end()
        await until { !voice.isBusy }
        XCTAssertFalse(voice.isBusy)
        XCTAssertEqual(failed, [])
    }

    func testWhenItFailsNothingMoreIsSaidAndItIsAskedAgainNextTime() async {
        let voice = make()
        await maker.set(fails: true)
        voice.speak("دي أول جملة في الكلام اللي هيتقال. ودي التانية.")
        voice.speak("وده بعده.", afterwards: true)
        await until { !self.failed.isEmpty }
        XCTAssertEqual(failed, ["it answered 500"])
        XCTAssertFalse(voice.isBusy)
        XCTAssertEqual(loud.played, [])
        await maker.set()
        voice.speak("دلوقتي شغال.")
        await until { self.loud.isPlaying }
        XCTAssertEqual(loud.played, ["دلوقتي شغال."])
        loud.canPlay = false
        voice.speak("ده مش هيتسمع.")
        await until { self.failed.count == 2 }
        XCTAssertEqual(failed.last, "its sound can't be played")
    }

    func testToldToBeQuietHeIsQuietAtOnceAndNothingIsWrong() async {
        let voice = make()
        await maker.set(isSlow: true)
        voice.speak("ده القديم.")
        await until { await self.maker.asked.count == 1 }
        voice.stop()
        XCTAssertFalse(voice.isBusy)
        await maker.set()
        voice.speak("ده الجديد.")
        await until { self.loud.isPlaying }
        voice.stop()
        await until { !self.loud.isPlaying }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(loud.played, ["ده الجديد."])
        XCTAssertEqual(failed, [])
        XCTAssertFalse(voice.isBusy)
    }

    /// CHEF_SPEECH=<address with /v1> tries a real one.
    func testARealOne() async throws {
        guard let address = ProcessInfo.processInfo.environment["CHEF_SPEECH"] else { return }
        let offer = await SpeechServer(address: address).look()
        XCTAssertNil(offer.problem)
        let sound = try await SpeechServer(address: address, model: offer.models.first?.id ?? "", voice: offer.voices.first?.id ?? "").say("خلصت الجدول.")
        XCTAssertEqual(String(decoding: sound.prefix(4), as: UTF8.self), "RIFF")
        print("real server: \(offer.models.map(\.id)) \(offer.voices.count) voices, \(sound.count) bytes")
        #if os(macOS) // elsewhere a closed door takes long to be noticed
        let nobody = await SpeechServer(address: "http://127.0.0.1:9/v1").look()
        XCTAssertNotNil(nobody.problem)
        #endif
    }
}
