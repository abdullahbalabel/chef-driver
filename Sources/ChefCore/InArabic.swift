import Foundation

/// The app's own short sentences (what he does, what he asks) in Egyptian Arabic, for the calm bar of people who speak
/// Arabic with him. Names of files, apps and buttons stay as they are. What isn't known here has no Arabic: then the English
/// sentence is shown, never half of each.
public enum InArabic {
    private static func isRight(_ c: Unicode.Scalar) -> Bool { (0x0590...0x08FF).contains(c.value) || (0xFB1D...0xFEFC).contains(c.value) }

    /// Whether a text is an Arabic one and reads from the right. Not its first letter decides but the whole of it: "Excel اتفتح"
    /// is Arabic, "Saved as شقق المدينة on the Desktop" is not. What stands in quotes, names and files belong to neither side.
    public static func isArabic(_ text: String) -> Bool {
        guard text.unicodeScalars.contains(where: { isRight($0) && $0.properties.isAlphabetic }) else { return false }
        let open = text.replacing(#/“[^”]*”|«[^»]*»|"[^"]*"/#, with: " ")
        var (arabic, english, startsRight) = (0, 0, false)
        for word in (open.contains(where: \.isLetter) ? open : text).split(whereSeparator: \.isWhitespace) where word.contains(where: \.isLetter) {
            let isFirst = arabic + english == 0
            if word.unicodeScalars.contains(where: isRight) { (arabic, startsRight) = (arabic + 1, isFirst || startsRight) } else {
                // "the", "saved": the words of an English sentence. "Excel", "report.xlsx", "v2" are names in any.
                let bare = word.trimmingCharacters(in: .punctuationCharacters)
                if isFirst || bare.allSatisfy({ $0.isLowercase || $0 == "'" || $0 == "’" }) { english += 1 }
            }
        }
        return arabic > 0 && (startsRight ? arabic * 2 : arabic) >= english
    }

    /// The side of its first letter; nil without letters.
    private static func startsRight(_ text: some StringProtocol) -> Bool? { text.unicodeScalars.first { $0.properties.isAlphabetic }.map(isRight) }

    /// The language the user speaks with him after these words. A single foreign word ("OK", "Excel") changes nothing.
    public static func speaks(_ text: String, before: Bool?) -> Bool? {
        guard text.contains(where: \.isLetter) else { return before }
        if isArabic(text) { return true }
        return before == true && text.split(whereSeparator: \.isWhitespace).count < 3 ? true : false
    }

    /// The text for the screen, each of its lines from its own side: with a mark that isn't seen, so that a line which starts with
    /// an English word still reads from the right, and "… Desktop. Excel …" stays two sentences. `whole` also keeps "C++", "@Basil"
    /// and "/Users" together inside Arabic; not for a text that can be copied. `otherwise` is the side of a text without letters.
    public static func sided(_ text: String, otherwise: Bool = false, whole: Bool = true) -> String {
        guard text.contains(where: \.isLetter) ? isArabic(text) : otherwise else {
            guard text.unicodeScalars.contains(where: isRight) else { return text }
            return text.split(separator: "\n", omittingEmptySubsequences: false).map { (whole || startsRight($0) == true && $0.contains(where: \.isWhitespace) ? "\u{200E}" : "") + $0 }.joined(separator: "\n")
        }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            // What the user can copy gets the mark only where the line would run the wrong way: a path or a link alone stays clean.
            let needsNone = !whole && (startsRight(line) != false || isPlace(line) || !line.contains(where: \.isWhitespace) || !line.unicodeScalars.contains(where: isRight))
            return (needsNone ? "" : "\u{200F}") + apart(whole ? joined(String(line)) : String(line))
        }.joined(separator: "\n")
    }

    /// A line that begins with a path: that can have spaces in it.
    private static func isPlace(_ line: Substring) -> Bool { ["/", "~/"].contains(where: line.hasPrefix) || line.dropFirst().hasPrefix(":\\") }

    /// Where a sentence or a part of one ends and the next begins with an English word, both would run together from the left.
    private static func apart(_ line: String) -> String {
        let all = Array(line)
        var whole = ""
        for (i, c) in all.enumerated() {
            whole.append(c)
            guard i + 1 < all.count, all[i + 1].isWhitespace, ".,:;!?…،؛؟·•|".contains(c) || ")\"”»".contains(c) && i > 0 && ".!?…".contains(all[i - 1]) else { continue }
            if let next = all[(i + 1)...].first(where: { !$0.isWhitespace }), !next.unicodeScalars.contains(where: isRight) { whole += "\u{200F}" }
        }
        return whole
    }

