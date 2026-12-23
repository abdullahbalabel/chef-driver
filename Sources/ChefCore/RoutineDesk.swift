import Foundation

/// Routines around the agent loop: saving, running, asking about what changes, the schedule and the records.
@MainActor
public final class RoutineDesk {
    public init() {}

    /// Asks for one value; nil when the user doesn't want to go on.
    public var askValue: (_ question: String, _ suggestion: String) async -> String? = { _, _ in nil }
    public var begin: (_ task: String, _ place: TaskPlace) -> Void = { _, _ in }
    public var changed: () -> Void = {}

    public private(set) var book: RoutineBook?
    /// The run that goes on now, also while it waits after an interruption.
    public private(set) var run: RoutineRun?
    /// The last task that went well, for "save it as…".
    public private(set) var lastDone: (place: TaskPlace, said: String)?
    /// The tasks before it that had a plan: "the same way" in the last one means one of these.
    private var before: [TaskPlace] = []
    public private(set) var isPreparing = false
    /// "Save it as…" came while he still works: the name it gets once he is done.
    private var nameWhenDone: String?
    /// The task it was said about is finished: save it now.
    public var saveNow: (_ name: String) -> Void = { _ in }
    public var say: (_ text: String) -> Void = { _ in }

    public func use(folder: String) { book = folder.isEmpty ? nil : RoutineBook(folder: URL(fileURLWithPath: folder)) }

    public var current: Routine? { run.flatMap { run in book?.routines.first { $0.id == run.routine } } }

    public func finishedByTeam(_ task: String, _ result: String) { lastDone = (TaskPlace(task: task), result); keepNamed(.done) }

    /// Keeps the task he works on under a name as soon as it is done. Returns what to tell the user.
    public func saveWhenDone(as name: String) -> String {
        nameWhenDone = name
        return InArabic.isArabic(name) ? "هحفظها باسم «\(name)» أول ما أخلص." : "I'll save it as “\(name)” once I'm done."
    }

    private func keepNamed(_ ending: AgentController.Ending) {
        guard let name = nameWhenDone else { return }
        nameWhenDone = nil
        if ending == .done { return saveNow(name) }
        say(InArabic.isArabic(name) ? "المهمة ما خلصتش، فما حفظتهاش باسم «\(name)»." : "The task wasn't finished, so I didn't save it as “\(name)”.")
    }

    /// Starts one. False when it can't: something else is being prepared, or the user gave no answer.
    public func start(_ routine: Routine, rest: String = "", bySchedule: Bool = false) async -> Bool {
        guard let book, !isPreparing else { return false }
        isPreparing = true
        defer { isPreparing = false }
        var routine = routine
        if bySchedule { routine.handled = Date(); book.save(routine) }
        var values: [String: String] = [:], more = rest
        for (i, ask) in routine.asks.enumerated() {
            let suggestion = Routine.suggestion(for: ask)
            if routine.asks.count == 1, !rest.isEmpty { (values[ask.name], more) = (RoutineWords.value(rest), "") }
            else if bySchedule, !suggestion.isEmpty { values[ask.name] = suggestion }
            else {
                let guess = suggestion.isEmpty ? ask.last : suggestion
                var answer = await askValue(ask.question, guess)
                // "أيها" for a month is a word heard wrong: better asked once more than done for a month that isn't one.
                for _ in 0..<2 {
                    guard let said = answer, !RoutineWords.fits(said, ask) else { break }
                    // A yes with a word that isn't a month either ("أيوه. مويف."): a yes, and some noise.
                    let orders = said.split(separator: " ").map { SpokenOrder.of(SpokenWords.of(String($0)), asked: true) }
                    if orders.count <= 3, orders.contains(.yes), !orders.contains(.no), RoutineWords.fits(guess, ask) { answer = guess; break }
                    answer = await askValue((InArabic.isArabic(ask.question) ? "ما فهمتش. " : "I didn't get that. ") + ask.question, guess)
                }
                guard let answer, !answer.isEmpty, RoutineWords.fits(answer, ask) else {
                    if bySchedule { note(routine, .stopped, "nobody answered: \(ask.question)") }
                    return false
                }
                values[ask.name] = answer
            }
            routine.asks[i].last = values[ask.name] ?? ask.last
        }
        book.save(routine)
        var place = TaskPlace(task: routine.filled(routine.task, values) + (more.isEmpty ? "" : ". \(more)"))
        place.plan(routine.steps.map { routine.filled($0, values) })
        (place.routine, place.routineName) = (routine.id, routine.name)
        var run = RoutineRun(routine: routine.id)
        (run.values, run.bySchedule) = (values, bySchedule)
        self.run = run
        book.save(run)
        changed()
        begin(place.task, place)
        return true
    }

    /// A time that passed without a run.
    private func note(_ routine: Routine, _ end: RoutineRun.End, _ why: String) {
        var run = RoutineRun(routine: routine.id)
        (run.ended, run.end, run.result, run.bySchedule) = (Date(), end, why, true)
        book?.save(run)
        changed()
    }

