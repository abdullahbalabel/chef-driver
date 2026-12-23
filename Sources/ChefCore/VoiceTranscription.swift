import Foundation

// Pure decisions behind voice input: which engine's text is sent, how long to wait for it, which
// languages the on-device model covers, and which stretch of recorded audio an utterance is.
// The engines themselves (Apple's Speech framework, the Egyptian model) live in the app.

/// Which engine writes the text of a spoken instruction. Apple's recognizer always shows the live words.
public enum VoiceAccuracy: String, CaseIterable, Identifiable, Sendable {
    /// QwenCleo-ASR (made for Egyptian Arabic) on this Mac reads each finished utterance again; Apple's text is the fallback.
    case best
    /// Apple's speech recognition only (no model download).
    case appleOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .best: return "Egyptian (recommended)"
        case .appleOnly: return "Apple"
        }
    }
}

/// The languages of the on-device final-text model, and which one to ask for.
public enum VoiceModelLanguages {
    /// ISO 639-1 codes: Arabic, English and both in one sentence. It is made for these; the rest is Apple's.
    public static let supported: Set<String> = ["ar", "en"]

    /// The model's language for a speech locale identifier ("en-IN", "pt_BR", "zh-Hans-CN",
    /// "en_IN@rg=inzzzz"), or nil when the model doesn't cover it (Apple's text is used then).
    public static func language(forLocaleIdentifier identifier: String) -> String? {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = trimmed.prefix { $0 != "-" && $0 != "_" && $0 != "@" }.lowercased()
        return supported.contains(code) ? code : nil
    }
}

/// What came of asking the on-device model for an utterance's text.
public enum ModelTranscriptOutcome: Equatable, Sendable {
    case text(String)
    /// Downloading, compiling or warming up.
    case notReady
    /// No answer within `FinalTranscriptDecision.wait`.
    case timedOut
    /// The utterance's audio is longer than the model's window or partly gone from the buffer.
    case audioUnavailable
    case failed(String)
}

/// Which text an utterance is sent with.
public enum FinalTranscriptSource: Equatable, Sendable {
    case model
    case apple
}

/// Picks the text a finished utterance is sent with: the on-device model's when it answered in time
/// with something plausible, otherwise Apple's.
public enum FinalTranscriptDecision {
    /// Longest wait for the model after the user paused; Apple's text is sent after that. On an M6 it takes some 0.1 s and
    /// 0.09 s for each second of talk; a busy Mac gets twice that and more.
    public static func wait(audioSeconds: Double) -> Duration { .milliseconds(Int(1200 + 200 * audioSeconds)) }
    /// More words per second of audio than anyone speaks means the decoder looped.
    static let maxWordsPerSecond = 7.0

    public struct Choice: Equatable, Sendable {
        public let text: String
        public let source: FinalTranscriptSource
        /// Why the model's text wasn't used (nil when it was).
        public let fallbackReason: String?
    }

    /// - Parameters:
    ///   - apple: Apple's text for the utterance (what the user saw while speaking).
    ///   - model: The on-device model's outcome.
    ///   - audioSeconds: Length of the audio the model transcribed.
    ///   - expectsAnswer: He asked something that takes a yes or no: of two readings, the one that is an answer is right.
    public static func choose(apple: String, model: ModelTranscriptOutcome, audioSeconds: Double, expectsAnswer: Bool = false) -> Choice {
        let choice = choose(apple: apple, model: model, audioSeconds: audioSeconds)
        let live = apple.trimmingCharacters(in: .whitespacesAndNewlines)
        guard expectsAnswer, choice.source == .model, !SpeechPause.isWhole(choice.text), SpeechPause.isWhole(live), TranscriptWords.split(choice.text).count <= 2 else { return choice }
        return Choice(text: live, source: .apple, fallbackReason: "it is an answer")
    }

