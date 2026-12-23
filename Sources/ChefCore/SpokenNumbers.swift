import Foundation

/// The numbers of a text, and whether a number that was said in words is the one that stands there: 250 may be said as "متين وخمسين",
/// 10:30 as "عشرة ونص", 2026 as "twenty twenty-six" and a telephone number figure by figure.
struct SpokenNumbers {
    /// "8.1/10" is two numbers, "3/1/2027" is one.
    private static let writtenPattern = LivePattern(#"\d+[.٫]\d+(?=/\d+(?![\d/]))|\d+(?:[.,:/٫٬\-]\d+)*|[^\W\d_]+"#)

    private static let values: [String: Int] = [
        "صفر": 0, "واحد": 1, "واحده": 1, "احد": 1, "احدي": 1, "اتنين": 2, "اثنين": 2, "اثنان": 2, "اثنا": 2, "اثني": 2, "تلاته": 3, "تلات": 3, "تلت": 3, "ثلاثه": 3, "ثلاث": 3, "اربعه": 4, "اربع": 4, "خمسه": 5, "خمس": 5,
        "سته": 6, "ست": 6, "سبعه": 7, "سبع": 7, "تمانيه": 8, "تمن": 8, "تمان": 8, "ثمانيه": 8, "ثماني": 8, "ثمان": 8, "تسعه": 9, "تسع": 9, "عشره": 10, "عشر": 10, "حداشر": 11, "اتناشر": 12, "تلتاشر": 13, "تلاتاشر": 13,
        "اربعتاشر": 14, "خمستاشر": 15, "ستاشر": 16, "سبعتاشر": 17, "تمنتاشر": 18, "تسعتاشر": 19, "عشرين": 20, "عشرون": 20, "تلاتين": 30, "ثلاثين": 30, "اربعين": 40, "خمسين": 50, "ستين": 60, "سبعين": 70, "تمانين": 80, "ثمانين": 80, "تسعين": 90,
        "ميه": 100, "مايه": 100, "ميت": 100, "متين": 200, "ميتين": 200, "مايتين": 200, "الف": 1000, "الفين": 2000, "الاف": 1000, "تلاف": 1000, "مليون": 1000000, "مليونين": 2000000, "ملايين": 1000000,
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15,
        "sixteenth": 16, "seventeenth": 17, "eighteenth": 18, "nineteenth": 19, "twentieth": 20, "thirtieth": 30, "زيرو": 0, "zero": 0, "oh": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90, "hundred": 100, "thousand": 1000, "million": 1000000,
    ]
    /// "15/1" is said as "خمستاشر يناير". A month is a number of its own, never a part of another one.
    private static let months: [String: Int] = [
        "يناير": 1, "فبراير": 2, "مارس": 3, "ابريل": 4, "مايو": 5, "يونيو": 6, "يونيه": 6, "يوليو": 7, "يوليه": 7, "اغسطس": 8, "سبتمبر": 9, "اكتوبر": 10, "نوفمبر": 11, "ديسمبر": 12,
        "january": 1, "february": 2, "march": 3, "april": 4, "may": 5, "june": 6, "july": 7, "august": 8, "september": 9, "october": 10, "november": 11, "december": 12,
    ]
    /// Part of an hour, or of one: what it can stand for behind the point or the colon.
    private static let shares: [String: [String]] = ["نص": ["30", "5", "50"], "نصف": ["30", "5", "50"], "half": ["30", "5", "50"], "ربع": ["15", "25"], "الربع": ["15", "25"], "quarter": ["15", "25"], "تلت": ["20"], "ثلث": ["20"]]
    private static let units: Set<String> = ["في", "بالميه", "الميه", "المايه", "بالمايه", "percent", "دولار", "dollar", "dollars", "يورو", "euro", "euros", "سنت", "cent", "cents", "قرش", "and", "و", "فاصله", "فاصل", "point", "a", "شرطه", "على", "الساعه", "oclock"]
    private static let before = ["و", "ف", "ب", "ل", "ال", "وب", "ول", "وال", "بال", "لل"]

    private let written: [(digits: String, parts: [String])]
    /// Up to here they were said, each in its turn: no other number of the text takes its place. `half`: so many parts of the next one,
    /// like the "ten" of 10:30.
    private var at = 0, half = 0
    var any: Bool { !written.isEmpty }
    var allSaid: Bool { at >= written.count }

    private static func hasDigit(_ word: String) -> Bool { word.unicodeScalars.contains(where: LiveWords.isDigit) }
    private static func digits(_ text: String) -> String {
        text.unicodeScalars.filter(LiveWords.isDigit).map { String(Int($0.properties.numericValue ?? 0)) }.joined()
    }
    private static func short(_ digits: String) -> String {
        let rest = digits.drop { $0 == "0" }
        return rest.isEmpty ? "0" : String(rest)
    }

    /// Without the comma in 1,250.75.
    private static func withoutThousands(_ text: String) -> [Unicode.Scalar] {
        let all = Array(text.unicodeScalars)
        func isComma(_ i: Int) -> Bool { all[i] == "," || all[i] == "٬" }
        var at = all.firstIndex { !LiveWords.isDigit($0) } ?? all.count
        guard (1...3).contains(at) else { return all }
        var out = Array(all[..<at])
        while at + 3 < all.count, isComma(at), all[(at + 1)...(at + 3)].allSatisfy(LiveWords.isDigit), at + 4 == all.count || isComma(at + 4) || all[at + 4] == "." || all[at + 4] == "٫" {
            out += all[(at + 1)...(at + 3)]
            at += 4
        }
        return out + all[at...]
    }

    init(_ text: String) {
        var written: [(digits: String, parts: [String])] = []
        // Written in words ("منهم اتنين") they count, too.
        var group: [String] = []
        var isFigure = false // the word before was one in figures
        func close() {
            if !group.isEmpty, let n = Self.one(group[...]) { written.append((String(n), [String(n)])) }
            group.removeAll()
        }
        for match in Self.writtenPattern.matches(text) {
            if let first = match.whole.unicodeScalars.first, LiveWords.isDigit(first) {
                close()
                isFigure = true
                let parts = Self.withoutThousands(match.whole).split(omittingEmptySubsequences: false) { !LiveWords.isDigit($0) }
                written.append((Self.digits(match.whole) + (Self.isDecimal(match.whole) ? "." : ""), parts.map { part in Self.short(Self.digits(part.map(String.init).joined())) }))
                continue
            }
            let words = LiveWords.of(match.whole)
            guard words.count == 1, Self.value(words[0]) != nil else {
                let isHour = (group.isEmpty ? (isFigure ? written.last.flatMap { Int($0.digits) } : nil) : Self.one(group[...])).map { (1...12).contains($0) } ?? false
                isFigure = false
                close()
                // "عشرة ونص", "تلاتة إلا ربع" as they are written: said in the same words, they are the same.
                if words.count == 1, let share = Self.share(words[0]) { written.append((isHour ? "½:" : "½", [share[0]])) } else if words == ["الا"] { written.append(("الا", ["الا"])) }
                continue
            }
            if !group.isEmpty, Self.one((group + words)[...]) == nil { close() }
            group += words
        }
        close()
        self.written = written
    }

    private static func bare(_ word: String) -> String {
        before.lazy.filter { word.count > $0.count + 1 && word.hasPrefix($0) }.map { String(word.dropFirst($0.count)) }.first { plain($0) != nil || shares[$0] != nil } ?? word
    }

    private static func plain(_ word: String) -> Int? {
        if hasDigit(word) { return Int(digits(word)) } // also "15th"
        if let value = values[word] ?? months[word] { return value }
        // "تلتمية", "خمسمائة"
        for end in ["ميه", "مايه"] where word.count > end.count + 1 && word.hasSuffix(end) {
            let start = String(word.dropLast(end.count))
            if let hundreds = start == "ربع" ? 4 : values[start], (3...9).contains(hundreds) { return hundreds * 100 }
        }
        return nil
    }

    private static func value(_ word: String) -> Int? { plain(word) ?? plain(bare(word)) }
    private static func isMonth(_ word: String) -> Bool { months[word] != nil || values[word] == nil && months[bare(word)] != nil }
    private static func share(_ word: String) -> [String]? { shares[word] ?? shares[bare(word)] }

    private static func isDecimal(_ number: String) -> Bool {
        let plain = withoutThousands(number)
        let signs = plain.filter { !LiveWords.isDigit($0) }
        return signs.count == 1 && (signs.first == "." || signs.first == "٫") && LiveWords.isDigit(plain.last!)
    }

    /// "1.5" was said, and the text has no such number: "15" in it is another one.
    func hasOtherDecimals(_ saidText: String) -> Bool {
        Self.writtenPattern.matches(saidText).contains { match in
            guard let first = match.whole.unicodeScalars.first, LiveWords.isDigit(first), Self.isDecimal(match.whole) else { return false }
            let said = Self.withoutThousands(match.whole).split { !LiveWords.isDigit($0) }.map { Self.short(Self.digits($0.map(String.init).joined())) }
            return !written.contains { $0.parts == said }
        }
    }

    static func isNumber(_ word: String) -> Bool { value(word) != nil }
    static func isUnit(_ word: String) -> Bool { units.contains(word) }
    static func isOne(_ word: String) -> Bool { value(word) != nil || share(word) != nil || word == "الا" || units.contains(word) }

    /// One number out of these, when they are one: "two hundred fifty", "خمسة وعشرين".
    private static func one(_ said: ArraySlice<String>) -> Int? {
        if said.count == 1 { return value(said.first!) }
        var all = 0, now = 0
        for (i, word) in said.enumerated() {
            guard let n = value(word), !isMonth(word) else { return nil }
            // Figures are a number of their own, but for "12 ألف و430".
            if hasDigit(word) {
                let next = i + 1 < said.count ? value(said[said.startIndex + i + 1]) : nil
                guard n > 0, n < 1000, now == 0, all > 0 && word.hasPrefix("و") || next == 1000 || next == 1_000_000 else { return nil }
            }
            let tens = now % 100
            if n == 1000 || n == 1_000_000 {
                if all > 0, all < n { return nil }
                all += n * max(now, 1)
                now = 0
            } else if n == 2000 || n == 2_000_000 {
                if now > 0 || all > 0 { return nil }
                all = n
            } else if n == 100, now > 0, now < 100, !word.hasPrefix("و") { now *= 100 }
            else if i == 0 || now == 0 || n < 10 && now % 10 == 0 && tens != 10 || n >= 10 && n < 100 && tens == 0
                        || n >= 20 && n < 100 && tens > 0 && tens < 10 || n == 10 && tens > 0 && tens < 10 { now += n }
            else { return nil }
        }
        return all + now
    }

    /// Whether these words are numbers of the text, where the text has them.
    mutating func fit(_ words: [String]) -> Bool {
        let said = words.filter { !Self.units.contains($0) }
        if said.isEmpty { return true }
        if said.count > 14 {
            guard at < written.count, written[at].digits == said.map({ Self.value($0).map { String($0) } ?? "?" }).joined() else { return false }
            at += 1
            return true
        }
        guard let next = rest(said, from: 0, which: at, begun: half) else { return false }
        (at, half) = next
        return true
    }

    /// The words from `from` on are the numbers from `which` on, of which `begun` parts were said before. Returns where the text goes on.
    private func rest(_ said: [String], from: Int, which: Int, begun: Int) -> (at: Int, half: Int)? {
        if from == said.count { return (which, begun) }
        if which == written.count { return nil }
        if begun == 0 {
            for to in stride(from: said.count, to: from, by: -1) where Self.isRead(Array(said[from..<to]), written[which]) {
                if let next = rest(said, from: to, which: which + 1, begun: 0) { return next }
            }
        }
        // Only a part of it so far: "عشرة" of 10:30, before a word in between.
        let parts = written[which].parts
        guard parts.count > 1, begun < parts.count else { return nil }
        for to in stride(from: said.count, to: from, by: -1) where Self.one(said[from..<to]).map({ String($0) }) == parts[begun] {
            if let more = begun + 1 == parts.count ? rest(said, from: to, which: which + 1, begun: 0) : rest(said, from: to, which: which, begun: begun + 1) { return more }
        }
        return nil
    }

    private static func isRead(_ said: [String], _ number: (digits: String, parts: [String])) -> Bool {
        if number.digits == "الا" { return said == ["الا"] }
        // A half is only said as a half; behind an hour also as its minutes in figures ("10:30"). In words, "خمسة وتلاتين" is another number.
        if number.digits.hasPrefix("½") {
            guard said.count == 1 else { return false }
            guard value(said[0]) != nil else { return share(said[0])?[0] == number.parts[0] }
            return number.digits == "½:" && said[0].unicodeScalars.allSatisfy(LiveWords.isDigit) && short(digits(said[0])) == number.parts[0]
        }
        let parts = number.parts, last = said[said.count - 1]
        func says(_ words: ArraySlice<String>, _ part: String) -> Bool { one(words).map { String($0) } == part }
        // "سبعة ونص وخمسة", "سبعة ونص إلا خمسة"
        if let half = said.firstIndex(where: { share($0)?[0] == "30" }), half > 0, half < said.count - 1, parts.count == 2, says(said[..<half], parts[0]), let more = value(last) {
            return half == said.count - 2 && parts[1] == String(30 + more) || half == said.count - 3 && said[half + 1] == "الا" && parts[1] == String(30 - more)
        }
        // "تلاتة إلا ربع" is 2:45.
        if let less = said.firstIndex(of: "الا"), less > 0, less == said.count - 2 {
            guard let hour = one(said[..<less]), parts.count == 2, parts[0] == String(hour == 1 ? 12 : hour - 1) else { return false }
            return share(last)?.contains { String(60 - Int($0)!) == parts[1] } == true || value(last).map { String(60 - $0) } == parts[1]
        }
        if said.count > 1, let part = share(last), last.hasPrefix("و") || value(last) == nil, parts.count == 2, says(said.dropLast(), parts[0]), part.contains(parts[1]) { return true }
        if said.count == 1, value(last) == nil { return share(last)?.contains(parts[parts.count - 1]) == true }
        let hasMonth = said.contains(where: isMonth)
        // The month may come first, and the year in two pieces.
        func isDate(_ all: [String]) -> Bool {
            guard all.count > 1, hasMonth else { return false }
            return all.count == parts.count && all.sorted() == parts.sorted() || all.count == parts.count + 1 && all.count > 2 && isDate(all.dropLast(2) + [all.suffix(2).joined()])
        }
        /// `raw`: "000" of 1,250,000 is more than nothing.
        let isDecimal = number.digits.hasSuffix(".")
        func split(_ from: Int, _ groups: [String], _ raw: String) -> Bool {
            if from == said.count {
                // 1.5 is never 15.
                return !isDecimal && groups == [short(number.digits)] || groups == parts.dropLast() && parts.last == "0" /* five o'clock */ || groups == parts || isDate(groups) || !isDecimal && raw == number.digits
            }
            for to in stride(from: said.count, to: from, by: -1) {
                guard let value = one(said[from..<to]) else { continue }
                let isFigures = to == from + 1 && said[from].unicodeScalars.allSatisfy(LiveWords.isDigit)
                if split(to, groups + [String(value)], raw + (isFigures ? digits(said[from]) : String(value))) { return true }
            }
            return false
        }
        return split(0, [], "")
    }

    /// The numbers in what somebody said, in figures or words, each as large as it can be.
    static func all(in words: [String]) -> [Int] {
        var found: [Int] = [], i = 0
        while i < words.count {
            guard var number = value(words[i]) else { i += 1; continue }
            var to = i + 1
            while to < words.count, let more = one(words[i...to]) { (number, to) = (more, to + 1) }
            found.append(number)
            i = to
        }
        return found
    }
}
