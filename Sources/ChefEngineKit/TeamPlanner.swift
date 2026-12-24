import ChefCore
import Foundation

/// Splits a task between agents. The host starts one engine per agent, each with its own `teamRules`.
extension Engine {
    /// Answers with a `plan` event: `solo` when one agent is enough, `error`, or the members and who says what when.
    /// `browser`: the one all of them use, each in a window of its own. `asked`: the user wants a team for this very task.
    func plan(_ task: String, screen: CGRect, browser: String, asked: Bool, split: Bool) async {
        do {
            let reply = try await ask(TeamPlan.plannerPrompt(browser: browser, asked: asked).replacingOccurrences(of: "one Mac", with: "one Windows PC"), settings.memory?.forPlanner(task) ?? task)
            guard let plan = TeamPlan.parse(reply, goal: task, sharesBrowser: true) else { return host.notify("plan", ["solo": true]) }
            controller.teamBegan(plan)
            tell(plan, screen: screen) { plan.rules(for: $0, windowIsReady: true, sharesScreen: split) }
        } catch is CancellationError {
            // The user stopped it, or wants something else by now.
        } catch {
            host.notify("plan", ["error": error.localizedDescription, "text": error.localizedDescription, "arabic": InArabic.problem(error.localizedDescription)])
            controller.teamNotPlanned(task, problem: error.localizedDescription)
        }
    }

    /// After a break: the same plan again, for the parts that aren't finished. No model is asked.
    func goOn(_ left: TaskPlace, screen: CGRect, split: Bool) {
        tell(left.restOfTeam, screen: screen, after: left) { left.teamRules(for: $0, sharesScreen: split) }
    }

    private func tell(_ plan: TeamPlan, screen: CGRect, after left: TaskPlace? = nil, rules: (String) -> String) {
        let script = TeamScript(plan: plan, startsAt: 0, screen: screen)
        func place(_ index: Int) -> [Double] { [Double(script.seat(index).x), Double(script.seat(index).y)] }
        /// Where each one's window belongs.
        let parts = TeamGrid.places(plan.members.count, in: screen).map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] }
        var params: [String: Any] = [
            "lead": place(-1), "length": script.endsAt,
            "members": plan.members.enumerated().map { index, member in
                var one: [String: Any] = ["name": member.name, "app": member.app, "job": member.job, "seat": place(index), "place": parts[index],
                                          "rules": rules(member.name).replacingOccurrences(of: "on this Mac", with: "on this PC")]
                if let part = left?.team?.first(where: { $0.member.name == member.name }) {
                    one["told"] = part.told.map { ["from": $0.from, "text": $0.text] }
                    if let window = part.window { one["window"] = window }
                }
                return one
            },
            "turns": script.turns.map { ["speaker": $0.speaker, "start": $0.start, "length": $0.length, "text": $0.text] as [String: Any] },
        ]
        if let left { params["finished"] = (left.team ?? []).compactMap { part in part.said.map { ["name": part.member.name, "job": part.member.job, "said": $0] } } }
        host.notify("plan", params)
    }

    /// The selected model with another system prompt and nothing else.
    private func bareSession(system: String, _ agent: AgentSettings, isQuick: Bool = false) -> ClaudeSessioning? {
        if var config = settings.apiConfig() {
            if isQuick, config.backend == .codex { (config.model, config.reasoningEffort) = (Understanding.chatGPTModel, "low") }
            (config.systemPrompt, config.exampleUser, config.exampleReply) = (system, "", "")
            let final = config
            return switch config.backend {
            case .openCode: OpenCodeSession(configProvider: { final })
            case .codex: CodexSession(configProvider: { final }, path: codexPath)
            default: HTTPModelSession(configProvider: { final })
            }
        }
        guard var config = ClaudeCLI.makeLaunchConfig(settings: agent) else { return nil }
        config.systemPrompt = system
        let final = config
        return ClaudeSession(configProvider: { final }, prewarmStandby: false)
    }

    /// For what heard words are for: with Claude always the model that is quick and good at it, whatever does the work.
    func quickSession(system: String) -> ClaudeSessioning? {
        var agent = settings.agent
        (agent.model, agent.effort) = (ClaudeModels.launchName(Understanding.claudeModel), "low")
        return bareSession(system: system, agent, isQuick: true)
    }

    /// One question to the selected model, without the screen.
    func ask(_ system: String, _ question: String) async throws -> String {
        if settings.preset == nil { _ = await ClaudeCLI.status(override: settings.claudePath) }
        guard let session = bareSession(system: system, settings.agent) else { throw ClaudeSessionError.cliNotFound }
        planner = session
        defer { session.shutdown(); if planner === session { planner = nil } }
        var streamed = "", whole = "", isOver = false, problem: String?, seconds = 30.0
        session.eventHandler = { event in
            switch event {
            case let .textDelta(text): streamed += text
            case let .assistant(text, _): whole += text
            case .result: isOver = true
            case .waiting: seconds = 120 // too many requests this minute
            default: break
            }
        }
        session.terminationHandler = { problem = $0 ?? "the model stopped"; isOver = true }
        try session.start()
        try session.send(text: question, imageJPEG: nil, priority: nil)
        let began = ContinuousClock.now
        while !isOver, ContinuousClock.now - began < .seconds(seconds) {
            guard planner === session else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(25))
        }
        if let problem { throw HostError(problem) }
        guard isOver else { throw HostError("the model didn't answer") }
        return streamed.isEmpty ? whole : streamed
    }
}