    private static func choose(apple: String, model: ModelTranscriptOutcome, audioSeconds: Double) -> Choice {
        let appleText = apple.trimmingCharacters(in: .whitespacesAndNewlines)
        switch model {
        case .text(let raw):
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let reason = implausibility(of: text, apple: appleText, audioSeconds: audioSeconds) {
                return Choice(text: appleText, source: .apple, fallbackReason: reason)
            }
            return Choice(text: text, source: .model, fallbackReason: nil)
        case .notReady:
            return Choice(text: appleText, source: .apple, fallbackReason: "model not ready")
        case .timedOut:
            return Choice(text: appleText, source: .apple, fallbackReason: "model too slow")
        case .audioUnavailable:
            return Choice(text: appleText, source: .apple, fallbackReason: "audio unavailable")
        case .failed(let message):
            return Choice(text: appleText, source: .apple, fallbackReason: "model failed: \(message)")
        }
    }

    /// Why `text` looks like a decoding failure rather than what was said, or nil when it looks fine.
    public static func implausibility(of text: String, apple: String, audioSeconds: Double) -> String? {
        let words = TranscriptWords.split(text)
        guard !words.isEmpty else { return "empty" }
        if let repeated = longestRepeatRun(words), repeated >= 4 { return "repeated words" }
        if hasRepeatedPhrase(words) { return "repeated phrase" }
        let seconds = max(audioSeconds, 0.5)
        if Double(words.count) / seconds > maxWordsPerSecond { return "too many words for the audio" }
        let appleCount = TranscriptWords.split(apple).count
        if appleCount >= 4, words.count > appleCount * 3 + 4 { return "much longer than Apple's text" }
        // The clean transcript drops fillers and repeats, but never two thirds of a command.
        if appleCount >= 6, words.count * 3 < appleCount { return "much shorter than Apple's text" }
        return nil
    }

    /// The longest run of one word repeated back to back ("no no no no" → 4), nil for no words.
    static func longestRepeatRun(_ words: [String]) -> Int? {
        guard var previous = words.first else { return nil }
        var run = 1
        var longest = 1
        for word in words.dropFirst() {
            run = word == previous ? run + 1 : 1
            longest = max(longest, run)
            previous = word
        }
        return longest
    }

    /// A phrase of 2...6 words repeated three or more times back to back ("I'm sorry. I'm sorry. I'm sorry.").
    static func hasRepeatedPhrase(_ words: [String]) -> Bool {
        for length in 2...6 where words.count >= length * 3 {
            var start = 0
            while start + length * 3 <= words.count {
                let phrase = words[start..<(start + length)]
                var copies = 1
                var next = start + length
                while next + length <= words.count, words[next..<(next + length)] == phrase {
                    copies += 1
                    next += length
                }
                if copies >= 3 { return true }
                start += 1
            }
        }
        return false
    }
}

/// Splits transcripts into comparable words: lowercased, punctuation removed (apostrophes inside
/// words kept), abbreviations with periods joined ("p.m." → "pm").
public enum TranscriptWords {
    public static func split(_ text: String) -> [String] {
        // Hyphens and slashes separate words ("follow-up" → "follow up").
        let spaced = String(text.lowercased().replacingOccurrences(of: "’", with: "'")
            .map { $0 == "-" || $0 == "/" ? " " : $0 })
        return spaced.split(whereSeparator: { $0.isWhitespace }).compactMap { token in
            let kept = String(token.filter { $0.isLetter || $0.isNumber || $0 == "'" })
            let word = kept.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            return word.isEmpty ? nil : word
        }
    }
}

/// Word error rate for comparing engines (`--transcribe-bench`).
public enum WordErrorRate {
    /// Number words spelled out by some engines and written as digits by others.
    private static let numbers: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6",
        "seven": "7", "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12",
        "thirteen": "13", "fourteen": "14", "fifteen": "15", "sixteen": "16", "seventeen": "17",
        "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30", "forty": "40", "fifty": "50",
    ]

    /// Words for scoring: `TranscriptWords.split` with number words as digits.
    public static func normalizedWords(_ text: String) -> [String] {
        TranscriptWords.split(text).map { numbers[$0] ?? $0 }
    }

    /// Substitutions + deletions + insertions turning `reference` into `hypothesis`.
    public static func editDistance(_ reference: [String], _ hypothesis: [String]) -> Int {
        guard !reference.isEmpty else { return hypothesis.count }
        guard !hypothesis.isEmpty else { return reference.count }
        var previous = Array(0...hypothesis.count)
        var current = [Int](repeating: 0, count: hypothesis.count + 1)
        for i in 1...reference.count {
            current[0] = i
            for j in 1...hypothesis.count {
                let substitution = previous[j - 1] + (reference[i - 1] == hypothesis[j - 1] ? 0 : 1)
                let deletion = previous[j] + 1
                let insertion = current[j - 1] + 1
                current[j] = min(substitution, deletion, insertion)
            }
            swap(&previous, &current)
        }
        return previous[hypothesis.count]
    }

    /// Errors and reference length after normalization.
    public static func counts(reference: String, hypothesis: String) -> (errors: Int, words: Int) {
        let ref = normalizedWords(reference)
        let hyp = normalizedWords(hypothesis)
        return (editDistance(ref, hyp), ref.count)
    }

    /// Errors per reference word (0 = perfect; can exceed 1 with many insertions).
    public static func rate(reference: String, hypothesis: String) -> Double {
        let result = counts(reference: reference, hypothesis: hypothesis)
        guard result.words > 0 else { return result.errors == 0 ? 0 : 1 }
        return Double(result.errors) / Double(result.words)
    }
}

