import XCTest
@testable import ChefCore

final class ClaudeModelsTests: XCTestCase {
    private func known(_ list: [(String, String)], older: [String] = []) -> [ClaudeModels.Known] {
        list.map { .init(value: $0.0, resolved: $0.1, isOlder: older.contains($0.0)) }
    }

    func testReadsTheCLIsAnswer() {
        let answer = #"{"type":"system"}"# + "\n" + #"{"type":"control_response","response":{"subtype":"success","response":{"models":[{"value":"default","resolvedModel":"claude-opus-5-6"},{"value":"opus","resolvedModel":"claude-opus-5-6"},{"value":"claude-opus-5","resolvedModel":"claude-opus-5","overflow":true}]}}}"#
        XCTAssertEqual(ClaudeModels.parse(answer), known([("opus", "claude-opus-5-6"), ("claude-opus-5", "claude-opus-5")], older: ["claude-opus-5"]))
        XCTAssertEqual(ClaudeModels.parse("Error: unknown option\n"), [])
    }

    func testAnOlderCLIStillGetsTheNewestModels() {
        let old = known([("opus", "claude-opus-5-5"), ("sonnet", "claude-sonnet-5-5"), ("haiku", "claude-haiku-4-5-20251001")])
        XCTAssertEqual(ClaudeModels.launchName("opus", known: old), "claude-opus-5-6")
        XCTAssertEqual(ClaudeModels.launchName("haiku", known: old), "claude-haiku-5-5")
        XCTAssertEqual(ClaudeModels.launchName("fable", known: known([("fable", "claude-fable-5-1")])), "fable", "an older CLI can't run the newer one")
        XCTAssertEqual(ClaudeModels.choices(known: old).map(\.title),
                       ["Claude Haiku 5.5", "Claude Sonnet 5.6", "Claude Opus 5.6", "Claude Opus 5.5", "Claude Sonnet 5.5", "Claude Haiku 4.5"])
    }

    func testANewerCLIDecides() {
        let new = known([("opus", "claude-opus-6"), ("claude-opus-5-6", "claude-opus-5-6"), ("fable", "claude-fable-5-2"), ("claude-opus-5", "claude-opus-5")], older: ["claude-opus-5"])
        XCTAssertEqual(ClaudeModels.launchName("opus", known: new), "opus")
        XCTAssertEqual(ClaudeModels.choices(selected: "claude-next-7", known: new).map(\.id), ["opus", "fable", "claude-opus-5-6", "claude-next-7"])
    }

    func testUnknownNamesAndCloudsAreLeftAlone() {
        XCTAssertEqual(ClaudeModels.launchName("opus", known: []), "opus")
        XCTAssertEqual(ClaudeModels.launchName("opus", known: known([("opus", "us.anthropic.claude-opus-4-6-v1")])), "opus")
        XCTAssertEqual(ClaudeModels.launchName("claude-opus-5-5"), "claude-opus-5-5")
        XCTAssertEqual(ClaudeModels.title("my-model"), "my-model")
        XCTAssertEqual(ClaudeModels.choices(known: []).map(\.id), ["haiku", "sonnet", "opus"])
    }

    func testThinkingRulesForTheNewModels() {
        for model in ["claude-opus-5-6", "claude-sonnet-5-6", "anthropic/claude-sonnet-5.6", "claude-opus-6"] {
            XCTAssertNil(HTTPModelWire.noThinkingSettings(model: model).thinking, model)
            XCTAssertEqual(HTTPModelWire.noThinkingSettings(model: model).effort, "low", model)
        }
        XCTAssertEqual(HTTPModelWire.noThinkingSettings(model: "claude-sonnet-5-5").thinking, "between_tools")
        XCTAssertEqual(HTTPModelWire.noThinkingSettings(model: "claude-haiku-5-5").thinking, "disabled")
        XCTAssertEqual(HTTPModelWire.noThinkingSettings(model: "claude-sonnet-5").thinking, "disabled")
    }
}
