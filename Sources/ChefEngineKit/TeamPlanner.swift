import ChefCore
import Foundation

/// Splits a task between agents. The host starts one engine per agent, each with its own `teamRules`.
extension Engine {
    /// Answers with a `plan` event: `solo` when one agent is enough, `error`, or the members and who says what when.
    func plan(_ task: String, screen: CGRect) async {
        do {
            let reply = try await ask(TeamPlan.plannerPrompt.replacingOccurrences(of: "one Mac", with: "one Windows PC"), Self.withNotes(task, settings.memory))
            guard let plan = TeamPlan.parse(reply, goal: task) else { return host.notify("plan", ["solo": true]) }
            let script = TeamScript(plan: plan, startsAt: 0, screen: screen)
            func place(_ index: Int) -> [Double] { [Double(script.seat(index).x), Double(script.seat(index).y)] }
            host.notify("plan", [
                "lead": place(-1), "length": script.endsAt,
                "members": plan.members.enumerated().map { index, member in
                    ["name": member.name, "app": member.app, "job": member.job, "seat": place(index),
                     "rules": plan.rules(for: member.name).replacingOccurrences(of: "on this Mac", with: "on this PC")] as [String: Any]
                },
                "turns": script.turns.map { ["speaker": $0.speaker, "start": $0.start, "length": $0.length, "text": $0.text] as [String: Any] },
            ])
        } catch {
            host.notify("plan", ["error": error.localizedDescription])
        }
    }

    /// What the user wants remembered counts for a team too.
    static func withNotes(_ task: String, _ memory: AgentMemory?) -> String {
        let notes = memory?.load().notes ?? []
        return notes.isEmpty ? task : "The user asked you to remember:\n" + notes.map { "- \($0.text)" }.joined(separator: "\n") + "\n\nThe task: " + task
    }

    /// One question to the selected model, without the screen.
    private func ask(_ system: String, _ question: String) async throws -> String {
        let session: ClaudeSessioning
        if var config = settings.apiConfig() {
            config.systemPrompt = system
            config.exampleUser = ""
            config.exampleReply = ""
            let final = config
            session = config.backend == .openCode ? OpenCodeSession(configProvider: { final }) : HTTPModelSession(configProvider: { final })
        } else {
            _ = await ClaudeCLI.status(override: settings.claudePath)
            guard var config = ClaudeCLI.makeLaunchConfig(settings: settings.agent) else { throw ClaudeSessionError.cliNotFound }
            config.systemPrompt = system
            let final = config
            session = ClaudeSession(configProvider: { final }, prewarmStandby: false)
        }
        planner = session
        defer { session.shutdown(); planner = nil }
        var streamed = "", whole = "", isOver = false, problem: String?
        session.eventHandler = { event in
            switch event {
            case let .textDelta(text): streamed += text
            case let .assistant(text, _): whole += text
            case .result: isOver = true
            default: break
            }
        }
        session.terminationHandler = { problem = $0 ?? "the model stopped"; isOver = true }
        try session.start()
        try session.send(text: question, imageJPEG: nil, priority: nil)
        for _ in 0..<1200 where !isOver { try await Task.sleep(for: .milliseconds(25)) }
        if let problem { throw HostError(problem) }
        guard isOver else { throw HostError("the model didn't answer") }
        return streamed.isEmpty ? whole : streamed
    }
}
