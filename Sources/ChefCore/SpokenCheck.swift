/// Follows what the live voice says against the text it was given. Chef's state is the only truth: a sentence that isn't his is
/// stopped before it is heard, and he says his own with the voice of this computer.
struct SpokenCheck {
    enum Verdict { case unknown, same, other }

    /// Words that say something happened, or didn't. One of these that Chef didn't write is never let through.
    private static let claims: Set<String> = ["خلصت", "خلص", "خلصنا", "وقفت", "وقفنا", "بدات", "ابتديت", "بعت", "بعتت", "بعته", "بعتها", "مسحت", "حذفت", "دفعت", "حفظت", "عملت", "قفلت", "فتحت", "اتبعت", "اتمسح", "اتحذف", "اتدفع", "اتحفظ", "حجزت", "اتحجز", "اشتريت", "طلبت", "حولت", "تم", "مش", "مفيش", "ماعرفتش", "لم", "لن",
        "done", "finished", "stopped", "started", "sent", "deleted", "paid", "saved", "closed", "opened", "booked", "ordered", "bought", "transferred", "not", "never", "failed", "couldnt", "cant"]

    /// The signs in the name of a file, read aloud.
    private static let signs: Set<String> = ["اندرسكور", "اندر", "سكور", "دوت", "نقطه", "داش", "شرطه", "سلاش", "underscore", "dot", "dash", "slash", "at", "hyphen"]

    private let text: String
    /// The same scalar by scalar: `wanted`, `sure` and `rest` count in these.
    private let scalars: [Unicode.Scalar]
    private let words: [String]
    private let hasArabic: Bool, hasSigns: Bool
    private let textNumbers: SpokenNumbers
    /// Names in Latin letters ("Excel") may come back in Arabic ones ("إكسيل"): the sounds of each of them.
    private let latin: [[Character]]
    /// The letters of the text, `#` for a number (it can be said in many ways), and where each stands in it.
    private let wanted: [(letter: Unicode.Scalar, at: Int)]
    private var spoken: [Unicode.Scalar] = []
    private var row: [Double]
    private var counted = 0
    /// Letters of numbers and names that are said in another way than they are written. They are checked as words: "75" may be said after
    /// the word that follows it.
    private var inOtherWays = 0
    /// Up to here he certainly said it; whatever came after it may have been something else.
    private var sure = 0
    /// A no or a number was said wrongly: all of it has to be said again.
    private var isMisread = false, isAllSaid = false

    private(set) var now = Verdict.unknown
    /// How much of the text has been said, 0 to 1.
    private(set) var share = 0.0

    init(_ text: String) {
        self.text = text
        scalars = Array(text.unicodeScalars)
        words = LiveWords.plainly(text)
        hasArabic = words.contains(where: Self.isArabic)
        hasSigns = text.unicodeScalars.contains { ["_", ".", "-", "/", "\\", "@"].contains($0) }
        textNumbers = SpokenNumbers(text)
        latin = hasArabic ? words.filter { Self.isLatin($0.unicodeScalars.first!) }.map(Self.sounds) : []
        var wanted: [(letter: Unicode.Scalar, at: Int)] = []
        for (i, c) in scalars.enumerated() {
            if LiveWords.isDigit(c) || c == "%" || c == "$" || c == "€" {
                if wanted.last?.letter == "#" { wanted[wanted.count - 1].at = i } else { wanted.append(("#", i)) }
            } else if let letter = LiveWords.letter(c) { wanted.append((letter, i)) }
        }
        self.wanted = wanted
        row = wanted.reduce(into: [0]) { $0.append($0.last! + ($1.letter == "#" ? 0.5 : 1)) }
    }

    var said: String { Self.string(spoken[...]) }

