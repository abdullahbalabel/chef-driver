import Foundation

/// Words as they are compared: lower case, without vowel marks, and with the letters speech models mix up made one.
enum SpokenWords {
    static func of(_ text: String) -> [String] {
        var out = String.UnicodeScalarView()
        for scalar in text.lowercased().unicodeScalars {
            switch scalar {
            case "آ", "أ", "إ", "ٱ": out.append("ا")
            case "ى", "ی", "ې": out.append("ي")
            case "ة": out.append("ه")
            case "ک": out.append("ك")
            case "ڤ": out.append("ف")
            case "چ": out.append("ش")
            case "ـ", "'", "’": continue
            default:
                switch scalar.properties.generalCategory {
                case .nonspacingMark, .format: continue
                default: out.append(scalar)
                }
            }
        }
        return String(out).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

/// Chef's name at the start of what was said: "يا شيف" or "Hey Chef", in the spellings speech models give it. Only at
/// the start, so talk about a chef ("الشيف قال…", "the chef made…") doesn't call him.
public enum ChefName {
    private static let arabic: Set<String> = ["شيف", "شف", "شيفا", "شيفه", "شيفي", "شييف"]
    private static let latin: Set<String> = ["chef", "shef", "sheff", "schef", "shif", "shiff", "schiff", "sjef"]
    private static let calls: Set<String> = ["يا", "ي", "يه", "ايه", "اي", "هي", "هاي", "هيه", "يش", "ان", "hey", "hi", "hei", "hej", "ya", "yeah"]
    /// The call and the name heard as one word.
    private static let joined: Set<String> = Set(arabic.flatMap { ["ي" + $0, "يا" + $0] })
        .union(["اشيف", "تشيف", "تشف", "مشيف", "بيشف", "بيشيف", "ايشف", "ايشيف", "هشف", "هشيف", "هيشف", "هيشيف", "هايشف", "هايشيف", "حيشف", "تحيشف",
                "yashif", "yashifa", "yeshif", "yashef", "yachef", "aishif", "ashif", "heychef", "heyshif", "heyshef"])
    /// Too close to other words to count unless nothing else was said.
    private static let alone: Set<String> = ["شيف", "chef"]

    /// How many words the name takes at the start; 0 when he wasn't called.
    static func length(in words: [String]) -> Int {
        guard let first = words.first else { return 0 }
        if joined.contains(first) { return 1 }
        if words.count > 1, calls.contains(first), arabic.contains(words[1]) || latin.contains(words[1]) { return 2 }
        return words.count == 1 && alone.contains(first) ? 1 : 0
    }

    /// What the speech model is told to expect while he waits for his name.
    public static func hint(arabic: Bool) -> String { arabic ? "يا شيف" : "Hey Chef." }

    public static func called(_ text: String) -> Bool { length(in: SpokenWords.of(text)) > 0 }

    /// Nothing but his name.
    public static func isAlone(_ text: String) -> Bool { let words = SpokenWords.of(text); return !words.isEmpty && length(in: words) == words.count }

    /// Close enough to "Hey Chef" that a second look, with his name in mind, is worth it ("Pay shift", "Haysef"). The hint
    /// alone proves nothing: with it the model finds "Chef." in speech that has nothing to do with him.
    public static func isNear(_ text: String) -> Bool {
        let words = SpokenWords.of(text)
        // "نشيف", "بشيف". Not "شيف" with more after it: that is how "الشيف قال…" about a real chef sounds.
        if let first = words.first, ["يشوف", "ايشوف", "يشير"].contains(first) { return true }
        if let first = words.first, first.count <= 5, first.hasSuffix("شيف") || first.hasSuffix("شف"), !first.hasPrefix("ال"), !(["شيف", "شف"].contains(first) && words.count > 1), !["رشيف", "كشف", "ارشيف", "نشف", "رشف"].contains(first) { return true }
        let start = words.prefix(3).joined()
        return start.range(of: "^[a-z]{0,5}((sh|ch)[eiy][aeiy]{0,2}[fvp]|[sc][eiy][aeiy]{0,2}f)", options: .regularExpression) != nil
    }

    /// His name somewhere in it: while he speaks, his own words come before it.
    static func isInside(_ text: String) -> Bool { end(in: SpokenWords.of(text)) != nil }

    /// How many words there are up to the end of his name, the first time it is said.
    private static func end(in words: [String]) -> Int? {
        words.indices.first { i in length(in: Array(words[i...])) > (i > 0 && words.count - i == 1 && alone.contains(words[i]) ? 1 : 0) }.map { $0 + length(in: Array(words[$0...])) }
    }

    /// What was said after the name, whatever came before it.
    static func afterInside(_ text: String) -> String? { end(in: SpokenWords.of(text)).map { drop($0, from: text) } }

    /// What was said after the name; nil when he wasn't called.
    public static func after(_ text: String) -> String? {
        let count = length(in: SpokenWords.of(text))
        return count > 0 ? drop(count, from: text) : nil
    }

    /// The same when he is awake already and his name was heard as another word: "Yes, chief." is "Hey Chef". Never
    /// enough to wake him.
    static func afterMisheard(_ text: String) -> String? {
        let words = SpokenWords.of(text)
        if words.count > 1, calls.contains(words[0]) || words[0] == "yes", ["chief", "chiefs", "cheff", "sheaf", "jeff"].contains(words[1]) { return drop(2, from: text) }
        return nil
    }

    /// The same when it is certain that he was called, and only the "يا" got lost: "شيف احفظها".
    static func afterBareName(_ text: String) -> String? {
        let words = SpokenWords.of(text)
        guard let first = words.first else { return nil }
        // "نشوف. وصلت لفين": what the speech model makes of it when it expects short orders.
        if arabic.contains(first) || latin.contains(first) || words.count > 1 && ["نشوف", "يشوف", "ايشوف", "اشي", "يشي", "يشير", "نشيف", "بشيف"].contains(first) { return drop(1, from: text) }
        // "يا شيخ", "يا شير"
        return words.count > 1 && calls.contains(first) && words[1].hasPrefix("ش") && words[1].count <= 4 ? drop(2, from: text) : nil
    }

    /// "شيف احفظها" from somebody he is talking with already. `latin`: "Chef, save it" too, and not "Chef recipes" as something to look for.
    static func afterOwnName(_ text: String, latin alsoLatin: Bool) -> String? {
        let words = SpokenWords.of(text)
        guard words.count > 1, arabic.contains(words[0]) || alsoLatin && latin.contains(words[0]) else { return nil }
        return drop(1, from: text)
    }

    /// What is wanted, without his name in front of it.
    static func without(_ text: String) -> String { after(text) ?? afterOwnName(text, latin: true) ?? text }

    /// "…في فولدر شيف احفظها باسم": the end of the call, when it is certain already that he was called. The words after the name, when
    /// there are at least three that he isn't saying himself.
    static func afterBareName(_ text: String, whileHeSays spoken: String) -> String? {
        let words = SpokenWords.of(text), his = Set(SpokenWords.of(spoken))
        guard let at = words.firstIndex(where: { arabic.contains($0) || latin.contains($0) }), words[(at + 1)...].filter({ !his.contains($0) }).count >= 3 || at == 0 && words.count > 2 && !his.contains(words[1]) && !his.contains(words[2]) else { return nil }
        return drop(at + 1, from: text)
    }

    /// His name is the last thing in it, so what is wanted comes after this.
    public static func isAtEnd(_ text: String) -> Bool { afterInside(text) == "" }

    /// The last thing heard may be the first half of his name: "والتقرير يشي…".
    public static func isBeginning(_ text: String) -> Bool {
        let words = SpokenWords.of(text)
        guard let last = words.last else { return false }
        if !Set(["يشي", "يشير", "ياشي", "شيء", "شي"]).isDisjoint(with: words.suffix(4)) { return true }
        // The name without its "يا" isn't enough: his own words come back as anything ("Is that" as "شيف ذات"). It gets a second look.
        if words.contains(where: arabic.contains) { return true }
        return ["يش", "هاي", "hey"].contains(last) || last == "يا" || words.count > 1 && words[words.count - 2] == "يا" && last.hasPrefix("ش") && last.count <= 3
    }

    /// Nothing but something close to "Hey Chef" ("Haysef.", "Pay shift.").
    static func isOnlyNear(_ text: String) -> Bool {
        let words = SpokenWords.of(text)
        return words.count <= 2 && words.joined().range(of: "^[a-z]{0,5}((sh|ch)[eiy][aeiy]{0,2}[fvp]|[sc][eiy][aeiy]{0,2}f)[a-z]?$", options: .regularExpression) != nil
    }

    static func drop(_ count: Int, from text: String) -> String {
        // Cut the same number of words from the text as it was written.
        var rest = Substring(text), left = count
        while left > 0 {
            rest = rest.drop { !$0.isLetter && !$0.isNumber }
            let word = rest.prefix { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" || $0 == "ـ" }
            guard !word.isEmpty else { break }
            rest = rest.dropFirst(word.count)
            left -= 1
        }
        return String(rest.drop { !$0.isLetter && !$0.isNumber && !"\"“«(".contains($0) }).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Short things people say to somebody who works for them. The whole utterance has to be one of these: "stop" is an
/// order, "stop the music" is a task.
public enum SpokenOrder: Equatable, Sendable {
    case stop, wait, goOn, yes, no

    private static let fillers: Set<String> = Set(["يا", "شيف", "chef", "please", "لو", "سمحت", "من", "فضلك", "طيب", "بقي", "الان", "دلوقتي", "now", "hey", "just", "it", "كده", "ده", "دي"]).union(friendly)
    /// What people call Chef besides his name.
    static let friendly: Set<String> = ["باشا", "معلم", "معلمي", "ريس", "برنس", "صاحبي", "حبيبي", "غالي", "كبير", "نجم", "بيه", "فندم", "عم", "عمنا", "اسطي", "هندسه", "بطل", "سيدي"]
    private static let stopWords: Set<String> = ["وقف", "اقف", "قف", "وقفه", "وقفي", "اوقف", "توقف", "ستوب", "كنسل", "كفايه", "كفايا", "وف", "واف", "الغي", "الغيه", "الغاء", "stop", "cancel", "abort", "بطل"]
    /// What may stand around an order to stop without making it a task: "خلاص وقف اللي بتعمله", "stop what you're doing". Never a thing
    /// that could be stopped itself ("وقف الموسيقى").
    private static let aroundStop: Set<String> = ["خلاص", "خلص", "خالص", "هنا", "الشغل", "شغل", "المهمه", "اللي", "الي", "بتعمله", "بتعمليه", "انت", "كل", "حاجه", "فورا", "حالا", "بس", "بقي",
                                                  "right", "there", "here", "working", "everything", "what", "youre", "you", "are", "doing", "the", "task", "that", "this", "all"]
    private static let waitWords: Set<String> = ["استني", "استنه", "ستني", "ستنا", "ستان", "اصبر", "ثواني", "شويه", "استنا", "استن", "استنعي", "استنو", "استنوا", "لحظه", "ثانيه", "دقيقه", "انتظر", "wait", "hold", "on", "pause", "second", "moment", "a", "one"]
    private static let goOnWords: Set<String> = ["كمل", "كملي", "استمر", "تابع", "continue", "resume", "go", "on", "carry", "ahead", "keep", "going"]
    private static let yesWords: Set<String> = ["ايوه", "ايوا", "ايو", "اه", "نعم", "تمام", "ماشي", "موافق", "اوكي", "اوكيه", "اكيد", "ابعت", "ابعته", "ابعتها", "اعمل", "اعملها", "نفذ", "كمل", "صح",
                                                "ابدا", "ابدء", "ابدي", "يلا", "start", "begin", "yes", "yeah", "yep", "ok", "okay", "sure", "approve", "approved", "send", "do", "go", "ahead", "continue", "confirm", "confirmed"]
    private static let noWords: Set<String> = ["لا", "لاء", "لاا", "بلاش", "متعملش", "ماتعملش", "متبعتش", "ماتبعتش", "ارفض", "مش", "موافق", "no", "nope", "dont", "do", "not", "never", "cancel", "stop", "وقف", "الغي", "الغاء"]
    /// A "no" even when more follows ("لا، غير العنوان الأول").
    static let refusals: Set<String> = ["لا", "لاء", "بلاش", "مش", "متعملش", "ماتعملش", "متبعتش", "ماتبعتش", "no", "nope", "dont", "not", "never", "cancel", "stop", "وقف", "الغي", "استني", "wait"]

    /// Said alone these are too short for a speech model to be sure of, so it is told to expect them. After one of them it
    /// likes to write the next one as well, so no two here follow each other the way people say them ("لا لا، استنى").
    public static func hint(arabic: Bool) -> String { arabic ? "كمل. أيوه. وقف. استنى. لا." : "Go on. Yes. Stop. Wait. No." }

    /// The same while an interrupted task waits.
    public static func breakHint(arabic: Bool) -> String { arabic ? "سيبها. كمّل المهمة. يا شيف. كمّل." : "Leave it. Continue. Hey Chef. Go on." }

    /// The same when he asks whether his plan is right.
    public static func startHint(arabic: Bool) -> String { arabic ? "كمل. ابدأ. أيوه. استنى. لا." : "Go on. Start. Yes. Wait. No." }

    private static let noes: Set<String> = ["لا", "لاء", "لاا", "no", "nope"]
    /// "الكلمة هي مفتاح", "yes, orange": said with the word that approves, it is still only the word.
    static func goesWithTheWord(_ word: String) -> Bool {
        yesWords.contains(word) || ["الكلمه", "كلمه", "السر", "هي", "هو", "يا", "شيف", "chef", "the", "word", "is", "its", "it"].contains(word)
    }

    static func isOnlyNo(_ words: [String]) -> Bool { !words.isEmpty && words.allSatisfy(noes.contains) }
    /// A yes is among them, and no no.
    static func hasYes(_ words: [String]) -> Bool { !yesWords.isDisjoint(with: words) && refusals.isDisjoint(with: words) }

    /// "خلاص سيبك منها": the task isn't wanted any more.
    static func letsGo(_ words: [String]) -> Bool {
        let words = words.filter { !["يا", "شيف", "chef", "hey", "خلاص", "خلص", "خلصت", "خالص", "معلش", "طيب", "بقي", "لا", "بلاش", "no", "just", "please", "ok", "okay", "oh"].contains($0) }.joined(separator: " ")
        return ["سيبك منها", "سيبك منه", "سيبك من ده", "سيبك من دي", "سيبك من المهمه دي", "سيب الشغل", "سيب الموضوع", "سيب المهمه", "الغي المهمه", "مش عايز", "مش عايز اعملها", "سيبها", "سيبه", "انساها", "انسي الموضوع", "الغيها", "مش مهم", "مش عايزها", "مش عايزه", "leave it", "forget it", "forget about it", "drop it", "never mind", "nevermind"].contains(words)
    }

    /// Nothing but a sound while somebody thinks: "اممم".
    static func isOnlySound(_ words: [String]) -> Bool {
        !words.isEmpty && words.allSatisfy { $0 == "يعني" || $0.range(of: "^([اه]?م{2,}|ا+م+|ه+م+|u+h+m*|u+m+|h+m+|e+r+m*|m{2,})$", options: .regularExpression) != nil }
    }

    /// Said to somebody else in the room: "هنتعشى إيه يا جماعة". What people call Chef himself doesn't count.
    static func isToSomebodyElse(_ words: [String]) -> Bool {
        words.indices.contains { i in
            words[i] == "يا" && i + 1 < words.count && !friendly.contains(words[i + 1]) && !["رب", "ريت", "سلام", "اما", "دوب"].contains(words[i + 1])
                && ChefName.length(in: Array(words[i...])) == 0
        }
    }

    /// The first word of a change to a plan ("خليها نوفمبر", "no, make it March").
    static func isChange(_ all: [String]) -> Bool {
        // "لا لا، المباراة الساعة تسعة" is said to somebody in the room; "لا، نوفمبر" and "لا لا، خليها نوفمبر" are for him.
        let words = Array(all.drop { noes.contains($0) })
        if words.count < all.count, words.count == 1 { return true }
        return words.count > 1 && ["استني", "بدل", "غير", "خلي", "خليها", "خليه", "خليهم", "شيل", "زود", "ضيف", "قصدي", "اقصد", "حط", "حطها", "من", "بس", "ومن", "وخلي", "وزود", "وشيل", "وحط",
                            "wait", "actually", "i", "its", "make", "add", "instead", "remove", "skip", "without", "but", "change", "and"].contains(words[0])
    }

    /// "لا لا استنى أنا", "استنك": wait, with what the speech model hears behind it.
    private static func waiting(_ words: [String]) -> [String] {
        guard let at = words.firstIndex(where: { !noes.contains($0) }), words[at].hasPrefix("استن"), words[at].count <= 6,
              words[(at + 1)...].count <= 1, words[(at + 1)...].allSatisfy({ waitWords.contains($0) || ["انا", "انك", "انت", "شويه", "هنا", "بس", "ال", "الوق", "الوقت", "الوحيد"].contains($0) }) else { return words }
        return words[..<at] + ["استني"]
    }

    /// Nothing but "wait": counts while he works, also when nobody called him first.
    static func isOnlyWait(_ words: [String]) -> Bool { of(words, asked: false) == .wait && words.contains { $0.hasPrefix("استن") || $0 == "wait" || $0 == "انتظر" } }

    /// What is written to him while he works, when it is only an order.
    public static func written(_ text: String) -> SpokenOrder? {
        let words = SpokenWords.of(ChefName.without(text))
        return letsGo(words) ? .stop : of(words, asked: false)
    }

    /// "Stop" to a question that isn't about his plan: not only a no, he is to stop with everything. "Cancel" is a no.
    static func stopsAll(_ words: [String]) -> Bool { isOnlyStop(words) && Set(["cancel", "الغي", "الغيه", "الغاء"]).isDisjoint(with: words) }

    /// Nothing but "stop", the same way.
    static func isOnlyStop(_ words: [String]) -> Bool { of(words, asked: false) == .stop }

    /// To his plan only: words that are "ابدأ", "أيوه" or "كمل" heard a little wrong ("إبداع", "كمنا").
    static func isNearlyYes(_ words: [String]) -> Bool {
        let words = words.filter { !fillers.contains($0) }
        guard (1...2).contains(words.count) else { return false }
        return words.allSatisfy { word in yesWords.contains(word) || ["مشي", "ميشي", "قمنا", "ابداعي", "يبدا", "لبدا", "كمنا", "كمرا", "كملا", "كمال", "كامل", "كمله", "كملها", "كملت", "كمن", "ايهاو", "ايهوه", "ايهوا"].contains(word)
            || word.count >= 3 && word.hasPrefix("اب") && VoiceApproval.distance(Array(word), Array("ابدا")) <= 1 || word.count >= 4 && word.hasPrefix("اي") && VoiceApproval.distance(Array(word), Array("ايوه")) <= 1 }
    }

    /// `asked`: Chef waits for a yes or no, so "كمل" and "go ahead" are a yes.
    static func of(_ all: [String], asked: Bool) -> SpokenOrder? {
        // "يا بطل" is a friendly word, "بطل" is an order.
        let words = waiting(all.enumerated().filter { !fillers.contains($1) || $1 == "بطل" && ($0 == 0 || all[$0 - 1] != "يا") }.map(\.element))
        guard !words.isEmpty, words.count <= 6 else { return nil }
        func only(_ set: Set<String>) -> Bool { words.allSatisfy(set.contains) }
        if asked {
            // "لا لا استنى" is a no, whatever the question; "استنى" alone leaves it open.
            if words.contains(where: waitWords.contains), words.allSatisfy({ waitWords.contains($0) || noes.contains($0) }) { return words.contains(where: noes.contains) ? .no : .wait }
            if !refusals.isDisjoint(with: words) { return only(noWords) ? .no : only(waitWords) ? .wait : nil }
            return only(yesWords) ? .yes : nil
        }
        // "لا لا استنى", "no no stop"
        if let first = words.firstIndex(where: { !noes.contains($0) }), first > 0 { return of(Array(words[first...]), asked: false).flatMap { $0 == .wait || $0 == .stop ? $0 : nil } }
        if only(stopWords) || words.contains(where: stopWords.contains) && words.allSatisfy({ stopWords.contains($0) || aroundStop.contains($0) }) { return .stop }
        if only(waitWords), words != ["on"], words != ["a"], words != ["one"] { return .wait }
        return only(goOnWords) && !["on", "going", "ahead"].contains(words.joined(separator: " ")) ? .goOn : nil
    }
}

/// Something asked while he works that isn't a change to the work.
public enum SideQuestion {
    /// "وصلت لفين؟", "how far are you?"
    static func isProgress(_ all: [String]) -> Bool {
        let words = all.filter { !["يا", "شيف", "chef", "hey", "طيب", "طب", "بس", "كده", "دلوقتي", "لحد", "هو", "انت", "ها", "so", "now", "ok"].contains($0) }.joined(separator: " ")
        return ["وصلت لفين", "وصلت الفين", "وصلتي لفين", "وصلنا لفين", "وصلت فين", "وصلت لايه", "وصلت لحد فين", "فين", "خلصت", "خلصت ولا لسه", "خلصت ولا", "خلصت ايه", "خلصت كام", "فاضل ايه", "فاضل كام", "فاضل قد ايه", "فاضل كتير", "بتعمل ايه", "عملت ايه", "ايه الاخبار", "لسه كتير", "لسه شغال",
                "where are you", "how far are you", "how far", "hows it going", "how is it going", "what are you doing", "are you done", "are you finished", "are you done yet", "whats left", "what is left", "how much is left", "are you still working"].contains(words)
    }
    public static func isProgress(_ text: String) -> Bool { isProgress(SpokenWords.of(text)) }

    /// Any question: it changes nothing about the task, so it isn't added to it.
    static func isQuestion(_ text: String) -> Bool {
        let words = SpokenWords.of(ChefName.without(text)).drop { ["طيب", "طب", "هو", "هي", "هما", "بس"].contains($0) }
        // The speech model puts a question mark behind a correction, too: "رجع فواتير أكتوبر، لا، قصدي نوفمبر؟"
        guard !SpokenOrder.isChange(Array(words)), Set(["قصدي", "قصد", "اقصد", "لا", "mean"]).isDisjoint(with: words) else { return false }
        let first = words.first ?? ""
        if words.count <= 5, ["كام", "ايه", "فين", "امتي", "مين", "ليه", "ازاي"].contains(words.last ?? ""), !["شوف", "قول", "اعرف", "اكتب", "هات", "دور"].contains(first) { return true }
        return text.contains("؟") || text.contains("?") || ["ايه", "ليه", "فين", "امتي", "كام", "مين", "ازاي", "هل", "الساعه", "what", "why", "where", "when", "who", "how"].contains(first)
    }
}

/// How a question may be answered by voice. Paying and deleting need a word that is on the screen and changes every
/// time: a video, or somebody in the next room, can say "yes" but can't know it. So does anything not known to be
/// harmless. A click on the screen always works.
public struct VoiceApproval: Equatable, Sendable {
    /// The word to say, in Arabic and in English; nil when a plain yes will do.
    public let word: (arabic: String, english: String)?
    public private(set) var misses = 0

    /// After so many wrong tries only a click counts, so nobody can go through the words.
    static let maxMisses = 3

    public static func == (a: Self, b: Self) -> Bool { a.word?.arabic == b.word?.arabic && a.misses == b.misses }

    public init(question: String, previous: String? = nil) {
        guard Self.needsWord(question) else { word = nil; return }
        let asked = Set(SpokenWords.of(question))
        let choices = Self.words.filter { $0.arabic != previous && !asked.contains($0.english) && asked.isDisjoint(with: SpokenWords.of($0.arabic)) }
        word = choices.randomElement() ?? Self.words[0]
    }

    /// Easy to say, hard to mix up, not a teammate's name, and heard right in our tests with several voices.
    static let words: [(arabic: String, english: String)] = [
        ("برتقال", "orange"), ("مفتاح", "key"), ("مدرسة", "school"), ("تفاح", "apple"), ("شوكولاتة", "chocolate"), ("بطاطس", "potato"), ("طماطم", "tomato"), ("ليمون", "lemon"), ("تمساح", "crocodile"),
        ("فانوس", "lantern"), ("شمسية", "umbrella"), ("سمكة", "fish"), ("أسد", "lion"), ("جمل", "camel"), ("صابون", "soap"), ("كرسي", "chair"), ("قطة", "cat"),
    ]
    /// The same words as speech models write them when they take one language for the other.
    private static let alsoWritten: [String: [String]] = [
        "orange": ["اورنج", "اورانج"], "key": ["كي", "كيي"], "school": ["سكول"], "apple": ["ابل", "تفاحه"], "chocolate": ["شوكليت", "شوكلت", "شيكولاته"], "potato": ["بطاطا", "بوتيتو"], "tomato": ["توميتو"],
        "lemon": ["ليمن", "لمون"], "crocodile": ["كروكودايل"], "lantern": ["لانترن"], "umbrella": ["امبريلا"], "fish": ["فيش"], "lion": ["لايون"], "camel": ["كاميل"], "soap": ["سوب", "sope"], "chair": ["كورسي", "تشير"], "cat": ["كات"],
    ]

    /// What the speech model is told to expect while he asks: all the words, never which one is right.
    public static func hint(arabic: Bool) -> String {
        words.map { arabic ? $0.arabic : $0.english }.joined(separator: arabic ? "، " : ", ") + (arabic ? "، " : ". ") + SpokenOrder.hint(arabic: arabic)
    }

    /// Beginnings of English words, and roots anywhere in an Arabic one ("هدفع", "الحذف").
    private static let riskyStems = ["pay", "buy", "purchas", "checkout", "transfer", "money", "delet", "eras", "remov", "discard", "trash", "empty", "uninstall", "overwrit", "replac", "undone", "permanent", "password", "passcode"]
    private static let riskyRoots = ["دفع", "شراء", "شتري", "تحويل", "فلوس", "حذف", "مسح", "ازاله", "مهملات", "نهائي", "استبدال", "ريال", "جنيه", "دولار", "درهم", "باسورد", "السر", "تشغيل"]
    private static let riskyWords: Set<String> = ["order", "orders", "bin", "run", "format", "sar", "usd", "egp", "eur", "aed", "طلب", "الطلب"]
    private static let harmless: Set<String> = ["start", "ابدا", "send", "sends", "reply", "post", "publish", "submit", "submits", "open", "close", "save", "share", "ارسال", "ارسل", "ابعت", "تبعت", "يبعت", "ابعته", "ابعتها", "رد", "نشر", "انشر", "افتح", "اقفل", "حفظ", "احفظ", "مشاركه"]

    /// Whether a plain "yes" is not enough. When in doubt it isn't.
    public static func needsWord(_ question: String) -> Bool {
        if question.contains(where: "$€£¥﷼".contains) { return true }
        let words = SpokenWords.of(question)
        let isRisky = words.contains { word in riskyWords.contains(word) || riskyStems.contains(where: word.hasPrefix) || riskyRoots.contains(where: word.contains) }
        return isRisky || harmless.isDisjoint(with: words)
    }

    public enum Answer: Equatable, Sendable {
        case yes, no
        /// Not an answer, but something to do instead.
        case instead
        /// A yes without the right word.
        case wrongWord
        /// Too many wrong tries: only a click counts now.
        case clickOnly
    }

    public mutating func answer(_ text: String) -> Answer {
        let all = SpokenWords.of(text)
        let words = Array(all.dropFirst(ChefName.length(in: all)))
        guard let word else {
            switch SpokenOrder.of(words, asked: true) {
            case .yes: return .yes
            case .no: return .no
            default: return .instead
            }
        }
        if SpokenOrder.of(words, asked: true) == .no { return .no }
        guard misses < Self.maxMisses else { return .clickOnly }
        // The word, once or several times, with a few words around it ("الكلمة برتقال"); a "no" next to it is never a yes.
        let others = words.filter { !Self.isWord($0, word) }
        let isGuess = Self.words.contains { other in other.english != word.english && others.contains { Self.isWord($0, other) } }
        let found = others.count < words.count || words.count <= 3 && Self.isWord(words.joined(), word)
        // Any other word around it, and it may be talk in the room ("مفتاح العربية فين"): he asks for it again.
        if found, !isGuess, SpokenOrder.refusals.isDisjoint(with: words), others.count == words.count || others.allSatisfy(SpokenOrder.goesWithTheWord) { return .yes }
        if words.count > 4, !found { return .instead }
        // Only another of the words is a try at guessing. Anything else can't be right anyway: heard badly, or talk in the room.
        guard isGuess else { return .wrongWord }
        misses += 1
        return misses >= Self.maxMisses ? .clickOnly : .wrongWord
    }

    private static func isWord(_ said: String, _ word: (arabic: String, english: String)) -> Bool {
        same(said, SpokenWords.of(word.arabic)[0]) || same(said, word.english) || (alsoWritten[word.english] ?? []).contains(said)
    }

    /// The same word, with "ال" or one wrong letter in a longer word forgiven.
    static func same(_ said: String, _ wanted: String) -> Bool {
        let said = said.hasPrefix("ال") && said.count > 4 ? String(said.dropFirst(2)) : said
        if said == wanted { return true }
        // Another word is one letter away from these: "came in", "hair", "مدرس".
        guard wanted.count >= 5, !["camel", "chair", "مدرسه"].contains(wanted), abs(said.count - wanted.count) <= 1 else { return false }
        return distance(Array(said), Array(wanted)) <= 1
    }

    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in a.indices {
            var last = row[0]
            row[0] = i + 1
            for j in b.indices {
                let next = min(row[j + 1] + 1, row[j] + 1, last + (a[i] == b[j] ? 0 : 1))
                last = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }
}

/// An open conversation: decides what each thing heard means. The app turns speech into text on this computer and asks
/// here; words that aren't for Chef are answered with `.ignore` and forgotten, and nothing of them goes to a model.
public final class OpenTalk {
    public enum Order: Equatable, Sendable {
        /// Not for Chef.
        case ignore
        /// He was called, or told to wait: stand still and listen.
        case listen
        /// A new task, or a change to the one he works on.
        case ask(String)
        case stop, goOn
        /// The answer to his question.
        case approve, decline
        /// Not the word on the screen; show how to answer. `clickOnly` when voice no longer counts.
        case tryAgain(clickOnly: Bool)
        /// Something was said while his question is open that is neither an answer nor clearly for him: the question stays, and
        /// he shows that he heard it.
        case unclear
    }

    /// Always listening for the name. Otherwise the user switched the microphone on, and everything is meant for Chef.
    public var always = false
    /// Chef works on something.
    public var busy = false
    public internal(set) var approval: VoiceApproval?
    /// What he asked last, and how many questions there were.
    private(set) var question = "", questions = 0
    var awakeUntil = Date.distantPast
    /// He was told to wait, so he waits longer than for a name alone.
    public internal(set) var waits = false
    /// For how long, when nothing else is said.
    public internal(set) var waitsFor: TimeInterval = 30
    private var lastWord: String?
    /// The question is whether his plan is right. Nothing risky happens by a yes, so it may come while he is still reading it out.
    public private(set) var asksAboutPlan = false
    public static let planQuestion = "Start with this plan?"
    /// The same question as he says it: without any word that would count as an answer when the microphone hears it.
    public static func planQuestionAloud(arabic: Bool) -> String { arabic ? "تحب أمشي كده؟" : "Is that all right?" }

    /// How long he goes on listening without his name: after an answer, and in the same breath while he works.
    static let afterAnswer: TimeInterval = 8, sameBreath: TimeInterval = 4, afterName: TimeInterval = 8
    /// A shorter silence than this between two things said: the same person goes on with the same thing.
    static let oneBreath: TimeInterval = 4
    /// The last words were for him.
    var wasForHim = false
    /// He woke up because of a "wait" without his name, and until when he had been awake before that.
    private var wokeToWait: Date?
    /// Nobody called him by his name: he woke up for a "wait" or "stop" that may be for somebody else.
    public var wokeWithoutName: Bool { wokeToWait != nil }
    /// He asks for a value ("Which month?"): a no or "never mind" is an answer too.
    public var wantsValue = false { didSet { if wantsValue, !oldValue { questions += 1 } } }
    /// That question, and what he proposes.
    public var valueQuestion = "", suggestion = ""
    /// When he was done, or done speaking.
    private(set) var quietSince: Date?
    var isWokenToWait: Bool { wokeToWait != nil }

    /// What the speech recognizer should expect now. Never the words that approve paying and deleting.
    public var expected: [String] {
        func words(_ hint: (Bool) -> String) -> [String] { [hint(true), hint(false)].flatMap { $0.components(separatedBy: CharacterSet(charactersIn: ".،,؟?")) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        guard let approval else { return words(ChefName.hint) + words(SpokenOrder.hint) }
        return words(ChefName.hint) + (approval.word != nil ? ["لا", "No"] : words(SpokenOrder.startHint) + words(SpokenOrder.hint))
    }
    /// A plain answer may come now.
    public var expectsAnswer: Bool { approval.map { $0.word == nil } ?? false }

    /// The word on the screen and nothing else: there is no more to wait for.
    public func isTheWord(_ text: String) -> Bool {
        guard var question = approval, question.word != nil, SpokenWords.of(text).count <= 3 else { return false }
        return question.answer(text) == .yes
    }

    public init() {}

    /// Whether words count without the name now.
    public func isAwake(at now: Date = Date()) -> Bool { !always || approval != nil || now < awakeUntil }

    /// Seconds he stays awake from now on.
    public func awakeFor(at now: Date = Date()) -> TimeInterval { max(0, awakeUntil.timeIntervalSince(now)) }

    /// Chef finished, or finished speaking: the user may answer without calling him again.
    public func answered(at now: Date = Date()) { (awakeUntil, quietSince) = (max(awakeUntil, now + Self.afterAnswer), now) }

    /// The first moment of something said while he sleeps, or while he speaks himself (`chefSays`): is it his name?
    public func hears(_ start: String, chefSays: String? = nil, at now: Date = Date()) -> Bool {
        let called = chefSays.map { ChefName.isInside(start) && !Self.mentionsHim($0) } ?? (ChefName.called(start) && SpokenWords.of(start) != ["chef"]) // what the model makes of any talk about a chef
        if called { (awakeUntil, wokeToWait) = (now + Self.afterName, nil) }
        else if chefSays == nil, always, busy, !isAwake(at: now), SpokenOrder.isOnlyWait(SpokenWords.of(start)) || SpokenOrder.isOnlyStop(SpokenWords.of(start)) {
            (wokeToWait, awakeUntil) = (awakeUntil, now + Self.afterName)
            return true
        }
        return called
    }

    /// Whether Chef is saying his own name aloud.
    private static func mentionsHim(_ spoken: String) -> Bool { SpokenWords.of(spoken).contains { $0.hasSuffix("شيف") || $0 == "chef" } }

    public func sleep() { awakeUntil = .distantPast }

    /// He asks something. Returns how it can be answered by voice.
    @discardableResult
    public func asks(_ question: String) -> VoiceApproval {
        let next = VoiceApproval(question: question, previous: lastWord)
        lastWord = next.word?.arabic ?? lastWord
        approval = next
        (self.question, questions) = (question, questions + 1)
        asksAboutPlan = question == Self.planQuestion
        return next
    }

    /// The question is gone: answered by a click, or no longer needed.
    public func askedNoMore(at now: Date = Date()) {
        guard approval != nil else { return }
        approval = nil
        awakeUntil = max(awakeUntil, now + Self.sameBreath)
    }

    private static let clearYes: Set<String> = ["ايوه", "ايوا", "نعم", "تمام", "ماشي", "موافق", "اوكي", "ابدا", "ابدء", "ابدي", "يلا", "start", "begin", "yes", "yeah", "yep", "ok", "okay"]
    /// He reads "4" as a word.
    private static let numbers: [String: [String]] = ["1": ["واحد", "واحده", "one"], "2": ["اتنين", "اثنين", "خطوتين", "two"], "3": ["تلاته", "تلات", "ثلاث", "ثلاثه", "three"], "4": ["اربعه", "اربع", "four"], "5": ["خمسه", "خمس", "five"],
                                                      "6": ["سته", "ست", "six"], "7": ["سبعه", "سبع", "seven"], "8": ["تمانيه", "تمن", "ثمانيه", "ثماني", "eight"], "9": ["تسعه", "تسع", "nine"], "10": ["عشره", "عشر", "ten"], "11": ["حداشر"], "12": ["اتناشر"]]
    private static let clearNo: Set<String> = ["لا", "لاء", "لاا", "بلاش", "وقف", "no", "nope", "stop", "cancel"]

    /// A short, clear yes or no to his plan in the middle of his own words (`chefSays`), which the microphone hears too: true,
    /// false, or nil. A word he says himself is never an answer, and neither is one that comes with others.
    public func answers(_ text: String, chefSays: String) -> Bool? {
        guard asksAboutPlan, approval != nil else { return nil }
        let said = SpokenWords.of(chefSays), words = SpokenWords.of(text)
        let his = Set(said + said.flatMap { Self.numbers[$0] ?? [] })
        func isAnswer(_ word: String) -> Bool { !his.contains(word) && (Self.clearYes.contains(word) || Self.clearNo.contains(word)) }
        // His own words come back a letter or two off, or cut in two; an answer has to be heard exactly.
        func isHis(_ word: String) -> Bool {
            his.contains(word) || !isAnswer(word) && his.contains { known in
                let short = min(word.count, known.count)
                return short >= 3 && (known.hasPrefix(word) || word.hasPrefix(known)) || short >= 4 && (known.hasSuffix(word) || VoiceApproval.distance(Array(word), Array(known)) <= (short >= 5 ? 2 : 1))
            }
        }
        guard let at = words.firstIndex(where: isAnswer) else { return nil }
        var left = words.filter { !isHis($0) }
        // Some of his may be beyond recognition, when it is clear that he is in there. Never the word right after the answer:
        // "ابدأ بالتقرير" is more than a yes.
        if words.count - left.count >= 1 {
            let before = words[..<at].filter { !isHis($0) }
            let next = at + 1 < words.count ? words[at + 1] : nil
            let after = words.dropFirst(at + 2).filter { !isHis($0) && !isAnswer($0) }
            guard next.map({ isAnswer($0) || his.contains($0) || !"بل".contains($0.first!) && isHis($0) || SpokenOrder.of([$0], asked: true) != nil }) ?? true, before.count <= 1, after.count <= 2 else { return nil }
            left.removeAll { before.contains($0) || after.contains($0) }
        }
        guard left.count <= 4 else { return nil }
        switch SpokenOrder.of(left, asked: true) {
        case .yes? where left.contains(where: Self.clearYes.contains): return true
        case .no? where left.contains(where: Self.clearNo.contains): return false
        default: return nil
        }
    }

    /// `called`: the name was already heard at the start of these words, even if the final text spells it differently.
    /// `open`: he was awake when these words began.
    /// `chefSays`: what Chef is saying aloud right now, or was when these words began; nil when he was quiet.
    /// `justSaid`: what he had only just finished saying when these words began.
    /// `gap`: seconds of silence between what was heard last and these words. Whoever only took a breath still talks to him,
    /// also when his question came up in the meantime.
    public func heard(_ text: String, called: Bool = false, open: Bool = false, chefSays: String? = nil, justSaid: String? = nil, gap: TimeInterval? = nil, at now: Date = Date()) -> Order {
        waitsFor = 30
        if !called, chefSays == nil, let justSaid, isTail(text, of: justSaid) { return .ignore }
        if let before = wokeToWait {
            wokeToWait = nil
            waitsFor = 12 // nobody called him, so it may have been for somebody else
            // "استنى يا محمد": it went on, and wasn't for him.
            guard ChefName.after(text) != nil || SpokenOrder.isOnlyWait(SpokenWords.of(text)) || SpokenOrder.isOnlyStop(SpokenWords.of(text)) else { awakeUntil = before; return .ignore }
        }
        let goesOn = goesOn(after: gap)
        let order = meaning(of: text, called: called, open: open || goesOn, chefSays: chefSays, goesOn: goesOn, at: now)
        if waitsFor == 12, order == .listen { awakeUntil = min(awakeUntil, now + waitsFor) }
        switch order {
        case .ask, .listen: wasForHim = true
        case .ignore where SpokenOrder.isOnlySound(SpokenWords.of(text)): break // still thinking
        default: wasForHim = false
        }
        return order
    }

    func goesOn(after gap: TimeInterval?) -> Bool { wasForHim && gap.map { $0 < Self.oneBreath } ?? false }

    /// What comes after his name; nil when it isn't in there.
    func wordsAfterName(in text: String, called: Bool, open: Bool, chefSays: String?, at now: Date) -> String? {
        var rest = ChefName.after(text)
        // The end of his own sentence may come before the name.
        if rest == nil, let chefSays, called || !Self.mentionsHim(chefSays) { rest = ChefName.afterInside(text) ?? (called ? ChefName.afterBareName(text) ?? ChefName.afterBareName(text, whileHeSays: chefSays) ?? Self.withoutEcho(text, of: chefSays) : nil) }
        if rest == nil, chefSays == nil, called || open || isAwake(at: now) { rest = ChefName.afterMisheard(text) ?? (called && ChefName.isOnlyNear(text) ? "" : nil) }
        if rest == nil, called { rest = ChefName.afterBareName(text) }
        if rest == nil, chefSays == nil, open || isAwake(at: now) { rest = ChefName.afterOwnName(text, latin: always) }
        return rest
    }

    private func meaning(of text: String, called: Bool, open: Bool, chefSays: String?, goesOn: Bool, at now: Date) -> Order {
        waits = false
        if let chefSays, let yes = answers(text, chefSays: chefSays) {
            approval = nil
            awakeUntil = now + (yes ? Self.sameBreath : Self.afterAnswer)
            return yes ? .approve : .decline
        }
        let rest = wordsAfterName(in: text, called: called, open: open, chefSays: chefSays, at: now)
        let named = rest != nil || called
        let words = (rest ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
        if let chefSays {
            // The microphone hears him too. Only his name gets through, and never when he said it himself.
            // A yes that comes out of the loudspeaker is never a yes.
            guard rest != nil, called || !Self.isEcho(text, of: chefSays) else { return .ignore }
            awakeUntil = now + Self.afterName
            if var question = approval, !asksAboutPlan {
                switch question.answer(words) {
                case .no: break
                case .instead where !words.isEmpty: break
                default: return .listen
                }
            }
        }
        guard named || open || isAwake(at: now) else { return .ignore }
        let plain = SpokenWords.of(words)
        guard !plain.isEmpty else {
            guard named else { return .ignore }
            awakeUntil = now + Self.afterName
            return .listen
        }
        if SpokenOrder.isOnlySound(plain) { // he is still thinking about what to say
            awakeUntil = max(awakeUntil, now + Self.afterName)
            return named ? .listen : .ignore
        }
        if always, rest == nil, !called, SpokenOrder.isToSomebodyElse(plain) { return .ignore }
        // About the work, not an answer: the question stays.
        if SideQuestion.isProgress(plain) || approval != nil && RoutineWords.nameToSave(words) != nil { awakeUntil = now + Self.afterAnswer; return .ask(words) }
        if approval != nil, SpokenOrder.letsGo(plain) || SpokenOrder.of(plain, asked: true) == .wait {
            guard SpokenOrder.of(plain, asked: true) == .wait else { approval = nil; awakeUntil = now + Self.afterAnswer; return .decline }
            (awakeUntil, waits) = (now + 30, true)
            return .listen
        }
        if busy, approval != nil, !asksAboutPlan, SpokenOrder.stopsAll(plain) { approval = nil; awakeUntil = now + Self.afterAnswer; return .stop }
        if var question = approval {
            let answer = question.answer(words)
            approval = question
            switch answer {
            case .yes: approval = nil; awakeUntil = now + Self.sameBreath; return .approve
            case .no: approval = nil; awakeUntil = now + Self.afterAnswer; return .decline
            case .wrongWord: return .tryAgain(clickOnly: false)
            case .clickOnly: return .tryAgain(clickOnly: true)
            case .instead where asksAboutPlan && SpokenOrder.isNearlyYes(plain): approval = nil; awakeUntil = now + Self.sameBreath; return .approve
            case .instead:
                // Talk in the room while a question is open: without his name it changes nothing.
                guard named || !always || goesOn || asksAboutPlan && SpokenOrder.isChange(plain) else { return .unclear }
                approval = nil
            }
        }
        if wantsValue { awakeUntil = max(awakeUntil, now + 30); return .ask(words) }
        if busy, SpokenOrder.letsGo(plain) { return .stop }
        if busy, SpokenOrder.isOnlyNo(plain) { (awakeUntil, waits) = (now + 30, true); return .listen }
        awakeUntil = now + (busy ? Self.sameBreath : Self.afterAnswer)
        switch SpokenOrder.of(plain, asked: false) ?? Self.orderAfterSomeName(plain) {
        case .stop where busy: return .stop
        case .wait where busy: (awakeUntil, waits) = (now + 30, true); return .listen
        case .goOn where busy: return .goOn
        case .stop, .wait: return chefSays == nil ? .ignore : .listen // "wait" to somebody who only talks: be quiet
        default: return .ask(words)
        }
    }

    /// "نشيف استنى": he is awake already, so before an order anything that ends like his name is his name.
    static func orderAfterSomeName(_ words: [String]) -> SpokenOrder? {
        guard let name = words.prefix(2).firstIndex(where: { word in ["شيف", "شف", "chef", "shif"].contains(where: word.hasSuffix) }) else { return nil }
        return SpokenOrder.of(Array(words[(name + 1)...]), asked: false)
    }

    /// Without the words at the start that he said himself.
    private static func withoutEcho(_ heard: String, of spoken: String) -> String {
        let known = Set(SpokenWords.of(spoken))
        return ChefName.drop(SpokenWords.of(heard).prefix(while: known.contains).count, from: heard)
    }

    /// How long after his voice left the room the first words can still be his. Only a moment after a question: "the second file" is also what
    /// somebody answers to "the first file or the second file?", but nobody's answer is heard that soon.
    public static func echoLasts(after spoken: String) -> TimeInterval { spoken.last { !$0.isWhitespace }.map { "?؟".contains($0) } == true ? 0.4 : 2 }

    /// Whether what was heard after he fell silent is still the end of his own words: the room and the speech model are late. At
    /// least three words, nearly all of them from the end of what he said, also when they are written a letter or two off. Nothing
    /// with his name or with an answer in it.
    func isTail(_ heard: String, of spoken: String) -> Bool {
        let words = SpokenWords.of(heard)
        guard approval == nil, !wantsValue, words.count >= 3, !ChefName.isInside(heard), SpokenOrder.of(words, asked: true) == nil, !words.contains(where: { Self.clearYes.contains($0) || Self.clearNo.contains($0) }) else { return false }
        func bare(_ word: String) -> String { word.hasPrefix("ال") && word.count > 4 ? String(word.dropFirst(2)) : word }
        let said = SpokenWords.of(spoken).suffix(words.count + 3).map(bare)
        func isHis(_ word: String) -> Bool {
            let word = bare(word)
            return said.contains { $0 == word || min($0.count, word.count) >= 4 && VoiceApproval.distance(Array($0), Array(word)) <= ($0.count >= 6 ? 2 : 1) }
        }
        return Double(words.filter(isHis).count) / Double(words.count) >= 0.75
    }

    /// What the user said (`heard`) until he began to speak himself: `before` was heard while he was quiet.
    public static func withoutHis(_ heard: String, knownBefore before: String, says: String) -> String {
        let news = SpokenWords.of(heard).dropFirst(SpokenWords.of(before).count)
        return news.isEmpty || isEcho(news.joined(separator: " "), of: says) ? before : heard
    }

    /// Whether what was heard is Chef's own voice: most of its words are among those he is saying.
    static func isEcho(_ heard: String, of spoken: String) -> Bool {
        let words = SpokenWords.of(heard)
        guard !words.isEmpty else { return true }
        if ChefName.isInside(heard), !mentionsHim(spoken) { return false }
        let known = Set(SpokenWords.of(spoken))
        return Double(words.filter(known.contains).count) / Double(words.count) >= 0.6
    }
}
