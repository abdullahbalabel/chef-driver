import Foundation

/// One agent's part of a team's task: what came of it, and what he needs to go on with it.
public struct TeamPart: Codable, Equatable, Sendable {
    public struct Note: Codable, Equatable, Sendable {
        public var from: String
        public var text: String
    }

    public var member: TeamMember
    /// Its result; nil while it isn't finished.
    public var said: String?
    /// What teammates told him, oldest first.
    public var told: [Note] = []
    /// The window he works in, as the system numbers it.
    public var window: Int?

    public init(_ member: TeamMember) { self.member = member }
}

/// Where a team is. The lead keeps who has finished with what; each agent keeps what he did in a file of his own next to
/// it (`TaskPlaceFile.part`). So after a break only the unfinished parts go on, each from where it was.
extension TaskPlace {
    static let maxTold = 12, maxToldLength = 600

    public init(task: String, team: [TeamMember], at date: Date = Date()) {
        self.init(task: task, at: date)
        self.team = team.map(TeamPart.init)
        showParts()
    }

    public var unfinished: [TeamPart] { (team ?? []).filter { $0.said == nil } }

    /// The parts as steps, for the bar: the finished ones first, because they finish in any order.
    private mutating func showParts() {
        guard let team, !team.isEmpty else { return }
        steps = (team.filter { $0.said != nil } + unfinished).map {
            var step = Step("\($0.member.name): \($0.member.job)")
            (step.done, step.note) = ($0.said != nil, $0.said.flatMap { $0.isEmpty ? nil : $0 })
            return step
        }
    }

    mutating func partDone(_ name: String, said: String) {
        guard let i = team?.firstIndex(where: { $0.member.name == name }) else { return }
        team?[i].said = Self.kept(said)
        showParts()
    }

    /// `to` nil: everybody.
    mutating func told(from: String, to: String?, _ text: String) {
        let note = TeamPart.Note(from: from, text: Self.kept(text))
        for i in (team ?? []).indices where team![i].member.name != from && (to == nil || team![i].member.name == to) && !team![i].told.contains(note) {
            team![i].told = Array((team![i].told + [note]).suffix(Self.maxTold))
        }
    }

    mutating func works(_ name: String, in window: Int) {
        if let i = team?.firstIndex(where: { $0.member.name == name }) { team?[i].window = window }
    }

    private static func kept(_ text: String) -> String {
        AgentMemory.looksSecret(text) ? "(not kept, because it looked like a password)" : String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxToldLength))
    }

    /// Who still has something to do, and the sentence they begin with.
    public var restOfTeam: TeamPlan {
        TeamPlan(goal: task, opening: Self.isArabic(task) ? "نكمّل من مكان ما وقفنا." : "Let's go on from where we stopped.",
                 members: unfinished.map { TeamMember(name: $0.member.name, app: $0.member.app, job: $0.member.job, line: "") })
    }

    /// The team's rules for one agent after the break.
    public func teamRules(for name: String, sharesScreen: Bool = true) -> String {
        let all = team ?? []
        return TeamPlan(goal: task, opening: "", members: all.map(\.member))
            .rules(for: name, windowIsReady: false, afterBreak: Dictionary(all.compactMap { part in part.said.map { (part.member.name, $0) } }) { $1 }, sharesScreen: sharesScreen)
    }
}

extension TaskPlaceFile {
    /// Where one agent of a team keeps what he did.
    public func part(_ name: String) -> TaskPlaceFile {
        let plain = String(name.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(40))
        return TaskPlaceFile(file: file.deletingLastPathComponent().appendingPathComponent(prefix + (plain.isEmpty ? "agent" : plain) + ".json"))
    }

    private var prefix: String { file.deletingPathExtension().lastPathComponent + "-" }

    func clearParts() {
        let folder = file.deletingLastPathComponent()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(prefix) && name.hasSuffix(".json") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
