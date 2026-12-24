import Foundation

/// Short orders that are heard and done on this computer, whatever voice is chosen.
public enum LiveOrder: Sendable { case stop, wait, no, goOn }

/// A pattern that is put together once.
struct LivePattern {
    private let regex: NSRegularExpression

    init(_ pattern: String) { regex = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive) }

    /// Each match in its place: the whole of it, and its first group.
    func matches(_ text: String) -> [(range: Range<String.Index>, whole: String, group: String)] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let group = match.numberOfRanges > 1 ? Range(match.range(at: 1), in: text).map { String(text[$0]) } : nil
            return (range, String(text[range]), group ?? "")
        }
    }

    func replace(_ text: String, most: Int = .max, _ with: (_ group: String) -> String) -> String {
        var out = "", from = text.startIndex
        for match in matches(text).prefix(most) {
            out += text[from..<match.range.lowerBound] + with(match.group)
            from = match.range.upperBound
        }
        return out + text[from...]
    }

    func split(_ text: String) -> [String] {
        var out: [String] = [], from = text.startIndex
        for match in matches(text) {
            out.append(String(text[from..<match.range.lowerBound]))
            from = match.range.upperBound
        }
        return out + [String(text[from...])]
    }
}

/// Comparing words: what the live voice heard with what the ears here heard, and what it says with what Chef gave it to say.
/// Texts are read scalar by scalar: a letter with its vowel mark is one `Character`, and would be no known letter.
public enum LiveWords {
    private static let name = LivePattern(#"^\W*(?:(?:يا|ي|هاي|hey|hi)\s+)?(?:شيف|شف|chef)\b[\s،,.:!؟?\-]*"#)

    public static func withoutName(_ text: String) -> String {
        let rest = trimmed(name.replace(text, most: 1) { _ in "" })
        return rest.isEmpty ? trimmed(text) : rest
    }

    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func isDigit(_ c: Unicode.Scalar) -> Bool { c.properties.generalCategory == .decimalNumber }

    static func isLetterOrDigit(_ c: Unicode.Scalar) -> Bool {
        switch c.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber: return true
        default: return false
        }
    }

    private static func plain(_ c: Unicode.Scalar) -> Unicode.Scalar {
        switch c {
        case "آ", "أ", "إ", "ٱ": return "ا"
        case "ى", "ئ": return "ي"
        case "ة": return "ه"
        case "ؤ": return "و"
        default:
            let low = c.properties.lowercaseMapping.unicodeScalars
            return low.count == 1 ? low.first! : c
        }
    }