/// The most recent stretch of 16 kHz mono audio, kept so a finished utterance can be transcribed again.
/// Positions are absolute sample indices since the recording started. Not thread-safe.
public struct AudioRing: Sendable {
    public let capacity: Int
    /// Samples appended since creation.
    public private(set) var totalWritten: Int64 = 0
    private var storage: [Float]
    /// Where the next sample goes in `storage`.
    private var head = 0

    public init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        storage = [Float](repeating: 0, count: capacity)
    }

    /// The oldest absolute position still held.
    public var oldestAvailable: Int64 { max(0, totalWritten - Int64(capacity)) }

    public mutating func append<C: Collection>(_ samples: C) where C.Element == Float {
        for sample in samples.suffix(capacity) {
            storage[head] = sample
            head = (head + 1) % capacity
        }
        totalWritten += Int64(samples.count)
    }

    /// Samples in `range` (absolute positions), or nil if any of it is no longer (or not yet) held.
    public func samples(in range: Range<Int64>) -> [Float]? {
        guard range.lowerBound >= oldestAvailable, range.upperBound <= totalWritten else { return nil }
        let count = Int(range.count)
        guard count > 0 else { return [] }
        // `head` holds absolute position `totalWritten`; walk back from there.
        let back = Int(totalWritten - range.lowerBound)
        var index = ((head - back) % capacity + capacity) % capacity
        var result = [Float]()
        result.reserveCapacity(count)
        for _ in 0..<count {
            result.append(storage[index])
            index = (index + 1) % capacity
        }
        return result
    }
}

/// Which recorded samples belong to a finished utterance.
public enum UtteranceAudioWindow {
    /// The most the model gets at once.
    public static let maxSeconds = 35.0
    /// Audio kept before the first sample loud enough to count as speech. Generous: in a noisy room the
    /// level detector can miss the first, softer words (with 0.3 s, "Remind me" was cut from a command
    /// in the 5 dB SNR test set), while this much silence costs the model next to no time.
    public static let preRollSeconds = 2.0
    /// How long before the live recognizer's first word the speech may have begun.
    static let wordsLagSeconds = 5.0

    public enum Selection: Equatable, Sendable {
        case samples(Range<Int64>)
        /// The utterance is longer than the window, or its start is gone from the buffer.
        case unavailable
    }

    /// - Parameters:
    ///   - utteranceStart: Position where this utterance began (the previous commit or the start of listening).
    ///   - firstVoice: Position of the first sample since then that sounded like speech, if any did.
    ///   - wordsBegan: Position at which the live recognizer had the first word. A noise minutes before it is no speech.
    ///   - end: Current position (the commit).
    ///   - oldestAvailable: The oldest position the buffer still holds.
    public static func select(utteranceStart: Int64, firstVoice: Int64?, wordsBegan: Int64? = nil, end: Int64, oldestAvailable: Int64,
                              sampleRate: Int) -> Selection {
        let maxSamples = Int64(maxSeconds * Double(sampleRate))
        let preRoll = Int64(preRollSeconds * Double(sampleRate))
        guard end > utteranceStart else { return .unavailable }
        // The earliest sample the model can get: held in the buffer and within one window of the end.
        let earliest = max(utteranceStart, oldestAvailable, end - maxSamples)
        var start = earliest
        if let firstVoice {
            // Silence the user left before speaking is skipped, keeping `preRollSeconds` before the speech.
            start = max(earliest, firstVoice - preRoll)
            if firstVoice < start {
                // Too long, or already dropped. When the words came late, only a noise is lost; else the speech itself is cut.
                guard let wordsBegan, wordsBegan - Int64(wordsLagSeconds * Double(sampleRate)) >= earliest else { return .unavailable }
                start = wordsBegan - Int64(wordsLagSeconds * Double(sampleRate))
            }
        }
        // Without detected speech (quiet speech), the words are at the end, before the pause.
        guard end > start else { return .unavailable }
        return .samples(start..<end)
    }
}

