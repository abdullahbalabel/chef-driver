import XCTest
@testable import ChefDriver

final class AgentNameTests: XCTestCase {
    func testDefaultIsChef() {
        XCTAssertEqual(AgentIdentity.defaultName, "Chef")
        XCTAssertEqual(AgentIdentity.clean(nil), "Chef")
        XCTAssertEqual(AgentIdentity.clean(""), "Chef")
        XCTAssertEqual(AgentIdentity.clean("   "), "Chef")
    }

    func testNameIsTrimmedSingleLineAndShort() {
        XCTAssertEqual(AgentIdentity.clean("  Forge "), "Forge")
        XCTAssertEqual(AgentIdentity.clean("Codex\nsecond line"), "Codex")
        XCTAssertEqual(AgentIdentity.clean(String(repeating: "a", count: 60)).count, 24)
    }
}
