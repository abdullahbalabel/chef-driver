import Foundation
#if canImport(os)
import os
#endif

/// The models Claude Code can run. The CLI itself says which ones it knows (its answer to `initialize`, which
/// costs no tokens), so a new model shows up in the menus without an update of Chef Driver.
public enum ClaudeModels {
    /// One entry of the CLI's list.
    public struct Known: Codable, Equatable, Sendable {
        /// What `--model` takes: an alias ("opus") or a full id.
        public var value: String
        /// The full id behind it ("claude-opus-5-6").
        public var resolved: String
        /// An older model the CLI keeps out of its short list.
        public var isOlder: Bool
    }

    /// An entry of Chef Driver's menus.
    public struct Choice: Equatable, Sendable {
        /// The id kept in Settings: an alias follows the newest model of its family, a full id stays put.
        public var id: String
        /// "Claude Opus 5.6"
        public var title: String
    }

    /// The families, fastest first, and the newest model of each when this version was made. A CLI from before a
    /// release still sends "opus" to the previous one although it can run the new one when asked by its full id. Not
    /// so for Fable: it refuses to run with an older CLI, so there the CLI's own answer counts.
    static let families: [(alias: String, newest: String?)] = [
        ("haiku", "claude-haiku-5-5"), ("sonnet", "claude-sonnet-5-6"), ("opus", "claude-opus-5-6"), ("fable", nil),
    ]

    private static let list = OSAllocatedUnfairLock(initialState: [Known]())

    /// What the CLI said last. The app keeps it between launches.
    public static var known: [Known] {
        get { list.withLock { $0 } }
        set { list.withLock { $0 = newValue } }
    }

    /// Asks the CLI for its models; empty when it is missing, too old or doesn't answer.
    public static func ask(claudePath: String) async -> [Known] {
        await Task.detached(priority: .utility) {
            guard let path = ClaudeCLI.locate(override: claudePath) else { return [] }
            let output = ClaudeProcessRunner.run(
                path, ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--safe-mode", "--no-session-persistence"],
                environment: ClaudeLaunchConfig.sanitizedEnvironment(ProcessInfo.processInfo.environment),
                workingDirectory: ClaudeCLI.defaultWorkingDirectory(), timeout: 15,
                input: #"{"type":"control_request","request_id":"models","request":{"subtype":"initialize"}}"# + "\n")
            return parse(output?.stdout ?? "")
        }.value
    }

    static func parse(_ output: String) -> [Known] {
        for line in output.split(whereSeparator: \.isNewline) {
            guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  message["type"] as? String == "control_response",
                  let response = (message["response"] as? [String: Any])?["response"] as? [String: Any],
                  let models = response["models"] as? [[String: Any]] else { continue }
            return models.compactMap { model in
                guard let value = model["value"] as? String, !value.isEmpty, value != "default" else { return nil }
                return Known(value: value, resolved: model["resolvedModel"] as? String ?? value, isOlder: model["overflow"] as? Bool ?? false)
            }
        }
        return []
    }

    /// The menu: the newest of each family, then the other current models. `selected` always appears.
    public static func choices(selected: String? = nil, known: [Known] = ClaudeModels.known) -> [Choice] {
        var choices = families.filter { family in known.isEmpty ? family.alias != "fable" : known.contains { $0.value == family.alias } }
            .map { Choice(id: $0.alias, title: title(launchName($0.alias, known: known), known: known)) }
        for model in known where !model.isOlder && !choices.contains(where: { $0.title == title(model.resolved) }) {
            choices.append(Choice(id: model.resolved, title: title(model.resolved)))
        }
        if let selected, !selected.isEmpty, !choices.contains(where: { $0.id == selected }) { choices.append(Choice(id: selected, title: title(selected))) }
        return choices
    }

    /// What to start the CLI with: an alias goes to the newest model of its family, even with a CLI that doesn't
    /// know about it yet. Everything else is passed on as it is.
    public static func launchName(_ model: String, known: [Known] = ClaudeModels.known) -> String {
        guard let id = families.first(where: { $0.alias == model })?.newest, let newest = version(id) else { return model }
        guard let entry = known.first(where: { $0.value == model }) else { return model }
        // An unfamiliar name (another cloud's id) is the CLI's business.
        guard let current = version(entry.resolved), current.family == model else { return model }
        return current.number.lexicographicallyPrecedes(newest.number) ? id : model
    }

    /// "claude-opus-5-6" → "Claude Opus 5.6". Names it can't read stay as they are; an alias names its model.
    public static func title(_ model: String, known: [Known] = ClaudeModels.known) -> String {
        if families.contains(where: { $0.alias == model }) {
            let resolved = known.first { $0.value == model }?.resolved
            if let resolved, version(resolved) != nil { return title(resolved) }
            return "Claude " + model.capitalized
        }
        guard let version = version(model) else { return model }
        return "Claude \(version.family.capitalized) " + version.number.map(String.init).joined(separator: ".")
    }

    /// "claude-haiku-4-5-20251001" → haiku, [4, 5]
    static func version(_ id: String) -> (family: String, number: [Int])? {
        let parts = id.lowercased().split(separator: "-").map(String.init)
        guard parts.count >= 3, parts[0] == "claude", parts[1].allSatisfy(\.isLetter) else { return nil }
        let number = parts.dropFirst(2).prefix { $0.count <= 2 && Int($0) != nil }.compactMap { Int($0) }
        let rest = parts.dropFirst(2 + number.count)
        guard !number.isEmpty, rest.isEmpty || (rest.count == 1 && rest.first?.count == 8 && Int(rest.first ?? "") != nil) else { return nil }
        return (parts[1], number)
    }
}