    private static func joined(_ line: String) -> String {
        var (whole, run) = ("", "")
        for c in line {
            if c.unicodeScalars.contains(where: isRight) { whole += kept(run) + String(c); run = "" } else { run.append(c) }
        }
        return whole + kept(run)
    }

    /// What stands between two Arabic words: its name, when that begins or ends with a sign that would jump to its other side.
    private static func kept(_ run: String) -> String {
        guard run.contains(where: \.isLetter) else { return run }
        func isPart(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        var name = run[...]
        // Signs that stand alone, and what ends the sentence around it, are not of the name.
        while let last = name.last, !isPart(last) {
            let word = name[(name.lastIndex(where: \.isWhitespace).map(name.index(after:)) ?? name.startIndex)...]
            guard !word.contains(where: isPart) || ".,:;!?…\"'”»".contains(last) || last == ")" && !name.contains("(") else { break }
            name.removeLast()
        }
        while let first = name.first, !isPart(first) {
            let word = name[..<(name.firstIndex(where: \.isWhitespace) ?? name.endIndex)]
            guard !word.contains(where: isPart) || "\"'“«".contains(first) || first == "(" && !name.contains(")") else { break }
            name.removeFirst()
        }
        guard let first = name.first, let last = name.last, !isPart(first) || !isPart(last) else { return run }
        return run[..<name.startIndex] + "\u{200E}" + name + "\u{200E}" + run[name.endIndex...]
    }

    /// One of his own sentences, in the language the user speaks.
    public static func told(_ text: String, _ inArabic: Bool) -> String { inArabic ? of(text) ?? text : text }

    /// What went wrong, for somebody who speaks Arabic. One that isn't known stays readable: that it failed, and then its own words.
    public static func problem(_ text: String) -> String {
        if text.isEmpty || startsRight(text) == true { return text } // it was said in Arabic already, maybe with English details
        for (start, arabic) in [("I couldn't plan this: ", "ما عرفتش أحط خطة للشغل ده."), ("I couldn't start the team: ", "ما عرفتش أشغّل الفريق.")] where text.hasPrefix(start) { return "\(arabic) \(problem(String(text.dropFirst(start.count))))" }
        for (pattern, arabic) in problems { if let whole = filled(pattern, arabic, text) { return whole } }
        return (text.hasPrefix("Couldn't ") ? nil : of(text)) ?? (isArabic(text) ? text : "حصلت مشكلة. التفاصيل: \(text)")
    }

    private static func filled(_ pattern: Regex<AnyRegexOutput>, _ arabic: String, _ text: String) -> String? {
        guard let match = text.wholeMatch(of: pattern) else { return nil }
        var result = arabic
        for i in 1..<max(match.output.count, 1) { result = result.replacingOccurrences(of: "$\(i)", with: name(String(match.output[i].substring ?? ""))) }
        return result
    }

    public static func of(_ text: String) -> String? {
        // "Click #12 “Send”": the number is only for the model.
        let text = text.replacing(#/#\d+\s*(?=“)/#, with: "")
        // A question must never read as if he was doing it already.
        for (pattern, arabic) in team { if let whole = filled(pattern, arabic, text) { return whole } } // it may tell what a teammate asks another
        let asks = text.contains(#/\?(\s|$)/#)
        for (pattern, arabic) in asks ? questions : replies + steps { if let whole = filled(pattern, arabic, text) { return whole } }
        // "Pepper: Delete …?" from a teammate, "Couldn't click “Save”: …"
        if let match = text.wholeMatch(of: teammate), let rest = of(String(match.output.2)) { return "\(name(String(match.output.1))): \(rest)" }
        // Why the agent wants it stands behind the question, in his own words.
        if let match = text.wholeMatch(of: withReason), let asked = of(String(match.output.1)) { return "\(asked) الوكيل بيقول: \(match.output.2)" }
        if text.hasPrefix("Couldn't ") { return "ما نفعتش، بجرّب طريقة تانية" }
        return nil
    }

    /// Chef and his teammates have a name in Arabic too, for the screen. The model keeps calling them by the English one.
    public static func name(_ english: String) -> String { ["Chef": "شيف", "Basil": "ريحان", "Pepper": "فلفل", "Mango": "مانجا", "Olive": "زيتون"][english] ?? english }

    /// "Pepper: writes the letter", line by line. Only for what a team says: "Mango: 12" can stand in any list of prices.
    public static func named(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let part = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            return part.count == 2 ? name(String(part[0])) + ":" + part[1] : String(line)
        }.joined(separator: "\n")
    }

    private static let withReason = #/([\s\S]+?\?) The agent says: (“[\s\S]+”)/#
    private static let teammate = #/(\p{Lu}\w+): (.+)/#

    private static func compiled(_ list: [(String, String)]) -> [(Regex<AnyRegexOutput>, String)] { list.compactMap { source, arabic in (try? Regex(source)).map { ($0, arabic) } } }

    /// What he says himself, not the model.
    private static let replies = compiled([
        (#"Okay, I stopped there\."#, "تمام، وقفت هنا."),
        (#"I stopped: commands kept failing\. The last one, (“[\s\S]*”), failed: [\s\S]*"#, "وقفت، عشان الخطوات فضلت ما تنفعش. آخر واحدة جربتها: $1."),
        (#"I stopped: the same steps kept repeating without changing anything\."#, "وقفت، عشان بكرر نفس الخطوات ومفيش حاجة بتتغير."),
        (#"I don't keep passwords, codes or card numbers\."#, "ما بحفظش كلمات سر ولا أكواد ولا أرقام كروت."),
        (#"I couldn't turn .+ reply into commands, so I stopped\."#, "رد الموديل ما كانش مفهوم ليا، فوقفت."),
        (#"I paused after (\d+) steps\. Say "keep going" to continue\."#, "وقفت بعد $1 خطوة. قول «كمّل» وأنا أكمّل."),
        (#"The AI model lost track of the real screen, so I stopped\. .+"#, "الموديل تاه عن اللي على الشاشة، فوقفت. راجع اللي اتعمل، أو جرّب موديل أقوى."),
        (#"I'm not certain the last step worked\."#, "مش متأكد إن آخر خطوة نفعت."),
        (#"I'm still busy with another task\."#, "لسه شغال على مهمة تانية."),
        (#"Listening to you…"#, "بسمعك"),
        (#"(?:stopped, because you didn't approve that step)"#, "وقفت، عشان ما وافقتش على الخطوة دي"),
        (#"(?:This|The) (?:PC|Mac) is locked\. Unlock it, then ask me again\."#, "الجهاز مقفول. افتحه واطلب مني تاني."),
    ])

    /// Errors, from the most exact to the most general. The names of the provider and the model stay.
    private static let problems = compiled([
        (#"The (.+?) base URL isn't valid\.[\s\S]*"#, "عنوان $1 مش مظبوط. راجعه من إعدادات شيف."), (#"The (.+?) base URL uses http://[\s\S]*"#, "عنوان $1 بيبدأ بـ http، وده بيبعت مفتاحك من غير تشفير. اكتبه بـ https من إعدادات شيف."),
        (#"(.+?) needs an https:// base URL\.[\s\S]*"#, "$1 محتاج عنوان بيبدأ بـ https. عدّله من إعدادات شيف."), (#"(.+?) redirected the request to another server[\s\S]*"#, "$1 حوّل الطلب لسيرفر تاني، وشيف ما كمّلش عشان مفتاحك وشاشتك يفضلوا في أمان. راجع العنوان من إعدادات شيف."),
        (#"(.+?) sent a reply Chef Driver couldn't read\.[\s\S]*"#, "رد $1 مش مفهوم لشيف. راجع العنوان من إعدادات شيف."), (#"Chef Driver couldn't build the request for (.+?)\.[\s\S]*"#, "ما عرفتش أجهّز الطلب لـ $1. راجع إعدادات الموديل."),
        (#"(.+?) rejected the request \(400\)\. Details: ([\s\S]+)"#, "$1 رفض الطلب. التفاصيل: $2"), (#"(.+?) returned an error \(HTTP (\d+)\)\. Details: ([\s\S]+)"#, "$1 رجّع خطأ رقم $2. التفاصيل: $3"), (#"(.+?) reported an error\. Details: ([\s\S]+)"#, "$1 رجّع خطأ. التفاصيل: $2"),
        (#"(.+?) rejected the request \(400\)\.[\s\S]*"#, "$1 رفض الطلب. جرّب تاني، أو اختار موديل تاني من إعدادات شيف."), (#"(.+?) returned an error \(HTTP (\d+)\)\.[\s\S]*"#, "$1 رجّع خطأ رقم $2. جرّب تاني."), (#"(.+?) reported an error\.[\s\S]*"#, "$1 رجّع خطأ. جرّب تاني."),
        (#"(.+?) used up its .+ output tokens without replying\.[\s\S]*"#, "$1 خلّص المساحة بتاعته من غير ما يرد. جرّب تاني."), (#"The request to (.+?) was cancelled\."#, "الطلب لـ $1 اتلغى."),
        (#"(.+?) doesn't offer a model list at [\s\S]*"#, "$1 معندوش قايمة موديلات. اكتب اسم الموديل بنفسك."), (#"Ollama couldn't list its models[\s\S]*|The server at .+ doesn't look like Ollama[\s\S]*"#, "السيرفر ده ما ردش زي Ollama. راجع العنوان من إعدادات شيف."),
        (#"Ollama needs you to sign in to use (.+?)\. Run: (.+)"#, "Ollama محتاج تسجيل دخول عشان $1. شغّل الأمر ده: $2"), (#"Ollama couldn't run (.+?)\.(?: [\s\S]*)?"#, "Ollama ما عرفش يشغّل $1. جرّب تاني، أو اختار موديل تاني."),
        (#"Choose a model provider and add its API key[\s\S]*"#, "اختار مقدّم خدمة وضيف مفتاحه من إعدادات شيف."), (#"Choose a (.+?) model in Chef Driver Settings\."#, "اختار موديل من $1 من إعدادات شيف."), (#"This provider can't be used over HTTP\.[\s\S]*"#, "الخدمة دي ما بتشتغلش بالطريقة دي. اختار خدمة تانية من إعدادات شيف."),
        (#"Couldn't check the sign-in status[\s\S]*"#, "ما عرفتش أتأكد من تسجيل الدخول. لو شيف مش عارف يوصل لـ Claude، شغّل الأمر claude auth login في Terminal."), (#"Found Claude Code at (.+), but it didn't run\.[\s\S]*"#, "لقيت Claude Code في $1، بس ما اشتغلش. نزّله تاني."),
        (#"OpenCode didn't accept the message[\s\S]*"#, "OpenCode ما قبلش الرسالة. جرّب تاني."), (#"the model didn't answer"#, "الموديل ما ردش."),
        (#"Claude (?:Code )?isn't signed in[\s\S]*|Claude Code rejected its sign-in[\s\S]*"#, "Claude مش مسجل دخول. افتح إعدادات شيف وسجّل الدخول، وبعدها جرّب تاني."),
        (#"Claude Code CLI not found\.[\s\S]*"#, "برنامج Claude Code مش موجود على الجهاز. نزّله وسجّل الدخول، وبعدها جرّب تاني."),
        (#"Claude Code (?:stopped unexpectedly|isn't running)\.[\s\S]*"#, "Claude Code وقف فجأة. جرّب تاني."), (#"Couldn't start Claude Code: ([\s\S]*)"#, "ما عرفتش أشغّل Claude Code. التفاصيل: $1"),
        (#"(?:Claude|The model) returned an error"#, "الموديل رجّع خطأ. جرّب تاني."),
        (#"Codex isn't signed in with ChatGPT\.[\s\S]*"#, "Codex مش مسجل دخول بحساب ChatGPT. افتح برنامج ChatGPT أو Codex وسجّل الدخول، وبعدها جرّب تاني."),
        (#"Codex isn't on this computer\.[\s\S]*"#, "Codex مش موجود على الجهاز. نزّل برنامج ChatGPT أو Codex من OpenAI وسجّل الدخول، وبعدها جرّب تاني."),
        (#"This Codex is too old\.[\s\S]*"#, "نسخة Codex قديمة. حدّث برنامج ChatGPT أو Codex، وبعدها جرّب تاني."),
        (#"The Codex usage limit [\s\S]*"#, "حد استخدام Codex في اشتراك ChatGPT خلص دلوقتي. جرّب بعد شوية، أو اختار Claude من إعدادات شيف."),
        (#"Codex can't reach OpenAI\.[\s\S]*"#, "Codex مش عارف يوصل لـ OpenAI. راجع النت وجرّب تاني."), (#"Codex (?:didn't respond|stopped unexpectedly)\. Try again\."#, "Codex ما ردش. جرّب تاني."),
        (#"Your ChatGPT plan has no (.+) in Codex\.[\s\S]*"#, "اشتراك ChatGPT بتاعك مفيهوش $1 في Codex. اختار موديل تاني من إعدادات شيف."),
        (#"The task got too long for this model\.[\s\S]*"#, "المهمة طولت على الموديل ده. اطلبها تاني على أجزاء أصغر."),
        (#"OpenCode's free usage limit [\s\S]*|The free usage limit [\s\S]*"#, "حد الاستخدام المجاني خلص دلوقتي. جرّب بعد شوية، أو اختار موديل تاني من إعدادات شيف."),
        (#"OpenCode isn't installed\.[\s\S]*"#, "OpenCode مش موجود على الجهاز. نزّله من opencode.ai، وبعدها جرّب تاني."),
        (#"OpenCode (?:didn't start|stopped unexpectedly|didn't create a session)[\s\S]*|Lost the connection to OpenCode\."#, "OpenCode وقف أو ما اشتغلش. جرّب تاني."),
        (#"OpenCode (?:returned an empty reply from (?:.+?)|didn't answer)\.[\s\S]*|(?:.+) returned an empty reply\. Try again\."#, "الموديل رجّع رد فاضي. جرّب تاني، أو اختار موديل تاني من إعدادات شيف."),
        (#"(.+?) rejected the API key [\s\S]*"#, "$1 رفض المفتاح. راجعه في إعدادات شيف."), (#"[\s\S]*(?:[Aa]dd|needs|missing)[\s\S]*API key[\s\S]*"#, "مفتاح الخدمة ناقص. ضيفه من إعدادات شيف."),
        (#"(.+?) says the account can't pay for (.+?) \(402\)\.[\s\S]*"#, "رصيدك عند $1 ما يكفيش لموديل $2. اشحن الرصيد أو راجع الاشتراك، وبعدها جرّب تاني."),
        (#"(.+?) couldn't find the model "(.+?)" \(404\)\.[\s\S]*"#, "$1 ما لقاش موديل $2. راجع اسم الموديل في إعدادات شيف."), (#"Ollama doesn't have (.+)\. Run: .+"#, "موديل $1 مش موجود في Ollama. نزّله الأول."),
        (#"The request was too large for (.+?) \(413\)\.[\s\S]*"#, "الطلب أكبر من اللي $1 بيقبله. ابدأ محادثة جديدة وجرّب تاني."),
        (#"(.+?) is rate limiting requests \(429\)\.[\s\S]*"#, "الطلبات عند $1 كتيرة دلوقتي. استنى شوية وجرّب تاني."),
        (#"(.+?) (?:is overloaded right now|is temporarily unavailable|had a server error|took too long to answer)[\s\S]*"#, "$1 عليه ضغط أو واقف دلوقتي. جرّب بعد شوية."),
        (#"(.+?) didn't respond within (\d+) s\.[\s\S]*"#, "$1 ما ردش خلال $2 ثانية. راجع النت وجرّب تاني."),
        (#"You're offline\.[\s\S]*|The Internet connection appears to be offline\."#, "النت مقطوع. راجعه وجرّب تاني."),
        (#"Ollama isn't running\.[\s\S]*"#, "Ollama مش شغال. افتحه وجرّب تاني."),
        (#"Couldn't (?:connect to|find|make a secure connection to|reach) (.+?)(?:[.:] [\s\S]*|\.)"#, "ما عرفتش أوصل لـ $1. راجع النت والعنوان في إعدادات شيف."),
        (#"The connection to (.+?) was lost\.[\s\S]*|(.+?) closed the connection before the reply finished\.[\s\S]*"#, "الاتصال بـ $1$2 قطع. جرّب تاني."),
        (#"The connection was lost\."#, "النت قطع."), (#"(.+?) declined to answer this request\."#, "$1 رفض يرد على الطلب ده."),
        (#"(.+) can't read screenshots\.[\s\S]*"#, "موديل $1 ما بيشوفش صور الشاشة. اختار موديل بيشوف الصور من إعدادات شيف."),
        (#"The shortcut (.+) is used by another app\. Pick another one in Settings\."#, "الاختصار $1 مستخدم في برنامج تاني. اختار غيره من الإعدادات."),
        (#"Chef Driver isn't allowed to use (?:the microphone|Speech Recognition)\.[\s\S]*|The microphone is turned off for desktop apps\.[\s\S]*"#, "شيف مش مسموح له يستخدم الميكروفون. اسمح له من إعدادات الجهاز، في الخصوصية والأمان."),
        (#"No microphone was found\.[\s\S]*"#, "مفيش ميكروفون. وصّل واحد، أو اختاره من إعدادات الصوت في الجهاز."), (#"Couldn't start the microphone: ([\s\S]*)"#, "الميكروفون ما اشتغلش. التفاصيل: $1"),
        (#"Speech recognition for .+ isn't available right now\.[\s\S]*|Couldn't download Apple's speech model [\s\S]*"#, "تحويل الكلام لنص مش متاح دلوقتي. راجع النت وجرّب تاني."),
        (#"(?:Speech recognition|Microphone access) is restricted on this Mac[\s\S]*"#, "استخدام الميكروفون مقفول على الجهاز ده من إعداداته."), (#"To listen all the time, [\s\S]*"#, "عشان أفضل أسمعك طول الوقت، لازم لغة الكلام تكون متنزلة على الجهاز. نزّلها من إعدادات الإملاء في الجهاز."),
        (#"Chef's engine \(.+\) is missing\.[\s\S]*"#, "فيه ملف ناقص من برنامج شيف. نزّل البرنامج تاني."), (#"Chef's engine keeps stopping\.[\s\S]*"#, "شيف بيقف كل شوية. اقفله وافتحه تاني."),
        (#"Chef's engine stopped and was started again\.[\s\S]*"#, "شيف وقف واشتغل تاني. اطلب مني مرة كمان."),
        // What the settings show after a try.
        (#"Connected to (.+?) \((.*)\)\. First token in (\d+) ms\."#, "الاتصال بـ $1 شغال ($2). أول كلمة وصلت بعد $3 مللي ثانية."), (#"Connected to (.+?) \((.*)\), but the reply was empty\."#, "الاتصال بـ $1 شغال ($2)، بس الرد جه فاضي."),
        (#"Works: first reply after (.+?) s \(includes starting OpenCode\)\."#, "شغال: أول رد بعد $1 ثانية (ومعاها تشغيل OpenCode)."), (#"Codex is signed in with ChatGPT\."#, "Codex مسجل دخول بحساب ChatGPT."),
        (#"Enter the address of the server, for example (.+)"#, "اكتب عنوان السيرفر، مثلًا $1"), (#"macOS wants https for this name\.[\s\S]*"#, "الجهاز محتاج عنوان بيبدأ بـ https للاسم ده. اكتب عنوان https، أو رقم الجهاز التاني (زي http://192.168.1.20:8000)."),
        (#"Nothing answers at this address\.[\s\S]*"#, "محدش بيرد على العنوان ده. السيرفر شغال؟ والجهازين على نفس الشبكة؟"),
        (#"Not in this build\. Apple's speech recognition is used\."#, "مش موجود في النسخة دي. بنستخدم سمع Apple."), (#"The voice model (?:didn't start|stopped working)\. Apple's speech recognition is used\."#, "موديل الصوت ما اشتغلش. بنستخدم سمع Apple."),
        (#"Couldn't download the voice model: (?:you're offline\.[\s\S]*)"#, "ما عرفتش أنزّل موديل الصوت: النت مقطوع. راجعه وجرّب تاني."), (#"Couldn't download the voice model: it needs (.+?) GB of free space\."#, "ما عرفتش أنزّل موديل الصوت: محتاج $1 جيجا فاضية."),
        (#"Couldn't download the voice model: [\s\S]*"#, "ما عرفتش أنزّل موديل الصوت. جرّب تاني."), (#"Speech recognition stopped: [\s\S]*"#, "السمع وقف. جرّب تاني."),
        (#"(.+) listed no models\. Type the model name instead\."#, "ما لقيتش موديلات عند $1. اكتب اسم الموديل بنفسك."),
        (#"(?:Codex|OpenCode): ([\s\S]+)"#, "الموديل رجّع خطأ. التفاصيل: $1"),
    ])

    /// A team, as it works.
    private static let team = compiled([
        (#"(Basil|Pepper|Mango|Olive) stopped before finishing"#, "$1 وقف قبل ما يخلّص"), (#"(Basil|Pepper|Mango|Olive) couldn't start"#, "$1 ما اشتغلش"),
        (#"(Basil|Pepper|Mango|Olive) stopped: ([\s\S]*)"#, "$1 وقف: $2"), (#"(Basil|Pepper|Mango|Olive) ✓ ([\s\S]*)"#, "$1 خلّص: $2"), (#"(Basil|Pepper|Mango|Olive) · (.+?): ([\s\S]*)"#, "$1 في $2: $3"),
        (#"(Basil|Pepper|Mango|Olive) → all: ([\s\S]*)"#, "$1 بيقول للكل: $2"), (#"(Basil|Pepper|Mango|Olive) → (\S+): ([\s\S]*)"#, "$1 بيقول لـ $2: $3"),
        (#"→ all: ([\s\S]*)"#, "بيقول للكل: $1"), (#"→ (\S+): ([\s\S]*)"#, "بيقول لـ $1: $2"),
    ])

    private static let steps = compiled([
        (#"(?:Double-|Right-|Triple-)?[Cc]lick (?:#\d+|-?\d+,-?\d+).*"#, "بدوس على الشاشة"), (#"(?:Move to|Drag|Set) (?:#\d+|-?\d+,-?\d+)[^“]*"#, "بشتغل على الشاشة"), (#"Set (?:#\d+) to (“.*”)"#, "بكتب $1"),
        (#"Fill password field .+|Type into a password field"#, "بكتب في خانة كلمة السر"), (#"Type into the focused field"#, "بكتب في الخانة"), (#"Middle-click (.+)"#, "بدوس بالزرار الأوسط على $1"),
        (#"Click (.+)"#, "بدوس على $1"), (#"Double-click (.+)"#, "بدوس مرتين على $1"), (#"Triple-click (.+)"#, "بحدد السطر عند $1"), (#"Right-click (.+)"#, "بفتح قايمة $1"),
        (#"Move to (.+)"#, "بروح عند $1"), (#"Drag (.+) → (.+)"#, "بنقل $1 عند $2"),
        (#"Scroll down .*"#, "بنزل في الصفحة"), (#"Scroll up .*"#, "بطلع في الصفحة"), (#"Scroll (?:left|right) .*"#, "بتحرك في الصفحة بالعرض"),
        (#"Type (“.*”)"#, "بكتب $1"), (#"Set (.+) to (“.*”)"#, "بكتب $2 في $1"), (#"Press (.+)"#, "بدوس $1"), (#"Open (.+)"#, "بفتح $1"),
        (#"Waiting for the model's server, then it goes on by itself"#, "مستني سيرفر الموديل، وهكمّل لوحدي"), (#"Wait \d+ ms"#, "مستني لحظة"), (#"Take a screenshot"#, "باخد صورة للشاشة"), (#"Look at the screen"#, "ببص على الشاشة"), (#"Draw .+"#, "برسم لك على الشاشة"), (#"Clear drawings"#, "بمسح الرسم"),
        (#"Tell (.+?): (.*)"#, "بقول لـ $1: $2"), (#"Wait for a teammate"#, "مستني زميلي"), (#"Wait for (.+)"#, "مستني $1"), (#"Remember: (.*)"#, "بحفظ: $1"), (#"Forget: (.*)"#, "بنسى: $1"),
        (#"Look into (“.+”)"#, "ببص في $1"), (#"Search (“.+”) for (“.+”)"#, "بدوّر في $1 على $2"), (#"Read (“.+”) in Excel"#, "بقرا $1 في الإكسيل"), (#"Fill in (“.+”) in Excel"#, "بملا $1 في الإكسيل"),
        (#"Read (“.+”)"#, "بقرا $1"), (#"Write (“.+”)"#, "بكتب الملف $1"), (#"Add to (“.+”)"#, "بزوّد على $1"), (#"Copy (“.+”) to (“.+”)"#, "بنسخ $1 في $2"), (#"Move (“.+”) to (“.+”)"#, "بنقل $1 إلى $2"),
        (#"Make the folder (“.+”)"#, "بعمل فولدر $1"), (#"Delete (“[^”]+”)"#, "بحذف $1"), (#"Plan \d+ steps"#, "بحط الخطة"), (#"Finish step (\d+)"#, "خلصت خطوة $1"), (#"Show the answer"#, "بجهّز لك الإجابة"),
    ])

    private static let questions = compiled([
        (#"Continue\?"#, "أكمّل؟"), (#"Start with this plan\?"#, "أبدأ بالخطة دي؟"),
        (#"Delete (“[^”]+”) from (.+)\? It goes to the (?:Recycle Bin|Trash)\."#, "أحذف $1 من $2؟ هيروح سلة المهملات."),
        (#"Delete the folder (“[^”]+”) with (\d+) items from (.+)\? It goes to the (?:Recycle Bin|Trash)\."#, "أحذف فولدر $1 وجواه $2 عناصر من $3؟ هيروح سلة المهملات."),
        (#"Replace what is in (“.+”) \((.+)\)\?"#, "أستبدل اللي جوه $1 ($2)؟"),
        (#"Replace (\d+) filled cells? from (\S+) in (“.+”)\?"#, "أستبدل $1 خلايا مليانة من عند $2 في $3؟"),
        (#"Delete the selected message in Outlook\?"#, "أحذف الرسالة المتحددة في Outlook؟"), (#"Move the selected items to the Recycle Bin\?"#, "أنقل اللي متحدد لسلة المهملات؟"),
        (#"Move (“.+”) to the Recycle Bin\?"#, "أنقل $1 لسلة المهملات؟"), (#"Move (\d+) items to the Recycle Bin: (.+)\?"#, "أنقل $1 عناصر لسلة المهملات: $2؟"),
        // The warning that stands on the screen is never left out.
        (#"Click (“.+?”) in (.+?)\? The (?:dialog|screen) says (“[\s\S]+”)\."#, "أدوس على $1 في $2؟ مكتوب قدامي: $3"), (#"Press (“.+?”) in (.+?)\? The dialog says (“[\s\S]+”)\."#, "أدوس على $1 في $2؟ مكتوب قدامي: $3"),
        (#"Type (“[\s\S]+”) in (.+)\? Return sends the message\."#, "أكتب $1 في $2؟ وبعدها الرسالة بتتبعت."),
        (#"Click (“.+”) in (.+)\?"#, "أدوس على $1 في $2؟"), (#"Drag to (“.+”) in (.+)\? It deletes what you drop\."#, "أسحبه على $1 في $2؟ ده بيحذفه."),
        (#"Type (“.+”) in (.+)\? It can change or delete files\."#, "أكتب $1 في $2؟ ممكن يغيّر ملفات أو يحذفها."),
        (#"Press (“.+”) in (.+)\? It's the focused button\."#, "أدوس على $1 في $2؟"), (#"Press (.+) in (.+)\? It usually sends or submits\."#, "أدوس $1 في $2؟ غالبًا ده بيبعت."),
        (#"Press Return in (.+)\? It sends the message\."#, "أبعت الرسالة في $1؟"), (#"Send the message \(.+\)\?"#, "أبعت الرسالة؟"),
        (#"Press Return in (.+)\? It clicks (“.+”), the default button\."#, "أدوس على $2 في $1؟"), (#"Press Return in (.+)\? It clicks (“.+”), and the dialog says (“.+”)\."#, "أدوس على $2 في $1؟ مكتوب قدامي: $3"),
        (#"Delete permanently in (.+) \(Shift\+Delete\)\? It skips the Recycle Bin\."#, "أحذفه نهائي في $1؟ مش هيروح سلة المهملات."),
        (#"Type into a password field\?"#, "أكتب في خانة باسورد؟"), (#"Type into a field that may be a password field\?"#, "مش قادر أقرا الخانة دي، ممكن تكون باسورد. أكتب فيها؟"), (#"Close (.+) \(Alt\+F4\)\?"#, "أقفل $1؟"), (#"Lock the PC \(Win\+L\)\?"#, "أقفل شاشة الجهاز؟"), (#"Open the power user menu \(Win\+X\)\?"#, "أفتح قايمة Win+X؟"),
        (#"Quit (.+) \(⌘Q\)\?"#, "أقفل $1؟"), (#"Log out of your Mac immediately(?: \([^)\s]*\))?\?"#, "أخرج من حسابك على الجهاز فورًا، من غير ما البرامج تسألك تحفظ شغلك؟"), (#"Log out of your Mac(?: \([^)\s]*\))?\?"#, "أخرج من حسابك على الجهاز؟"), (#"Lock the screen(?: \([^)\s]*\))?\?"#, "أقفل شاشة الجهاز؟"), (#"Open the Force Quit window(?: \([^)\s]*\))?\?"#, "أفتح شباك الإغلاق بالقوة؟"),
        (#"Move the selected items to the Trash(?: \([^)\s]*\))?\?"#, "أنقل اللي متحدد لسلة المهملات؟"), (#"Move (“.+”) and (\d+) more to the Trash(?: \([^)\s]*\))?\?"#, "أنقل $1 و$2 كمان لسلة المهملات؟"), (#"Move (“.+”) to the Trash(?: \([^)\s]*\))?\?"#, "أنقل $1 لسلة المهملات؟"),
        (#"Empty the Trash without asking(?: \([^)\s]*\))?\?"#, "أفضّي سلة المهملات من غير ما الجهاز يسأل؟"), (#"Empty the Trash(?: \([^)\s]*\))?\?"#, "أفضّي سلة المهملات؟"), (#"Go on with this step\?"#, "أكمّل الخطوة دي؟"),
        (#"Open Task Manager .*\?"#, "أفتح Task Manager؟"), (#"Run (“.+”)\?"#, "أشغّل $1؟"), (#"Open (“.+”)\? .+"#, "أفتح $1؟"), (#"Open (~?/.*|[A-Za-z][A-Za-z0-9+.-]*:\S*)\?"#, "أفتح $1؟"),
    ])
}
