import Foundation

/// The few things that are said all the time and need no thinking: done at once by the app itself. Everything else, and everything that isn't
/// exactly this, is for Chef.
public enum Quick: Equatable, Sendable {
    case open, press, closeWindow, minimize
    /// One view of the page; down is more.
    case scroll(Int)
    /// This app itself: no more gestures.
    case handsOff

    private static let fillers: Set<String> = ["يا", "شيف", "chef", "لو", "سمحت", "من", "فضلك", "طيب", "طب", "يلا", "بقي", "كمان", "ممكن", "معلش", "please", "just", "the", "hey", "بس"]
    private static let points: Set<String> = ["ده", "دي", "دا", "ديه", "دول", "هنا", "this", "that", "it", "here"]
    private static let things: Set<String> = ["الملف", "الفولدر", "الفايل", "الزرار", "الزر", "البرنامج", "اللينك", "الرابط", "الصوره", "الايقونه", "الشات", "المحادثه", "الايميل", "الرساله", "الاختيار", "file", "folder", "button", "app", "link", "picture", "icon", "one", "email", "message"]
    private static let windows: Set<String> = ["الشباك", "النافذه", "الويندو", "window"]
    private static let pages: Set<String> = ["الصفحه", "page"]
    private static let verbs: [(Quick, Set<String>)] = [(.open, ["افتح", "افتحلي", "open"]), (.press, ["دوس", "اضغط", "انقر", "اختار", "click", "press", "choose"]), (.closeWindow, ["اقفل", "close"]), (.minimize, ["صغر", "نزل", "minimize"])]
    private static let down: Set<String> = ["انزل", "تحت"], up: Set<String> = ["اطلع", "فوق"]
    private static let howFar: Set<String> = ["شويه", "الصفحه", "في", "سنه"]

