import SwiftUI
import ChefCore

/// The routines and their records, for the app and for Settings.
@MainActor
final class RoutineStore: ObservableObject {
    static let shared = RoutineStore()
    let desk = RoutineDesk()
    @Published private(set) var routines: [Routine] = []
    /// Newest first.
    @Published private(set) var runs: [RoutineRun] = []
    var run: (Routine) -> Void = { _ in }

    private init() {
        desk.changed = { [weak self] in self?.load() }
        use(AgentOptions.folder)
    }

    func use(_ folder: URL) { desk.use(folder: folder.path); load() }

    func load() {
        routines = desk.book?.routines ?? []
        runs = (desk.book?.runs ?? []).reversed()
    }

    func edit(_ routine: Routine) { desk.edited(RoutineDesk.json(routine)) }
}

/// The routines in Settings: what each one does, when, what it may do without asking, and what it did so far.
struct SettingsRoutinesTab: View {
    @ObservedObject var store = RoutineStore.shared
    /// Which ones are open. (Pictures open the first.)
    @State var open: Set<String> = []
    @Environment(\.skin) private var skin

    var body: some View {
        if store.routines.isEmpty {
            Section {
                Text("No routines yet").font(.system(size: 15, weight: .semibold, design: skin.design))
                note("When Chef has finished a task well, say “save it as Monthly invoices”. Later “Hey Chef, monthly invoices” does it again, and he asks only about what changed, such as the month.")
                own("بعد مهمة ناجحة قول «احفظها باسم فواتير الشهر». وبعدها «يا شيف، فواتير الشهر».", 12).foregroundStyle(.secondary)
            }
            .onAppear { store.load() }
        } else {
            ForEach(store.routines) { routine in
                RoutineCard(store: store, routine: routine, isOpen: Binding(get: { open.contains(routine.id) }, set: { if $0 { open.insert(routine.id) } else { open.remove(routine.id) } }))
            }
        }
    }
}