/// State of the on-device voice model, as Settings shows it.
public enum VoiceModelState: Equatable, Sendable {
    case notDownloaded
    /// On disk, loads the first time voice is used.
    case notLoaded
    /// 0...1 of the download.
    case downloading(Double)
    /// Loading (a second; some ten the very first time).
    case preparing
    case ready
    case failed(String)

    public var statusText: String {
        switch self {
        case .notDownloaded: return "Not downloaded"
        case .notLoaded: return "Downloaded"
        case .downloading(let fraction):
            let percent = Int((min(max(fraction, 0), 1) * 100).rounded(.down))
            return "Downloading voice model… \(percent)%"
        case .preparing: return "Preparing…"
        case .ready: return "Ready"
        case .failed(let message): return message
        }
    }

    public var isBusy: Bool {
        switch self {
        case .downloading, .preparing: return true
        default: return false
        }
    }
}

/// Runs `operation` and returns its result, or nil if it hasn't finished after `timeout`. The operation is
/// not waited for after the timeout (work that ignores cancellation, like a Core ML prediction, runs on).
public func firstResult<T: Sendable>(within timeout: Duration,
                                     _ operation: @escaping @Sendable () async -> T) async -> T? {
    let gate = OnceGate<T?>()
    return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        gate.install(continuation)
        let work = Task {
            let value = await operation()
            gate.resume(with: value)
        }
        Task {
            try? await Task.sleep(for: timeout)
            if gate.resume(with: nil) { work.cancel() }
        }
    }
}

