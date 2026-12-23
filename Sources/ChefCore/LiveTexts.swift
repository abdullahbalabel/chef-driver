import Foundation

/// What the user reads about the live voice: before turning it on, while it is on, and when it can't be.
public enum LiveTexts {
    public static let privacy = "Experimental. While it is on, the voice of everybody in the room and the text of what Chef says go to OpenAI, and it draws on the Codex limit of your ChatGPT plan."
    public static let privacyArabic = "تجريبي. طول ما هو شغال، صوت كل اللي في الأوضة ونص كلام شيف بيروحوا لـ OpenAI، وبيسحب من حد Codex بتاع اشتراك ChatGPT بتاعك."
    public static let use = "It opens after “Hey Chef” or a click on the microphone, and closes after a silence. A sign at the top of the screen shows when your voice leaves this Mac. “Stop”, “wait”, “no” and “go on” are always heard here, and so is the word for paying and deleting."

    /// What is needed, in one line. `now`: it was in use, and Chef goes on without it.
    public static func why(_ kind: LiveTrouble, arabic: Bool, now: Bool) -> String {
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
        }
        return !now ? line : line + (arabic ? " كمّلت بصوت الجهاز." : " I'm going on with the voice of this Mac.")
    }

    /// The sign at the top of the screen.
    public static func sign(_ state: LiveState, hears: Bool, used: Int, limit: Int, arabic: Bool) -> String {
        let time = limit <= 0 ? "" : arabic ? "  ·  \(used) من \(limit) دقيقة النهارده" : "  ·  \(used) of \(limit) min today"
        return (state == .opening ? (arabic ? "بفتح الصوت الحي، ولسه بسمعك من الجهاز" : "Opening the live voice; this Mac still listens")
            : hears ? (arabic ? "صوتك رايح لـ OpenAI دلوقتي" : "Your voice is going to OpenAI now")
            : arabic ? "الصوت الحي مفتوح، وصوتك مش خارج" : "The live voice is open; your voice stays here") + time
    }
}

/// What Codex says about the user's account, for the settings: what is missing, or the plan, how much is used and the voices.
public struct LiveAccount: Sendable, Equatable {
    public struct Voice: Sendable, Equatable { public let id, name: String }
    public var missing: LiveTrouble?
    public var plan = "", chosen = ""
    public var used: Int?
    public var voices: [Voice] = []

    @MainActor
    public static func look(connect: () async throws -> any LiveCodex = { try await CodexLink.open() }) async -> LiveAccount {
        var found = LiveAccount()
        do {
            let codex = try await connect()
            defer { codex.stop() }
            found.plan = (try await codex.ask("account/read", ["refreshToken": false])["account"] as? [String: Any])?["planType"] as? String ?? ""
            if let limits = try? await codex.ask("account/rateLimits/read", [:]), let all = limits["rateLimits"] as? [String: Any] {
                found.used = ((all["secondary"] as? [String: Any] ?? all["primary"] as? [String: Any])?["usedPercent"] as? NSNumber)?.intValue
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
    public var line: String {
        if let missing { return LiveTexts.why(missing, arabic: false, now: false) + "\n" + LiveTexts.why(missing, arabic: true, now: false) }
        return "Codex is ready, signed in with ChatGPT" + (plan.isEmpty ? "" : " " + plan.prefix(1).uppercased() + plan.dropFirst()) + (used.map { ". \($0)% of its limit is used." } ?? ".")
    }
}
