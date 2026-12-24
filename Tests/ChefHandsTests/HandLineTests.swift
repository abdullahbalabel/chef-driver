import XCTest
import HandCore
@testable import ChefHandsKit

/// What a hand means, asked the way the Windows app asks: one line in, one line out.
///
/// The films are what the app itself saw (MediaPipe Hands, YuNet and Face Mesh) in rendered films and in a few photos that were moved, written
/// down as numbers: no picture, and nobody's camera. A line is `milliseconds|face|pitch,yaw,flags|hand|hand`: a place takes two letters of
/// base 64 for x and two for y, (value + 0.25) * 1600, as in a mirror and in heights of the picture; `~~~~` is a joint that wasn't seen.
final class HandLineTests: XCTestCase {
    private static let films = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Films")
    private static let letters = Dictionary(uniqueKeysWithValues: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8.enumerated().map { ($1, $0) })

    private func numbers(_ text: Substring) -> [Any] {
        let all = Array(text.utf8)
        return stride(from: 0, to: all.count - 1, by: 2).map { i -> Any in
            guard let a = Self.letters[all[i]], let b = Self.letters[all[i + 1]] else { return NSNull() }
            return Double(a << 6 | b) / 1600 - 0.25
        }
    }

    private func ask(_ line: HandLine, _ what: [String: Any]) throws -> [String: Any] {
        let asked = String(decoding: try JSONSerialization.data(withJSONObject: what), as: UTF8.self)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: line.answer(asked)) as? [String: Any])
    }

    /// Everything that happened in a film, in order. What goes on for a while counts once; `moved` isn't told.
    private func play(_ film: String, busy: Bool = false, stops: Bool = false, off: [String] = []) throws -> [String] {
        let line = HandLine()
        _ = try ask(line, ["do": "rules", "off": off, "screen": [1920, 1080]])
        var said: [String] = [], wantsFace = false
        for (n, row) in try String(contentsOf: Self.films.appendingPathComponent(film + ".txt"), encoding: .utf8).split(whereSeparator: \.isNewline).filter({ !$0.hasPrefix("#") }).enumerated() {
            let parts = row.split(separator: "|", omittingEmptySubsequences: false)
            let at: Double = 1 + (Double(parts[0]) ?? 0) / 1000
            var asked: [String: Any] = ["do": "see", "id": n, "at": at, "width": 16.0 / 9, "busy": busy, "stops": stops]
            asked["hands"] = parts.dropFirst(3).map { hand -> [Any] in
                let all = numbers(hand)
                return stride(from: 0, to: all.count - 1, by: 2).map { i -> Any in
                    guard let x = all[i] as? Double, let y = all[i + 1] as? Double else { return NSNull() }
                    return [x, y]
                }
            }
            if !parts[1].isEmpty { asked["face"] = numbers(parts[1]) }
            let head = parts[2].split(separator: ",")
            if stops, head.count == 3, let pitch = Double(head[0]), let yaw = Double(head[1]) {
                asked["turn"] = [pitch / 10, yaw / 10]
                asked["another"] = head[2].hasPrefix("1")
                asked["unsure"] = head[2].hasSuffix("1")
            }
            let told = try ask(line, asked)
            XCTAssertEqual(told["id"] as? Int, n)
            wantsFace = told["wantsFace"] as? Bool ?? wantsFace
            if let nod = told["nod"] as? Bool { said.append(nod ? "nod" : "shake") }
            for event in try XCTUnwrap(told["events"] as? [[Any]]) {
                var name = try XCTUnwrap(event.first as? String)
                if ["flick", "swipe"].contains(name), let way = event.last as? Int { name += way > 0 ? "+" : "-" }
                if name != "moved", !(["scroll", "dragged", "zoom"].contains(name) && said.last == name) { said.append(name) }
            }
        }
        return said
    }

    func testEveryGestureIsUnderstood() throws {
        let films: [(String, [String])] = [
            ("point", ["armed"]),
            ("click", ["armed", "pinched", "click", "pinched", "click"]),
            ("scroll", ["armed", "pinched", "scroll", "scrollEnded"]),
            ("drag", ["armed", "pinched", "grabbed", "dragged", "dropped", "disarmed", "armed"]),
            ("menu", ["armed", "menu"]),
            ("lips", ["hush"]),
            ("ear", ["listen"]),
            ("maximize", ["maximize"]), ("skin0-maximize", ["maximize"]), ("skin2-maximize", ["maximize"]), ("skin3-maximize", ["maximize"]),
            ("minimize", ["stop", "minimize"]),
            ("swipe", ["swipe+"]), ("swipe-rested", ["stop", "swipe+"]), ("more-swipel", ["swipe+"]),
        ]
        for (film, events) in films { XCTAssertEqual(try play(film), events, film) }
    }

    /// Pushes of an open palm, from the wrist and with the arm, near and far, both ways and both hands. The palm that rests may say `stop`: it
    /// counts only while Chef works.
    func testEveryPushIsCounted() throws {
        let down = Array(repeating: "flick-", count: 4), up = Array(repeating: "flick+", count: 4), both = ["flick+", "flick-", "flick+", "flick-"]
        let films: [(String, [String])] = [
            ("push-near-updown", both), ("push-far-updown", both), ("push-mirror-near-updown", both),
            ("push-near-down9", down), ("push-near-down13", down), ("push-far-down9", down), ("push-far-down13", down), ("push-mirror-far-down13", down),
            ("push-near-up9", up), ("push-far-up9", up), ("push-far-up13", up), ("push-near-up17slow", up),
            ("more-armup", ["flick+", "flick+", "flick+"]), ("more-armdown", ["flick-", "flick-", "flick-"]),
            // Seen from the side, at sixty pictures a second.
            ("fast-flick", ["flick+", "flick+"]),
        ]
        for (film, events) in films { XCTAssertEqual(try play(film).filter { $0 != "stop" }, events, film) }
    }

    /// Hands that live their own life do nothing.
    func testNothingElseIsUnderstood() throws {
        for film in ["more-raise", "more-raiseloose", "more-wave", "more-drink", "more-fistmove", "away"] { XCTAssertEqual(try play(film).filter { $0 != "stop" }, [], film) }
        // Pointing around, into the corners and with a hand that lies flat, presses nothing.
        for film in ["photo-corner-right", "photo-startflat-right", "photo-below-left"] { XCTAssertEqual(Set(try play(film)).subtracting(["armed", "disarmed"]), [], film) }
    }

    /// While Chef works only the palm counts; while he asks, a thumb and a nod answer.
    func testChefIsStoppedAndAnswered() throws {
        XCTAssertEqual(try play("palm", busy: true, stops: true), ["stop"])
        XCTAssertEqual(try play("thumb", stops: true), ["yes", "no"])
        XCTAssertEqual(try play("nod", stops: true), ["nod", "shake"])
        for film in ["click", "thumb", "drag", "push-near-updown"] { XCTAssertEqual(try play(film, busy: true, stops: true).filter { $0 != "stop" }, [], film) }
    }

    /// What is switched off never happens.
    func testWhatIsOffStaysOff() throws {
        for (film, off) in [("ear", "ear"), ("maximize", "maximize"), ("minimize", "minimize"), ("swipe", "swipe"), ("push-near-updown", "flick"), ("menu", "menu"), ("thumb", "thumb")] {
            XCTAssertNotNil(HandMind.Kind(rawValue: off), "\(off) is no gesture that can be switched off")
            let names = ["ear": "listen", "thumb": "yes"], name = names[off] ?? off
            XCTAssertFalse(try play(film, stops: film == "thumb", off: [off]).contains { $0.hasPrefix(name) || film == "thumb" && $0 == "no" }, film)
        }
    }

    // MARK: The other lines

    func testNonsenseIsAnsweredToo() throws {
        let line = HandLine()
        for text in ["", "{", "[1,2]", #"{"do":"dance","id":4}"#, #"{"do":"see","hands":[[],[null,3,"a"]],"face":[1],"turn":["x"],"id":"no"}"#] {
            let said = line.answer(text)
            XCTAssertEqual(said.last, 10)
            XCTAssertNotNil(try JSONSerialization.jsonObject(with: said) as? [String: Any], text)
        }
        XCTAssertEqual(try ask(line, ["do": "dance", "id": 4])["id"] as? Int, 4)
    }

    func testThePointerHoldsOnToWhatIsUnderIt() throws {
        let line = HandLine()
        for i in 0..<12 { _ = try ask(line, ["do": "look", "box": [100, 100, 80, 30], "x": 130, "y": 112, "at": 1 + Double(i) * 0.05]) }
        XCTAssertEqual(try ask(line, ["do": "hold"])["box"] as? [Double], [100, 100, 80, 30])
        _ = try ask(line, ["do": "free"])
        XCTAssertNil(try ask(line, ["do": "hold"])["box"])
    }

    /// “Delete this” knows what the finger was on when it was said, and a risky name is known as one in both languages.
    func testWordsKnowWhatTheFingerWasOn() throws {
        let line = HandLine()
        for i in 0..<10 { _ = try ask(line, ["do": "mark", "key": 7, "at": 1 + Double(i) * 0.1, "kind": "button", "name": "Report", "app": "Files", "window": "Work", "x": 10, "y": 20]) }
        let words = try XCTUnwrap(ask(line, ["do": "heard", "text": "open this", "from": 1.0, "to": 1.9])["words"] as? [[String: Any]])
        XCTAssertEqual(words.first?["key"] as? Int, 7)
        let task = try XCTUnwrap(ask(line, ["do": "task", "text": "summarize this", "words": [["word": "this", "kind": "button", "name": "Report", "app": "Files", "window": "Work", "x": 10, "y": 20]]])["text"] as? String)
        XCTAssertTrue(task.contains("summarize this") && task.contains("Report"), task)
        XCTAssertEqual(try ask(line, ["do": "risky", "name": "Delete all"])["risky"] as? Bool, true)
        XCTAssertEqual(try ask(line, ["do": "risky", "name": "احذف"])["risky"] as? Bool, true)
        XCTAssertEqual(try ask(line, ["do": "risky", "name": "Next"])["risky"] as? Bool, false)
    }
}
