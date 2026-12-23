import AppKit
import ChefCore
import SwiftUI
import XCTest
@testable import ChefDriver

/// The way to the speech model's own process, with a stand-in for the model. The model itself: `--transcribe-bench`.
final class EgyptianEarsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("chef-ears-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// Answers with what it was asked for; `each` is what it does with one request ($n samples, $s the sound).
    private func standIn(_ each: String, starts: String = "") throws -> URL {
        let program = folder.appendingPathComponent("stand-in")
        try """
        #!/usr/bin/perl
        use strict; $| = 1; binmode STDIN;
        \(starts)
        print "{\\"ready\\":true}\\n";
        while (my $ask = <STDIN>) {
            my ($n) = $ask =~ /"count":(\\d+)/ or exit 3;
            read(STDIN, my $s, $n * 4) == $n * 4 or exit 4;
            my @s = unpack("f<*", $s);
            \(each)
        }
        """.write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        return program
    }

    func testTheSoundArrivesWholeAndTheWordsComeBack() async throws {
        let ears = EgyptianEars(folder: folder, program: try standIn(#"printf "{\"text\":\" ابدأ $n $s[0] $s[-1] \",\"sure\":0.91}\n";"#))
        var sound = [Float](repeating: 0, count: 200_000)
        (sound[0], sound[199_999]) = (0.5, -0.25)
        let first = await ears.hear(sound), second = await ears.hear([1, 2])
        XCTAssertEqual(first, .init(text: "ابدأ 200000 0.5 -0.25", sure: 0.91))
        XCTAssertEqual(second, .init(text: "ابدأ 2 1 2", sure: 0.91))
        ears.end()
    }

    func testOneThatDiesIsStartedAgain() async throws {
        let ears = EgyptianEars(folder: folder, program: try standIn(#"exit 1 if $n == 13; print "{\"text\":\"كمل\",\"sure\":0.9}\n";"#))
        let before = await ears.hear([0]), died = await ears.hear([Float](repeating: 0, count: 13)), after = await ears.hear([0])
        XCTAssertEqual([before?.text, died?.text, after?.text], ["كمل", nil, "كمل"])
        ears.end()
    }

    func testOneThatHangsIsLeft() async throws {
        let ears = EgyptianEars(folder: folder, program: try standIn("sleep 30;"))
        let started = ContinuousClock.now
        let heard = await ears.hear([0], limit: 0.5)
        XCTAssertNil(heard)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(8))
    }

    func testNoProgramNoWords() async {
        let ears = EgyptianEars(folder: folder, program: folder.appendingPathComponent("nothing"))
        let started = await ears.start(), heard = await ears.hear([0])
        XCTAssertFalse(started)
        XCTAssertNil(heard)
    }

    /// Files of the right size, empty on the disk.
    private func pretendModel() throws {
        for file in EgyptianModel.files {
            let url = folder.appendingPathComponent(file.name)
            XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(file.bytes))
            try handle.close()
        }
    }

    @MainActor
    func testItIsNeverDownloadedUnasked() async throws {
        try XCTSkipUnless(EgyptianEars.isBuiltIn, "built without the runtime")
        let store = VoiceModelStore(folder: folder, program: try standIn("exit 1;"))
        XCTAssertEqual(store.state, .notDownloaded)
        store.prepare()
        let outcome = await store.transcribe([0])
        XCTAssertEqual(outcome, .notReady)
        XCTAssertEqual(store.state, .notDownloaded)
    }

    @MainActor
    func testWordsItIsNotSureOfAreApples() async throws {
        try XCTSkipUnless(EgyptianEars.isBuiltIn, "built without the runtime")
        try pretendModel()
        let store = VoiceModelStore(folder: folder, program: try standIn(#"my $u = $s[0]; print "{\"text\":\"فانوس\",\"sure\":$u}\n";"#))
        XCTAssertEqual(store.state, .notLoaded)
        store.prepare()
        for _ in 0..<100 where !store.isReady { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(store.isReady)
        let clear = await store.transcribe([0.75]), noise = await store.transcribe([0.625]), word = await store.transcribe([0.625], forWord: true), nothing = await store.transcribe([0.25], forWord: true)
        XCTAssertEqual(clear, .text("فانوس"))
        XCTAssertEqual(word, .text("فانوس"), "noise is never exactly the word on the screen")
        for unsure in [noise, nothing] {
            guard case .failed = unsure else { return XCTFail("\(unsure)") }
            XCTAssertEqual(FinalTranscriptDecision.choose(apple: "ابدأ", model: unsure, audioSeconds: 1).source, .apple)
        }
        store.end()
        XCTAssertEqual(store.state, .notLoaded)
    }

    @MainActor
    func testOneThatKeepsFailingIsLeftAlone() async throws {
        try XCTSkipUnless(EgyptianEars.isBuiltIn, "built without the runtime")
        try pretendModel()
        let store = VoiceModelStore(folder: folder, program: try standIn("exit 1;"))
        for _ in 0..<3 {
            store.prepare()
            for _ in 0..<100 where !store.isReady { try await Task.sleep(for: .milliseconds(20)) }
            let outcome = await store.transcribe([0])
            XCTAssertEqual(outcome, .failed("no answer"))
        }
        guard case .failed = store.state else { return XCTFail("\(store.state)") }
        let after = await store.transcribe([0])
        XCTAssertEqual(after, .notReady)
    }

    /// The real download, 2.5 GB: only with CHEF_EARS_DOWNLOAD set.
    @MainActor
    func testTheRealDownload() async throws {
        try XCTSkipUnless(EgyptianEars.isBuiltIn && ProcessInfo.processInfo.environment["CHEF_EARS_DOWNLOAD"] != nil, "not asked for")
        let store = VoiceModelStore(folder: folder, program: try standIn(""))
        store.download()
        var seen: [Double] = []
        while !store.isReady {
            if case .failed(let why) = store.state { return XCTFail(why) }
            if case .downloading(let part) = store.state, part != seen.last { seen.append(part) }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertGreaterThan(seen.count, 5)
        XCTAssertEqual(seen, seen.sorted())
        XCTAssertTrue(EgyptianModel.isComplete(in: folder))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), (EgyptianModel.files.map(\.name) + ["stand-in"]).sorted())
    }
}

final class CardChoiceTests: XCTestCase {
    @MainActor
    func testTheCardGoesWhereItWasChosen() {
        let area = CGRect(x: 100, y: 50, width: 1400, height: 800), size = CGSize(width: 492, height: 300)
        XCTAssertEqual(AnswerPanelController.frame(size, in: area, place: "right"), CGRect(x: 1004, y: 300, width: 492, height: 300))
        XCTAssertEqual(AnswerPanelController.frame(size, in: area, place: "left"), CGRect(x: 104, y: 300, width: 492, height: 300))
        XCTAssertEqual(AnswerPanelController.frame(size, in: area, place: "middle"), CGRect(x: 554, y: 300, width: 492, height: 300))
        XCTAssertEqual(AnswerPanelController.frame(CGSize(width: 492, height: 900), in: area, place: "right").minY, 50, "a card higher than the screen begins on it")
    }

    func testTheOlderSwitchForDrawingsIsKept() throws {
        let name = "chef-drawings-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        XCTAssertEqual(AgentOptions.drawingsStayBefore(store), 0, "they stayed when nobody touched the switch")
        store.set(false, forKey: AgentOptions.Key.keepDrawings)
        XCTAssertEqual(AgentOptions.drawingsStayBefore(store), 10)
        store.set(true, forKey: AgentOptions.Key.keepDrawings)
        XCTAssertEqual(AgentOptions.drawingsStayBefore(store), 0)
    }

    @MainActor
    func testTheCardIsAsSeeThroughAsTheBar() {
        XCTAssertEqual(CalmGlass.cover("none", dark: true), 1)
        XCTAssertLessThan(CalmGlass.cover("more", dark: true), CalmGlass.cover("little", dark: true))
    }
}

/// The card and its settings as they are drawn, without showing a window. With CHEF_PICTURES set to a folder they are kept there.
@MainActor
final class CardPictureTests: XCTestCase {
    private func draw(_ view: some View, _ name: String, dark: Bool = true) throws -> CGSize {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // A window that is never shown: what appears, moves and grows does so in it.
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // The chart grows for a moment, and the card's height follows what is in it.
        RunLoop.main.run(until: Date() + 0.9)
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        if let folder = ProcessInfo.processInfo.environment["CHEF_PICTURES"] {
            let picture = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            try XCTUnwrap(picture.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        return host.frame.size
    }

    func testTheWholeCardGrowsWithItsSize() throws {
        let json = #"{"title":"مصاريف الشهر","parts":[{"kind":"bars","labels":["أكتوبر","نوفمبر","ديسمبر"],"series":[{"name":"المصاريف","values":[120,150,90]}]},{"kind":"cards","cards":[{"label":"الإجمالي","value":"360"},{"label":"الأعلى","value":"150"}]},{"kind":"steps","steps":["راجع الفواتير","ابعت التقرير"],"at":1}],"sources":[{"text":"costs.xlsx"}]}"#
        var known = KnownFacts()
        known.add("costs.xlsx 120 150 90 360 150")
        let panel = try AnswerPanel.read(json, known: known)
        var sizes: [CGSize] = []
        for (name, scale) in [("small", 0.85), ("medium", 1.0), ("large", 1.3)] {
            let model = AnswerPanelModel()
            (model.isArabic, model.scale, model.maxHeight, model.panel) = (true, scale, 1200, panel)
            sizes.append(try draw(AnswerPanelCard(model: model), "card-\(name)"))
        }
        XCTAssertEqual(sizes[0].width - 52, 374, accuracy: 1)
        XCTAssertEqual(sizes[1].width - 52, 440, accuracy: 1)
        XCTAssertEqual(sizes[2].width - 52, 572, accuracy: 1)
        XCTAssertEqual((sizes[2].height - 52) / (sizes[1].height - 52), 1.3, accuracy: 0.05)
    }

    func testTheChoicesFitTheirPage() throws {
        let page = VStack(alignment: .leading, spacing: 24) { SettingsCardSection() }
            .toggleStyle(GlowToggleStyle()).labeledContentStyle(GlowRowStyle()).padding(28).frame(width: 760).background(Color(white: 0.12))
        XCTAssertEqual(try draw(page, "settings-card").width, 760, accuracy: 1)
    }
}
