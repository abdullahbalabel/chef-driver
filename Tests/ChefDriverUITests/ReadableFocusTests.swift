import AppKit
import XCTest
@testable import ChefDriver

/// Opens Calculator on the screen: only with CHEF_SCREEN=1, from a terminal that may use Accessibility.
final class ReadableFocusTests: XCTestCase {
    /// An app that is still opening refuses to say who has the focus. That is no reason for a password question.
    @MainActor
    func testAnAppThatJustOpenedIsNotAPasswordField() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHEF_SCREEN"] == "1")
        let id = "com.apple.calculator"
        try XCTSkipUnless(NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty, "Calculator is in use")
        let url = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id))
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        defer { app.terminate() }
        let started = Date()
        while Date().timeIntervalSince(started) < 1.5 {
            let field = await ActuationAX.focusedField()
            XCTAssertEqual(field.security, .notSecure, "after \(Date().timeIntervalSince(started)) s")
        }
    }
}