/// Resumes a continuation exactly once, from whichever side gets there first.
private final class OnceGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    private var pending: T?
    private var done = false

    func install(_ continuation: CheckedContinuation<T, Never>) {
        lock.lock()
        if done, let pending {
            lock.unlock()
            continuation.resume(returning: pending)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    /// True if this call delivered the value.
    @discardableResult
    func resume(with value: T) -> Bool {
        lock.lock()
        guard !done else {
            lock.unlock()
            return false
        }
        done = true
        let continuation = self.continuation
        self.continuation = nil
        if continuation == nil { pending = value }
        lock.unlock()
        continuation?.resume(returning: value)
        return true
    }
}

/// The language to listen in when the user chose none.
public enum SpeechLanguage {
    /// `current`: the computer's. Somebody who talks to Chef in Arabic on an English Mac isn't understood in English.
    public static func automatic(current: String, usesArabic: Bool) -> String {
        usesArabic && VoiceModelLanguages.language(forLocaleIdentifier: current) != "ar" ? "ar-SA" : current
    }
}

/// How long a silence ends an instruction.
public enum SpeechPause {
    /// The shortest breath after which work may begin.
    public static let breath = 0.42
    static let quickWords = 9
    /// How much longer than usual he waits for the rest of a thought that isn't whole.
    static let forTheRest = 0.6

    /// How long a silence ends what is being said: the user's own setting, or just a breath when there is something to start with.
    /// The rest of what the user says then reaches the agent while it works. Whoever has spoken for a while without a pause takes
    /// shorter breaths, so a shorter one is enough: a long wish begins as surely as a short one.
    /// `goesOn`: he works on the first part already, and this is more of the same. That isn't cut into small pieces.
    /// `spokenFor`: how long these words have been going on. Near the end of what the speech model can take, any breath will do.
    public static func enough(after text: String, setting: Double, early: Bool, spokenFor: TimeInterval = 0, goesOn: Bool = false) -> Double {
        if spokenFor > 25 { return min(setting, 0.25) }
        // "اعمل" alone may be a yes, but far more often the rest of it is still to come.
        if isOnlyBeginning(text) { return early ? setting + forTheRest : setting }
        if isWhole(text) { return min(setting, breath) }
        if isUnfinished(text) { return early && !mayEnd(text) ? setting + forTheRest : setting }
        let count = text.split(whereSeparator: \.isWhitespace).count
        guard early, count >= 3 else { return setting }
        if goesOn { return min(setting, 0.9) }
        return min(setting, count <= quickWords ? breath : spokenFor > 6 ? 0.35 : 0.55)
    }

    /// "turn it on", "tell me what this is": the last word looks like the middle of something and often isn't.
    private static func mayEnd(_ text: String) -> Bool { SpokenWords.of(text).last.map { ["on", "in", "at", "is", "want", "with", "about", "to", "for"].contains($0) } ?? false }

    private static let verbs: Set<String> = ["افتح", "اقفل", "اعمل", "اعملي", "هات", "هاتلي", "دور", "دورلي", "ابحث", "اكتب", "ابعت", "شوف", "شوفلي", "لخص", "احفظ", "انقل", "امسح", "احذف", "رتب", "اجمع", "احسب", "نزل", "ترجم", "راجع", "قارن", "اطبع", "انسخ", "ضيف", "غير", "عدل", "وريني", "قولي", "جهز", "open", "close", "make", "find", "write", "send", "show", "create", "search"]
    private static let topics: Set<String> = ["حاجه", "سؤال", "سوال", "مشكله", "موضوع", "طلب", "فكره", "ملاحظه", "something", "question", "problem"]
    private static let announces: Set<String> = ["عايز", "عايزه", "عاوز", "عندي", "فيه", "في", "قابلت", "قابلتني", "محتاج", "اسالك", "اقولك", "لاحظت", "لقيت", "have", "want", "ask", "found"]
    private static let around: Set<String> = ["تاني", "تانيه", "كمان", "برضه", "برضو", "دلوقتي", "مهمه", "بسيطه", "صغيره", "كده", "واحده", "واحد", "now", "else"]

    /// "اعمل", or "عايز أسألك على حاجة": the thing itself is still to come.
    static func isOnlyBeginning(_ text: String) -> Bool {
        let all = SpokenWords.of(text), words = Array(all.dropFirst(ChefName.length(in: all)))
        if words.count == 1 { return verbs.contains(words[0]) }
        var left = words[...]
        while let last = left.last, around.contains(last) { left.removeLast() }
        return words.count <= 9 && left.last.map(topics.contains) == true && left.contains(where: announces.contains) && !left.contains(where: verbs.contains)
    }

    /// A short order or answer that needs nothing more: "ابدأ", "لا لا استنى", "وصلت لفين؟". Waiting for more would only feel slow.
    public static func isWhole(_ text: String) -> Bool {
        let all = SpokenWords.of(text), words = Array(all.dropFirst(ChefName.length(in: all)))
        return SpokenOrder.of(words, asked: true) != nil || SpokenOrder.of(words, asked: false) != nil || SpokenOrder.letsGo(words) || SideQuestion.isProgress(words)
    }

    static func isUnfinished(_ text: String) -> Bool {
        let line = text.trimmingCharacters(in: .whitespaces)
        if let last = line.last, ",،:-…".contains(last) || line.hasSuffix("..") { return true }
        guard let word = line.split(whereSeparator: \.isWhitespace).last?.lowercased().trimmingCharacters(in: .punctuationCharacters) else { return true }
        return ["and", "then", "the", "a", "an", "to", "of", "in", "on", "with", "for", "or", "my", "from", "at",
                "و", "ثم", "وبعدين", "في", "على", "من", "عشان", "بتاع", "يعني", "اللي", "مع", "قصدي", "أقصد", "إن", "إنه", "عن", "إلى", "لو", "لما", "علشان", "زي", "أو", "بس", "بتاعة", "بتاعت", "أي", "كل", "عند", "بين", "هل", "عايز", "عاوز", "عايزك", "ممكن", "لحد",
                "that", "because", "if", "when", "like", "but", "about", "want", "is"].contains { SpokenWords.of($0) == SpokenWords.of(word) } || SpokenOrder.isOnlySound(SpokenWords.of(word))
    }
}