    /// The task was approved: by the user, or by the limits set before.
    public func approved(_ question: String, inAdvance: Bool) {
        guard run != nil else { return }
        run?.approved.append(.init(question: AgentMemory.tidy(question), inAdvance: inAdvance))
        run.map { book?.save($0) }
    }

    /// Where the files are, for a routine that has to find them again: "read in C:/…/October: 14 files, such as inv-1.txt".
    static func whereabouts(_ files: [String]) -> [String] {
        var folders: [(key: String, names: [String])] = []
        for file in files {
            guard let kind = ["looked into", "made the folder", "searched", "copied from", "copied to", "moved from", "moved to", "read", "wrote"].first(where: { file.hasPrefix($0 + " ") }) else { continue }
            let path = String(file.dropFirst(kind.count + 1))
            guard ["read", "wrote"].contains(kind), let cut = path.lastIndex(of: "/") else { folders.append((file, [])); continue }
            let key = "\(kind) in \(path[..<cut])", name = String(path[path.index(after: cut)...])
            if let i = folders.firstIndex(where: { $0.key == key }) { folders[i].names.append(name) } else { folders.append((key, [name])) }
        }
        return folders.map { $0.key + ($0.names.isEmpty ? "" : $0.names.count > 4 ? ": \($0.names.count) files, such as \($0.names[0])" : ": " + $0.names.joined(separator: ", ")) }
    }

    /// `waits`: it was interrupted and can go on, so the record stays open.
    public func ended(_ ending: AgentController.Ending, _ place: TaskPlace, _ said: String, waits: Bool) {
        // A question he only answered isn't what "save it" means when real work came before it.
        // Neither is "تمام، ماشي", or something he only looked up.
        let words = SpokenWords.of(ChefName.without(place.task))
        let isThanks = words.count <= 4 && words.allSatisfy { Self.thanks.contains($0) || SpokenOrder.of([$0], asked: true) != nil } && place.steps.isEmpty
        let isTalk = isThanks || SideQuestion.isQuestion(place.task) && place.steps.isEmpty
        if ending == .done, place.isWorthKeeping && !isTalk || lastDone == nil && !isThanks {
            if let last = lastDone?.place, !last.steps.isEmpty || last.task.count > 40 { before = Array((before + [last]).suffix(3)) }
            lastDone = (place, said)
        }
        if !waits { keepNamed(ending) }
        guard let id = place.routine else { return }
        if run?.routine != id { run = book?.runs.last { $0.routine == id && $0.ended == nil } }
        guard var run else { return }
        run.steps = place.steps.filter(\.done).map { $0.text + ($0.note.map { ": \($0)" } ?? "") }
        run.result = AgentMemory.tidy(said)
        if !waits {
            run.ended = Date()
            run.end = ending == .done ? .done : ending == .stopped ? .stopped : .failed
        }
        book?.save(run)
        self.run = waits ? run : nil
        changed()
    }

    private static let thanks: Set<String> = ["شكرا", "تسلم", "حلو", "جميل", "ممتاز", "كويس", "برافو", "عظيم", "الف", "thanks", "thank", "you", "great", "good", "nice", "perfect", "cool"]

    /// Keeps the last task under a name. Returns what to tell the user.
    public func save(as name: String, ask: (String, String) async throws -> String) async -> String {
        let arabic = InArabic.isArabic(name)
        guard let book, let done = lastDone else { return arabic ? "مفيش مهمة خلصت لسه أحفظها." : "There is no finished task to save yet." }
        guard !AgentMemory.looksSecret(done.place.task) else { return arabic ? "المهمة دي فيها حاجة سرية، فمش هحفظها." : "This task has something secret in it, so I won't keep it." }
        // In a new conversation nobody knows which folder it was.
        let places = Self.whereabouts(done.place.files ?? []).filter { !AgentMemory.looksSecret($0) }
        let question = RoutineMaker.question(done.place, said: done.said, before: before)
            .replacingOccurrences(of: "</finished>", with: (places.isEmpty ? "" : "Files:\n" + places.map { "- \($0)\n" }.joined()) + "</finished>")
        let prompt = RoutineMaker.prompt + (places.isEmpty ? "" : "\n- Write the full folders and the files that come out of it, from “Files:”, into the task, with {name} in a path where that changes, too.")
        func leans(_ routine: Routine) -> Bool { ([routine.task] + routine.steps).contains(where: RoutineMaker.leansOnBefore) }
        var routine = RoutineMaker.make(name: name, from: done.place, reply: try? await ask(prompt, question))
        // It would mean nothing in a new conversation: asked once more, and then not kept at all.
        if leans(routine) { routine = RoutineMaker.make(name: name, from: done.place, reply: try? await ask(prompt + "\nYour last try pointed at another task (“the same way…”). Write out what is to be done instead.", question)) }
        guard !leans(routine) else { return arabic ? "المهمة دي معتمدة على اللي قبلها، فلو حفظتها كده مش هتشتغل لوحدها. قول لي المهمة كاملة مرة واحدة وأحفظها." : "This task leans on the one before it, so it wouldn't work alone. Tell me the whole task once, and I'll save it." }
        if !places.isEmpty, !([routine.task] + routine.steps).contains(where: { $0.contains("/") || $0.contains("\\") }) { routine.task = Self.withPlaces(routine, places, arabic: arabic) }
        let twin = book.routines.first { SpokenWords.of($0.name) == SpokenWords.of(name) }
        // The same name again is a new version of it. What was approved in advance was for the old one.
        if let twin { (routine.id, routine.schedule, routine.created) = (twin.id, twin.schedule, twin.created) }
        book.save(routine)
        changed()
        let asks = routine.asks.map(\.question).joined(separator: " ")
        let what = done.place.task.truncatedForDisplay(60)
        return arabic ? "حفظت «\(what)» باسم «\(name)». قول «يا شيف، \(name)» وأعملها تاني" + (asks.isEmpty ? "." : "، وهسألك بس: \(asks)")
            : "Saved “\(what)” as “\(name)”. Say “Hey Chef, \(name)” and I'll do it again" + (asks.isEmpty ? "." : ". I'll only ask: \(asks)")
    }