    static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: \.isWhitespace).map { String($0.unicodeScalars.filter { CharacterSet.letters.contains($0) && !(0x0640...0x065F).contains($0.value) && $0.value != 0x0670 || (0x0641...0x064A).contains($0.value) }.map { "أإآ".unicodeScalars.contains($0) ? "ا" : $0 == "ى" ? "ي" : $0 == "ة" ? "ه" : Character($0) }) }.filter { !$0.isEmpty }
    }

    /// What it is, when the whole sentence is nothing else.
    public static func of(_ text: String) -> Quick? {
        var all = words(text).filter { !fillers.contains($0) }
        // "افتح افتح ده": said twice, or heard twice.
        all = all.enumerated().filter { $0.offset == 0 || all[$0.offset - 1] != $0.element }.map(\.element)
        guard let first = all.first, all.count <= 5 else { return nil }
        if all.count == 2, ["وقف", "اوقف", "اقفل", "بطل", "stop"].contains(first), ["الاشارات", "الاشاره", "ايدي", "gestures"].contains(all[1]) { return .handsOff }
        if all == ["scroll", "down"] || all == ["go", "down"] { return .scroll(1) }
        if all == ["scroll", "up"] || all == ["go", "up"] { return .scroll(-1) }
        if first == "انزل" || first == "اطلع", all.dropFirst().allSatisfy({ howFar.contains($0) || (first == "انزل" ? down : up).contains($0) }) { return .scroll(first == "انزل" ? 1 : -1) }
        // "نزّل الصفحة": further down, not the window away.
        if first == "نزل", all.contains("الصفحه"), all.dropFirst().allSatisfy({ howFar.contains($0) || down.contains($0) || Self.points.contains($0) }) { return .scroll(1) }
        var pages = 0, points = 0, windows = 0, named = 0, verb: Quick?
        for (at, word) in all.enumerated() {
            if at == 0 {
                for (quick, words) in verbs {
                    if words.contains(word) { verb = quick; break }
                    // "افتحه", "اقفلها"; "افتحوا" is how the speech model writes the first.
                    if let stem = words.sorted(by: { $0.count > $1.count }).first(where: { word.hasPrefix($0) }), ["ه", "ها", "هم", "وا", "و", "هولي", "هالي", "يه", "يها"].contains(String(word.dropFirst(stem.count))) { (verb, points) = (quick, 1); break }
                }
                guard verb != nil else { return nil }
            } else if Self.points.contains(word) { points += 1 }
            else if Self.windows.contains(word) { windows += 1 }
            else if Self.pages.contains(word) { pages += 1 }
            else if things.contains(word) { named += 1 }
            else if word == "علي" || word == "on" {}
            else { return nil }
        }
        guard points == 1 else { return nil }
        // "صغّر ده" could be the letters, and "افتح الشباك ده" needs a look.
        // "اقفل الزرار ده" is to switch it off, and that isn't closing a window.
        switch verb { case .minimize: return windows == 1 && pages == 0 ? verb : nil; case .open, .press: return windows + pages == 0 ? verb : nil; default: return named == 0 ? verb : nil }
    }

    private static let risky: Set<String> = ["delete", "remove", "erase", "trash", "send", "submit", "pay", "buy", "purchase", "order", "checkout", "post", "publish", "transfer", "unsubscribe", "logout", "shut", "restart", "format", "reset", "empty", "confirm", "allow", "approve", "accept", "agree", "install", "uninstall", "continue", "ok", "yes", "override", "sign", "log", "subscribe", "donate", "discard", "share", "reply", "forward", "call", "book", "clear", "quit", "deny", "block", "leave", "end", "stop", "save", "dont", "replace", "overwrite", "move", "bin", "payment", "checkout", "merge", "out", "off", "decline", "reject", "refuse", "hang", "cancel", "disconnect", "apply", "authorize", "authorise", "verify", "transfer", "withdraw", "deposit", "trade", "sell", "invite", "add", "upgrade", "update", "turn", "disable", "enable", "revoke", "commit", "push", "deploy", "archive", "report", "mute", "eject", "power", "sleep", "exit", "file", "upload"]
    private static let riskyArabic = ["مسح", "حذف", "ازال", "ارسل", "ارسال", "ابعت", "ابعث", "دفع", "شراء", "اشتر", "نشر", "شارك", "تاكيد", "اكد", "موافق", "سماح", "اسمح", "تثبيت", "استمرار", "خروج", "تحويل", "حجز", "احجز", "الغاء", "تجاهل", "اتصل", "افراغ", "نعم", "كمل", "ابدا", "عدم", "حفظ", "احفظ", "استبدال", "استبدل", "مهملات", "ايقاف", "تشغيل", "اوافق", "قبول", "اقبل", "اعتماد", "اعتمد", "تقديم", "اطلب", "انهاء", "رفض", "ارفض", "مغادره", "غادر", "سحب", "ايداع", "ترقيه", "تفعيل", "تعطيل", "رفع", "اضافه", "اضف", "دعوه", "ابلاغ", "ارشفه", "كتم", "تسجيل"]
    /// Short ones, that are also a part of harmless words.
    private static let riskyWhole: Set<String> = ["رد", "حظر", "ادفع", "حول", "شير", "اوك", "اوكي", "ايوه", "موافقه", "سداد", "متابعه", "تابع", "حسنا", "تمام", "نقل", "بيع", "البيع", "تطبيق", "تنفيذ", "نفذ"]
    /// A button with such a name isn't pressed on a word that may have been misheard: Chef looks at it first, and asks.
    public static func isRisky(_ name: String) -> Bool {
        // "Don't Save" without its sign.
        // "Delete/Remove" and "Buy-now" are two words each.
        let plain = name.replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
        let all = words(String(String.UnicodeScalarView(plain.unicodeScalars.map { CharacterSet.letters.contains($0) || CharacterSet.nonBaseCharacters.contains($0) ? $0 : " " })))
        return all.contains { word in risky.contains(word) || riskyWhole.contains(word) || riskyArabic.contains { word.contains($0) } }
    }
}