    private static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    @discardableResult
    mutating func hear(_ more: String) -> Verdict {
        if now == .other { return now }
        spoken += more.unicodeScalars
        for letter in more.unicodeScalars.compactMap(LiveWords.letter) {
            counted += 1
            var next = row
            next[0] = row[0] + 1
            for (j, known) in zip(1..., wanted.lazy.map(\.letter)) {
                let isNumber = known == "#"
                // A name in Latin letters is often written down in Arabic ones: the words are compared below.
                let same = isNumber ? 0.1 : known == letter ? 0 : Self.isLatin(known) != Self.isLatin(letter) ? 0.4 : 1
                next[j] = min(min(row[j - 1] + same, row[j] + (isNumber ? 0.1 : 1)), next[j - 1] + (isNumber ? 0.5 : 1))
            }
            row = next
        }
        var best = 0
        for j in row.indices where row[j] <= row[best] { best = j }
        share = wanted.isEmpty ? 1 : Double(best) / Double(wanted.count)
        let before = sure
        if row[best] <= max(1, Double(counted) * 0.12) { sure = best }
        // The last word may be only half there.
        var whole = spoken[...]
        if let last = spoken.last, !last.properties.isWhitespace { whole = spoken[..<((spoken.lastIndex(of: " ") ?? -1) + 1)] }
        if isWrong(Self.string(whole), isOver: false) {
            sure = before
            now = .other
            return now
        }
        // "تم." is all of it: then it has to be exactly that.
        if counted < min(4, wanted.count) { return now }
        if wanted.count < 4 { now = row[best] < 1 ? .same : .other }
        else { now = row[best] <= max(2, Double(counted) * 0.3) + Double(inOtherWays) ? .same : .other }
        return now
    }

    /// The sentence is over: the last word is whole now, and nothing more comes that could make it right.
    @discardableResult
    mutating func end() -> Verdict {
        if now == .other || isWrong(said, isOver: true) { now = .other; return now }
        // Numbers take many letters, or few: they must not make it look as if the end was missing.
        let heard = LiveWords.plainly(said)
        if share < 1, isAllSaid, let last = heard.last, let end = words.last, heard.count * 4 >= words.count * 3, last == end || SpokenNumbers.isOne(end) && SpokenNumbers.isOne(last) {
            (share, sure) = (1, wanted.count)
        }
        return now
    }

    /// All of it has been said, as far as anybody can tell: Codex doesn't say so before somebody else speaks.
    var isWhole: Bool {
        guard now == .same else { return false }
        let heard = LiveWords.plainly(said)
        if share <= 0.97 {
            guard let last = heard.last, let end = words.last, last == end || SpokenNumbers.isOne(end) else { return false }
        }
        var copy = self
        return !copy.isWrong(said, isOver: true) && copy.isAllSaid && heard.count * 4 >= words.count * 3
    }

    /// The last word is one of the text, or the beginning of one: nothing says yet that it goes another way.
    var mayGoOn: Bool { LiveWords.plainly(said).last.map { last in words.contains { $0.hasPrefix(last) } } ?? false }

    private static func isLatin(_ c: Unicode.Scalar) -> Bool { c.isASCII && c.properties.isAlphabetic }
    private static func isArabic(_ word: String) -> Bool { word.unicodeScalars.first.map { ("\u{0621}"..."\u{064A}").contains($0) } ?? false }

    /// The same word, written a little differently at its end or with "and" before it: never another name ("محمد", "محمود") or month.
    private static func isNear(_ a: String, _ b: String) -> Bool {
        func isSoft(_ c: Character?) -> Bool { c == "ا" || c == "ه" || c == "و" || c == "ي" }
        guard isArabic(a), isArabic(b) else { return false }
        if a.count == b.count, a.count > 2, a.dropLast() == b.dropLast(), isSoft(a.last), isSoft(b.last) { return true }
        if a.count > 4 && b == "ا" + a || b.count > 4 && a == "ا" + b { return true }
        let stem = Self.stem(a)
        if stem.count > 4, stem == Self.stem(b), !(a.hasSuffix("ا") && b.hasSuffix("ه") || a.hasSuffix("ه") && b.hasSuffix("ا")) { return true }
        let (less, more) = a.count < b.count ? (a, b) : (b, a)
        return less.count > 2 && more.hasSuffix(less) && ["و", "ف", "ب", "ل", "ال", "وال", "بال", "لل", "عبد"].contains(String(more.dropLast(less.count))) || more == less + "الله"
    }