private func note(_ text: String) -> some View { Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

/// The user's own words, on their own side.
private func own(_ text: String, _ size: CGFloat) -> some View {
    let isArabic = CalmWords.isArabic(text)
    return Text((isArabic ? "\u{200F}" : "") + text).font(.system(size: size)).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(isArabic ? .trailing : .leading).frame(maxWidth: .infinity, alignment: isArabic ? .trailing : .leading).textSelection(.enabled)
}

private struct RoutineCard: View {
    @ObservedObject var store: RoutineStore
    let routine: Routine
    @Binding var isOpen: Bool
    @State private var name = ""
    @State private var time = ""
    @State private var who = ""
    @State private var most = ""
    @State private var asksToDelete = false
    @Environment(\.skin) private var skin

    private var runs: [RoutineRun] { store.runs.filter { $0.routine == routine.id } }
    private func change(_ edit: (inout Routine) -> Void) { var new = routine; edit(&new); if new != routine { store.edit(new) } }
    private func part<Value>(_ path: WritableKeyPath<Routine, Value>) -> Binding<Value> { Binding(get: { routine[keyPath: path] }, set: { value in change { $0[keyPath: path] = value } }) }

    private static func when(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = Calendar.current.isDateInToday(date) ? "'today' HH:mm" : "EEE d MMM, HH:mm"
        return format.string(from: date)
    }
    private static func ending(_ run: RoutineRun) -> String {
        switch run.end {
        case .done?: return "done"
        case .failed?: return "didn't work"
        case .stopped?: return "stopped"
        case .missed?: return "missed, the Mac was off"
        case nil: return "not finished"
        }
    }

    private var summary: String {
        let next = routine.isOn ? routine.schedule?.next(after: Date()) : nil
        return (next.map { "Next: " + Self.when($0) } ?? "When you ask for it") + (runs.first.map { "   ·   Last: \(Self.when($0.started)), \(Self.ending($0))" } ?? "")
    }

    var body: some View {
        Section {
            SettingsToggleRow(title: routine.name, detail: summary, isOn: part(\.isOn))
            HStack(spacing: 8) {
                Button("Run now") { store.run(routine) }
                Button(isOpen ? "Close" : "Open") { withAnimation(.easeOut(duration: 0.2)) { isOpen.toggle() } }
                if isOpen { Button("Delete") { asksToDelete = true } }
            }
            if isOpen { details }
        }
        .onAppear(perform: fill)
        .onChange(of: routine) { fill() }
        .confirmationDialog("Delete “\(routine.name)”?", isPresented: $asksToDelete) {
            Button("Delete", role: .destructive) { store.desk.remove(routine.id) }
        } message: { Text("The routine and its records are deleted from this Mac.") }
    }

    private func fill() {
        name = routine.name
        time = routine.schedule.map { String(format: "%d:%02d", $0.hour, $0.minute) } ?? ""
        who = routine.recipients.joined(separator: ", ")
        most = routine.maxAmount.map { AnswerPanel.shown($0).replacingOccurrences(of: ",", with: "") } ?? ""
    }

    private func title(_ text: String) -> some View { Text(text).font(.system(size: 13, weight: .semibold, design: skin.design)).foregroundStyle(.secondary).padding(.top, 6) }

    @ViewBuilder private var details: some View {
        title("What it does")
        LabeledContent("Name") { TextField("Name", text: $name).labelsHidden().frame(width: 280).onSubmit(rename) }
        VStack(alignment: .leading, spacing: 6) {
            own(routine.task, 13)
            ForEach(Array(routine.steps.enumerated()), id: \.offset) { i, step in own("\(i + 1).  \(step)", 13).foregroundStyle(.secondary) }
            ForEach(Array(routine.asks.enumerated()), id: \.offset) { _, ask in note("Asks each time: \(ask.question)" + (ask.last.isEmpty ? "" : "   (last time: \(ask.last))")) }
        }
        title("When")
        GlowChoice(title: "Repeat", selection: Binding(get: { routine.schedule?.every }, set: { every in change { r in if let every { r.schedule = r.schedule ?? .init(every: every, hour: 9, minute: 0); r.schedule?.every = every } else { r.schedule = nil } } }),
                   options: [(nil, "Only when I ask"), (.day, "Daily"), (.week, "Weekly"), (.month, "Monthly")])
        if let schedule = routine.schedule {
            if schedule.every == .week {
                GlowMenu(title: "Day", selection: Binding(get: { schedule.weekday }, set: { day in change { $0.schedule?.weekday = day } }), options: ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"].enumerated().map { ($0 + 1, $1) })
            }
            if schedule.every == .month {
                GlowMenu(title: "Day of the month", selection: Binding(get: { schedule.day }, set: { day in change { $0.schedule?.day = day } }), options: (1...31).map { ($0, $0 == 31 ? "Last day" : "\($0)") })
            }
            LabeledContent("Time") { TextField("Time", text: $time, prompt: Text("9:00")).labelsHidden().frame(width: 90).onSubmit(setTime) }
            note("Chef Driver has to be open. A time that passed while the Mac was off is made up for within 12 hours. What he has to ask waits on the screen.")
        }
        title("Sending and paying")
        GlowChoice(title: "Before he sends or pays", selection: part(\.approval), options: [(.ask, "Stop and ask me"), (.limits, "Go ahead within limits")])
        if routine.approval == .limits {
            LabeledContent("Only to") { TextField("Allowed recipients", text: $who, prompt: Text("name@company.com, Sam Green")).labelsHidden().frame(width: 280).onSubmit(setLimits) }
            LabeledContent("Pay at most") { TextField("Pay at most", text: $most, prompt: Text("never")).labelsHidden().frame(width: 110).onSubmit(setLimits) }
            GlowMenu(title: "Currency", selection: Binding(get: { routine.currency.isEmpty ? "SAR" : routine.currency }, set: { c in change { $0.currency = c } }), options: ["SAR", "EGP", "USD", "EUR", "AED", "GBP"].map { ($0, $0) })
            HStack { note("He checks the recipient and the total on the screen itself. Anyone else, a higher amount, or something he can't read there: he stops and asks. Deleting and passwords always ask."); Spacer(minLength: 8) }
        }
        if hasUnsaved { Button("Save changes") { rename(); setTime(); setLimits() } }
        title("Records")
        if runs.isEmpty { note("It hasn't run yet.") }
        ForEach(runs.prefix(12)) { run in record(run) }
    }

    private var hasUnsaved: Bool {
        name.trimmingCharacters(in: .whitespaces) != routine.name || routine.schedule.map { String(format: "%d:%02d", $0.hour, $0.minute) != time } ?? false
            || routine.approval == .limits && (who != routine.recipients.joined(separator: ", ") || Double(most) != routine.maxAmount)
    }

    private func rename() { let text = name.trimmingCharacters(in: .whitespacesAndNewlines); if text.isEmpty { fill() } else { change { $0.name = text } } }

    private func setTime() {
        let parts = time.split(whereSeparator: { ":.".contains($0) }).compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard routine.schedule != nil, parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return fill() }
        change { $0.schedule?.hour = parts[0]; $0.schedule?.minute = parts[1] }
    }

    private func setLimits() {
        let list = who.split(whereSeparator: { ",،;".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let amount = Double(most.replacingOccurrences(of: ",", with: "")).flatMap { $0 > 0 ? $0 : nil }
        change { ($0.recipients, $0.maxAmount) = (list, amount); if $0.currency.isEmpty { $0.currency = "SAR" } }
        fill()
    }

    private func record(_ run: RoutineRun) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: run.end == .done ? "checkmark.circle.fill" : run.end == nil ? "pause.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(run.end == .done ? (skin.isCalm ? skin.accentWords : Look.mint) : skin.warning).font(.system(size: 13))
            VStack(alignment: .leading, spacing: 3) {
                Text("\(Self.when(run.started))   ·   \(Self.ending(run))" + (run.bySchedule ? "   ·   by itself" : "")).font(.system(size: 13, weight: .semibold, design: skin.design))
                if !run.values.isEmpty { own(run.values.values.sorted().joined(separator: ", "), 12.5).foregroundStyle(.secondary) }
                ForEach(Array(run.steps.enumerated()), id: \.offset) { _, step in own("• \(step)", 12.5).foregroundStyle(.secondary) }
                if !run.result.isEmpty { own(run.result, 12.5) }
                ForEach(Array(run.approved.enumerated()), id: \.offset) { _, ok in own((ok.inAdvance ? "Within the limits: " : "You said yes: ") + ok.question, 12).foregroundStyle(.secondary) }
            }
        }
    }
}
