#if os(Windows)
import Foundation
import XCTest
@testable import ChefCore

/// What the shared brain does differently on Windows: finding tools and running short commands.
final class WindowsPlatformTests: XCTestCase {
    private let cmd = PlatformProcess.systemTool("cmd.exe")

    func testRunnerCapturesOutputAndStatus() throws {
        let result = try XCTUnwrap(ClaudeProcessRunner.run(cmd, ["/c", "echo out& echo err>&2& exit 4"], timeout: 5))
        XCTAssertEqual(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "out")
        XCTAssertEqual(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines), "err")
        XCTAssertEqual(result.status, 4)
        XCTAssertFalse(result.timedOut)
    }

    func testRunnerTimesOut() throws {
        let started = Date()
        let result = try XCTUnwrap(ClaudeProcessRunner.run(PlatformProcess.systemTool("ping.exe"), ["-n", "20", "127.0.0.1"], timeout: 0.4))
        XCTAssertTrue(result.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testCandidatesAreFullPathsToPrograms() {
        for command in ["claude", "opencode"] {
            let paths = PlatformProcess.windowsCandidates(command: command, home: "C:/Users/someone")
            XCTAssertEqual(paths.first, "C:\\Users\\someone\\.local\\bin\\\(command).exe")
            XCTAssertTrue(paths.allSatisfy { $0.hasSuffix(".exe") && $0.dropFirst().hasPrefix(":\\") }, "\(paths)")
        }
    }

    func testFindOnPathNeedsAnAbsoluteFolder() {
        XCTAssertEqual(PlatformProcess.findOnPath("cmd")?.lowercased().hasSuffix("system32\\cmd.exe"), true)
        XCTAssertNil(PlatformProcess.findOnPath("no-such-tool-\(UUID().uuidString)"))
    }

    func testRandomPasswordsDiffer() {
        let first = OpenCodeCLI.randomPassword()
        XCTAssertEqual(first.count, 48)
        XCTAssertNotEqual(first, OpenCodeCLI.randomPassword())
    }
}
#endif