    private static let facts: Set<String> = ["الصبح", "الظهر", "العصر", "المغرب", "العشا", "بالليل", "الليل", "بكره", "امبارح", "النهارده", "ريال", "جنيه", "دولار", "درهم", "يورو", "دينار", "am", "pm", "today", "tomorrow", "yesterday", "dollars", "riyals", "pounds", "euros", "permanently"]
    private static let done = ["حذف", "مسح", "لغي", "لغا", "حجز", "دفع", "بعت", "ارسل", "نقل", "delet", "cancel", "remov", "book", "paid", "sent", "mov"]

    private func areNeighbours(_ first: String, _ second: String) -> Bool {
        func isSame(_ a: String, _ b: String) -> Bool { a == b || Self.isNear(a, b) || SpokenNumbers.isNumber(a) && SpokenNumbers.isNumber(b) }
        return zip(words, words.dropFirst()).contains { isSame($0, first) && isSame($1, second) }
    }

    /// "وتقييمه" is "تقييم". Never one for many ("المستند", "المستندات"), and no other name ("محمود", "محمودي").
    private static func stem(_ word: String) -> String {
        var word = word
        if let start = ["وال", "بال", "لل", "ال", "و", "ف", "ب", "ل"].first(where: { word.count > $0.count + 4 && word.hasPrefix($0) }) { word = String(word.dropFirst(start.count)) }
        if let end = ["ها", "ه"].first(where: { word.count > $0.count + 4 && word.hasSuffix($0) }) { word = String(word.dropLast(end.count)) }
        return word
    }

    /// The consonants of a word, the same for both kinds of letters.
    private static func sounds(_ word: String) -> [Character] {
        var out: [Character] = []
        var letters = Array(word)[...]
        while let c = letters.popFirst() {
            switch c {
            case "p" where letters.first == "h": out.append("f"); letters.removeFirst()
            case "x": out += ["k", "s"]
            case "b", "p", "ب": out.append("b")
            case "t", "ت", "ط", "ث": out.append("t")
            case "g", "j", "ج", "غ": out.append("g")
            case "d", "د", "ض", "ذ": out.append("d")
            case "r", "ر": out.append("r")
            case "s", "c", "z", "س", "ص", "ز", "ش": out.append("s")
            case "f", "v", "ف": out.append("f")
            case "k", "q", "ك", "ق": out.append("k")
            case "l", "ل": out.append("l")
            case "m", "م": out.append("m")
            case "n", "ن": out.append("n")
            default: break
            }
        }
        return out
    }

    private func isLatinName(_ word: String) -> Bool {
        isNamed(word) || ["ال", "بال", "لل", "وال", "و", "ب", "ل"].contains { word.count > $0.count + 1 && word.hasPrefix($0) && isNamed(String(word.dropFirst($0.count))) }
    }

    private func isNamed(_ word: String) -> Bool {
        let said = Self.sounds(word)
        return latin.contains { name in
            if said.isEmpty { return name.count <= 1 || word.count <= 2 }
            if name.isEmpty { return false }
            var row = [Int](repeating: 0, count: name.count + 1)
            for c in said {
                var corner = 0
                for j in 1...name.count { (corner, row[j]) = (row[j], c == name[j - 1] || c == "k" && name[j - 1] == "s" ? corner + 1 : max(row[j], row[j - 1])) }
            }
            return row[name.count] * 10 >= max(said.count, min(name.count, said.count + 2)) * 7
                || word.count <= 4 && said.count <= 2 && String(name).contains(String(said)) // letter by letter: "إكس إل إس إكس"
        }
    }

    /// "هفتح لك" is "هفتحلك", and the other way round, as the text has it.
    private func joined(_ spoken: [String]) -> [String] {
        var all: [String] = [], i = 0
        while i < spoken.count {
            let word = spoken[i]
            i += 1
            if words.contains(word) || word.unicodeScalars.contains(where: LiveWords.isDigit) { all.append(word); continue }
            if i < spoken.count, words.contains(word + spoken[i]) { all.append(word + spoken[i]); i += 1; continue }
            if let at = words.indices.dropLast().first(where: { words[$0] + words[$0 + 1] == word }) { all += [words[at], words[at + 1]] } else { all.append(word) }
        }
        return all
    }