    /// Vowel marks, and signs that only give a direction.
    private static func isNothing(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case "\u{064B}"..."\u{065F}", "\u{0670}", "\u{0640}", "\u{200E}", "\u{200F}", "'", "’": return true
        default: return false
        }
    }

    /// The letter as it is compared; nil for everything that is no letter or figure.
    static func letter(_ c: Unicode.Scalar) -> Unicode.Scalar? { !isNothing(c) && isLetterOrDigit(c) ? plain(c) : nil }

    static func of(_ text: String) -> [String] {
        var words: [String] = []
        var word = String.UnicodeScalarView()
        for c in text.unicodeScalars where !isNothing(c) {
            if isLetterOrDigit(c) { word.append(plain(c)) } else if !word.isEmpty { words.append(String(word)); word = .init() }
        }
        if !word.isEmpty { words.append(String(word)) }
        return words
    }

    private static let orders: [String: LiveOrder] = [
        "وقف": .stop, "اقف": .stop, "ستوب": .stop, "stop": .stop,
        "استني": .wait, "استنا": .wait, "استن": .wait, "wait": .wait,
        "لا": .no, "لاء": .no, "no": .no,
        "كمل": .goOn, "كملي": .goOn, "continue": .goOn,
    ]
    private static let around: Set<String> = ["يا", "شيف", "chef", "hey", "بقي", "خلاص", "طيب", "بس", "دلوقتي", "شويه", "please", "now", "اسكت", "كفايه"]

    /// An order said over the live voice, which the microphone may hear too: only when nothing else is left once `chefSays`
    /// is taken away, and never a word that he says himself.
    public static func order(_ heard: String, chefSays: String) -> LiveOrder? {
        let his = Set(of(chefSays)), words = of(heard)
        var found: LiveOrder?
        var other = 0
        for word in words where !his.contains(word) {
            if let order = orders[word] { if found == nil || found == .no { found = order } }
            else if !around.contains(word) { other += 1 }
        }
        // His own words come back a little wrong; more than one that nobody knows is talk.
        return other <= (words.contains(where: his.contains) ? 1 : 0) ? found : nil
    }

    private static let nots: Set<String> = ["لا", "لاء", "مش", "مفيش", "لم", "لن", "ليس", "بلاش", "ولا", "بدون", "غير", "no", "not", "never", "without", "nothing", "none"]
    private static let shortNot = LivePattern(#"\b(can|won|shan|\w+?)(?:n['’]t|['’]t)\b"#)
    private static let cannot = LivePattern("cannot")
    private static let shortVerb = LivePattern(#"(?<=\w)['’](ll|m|re|ve|d|s)\b"#)
    private static let noonSign = LivePattern(#"\b([ap])\.\s?m\b\.?"#)

    private static let written: [String: [String]] = [
        "علشان": ["عشان"], "انهارده": ["النهارده"], "برضه": ["برضو"], "دا": ["ده"], "دلوقت": ["دلوقتي"], "dr": ["doctor"], "mr": ["mister"], "gb": ["gigabytes"], "mb": ["megabytes"], "kb": ["kilobytes"], "kg": ["kilograms"], "km": ["kilometers"],
        "egp": ["egyptian", "pounds"], "usd": ["us", "dollars"], "ok": ["okay"],
    ]

    /// The words in one way of writing: "couldn't" is "could not", "ما فيش" and "مافيش" are "مفيش", "p.m." is "pm".
    static func plainly(_ text: String) -> [String] {
        var text = shortNot.replace(text) { verb in
            switch verb.lowercased() {
            case "wo", "won": return "will not"
            case "sha", "shan": return "shall not"
            case "ca": return "can not"
            case let verb: return verb + " not"
            }
        }
        text = cannot.replace(text) { _ in "can not" }
        text = shortVerb.replace(text) { end in
            switch end.lowercased() {
            case "ll": return " will"
            case "m": return " am"
            case "re": return " are"
            case "ve": return " have"
            case "d": return " would"
            default: return " is"
            }
        }
        text = noonSign.replace(text) { $0 + "m" }
        func endsSo(_ word: String) -> Bool { word.count > 2 && word.last == "ش" && word != "مش" }
        var words: [String] = []
        for word in of(text) {
            if let last = words.last, last == "ما" || last == "وما", endsSo(word) { words[words.count - 1] = last.dropLast() + word }
            else if let others = written[word] { words += others }
            else { words.append(word.count > 5 && word.hasPrefix("ما") && endsSo(word) ? "م" + word.dropFirst(2) : word) }
        }
        return words
    }

    /// How many times something is denied: "مش", "ما بعتش", "متبعتوش", "couldn't". A reading with one more or one less says the opposite.
    static func negations(_ text: String) -> Int {
        plainly(text).filter { full in
            let word = full.count > 2 && (full.first == "و" || full.first == "ف") && !nots.contains(full) ? String(full.dropFirst()) : full
            return nots.contains(word) || word.count > 4 && word.first == "م" && word.last == "ش"
        }.count
    }

    /// The same word, or one that was heard or written a little differently.
    static func near(_ one: String, _ other: String) -> Bool {
        if one == other { return true }
        let a = Array(one), b = Array(other), less = min(a.count, b.count)
        let most = less < 4 ? 0 : less < 6 ? 1 : 2
        if most == 0 || abs(a.count - b.count) > most { return false }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var corner = row[0]
            row[0] = i
            for j in 1...b.count { (corner, row[j]) = (row[j], min(min(row[j], row[j - 1]) + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))) }
        }
        return row[b.count] <= most
    }

    /// 0 to 1: how many words of `text` are in `other`, too.
    public static func share(_ text: String, _ other: String) -> Double {
        let words = of(text), known = of(other)
        return words.isEmpty ? 0 : Double(words.filter { w in known.contains { near(w, $0) } }.count) / Double(words.count)
    }

    /// "Only the old one", "all except…": the small words that matter most.
    private static let limits: Set<String> = ["بس", "فقط", "الا", "ماعدا", "عدا", "لو", "قبل", "بعد", "only", "except", "unless", "if", "before", "after"]

    /// The live reading of the same words, when it can be worked with; nil when the one from here is safer. The live one usually has
    /// the words better, but it can lose the beginning, a name or a number, stop before the end ("…but not to Mohamed"), run on, or add an
    /// order that nobody gave.
    public static func better(_ local: String, _ live: String) -> String? {
        let text = withoutName(live)
        let here = of(local), there = of(text)
        guard !there.isEmpty else { return nil }
        guard let end = here.last else { return text }
        func letters(_ words: [String]) -> Int { words.reduce(0) { $0 + $1.count } }
        if there.count < here.count && letters(there) * 10 < letters(here) * 9 || there.count * 3 > here.count * 4 + 3 { return nil }
        if share(local, text) < 0.6, alike(here, there) < 0.6 { return nil }
        if !there.suffix(2).contains(where: { near($0, end) }), alike(here.suffix(2), there.suffix(3)) < 0.4 { return nil }
        if here.filter(limits.contains).count != there.filter(limits.contains).count { return nil }
        if negations(local) != negations(text) || there.contains(where: { orders[$0] != nil && !here.contains($0) }) { return nil }
        return SpokenNumbers.all(in: here) == SpokenNumbers.all(in: there) ? text : nil
    }

    /// `text` without what was already done of it: nothing of it left, or the part that came after.
    static func without(_ text: String, _ done: String) -> String {
        let parts = withoutName(text).split(whereSeparator: \.isWhitespace).map(String.init)
        let known = of(done)
        if known.isEmpty { return text }
        var met = Set<String>()
        var seen = 0, same = 0, cut = 0
        for (i, part) in parts.enumerated() {
            let here = of(part)
            seen += here.count
            let ofIt = here.compactMap { word in known.first { near(word, $0) } }
            same += ofIt.count
            met.formUnion(ofIt)
            if !ofIt.isEmpty, Double(same) >= Double(seen) * 0.7, Double(met.count) >= Double(Set(known).count) * 0.6 { cut = i + 1 }
        }
        let rest = parts.dropFirst(cut).joined(separator: " ")
        if cut > 0, of(rest).count >= 2 { return rest }
        return cut > 0 || share(text, done) >= 0.7 ? "" : text
    }

    /// 0 to 1: how much of the shorter one is in the other, by pairs of letters.
    static func alike(_ a: some Sequence<String>, _ b: some Sequence<String>) -> Double {
        let first = Array(a.joined()), second = Array(b.joined())
        func pairs(_ all: [Character]) -> Set<String> { Set(zip(all, all.dropFirst()).map { String([$0, $1]) }) }
        let one = pairs(first), two = pairs(second)
        if one.isEmpty || two.isEmpty { return first == second ? 1 : 0 }
        return Double(one.intersection(two).count) / Double(min(one.count, two.count))
    }

    private static let sentenceEnd = LivePattern(#"(?<=[.!?؟…\n])\s+"#)
    private static let pieceEnd = LivePattern(#"(?<=[،,;:])\s+"#)

    private static let namedLink = LivePattern(#"!?\[([^\]\n]+)\]\((?:https?:|mailto:)(?:[^()\s]|\([^()\s]*\))*\)"#)
    private static let address = #"\b(?:https?://|www\.)[^\s<>"«»،؛)]*[^\s<>"«»،؛).,:;!?؟|*]"#
    private static let link = LivePattern(address)
    /// In brackets, or right after the name of what it leads to: that says enough. The words before it are the first group.
    private static let bracketed = LivePattern(#"[(<]"# + address + #"[)>]"#)
    private static let told = LivePattern(#"(?m)(?-i:((?:(?<=[^\s.!?؟][ \t])[A-Z][\w.]*[ \t]*:?|(?:^|(?<=\s))[A-Z][\w.]*[ \t]*:|(?:^|(?<=\s))(?:على|من|في|عن|on|from) (?!https?://|www\.)\S+|(?:^|(?<=\s))(?:ال)?(?:رابط|لينك)[ \t]*:?|(?:^|(?<=\s))link[ \t]*:)[ \t]*))"# + address)
    private static let bold = LivePattern(#"\*\*(?=\S)([^*\n]+?)(?<=\S)\*\*"#)
    private static let marks = LivePattern(#"(?m)`+|^[ \t]*(?:#{1,6}|[-*•])[ \t]+|^[ \t]*\|?[ \t:|-]*-{3}[ \t:|-]*$|^[ \t]*\|[ \t]*|\|[ \t]*$"#)
    private static let cells = LivePattern(#"[ \t]*\|[ \t]*"#)
    private static let gaps = LivePattern(#"(?m)[ \t]+(?=[،,؛;:!؟?]|\.(?:\s|$)|[ \t]|$)"#)
    private static let lines = LivePattern(#"\n{2,}"#)

    /// What is said of a text that was written to be read: no addresses and no signs of its form. They stay on the screen.
    public static func aloud(_ text: String, arabic: Bool) -> String {
        let told = Self.told.replace(bracketed.replace(namedLink.replace(text) { $0 }) { _ in "" }) { $0 }
        let named = link.replace(told) { _ in arabic ? "اللينك" : "the link" }
        let plain = cells.replace(marks.replace(bold.replace(named) { $0 }) { _ in "" }) { _ in arabic ? "، " : ", " }
        let said = trimmed(lines.replace(gaps.replace(plain) { _ in "" }) { _ in "\n" })
        return said.unicodeScalars.contains(where: isLetterOrDigit) || !text.unicodeScalars.contains(where: isLetterOrDigit) ? said : arabic ? "اللينك" : "the link"
    }

    /// The text as it is, without the signs of its form ("**", "- ", "# "), for a card.
    static func withoutForm(_ text: String) -> String { trimmed(marks.replace(bold.replace(text) { $0 }) { _ in "" }) }

    /// Line by line, and each ends like a sentence.
    static func sentences(_ text: String) -> [String] {
        text.split(separator: "\n").flatMap { sentenceEnd.split(trimmed(String($0))) }.filter { $0.unicodeScalars.contains(where: isLetterOrDigit) }
            .map { $0.last.map { ".!?؟…:،,".contains($0) } == true ? $0 : $0 + "." }
    }
    private static let asks = LivePattern(#"[?؟][\s"'»”*)\]]*(?:\([^)]*\))?[\s."'»”*)\]]*$"#)

    static func isQuestion(_ sentence: String) -> Bool { !asks.matches(sentence).isEmpty }

    /// The point of a long answer that is said (`aloud`): its first sentences, and a question at its end, which waits for the user.
    /// The rest is read.
    public static func short(_ text: String, arabic: Bool, most: Int = 170) -> String {
        guard text.unicodeScalars.count > most * 5 / 4 else { return text }
        let all = sentences(text)
        var said: [String] = []
        for sentence in all {
            if !said.isEmpty, (said + [sentence]).joined(separator: " ").unicodeScalars.count > most { break }
            said.append(sentence)
        }
        guard said.count < all.count else { return text }
        let question = all.dropFirst(said.count).suffix(2).last(where: isQuestion)
        return (said + [question ?? (arabic ? "والباقي مكتوب قدامك." : "The rest is on the screen.")]).joined(separator: " ")
    }

    /// Only the names of his agents: "Not sent: …" is no name.
    private static let label = LivePattern(#"^\s*(?:Basil|Pepper|Mango|Olive|Chef|ريحان|فلفل|مانجا|زيتون|شيف):\s+"#)
    /// "Basil: the table is ready": without who says it.
    static func withoutLabel(_ text: String) -> String { label.replace(text) { _ in "" } }

    /// Long texts in parts of a few sentences, so that each can be checked and nothing long hangs on one answer.
    public static func parts(_ text: String, most: Int = 320) -> [String] {
        func length(_ text: String) -> Int { text.unicodeScalars.count }
        func chunks(_ text: String) -> [String] {
            let all = Array(text.unicodeScalars)
            return stride(from: 0, to: all.count, by: most).map { from in
                var chunk = String.UnicodeScalarView()
                chunk.append(contentsOf: all[from..<min(from + most, all.count)])
                return String(chunk)
            }
        }
        var parts: [String] = []
        var now = ""
        for sentence in sentenceEnd.split(trimmed(text)) {
            for piece in length(sentence) <= most ? [sentence] : pieceEnd.split(sentence).flatMap({ length($0) <= most ? [$0] : chunks($0) }) {
                if !now.isEmpty, length(now) + length(piece) + 1 > most { parts.append(now); now = "" }
                now = now.isEmpty ? piece : now + " " + piece
            }
        }
        if now.unicodeScalars.contains(where: isLetterOrDigit) { parts.append(now) }
        return parts
    }
}

/// How long the live voice was open today, in a file of its own, so that a restart doesn't begin again at nothing.
@MainActor
public final class LiveUse {
    private struct Day: Codable { var date = "", seconds = 0.0, voiceBefore: String? }
    private let file: URL
    private let clock: () -> Date
    private var day: Day

    public init(folder: URL, clock: @escaping () -> Date = { Date() }) {
        file = folder.appendingPathComponent("live-use.json")
        self.clock = clock
        day = (try? JSONDecoder().decode(Day.self, from: Data(contentsOf: file))) ?? Day()
    }

    private var today: String {
        let now = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: clock())
        return String(format: "%04d-%02d-%02d", now.year ?? 0, now.month ?? 0, now.day ?? 0)
    }

    public var seconds: Double { day.date == today ? day.seconds : 0 }
    public var minutes: Int { max(0, Int((seconds / 60 - 0.01).rounded(.up))) }
    public func isOver(_ limitMinutes: Int) -> Bool { limitMinutes > 0 && seconds >= Double(limitMinutes * 60) }

    public func add(_ more: Double) {
        (day.date, day.seconds) = (today, seconds + max(0, more))
        save()
    }

    /// The voice that ChatGPT had before Chef asked for another one for a moment, and that other one, on two lines; kept here in case
    /// Chef ends in that moment.
    public var voiceBefore: String? { get { day.voiceBefore } set { day.voiceBefore = newValue; save() } }

    /// What became of the line, for when something is wrong: when it opened and why it ended, never what was said.
    public func note(_ text: String) {
        let diary = file.deletingLastPathComponent().appendingPathComponent("live-log.txt")
        let old = ((try? String(contentsOf: diary, encoding: .utf8)) ?? "").split(separator: "\n").suffix(199)
        try? (old.joined(separator: "\n") + (old.isEmpty ? "" : "\n") + "\(clock().formatted(.iso8601)) \(text)\n").write(to: diary, atomically: true, encoding: .utf8)
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(day).write(to: file, options: .atomic)
    }
}
