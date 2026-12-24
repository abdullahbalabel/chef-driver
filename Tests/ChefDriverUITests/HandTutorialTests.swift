import AVFoundation
import XCTest
@testable import ChefDriver

/// The little films that show the gestures.
final class HandTutorialTests: XCTestCase {
    func testEveryGestureHasItsFilmAndItsPicture() async throws {
        for lesson in HandLesson.allCases {
            for turned in [false, true] {
                let url = try XCTUnwrap(HandFilms.film(lesson, turned: turned)), film = AVURLAsset(url: url)
                let long = try await film.load(.duration).seconds, tracks = try await film.load(.tracks)
                XCTAssertTrue((2...9).contains(long), "\(lesson) \(long)")
                XCTAssertEqual(tracks.map(\.mediaType), [.video], "\(lesson): a picture and no sound")
                XCTAssertNotNil(HandFilms.still(lesson, turned: turned), "\(lesson)")
            }
        }
    }

    func testOnlyThePushHasAFilmOfItsOwnWhenItIsTurnedAround() {
        for lesson in HandLesson.allCases {
            XCTAssertEqual(HandFilms.name(lesson, turned: false), lesson.rawValue)
            XCTAssertEqual(HandFilms.name(lesson, turned: true), lesson == .flick ? "flick-turned" : lesson.rawValue)
        }
    }

    /// Whose window the finger is on, from the top: 1 is this app, 9 the Dock.
    func testAWindowOfItsOwnIsKnownUnderAClearOneButNotUnderAMenu() {
        func isOwn(_ layers: HandTargets.Layer...) -> Bool { HandTargets.isOwn(layers, me: 1) { $0.pid == 9 } }
        let own = HandTargets.Layer(pid: 1, level: 0), other = HandTargets.Layer(pid: 2, level: 0)
        XCTAssertTrue(isOwn(own, other))
        XCTAssertTrue(isOwn(.init(pid: 9, level: 20, isWhole: true), own), "the Dock lies over everything")
        XCTAssertTrue(isOwn(.init(pid: 2, level: 25, isWhole: true), own), "a clear window over the whole screen")
        XCTAssertFalse(isOwn(.init(pid: 2, level: 101), own), "an open menu of another app")
        XCTAssertFalse(isOwn(.init(pid: 2, level: 3), own), "a small window that floats")
        XCTAssertFalse(isOwn(.init(pid: 2, level: 101), .init(pid: 1, level: 24, isWhole: true), other), "a menu over the light round the screen")
        XCTAssertFalse(isOwn(.init(pid: 2, level: 0, isWhole: true), own), "an app that fills the screen")
        XCTAssertFalse(isOwn(other, own))
        XCTAssertFalse(isOwn())
    }
}