    private mutating func isWrong(_ spokenText: String, isOver: Bool) -> Bool {
        let heard = joined(LiveWords.plainly(spokenText))
        var numbers = textNumbers
        var number: [String] = []
        inOtherWays = 0
        // Word for word what stands there can't be wrong, however its numbers are written.
        if heard.count <= words.count, heard.elementsEqual(words.prefix(heard.count)) {
            (isAllSaid, isMisread) = (heard.count == words.count, false)
            return false
        }
        var strange = 0, figures = 0
        func fits() -> Bool {
            guard numbers.fit(number) else { return false }
            number.removeAll()
            return true
        }
        var inTurn = 0
        for (at, word) in heard.enumerated() {
            inTurn += 1
            let isKnown = words.contains(word)
            if numbers.any, !number.isEmpty && SpokenNumbers.isUnit(word) || SpokenNumbers.isOne(word) && !(isKnown && SpokenNumbers.isUnit(word)) {
                number.append(word)
                inOtherWays += word.count
                continue
            }
            if !fits() { isMisread = true; return true }
            if isKnown { continue }
            let rest = String(word.dropFirst())
            // "فتحت" of "فتحتلك": who it is done for is still to come. Another word after it, and it is judged again.
            if !isOver, at == heard.count - 1, words.contains(where: { $0.count > word.count && $0.count <= word.count + 3 && $0.hasPrefix(word + "ل") }) { continue }
            if Self.claims.contains(word) || word.count > 3 && (word.first == "و" || word.first == "ف") && Self.claims.contains(rest) && !words.contains(rest) { return true }
            if words.contains(where: { Self.isNear($0, word) }) { continue }
            // "هفتح" of "هفتحلك": the rest of it may still come.
            if !isOver, at == heard.count - 1, word.count > 2, words.contains(where: { $0.count <= word.count + 3 && $0.hasPrefix(word) }) { continue }
            // Names in other letters; and now and then a tiny word.
            let isSign = Self.signs.contains(word)
            var isOtherWay: Bool
            if Self.isArabic(word) { isOtherWay = !latin.isEmpty && (isSign || isLatinName(word)) } else {
                if hasArabic { figures += 1 }
                isOtherWay = hasArabic && figures < 4 || isSign && hasSigns
            }
            if isOtherWay { inOtherWays += word.count; continue }
            // One word put in ("من 93 مراجعة، ووضاح") in the middle of what is read right, word after word, is a slip of the tongue. Only put in:
            // the words on both sides of it stand side by side in the text, so it takes the place of none. What was done, a "not", a
            // number, a day and a currency are never slips.
            if inTurn > 6, word.count > 3, !SpokenNumbers.isOne(word), !Self.facts.contains(word), !Self.done.contains(where: word.contains), at == heard.count - 1 ? !isOver : areNeighbours(heard[at - 1], heard[at + 1]) {
                inTurn = 0
                inOtherWays += word.count
                continue
            }
            if word.count > 3 { return true }
            strange += 1
            if strange > 1 + heard.count / 15 { return true }
        }
        if isOver && !fits() || numbers.hasOtherDecimals(spokenText) { isMisread = true; return true }
        isAllSaid = numbers.allSaid
        // Every "not" of the text has to be said, and no other one.
        let nots = LiveWords.negations(spokenText)
        var to = isOver && share > 0.97 ? scalars.count : sure > 12 ? wanted[sure - 12].at : 0
        while to < scalars.count, to > 0, !scalars[to - 1].properties.isWhitespace { to -= 1 }
        isMisread = nots > LiveWords.negations(text) || nots < LiveWords.negations(Self.string(scalars[..<to]))
        return isMisread
    }

    /// What is left of the text, from the next whole word on.
    var rest: String {
        if isMisread { return text }
        if sure >= wanted.count { return "" }
        var at = wanted[sure].at
        while at > 0, !scalars[at - 1].properties.isWhitespace { at -= 1 }
        return LiveWords.trimmed(Self.string(scalars[at...]))
    }
}
