import Foundation

/// Where Chef is in a task: the steps he told the user, what came of the finished ones, and what he did since. Kept in a
/// small file while he works, so a lost connection, sleep or a restart costs nothing but the step he was at.
public struct TaskPlace: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        public var text: String
        /// What came of it, in his words; nil while it isn't finished.
        public var note: String?
        public var done = false
        public init(_ text: String) { self.text = text }
    }
    public enum Interruption: String, Codable, Sendable {
        /// The model or the internet couldn't be reached.
        case connection
        /// The computer slept.
        case sleep
        /// Chef Driver was closed, or stopped by itself.
        case closed
        /// By the user.
        case stopped
        /// The most rounds for one step were used up.
        case limit
        /// Something else went wrong.
        case failed
        /// Not a break at all: a long conversation went on in a fresh one.
        case renewed

        var words: String {
            switch self {
            case .connection: return "the connection was lost"
            case .sleep: return "the computer went to sleep"
            case .closed: return "Chef Driver was closed"
            case .stopped: return "the user stopped you"
            case .limit: return "you had used up the rounds for one step"
            case .failed: return "an error ended it"
            case .renewed: return "the conversation had become long and starts afresh here"
            }
        }
    }

    public static let maxSteps = 12, maxSince = 12

    /// What the user asked, with what they added while he worked.
    public var task: String
    public var steps: [Step] = []
    /// What ran since the last finished step, oldest first. Texts he typed aren't kept.
    public var since: [String] = []
    /// What the user approved since then: sending, paying or deleting may have happened already.
    public var approved: [String] = []
    public var started: Date
    public var touched: Date
    public var interrupted: Interruption?
    /// The routine this run belongs to, and its name.
    public var routine: String?
    public var routineName: String?
    /// Set when a team works on it: who does what. Empty while it isn't planned yet.
    public var team: [TeamPart]?

    public init(task: String, at date: Date = Date()) { (self.task, started, touched) = (task, date, date) }

    public var finished: Int { steps.filter(\.done).count }
    /// The step he is at, from 0; the number of steps when all are finished.
    public var current: Int { steps.firstIndex { !$0.done } ?? steps.count }
    /// Something would be lost, or done twice, by starting over.
    public var isWorthKeeping: Bool { !steps.isEmpty || !since.isEmpty || !approved.isEmpty }

    /// A plan, or a new one on the way: what is finished stays.
    public mutating func plan(_ texts: [String]) {
        let done = steps.filter(\.done)
        let names = Set(done.map { $0.text.lowercased() })
        let next = texts.map { AgentMemory.tidy($0) }.filter { !$0.isEmpty && !names.contains($0.lowercased()) }
        steps = Array((done + next.map(Step.init)).prefix(Self.maxSteps))
    }

    /// Step `number` (from 1) is finished, and the ones before it with it. False when it already was, or there is none.
    @discardableResult
    public mutating func finish(_ number: Int, note: String) -> Bool {
        guard steps.indices.contains(number - 1), !steps[number - 1].done else { return false }
        for i in 0..<number { steps[i].done = true }
        let note = AgentMemory.tidy(note)
        steps[number - 1].note = note.isEmpty || AgentMemory.looksSecret(note) ? nil : note
        (since, approved) = ([], [])
        return true
    }

    /// Something he did, without what he typed.
    public mutating func did(_ action: Action) {
        let words: String
        switch action {
        case .type: words = "typed a text"
        case .set(let target, _): words = "filled in \(target.shortDescription)"
        case .look, .done, .say, .wait, .annotate, .clearAnnotations, .remember, .forget, .confirm, .plan, .finished, .show, .move, .scroll: return
        default: words = action.shortDescription
        }
        since = Array((since + [words]).suffix(Self.maxSince))
    }

    // MARK: For the model

    /// "step 2 of 4, “Put them in a table”"; nil without a plan, or when all of it is finished.
    var whereItIs: String? { steps.indices.contains(current) ? "you are at step \(current + 1) of \(steps.count), “\(steps[current].text)”" : nil }

    /// The same with what ran in that step, for when he is interrupted in the middle of it.
    var soFar: String? {
        let parts = [whereItIs, since.isEmpty ? nil : "since then these ran: " + since.map(AgentMemory.tidy).joined(separator: "; ")].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    /// Told to the model with every task when long tasks are on.
    public static let rules = """
    # Long tasks
    A task with three or more separate stages (collect, then put together, then write or send), or one that goes over several apps, files or pages, begins with a plan. This is the one time you say what you are going to do: the very first line of your first reply is `plan`, before you look into or open anything. Everything shorter, such as opening, finding, answering or changing one thing, has no plan.
    plan "Get the invoices" "Put them in one table" "Check the total"     2 to 8 short steps, in the user's language, as the first line
    finished 1 "6 invoices, saved in Documents/december.xlsx"            step 1 is really finished; the text says what came of it: names, numbers, paths
    - Write `finished N` as soon as a step is done and you have seen that it worked, never ahead. If the work is interrupted, these texts are all you will know of it, so put in what the next steps need.
    - To change the plan, write `plan` again with the steps that are still to do. Finished ones stay.
    - `finished` ends one step only; `done` still ends the task.

    <user>get the prices of these three phones, put them in a table and write Sam a summary</user>
    plan "Look up the three prices" "Put them in a table" "Write Sam the summary"
    key ctrl+t
    look

    (later, once all three prices were on the screen)
    finished 1 "A 2,099, B 1,850, C 2,420 SAR, from noon.com"
    """

    /// Goes with the first message when he picks the task up again.
    public func block(now: Date = Date()) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm"
        var lines = ["<place> (kept by the app)", "You have worked on this task before, until \(format.string(from: touched)), when \((interrupted ?? .closed).words). It is now \(format.string(from: now))."]
        if !steps.isEmpty {
            lines.append("The plan, already told to the user:")
            for (i, step) in steps.enumerated() {
                lines.append("\(i + 1). \(step.text)" + (step.done ? " [finished]" + (step.note.map { " -> \($0)" } ?? "") : i == current ? " [you were here]" : ""))
            }
        }
        if !since.isEmpty { lines.append((steps.isEmpty ? "You did, in this order: " : "Since the last finished step you did: ") + since.joined(separator: "; ") + ".") }
        if !approved.isEmpty { lines.append("The user approved, so it may already have happened: " + approved.map { "“\($0)”" }.joined(separator: ", ") + ". Look for proof first (the Sent folder, the order, the file). If you find none, ask before you do it.") }
        lines.append("""
        Go on from there. First compare this with the <screen>: windows may have been closed or changed since. Don't start over, and never do a step twice.\(steps.isEmpty ? "" : " Don't write the plan again; go on with `finished \(min(current + 1, steps.count)) \"…\"` when that step is done.")
        </place>
        """)
        return lines.joined(separator: "\n")
    }

    /// Goes with the first message of a routine: its steps are known, so no plan is needed.
    public func opening(_ name: String) -> String {
        guard !steps.isEmpty else { return "<place> (kept by the app)\nThis is the user's routine “\(name)”. Do it as they had it done before.\n</place>" }
        return "<place> (kept by the app)\nThis is the user's routine “\(name)”. The steps, already known to the user:\n" + steps.enumerated().map { "\($0 + 1). \($1.text)" }.joined(separator: "\n")
            + "\nDon't write a plan; write `finished 1 \"…\"` and so on as each step is done. Where the screen needs another way than last time, take it.\n</place>"
    }

    // MARK: For the user

    static func isArabic(_ text: String) -> Bool { text.unicodeScalars.first { $0.properties.isAlphabetic }.map { (0x0590...0x08FF).contains($0.value) } ?? false }

    /// The plan in one breath, to be read out.
    public var planAloud: String {
        guard let first = steps.first else { return "" }
        // Up to four steps are quickly said; more are easier to read on the screen.
        guard steps.count <= 4 else { return Self.isArabic(first.text) ? "هعملها في \(Self.arabicSteps(steps.count)). مكتوبة قدامك." : "I'll do this in \(steps.count) steps. They are on the screen." }
        let texts = steps.map(\.text)
        return Self.isArabic(first.text) ? "هعملها في \(Self.arabicSteps(steps.count)). " + texts.joined(separator: "، وبعدها ") + "."
            : "I'll do this in \(steps.count) steps. " + texts.joined(separator: ", then ") + "."
    }

    /// What just got finished, to be read out.
    public var stepAloud: String {
        guard let last = steps.last(where: \.done), finished < steps.count else { return "" }
        return Self.isArabic(last.text) ? "خلصت \(finished) من \(steps.count). دلوقتي: \(steps[current].text)." : "\(finished) of \(steps.count) done. Now: \(steps[current].text)."
    }

    static func arabicSteps(_ count: Int) -> String { count == 2 ? "خطوتين" : count <= 10 ? "\(count) خطوات" : "\(count) خطوة" }
}

/// The file with the task he is at; there is one at a time.
public struct TaskPlaceFile: Sendable {
    public let file: URL
    public init(file: URL) { self.file = file }

    /// Older than this it is forgotten: nobody goes on with a task from last week.
    public static let lasts: TimeInterval = 3 * 24 * 3600

    public func load(now: Date = Date()) -> TaskPlace? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: file), let place = try? decoder.decode(TaskPlace.self, from: data) else { return nil }
        guard now.timeIntervalSince(place.touched) < Self.lasts else { clear(); return nil }
        return place
    }

    /// A task with a password or a card number in it is never written down.
    public func save(_ place: TaskPlace) {
        guard !AgentMemory.looksSecret(place.task), place.team?.contains(where: { AgentMemory.looksSecret($0.member.job) }) != true else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(place) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        #if !os(Windows)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #endif
    }

    public func clear() {
        try? FileManager.default.removeItem(at: file)
        clearParts()
    }
}