    /// The task with where its files were, when the model left that out. What changes from one time to the next does in a path, too.
    static func withPlaces(_ routine: Routine, _ places: [String], arabic: Bool) -> String {
        let text = places.map { place in routine.asks.reduce(place) { text, ask in ask.last.count < 3 ? text : text.replacingOccurrences(of: ask.last, with: "{\(ask.name)}") } }.joined(separator: "; ")
        return routine.task + (arabic ? " (مكان الملفات المرة اللي فاتت: " : " (where the files were last time: ") + text + ")"
    }

    // MARK: For the settings page

    public static func json<T: Encodable>(_ value: T) -> Any {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]
    }

    public static func read<T: Decodable>(_ value: Any?, _ kind: T.Type) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return value.flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { try? decoder.decode(kind, from: $0) }
    }

    /// Everything for the page, each with when it is due next.
    public func all() -> [String: Any] {
        let routines = (book?.routines ?? []).map { routine -> [String: Any] in
            var one = Self.json(routine) as? [String: Any] ?? [:]
            if routine.isOn, let next = routine.schedule?.next(after: Date()) { one["next"] = ISO8601DateFormatter().string(from: next) }
            return one
        }
        return ["routines": routines, "runs": Self.json(book?.runs ?? [])]
    }

    /// The user changed one on the page. A new schedule counts from now, not from times already past.
    public func edited(_ value: Any?) {
        guard let book, var routine = Self.read(value, Routine.self), let old = book.routines.first(where: { $0.id == routine.id }) else { return }
        if old.schedule != routine.schedule || !old.isOn && routine.isOn { routine.handled = Date() } else { routine.handled = old.handled }
        book.save(routine)
        changed()
    }

    public func remove(_ id: String) { book?.remove(id); changed() }

    // MARK: What the user's words are for

    public enum Route: Equatable, Sendable {
        case task
        case closePanel, keepPanel
        case save(name: String)
        /// The same while he still works on it.
        case saveWhenDone(name: String)
        /// The interrupted task: on with it, or not any more.
        case goOn, leaveIt
        case run(Routine, rest: String)
    }

    /// Asked before anything new starts.
    public func route(_ text: String, controller: AgentController) -> Route {
        let text = ChefName.without(text)
        guard !controller.phase.isBusy, controller.place?.team == nil || controller.place?.interrupted != nil else {
            return book != nil ? RoutineWords.nameToSave(text).map { .saveWhenDone(name: $0) } ?? .task : .task
        }
        if let panel = controller.panel, let order = RoutineWords.panelOrder(text, byName: panel.isResult || controller.panelCameItself) { return order == .close ? .closePanel : .keepPanel }
        if book != nil, let name = RoutineWords.nameToSave(text) { return .save(name: name) }
        // "Never mind" with nothing waiting: nothing to do either.
        if RoutineWords.leavesIt(text) { return .leaveIt }
        if controller.canGoOn {
            if RoutineWords.goesOn(text) { return .goOn }
        }
        return RoutineWords.match(text, in: book?.routines ?? []).map { .run($0.routine, rest: $0.rest) } ?? .task
    }

    /// The user's answer to a question about a value: the value, the suggestion for a yes, nil for a no.
    public static func answer(_ text: String, suggestion: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        switch SpokenOrder.of(SpokenWords.of(text), asked: true) {
        case .yes?: return suggestion.isEmpty ? nil : suggestion
        case .no?, .wait?: return nil
        case nil where SpokenOrder.letsGo(SpokenWords.of(text)): return nil
        default: return RoutineWords.value(text)
        }
    }
}
