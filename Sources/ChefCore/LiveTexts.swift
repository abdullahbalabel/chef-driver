import Foundation

/// What the user reads about the live voice: before turning it on, while it is on, and when it can't be.
public enum LiveTexts {
    public static let privacy = "Experimental. While it is on, the voice of everybody in the room and the text of what Chef says go to OpenAI, and it draws on the Codex limit of your ChatGPT plan."
    public static let privacyArabic = "تجريبي. طول ما هو شغال، صوت كل اللي في الأوضة ونص كلام شيف بيروحوا لـ OpenAI، وبيسحب من حد Codex بتاع اشتراك ChatGPT بتاعك."
    public static let useArabic = "بيفتح بعد «يا شيف» أو لما تدوس على الميكروفون، وبيقفل بعد سكوت. سطر في شريط شيف بيبيّن إمتى صوتك بيخرج من الجهاز. «وقّف» و«استنى» و«لأ» و«كمّل» بيتسمعوا هنا دايمًا، وكلمة الموافقة على الدفع والحذف كمان."
    public static let use = "It opens after “Hey Chef” or a click on the microphone, and closes after a silence. A line in Chef's bar shows when your voice leaves this Mac. “Stop”, “wait”, “no” and “go on” are always heard here, and so is the word for paying and deleting."

    /// What is needed, in one line. `now`: it was in use, and Chef goes on without it.
    public static func why(_ kind: LiveTrouble, arabic: Bool, now: Bool, withServer: Bool = false) -> String {
        let line: String
        switch kind {
        case .noCodex: line = arabic ? "الصوت الحي محتاج برنامج Codex أو تطبيق ChatGPT متسطب على الجهاز." : "The live voice needs Codex or the ChatGPT app on this Mac."
        case .oldCodex: line = arabic ? "الصوت الحي محتاج نسخة أحدث من Codex." : "The live voice needs a newer Codex."
        case .notSignedIn: line = arabic ? "افتح Codex وسجّل دخول بحساب ChatGPT الأول." : "Open Codex and sign in with ChatGPT first."
        case .planLimit: line = arabic ? "حد Codex في اشتراك ChatGPT خلص دلوقتي." : "The Codex limit of your ChatGPT plan is used up for now."
        case .dayLimit: line = arabic ? "وقت الصوت الحي بتاع النهارده خلص." : "Today's time for the live voice is used up."
        case .network: line = arabic ? "خط الصوت الحي قطع." : "The live voice lost its connection."
        case .sound, .microphone: line = arabic ? "الصوت الحي ما عرفش يشغّل الصوت على الجهاز." : "The live voice couldn't use the sound of this Mac."
        case .changed: line = arabic ? "الصوت الحي مش متاح دلوقتي من ناحية OpenAI." : "The live voice isn't available from OpenAI right now."
        case .voiceServer: line = arabic ? "سيرفر الصوت بتاعك مش بيرد." : "Your voice server doesn't answer."
        }
        return !now ? line : line + (withServer ? arabic ? " كمّلت بصوت السيرفر بتاعك." : " I'm going on with your voice server." : arabic ? " كمّلت بصوت الجهاز." : " I'm going on with the voice of this Mac.")
    }

    /// "8:14 PM", as the user's clock shows it; with the day when it isn't today.
    static func time(_ date: Date, arabic: Bool, now: Date = Date(), zone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: arabic ? "ar_EG@numbers=latn" : "en_US")
        format.timeZone = zone
        var days = Calendar(identifier: .gregorian)
        days.timeZone = zone
        format.dateFormat = days.isDate(date, inSameDayAs: now) ? "h:mm a" : "EEE h:mm a"
        return format.string(from: date).replacingOccurrences(of: "\u{202F}", with: " ")
    }
}

/// Why an answer is only written: the voice that was chosen can't speak now.
public struct LiveSilence: Sendable, Equatable {
    public var why: LiveTrouble?
    public var backAt: Date?
    public init(why: LiveTrouble? = nil, backAt: Date? = nil) { (self.why, self.backAt) = (why, backAt) }
}

/// What the bar shows about the live voice for as long as its line is open: whether the user's voice leaves this Mac right now,
/// and how much of today's time is used. It is a part of the bar, never a window of its own.
public struct LiveSign: Sendable, Equatable {
    public let isOpening, hears: Bool
    public let used, limit: Int
    /// The line isn't open, and an answer was only written because of that.
    public let silence: LiveSilence?

    /// nil while the line is closed: there is nothing to show.
    public init?(_ state: LiveState, hears: Bool, used: Int, limit: Int) {
        guard state != .off else { return nil }
        (isOpening, self.hears, self.used, self.limit, silence) = (state == .opening, hears && state == .on, used, limit, nil)
    }

    public init(_ silence: LiveSilence) { (isOpening, hears, used, limit, self.silence) = (false, false, 0, 0, silence) }

