import Foundation

/// What people say to somebody at work that isn't about the work: "how far are you?", "what time is it?", "no, wait, go on".
/// The model decides what words mean; this is only for the ones that leave no doubt, and for what depends on being sure.
enum SideTalk {
    /// Words that carry no wish: a sentence made of nothing else can't change a task.
    private static let small: Set<String> = Set("""
        يا شيف انا انت احنا هو هي ده دي كده بقي بس طيب لا لاء لاا ايوه اه نعم تمام ماشي اوكي اوك شكرا متشكر تسلم حلو جميل كويس ممتاز برافو عليك يلا كمل كملي كمله اكمل استني استنه استنا استن لحظه ثانيه دقيقه معلش ولا في
        دلوقتي دلوقت دلوقتى الان الوقت الساعه كام فين لفين الفين وصلت وصلنا ايه الاخبار اخبار اخبارك عملت بتعمل بيحصل خلصت هتخلص لسه فاضل باقي قد اد امتي ليه كتير خطوه
        chef hey no yes yeah yep ok okay thanks thank you great good nice cool well please wait hold on go one second moment a i m it s is are that this the
        where how far what time now doing happening left long will take done yet still there status up when why step which you re
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let asks: Set<String> = ["كام", "فين", "لفين", "الفين", "ايه", "الاخبار", "اخبار", "اخبارك", "لسه", "امتي", "ليه", "where", "how", "what", "yet", "status", "when", "why", "which", "still"]
    private static let courtesy: Set<String> = Set("يا شيف انا كده بقي بس طيب لا لاء لاا ايوه اه نعم تمام ماشي اوكي اوك شكرا متشكر تسلم حلو جميل كويس ممتاز برافو عليك يلا كمل كملي كمله اكمل استني استنه استنا استن لحظه ثانيه دقيقه معلش chef hey no yes yeah yep ok okay thanks thank you great good nice cool please wait hold on go one second moment a".split(separator: " ").map(String.init))

    /// Certainly nothing that belongs to the task. Several things said one after another are joined with ";".
    static func isAside(_ text: String) -> Bool {
        text.split(separator: ";").allSatisfy { part in
            let words = SpokenWords.of(String(part))
            return words.count <= 9 && (words.allSatisfy(courtesy.contains) || words.allSatisfy(small.contains) && !asks.isDisjoint(with: words))
        }
    }

    /// It begins like a question. What he looked up to answer it isn't a task to do again.
    static func isQuestion(_ text: String) -> Bool {
        let words = Array(SpokenWords.of(text).drop { ["يا", "شيف", "chef", "hey", "طيب", "و", "بس", "ok", "and"].contains($0) })
        guard let first = words.first else { return true }
        return Set(["مين", "ومين", "كام", "وكام", "ايه", "وايه", "انهي", "فين", "امتي", "ليه", "وليه", "هل", "هو", "هي", "قد", "بكام", "who", "what", "which", "when", "where", "why", "how", "is", "are", "does", "did", "do", "was", "were"]).contains(first)
            || ["قولي", "قوللي"].contains(first) || words.starts(with: ["قول", "لي"]) || words.starts(with: ["tell", "me"])
    }

    /// They may well have asked to let the task go. Only asked when he ended it: then it was no mistake.
    static func dropsTask(_ text: String) -> Bool {
        let words = SpokenWords.of(text)
        if words.contains(where: { word in ["سيبك", "سيبها", "سيبه", "سيبوها", "الغيها", "الغيه", "انساها", "انساه", "انسي", "بطلها", "وقفها", "forget", "nevermind"].contains(word) }) { return true }
        let joined = " " + words.joined(separator: " ") + " "
        if [" مش عايزها ", " مش عايزه ", " مش عاوزها ", " مش عاوزه ", " never mind ", " leave it ", " drop it ", " don t want ", " dont want "].contains(where: joined.contains) { return true }
        return words.count <= 5 && !Set(["خلاص", "كفايه", "بلاش", "وقف", "اوقف", "اقف", "بطل", "الغي", "الغاء", "stop", "cancel", "enough", "abort", "quit"]).isDisjoint(with: words)
    }

    /// The text of `aside "…"`: what he answers to words that change nothing (see `TurnMessage.steer`).
    static func answer(in line: String) -> String? {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.lowercased().hasPrefix("aside") else { return nil }
        let rest = line.dropFirst(5).drop { $0 == " " || $0 == ":" || $0 == "\t" }
        guard let first = rest.first, "\"“”«'".contains(first), case .action(.say(let text))? = ActionParser.parse(line: "say " + rest) else { return nil }
        return text
    }
}