    public func words(_ arabic: Bool) -> String {
        if let silence {
            return switch silence.why {
            case .planLimit: arabic ? "حد ChatGPT خلص، فالرد مكتوب بس" : "ChatGPT's limit is used up: only written"
            case .dayLimit: arabic ? "وقت الصوت الحي خلص، فالرد مكتوب بس" : "The live voice's time is up: only written"
            case .voiceServer: arabic ? "سيرفر الصوت مش بيرد، فالرد مكتوب بس" : "Your voice server doesn't answer: only written"
            case nil: arabic ? "الرد ده مكتوب بس" : "This answer is only written"
            default: arabic ? "الصوت الحي مش متاح، فالرد مكتوب بس" : "No live voice right now: only written"
            }
        }
        return isOpening ? (arabic ? "بفتح الصوت الحي" : "Opening the live voice")
            : hears ? (arabic ? "صوتك رايح لـ OpenAI دلوقتي" : "Your voice is going to OpenAI now")
            : arabic ? "الصوت الحي شغال" : "Live voice on"
    }

    public func time(_ arabic: Bool) -> String {
        if let silence { return silence.backAt.map { (arabic ? "بيرجع " : "back at ") + LiveTexts.time($0, arabic: arabic) } ?? "" }
        return limit <= 0 ? "" : arabic ? "\(used) من \(limit) دقيقة" : "\(used) of \(limit) min"
    }

    /// In full, for who points at it.
    public func meaning(_ arabic: Bool) -> String {
        if let silence {
            guard let why = silence.why else { return arabic ? "الصوت الحي ما عرفش يقرا الرد ده زي ما هو مكتوب." : "The live voice couldn't read this answer the way it is written." }
            return LiveTexts.why(why, arabic: arabic, now: false) + " " + (arabic ? "الردود هتفضل مكتوبة لحد ما يرجع." : "Answers are only written until it is back.")
        }
        return isOpening ? (arabic ? "بفتح الصوت الحي، ولسه بسمعك من الجهاز" : "Opening the live voice; this Mac still listens")
            : hears ? words(arabic) : arabic ? "الصوت الحي مفتوح، وصوتك مش خارج" : "The live voice is open; your voice stays here"
    }
}

/// What Codex says about the user's account, for the settings: what is missing, or the plan, how much is used and the voices.
public struct LiveAccount: Sendable, Equatable {
    public struct Voice: Sendable, Equatable { public let id, name: String }
    public var missing: LiveTrouble?
    public var plan = "", chosen = ""
    /// Of the fullest limit, and when that one begins again once it is used up.
    public var used: Int?
    public var backAt: Date?
    public var hasCredits = false
    public var voices: [Voice] = []

    @MainActor
    public static func look(connect: () async throws -> any LiveCodex = { try await CodexLink.open() }) async -> LiveAccount {
        var found = LiveAccount()
        do {
            let codex = try await connect()
            defer { codex.stop() }
            found.plan = (try await codex.ask("account/read", ["refreshToken": false])["account"] as? [String: Any])?["planType"] as? String ?? ""
            if let known = try? await codex.ask("account/rateLimits/read", [:]) {
                let limits = LiveLimits(known)
                (found.used, found.backAt, found.hasCredits) = (limits.used, limits.backAt, limits.hasCredits)
            }
            let known = try await codex.ask("account/voiceSettings/read", [:])
            (found.chosen, found.voices) = (known["selected"] as? String ?? "", voices(known))
        } catch { found = LiveAccount(missing: (error as? LiveProblem)?.kind ?? .changed) }
        return found
    }

    /// The voices that this account really has, Arabic ones first.
    static func voices(_ known: [String: Any]) -> [Voice] {
        let all = (known["voices"] as? [[String: Any]] ?? []).compactMap { v -> (Voice, Bool)? in
            guard let id = v["voice"] as? String, !id.isEmpty else { return nil }
            let name = v["name"] as? String ?? id, accent = v["accent"] as? String ?? ""
            return (Voice(id: id, name: accent.isEmpty ? name : "\(name) · \(accent)"), accent.lowercased().contains("arabic"))
        }
        return all.filter(\.1).map(\.0) + all.filter { !$0.1 }.map(\.0)
    }

    /// One line for the settings.
    public func line(_ arabic: Bool) -> String {
        if let missing { return LiveTexts.why(missing, arabic: arabic, now: false) }
        if arabic {
            let use = used.map { "، واستخدمت \($0)% من حده" + (backAt.map { "، وبيرجع \(LiveTexts.time($0, arabic: true))" } ?? "") } ?? ""
            return "Codex جاهز، ومسجل دخول بحساب ChatGPT" + (plan.isEmpty ? "" : " " + plan.prefix(1).uppercased() + plan.dropFirst()) + use + "."
        }
        return "Codex is ready, signed in with ChatGPT" + (plan.isEmpty ? "" : " " + plan.prefix(1).uppercased() + plan.dropFirst()) + (used.map { ". \($0)% of its limit is used" + (backAt.map { ", back at \(LiveTexts.time($0, arabic: false))." } ?? ".") } ?? ".")
    }
}
