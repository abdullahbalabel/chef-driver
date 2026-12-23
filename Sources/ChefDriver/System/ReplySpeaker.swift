import AVFoundation
import ChefCore
import Combine

/// Chef's voice, as the conversation needs it.
@MainActor
protocol Voice: AnyObject {
    /// What he says now, or said until a moment ago (the microphone still hears it); nil when he is quiet.
    var saying: String? { get }
    func speak(_ text: String, afterwards: Bool)
    func stop()
}

extension Voice { func speak(_ text: String) { speak(text, afterwards: false) } }
extension LiveTalk: Voice {}

/// The voice of this Mac. When it speaks is decided in one place only, `LiveTalk`.
///
/// Uses the best installed (non-novelty) voice for the voice locale, or the system language
/// when none is set. Honors the user's Spoken Content / VoiceOver voice and rate when an
/// assistive technology is active.
@MainActor
final class ReplySpeaker: Voice {
    private let settings: AppSettings
    private let synthesizer = AVSpeechSynthesizer()
    private var cachedVoice: (language: String, voice: AVSpeechSynthesisVoice?)?
    private var subscriptions: Set<AnyCancellable> = []

    init(settings: AppSettings) {
        self.settings = settings

        // Turning the setting off silences a reply that is already playing.
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] in if self?.settings.speaks == .never { self?.stop() } }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.cachedVoice = nil }
            .store(in: &subscriptions)
    }

    var isSpeaking: Bool { synthesizer.isSpeaking }

    /// What he says now, or said until a moment ago (the microphone still hears it); nil when he is quiet.
    var saying: String? {
        if synthesizer.isSpeaking { spokeAt = ProcessInfo.processInfo.systemUptime }
        return ProcessInfo.processInfo.systemUptime - spokeAt < 0.6 ? lastWords : nil
    }
    private var lastWords = ""
    private var spokeAt: TimeInterval = -10

    /// Speaks `text`, cutting off anything still being spoken, or after it. Does nothing when he never speaks.
    func speak(_ text: String, afterwards: Bool) {
        guard settings.speaks != .never else { return }
        let spoken = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return }

        let after = afterwards && (synthesizer.isSpeaking || isWaiting)
        if !after { stop() }
        // He doesn't talk over somebody.
        if isWaiting || !synthesizer.isSpeaking && waits() {
            later.append(spoken)
            guard !isWaiting else { return }
            waiting = Task { [weak self] in
                for _ in 0..<60 where self?.waits() == true { try? await Task.sleep(for: .milliseconds(100)) }
                guard !Task.isCancelled, let self else { return }
                let texts = self.later
                (self.waiting, self.later) = (nil, [])
                for text in texts { self.say(text, after: self.synthesizer.isSpeaking) }
            }
            return
        }
        say(spoken, after: after)
    }

    /// Somebody is speaking to him.
    var waits: () -> Bool = { false }
    private var waiting: Task<Void, Never>?, later: [String] = []
    var isWaiting: Bool { waiting != nil }

    private func say(_ spoken: String, after waits: Bool) {
        let utterance = AVSpeechUtterance(string: spoken)
        utterance.voice = voice(for: speechLanguage)
        // A touch quicker than the default: replies are short status lines.
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.1)
        utterance.prefersAssistiveTechnologySettings = true
        (lastWords, spokeAt) = (waits ? lastWords + " " + spoken : spoken, ProcessInfo.processInfo.systemUptime)
        synthesizer.speak(utterance)
    }

    func stop() {
        waiting?.cancel()
        (waiting, later) = (nil, [])
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    // MARK: - Voice selection

    /// BCP-47 language for speech: the voice locale setting, or the system language.
    private var speechLanguage: String {
        let identifier = settings.voiceLocale.trimmingCharacters(in: .whitespacesAndNewlines)
        return identifier.isEmpty
            ? AVSpeechSynthesisVoice.currentLanguageCode()
            : identifier.replacingOccurrences(of: "_", with: "-")
    }

    /// The highest-quality installed voice for `language` (exact match first, then the same
    /// base language), skipping novelty and personal voices. Cached per language.
    private func voice(for language: String) -> AVSpeechSynthesisVoice? {
        if let cachedVoice, cachedVoice.language == language { return cachedVoice.voice }

        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        let baseLanguage = Self.baseLanguage(of: language)
        let exact = voices.filter { $0.language.caseInsensitiveCompare(language) == .orderedSame }
        let candidates = exact.isEmpty ? voices.filter { Self.baseLanguage(of: $0.language) == baseLanguage } : exact
        let best = candidates.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: language)

        cachedVoice = (language, best)
        return best
    }

    private static func baseLanguage(of identifier: String) -> String {
        (identifier.split(separator: "-").first.map(String.init) ?? identifier).lowercased()
    }
}

/// The loudspeaker for the sounds of the user's own voice server.
@MainActor
final class ServerSound: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var done: CheckedContinuation<Bool, Never>?

    var sound: ServerVoice.Sound { .init(play: { await self.play($0) }, stop: { self.stop() }) }

    private func play(_ data: Data) async -> Bool {
        stop()
        guard let player = try? AVAudioPlayer(data: data) else { return false }
        player.delegate = self
        if ProcessInfo.processInfo.environment["CHEF_MUTE"] == "1" { player.volume = 0 }
        self.player = player
        return await withCheckedContinuation { done in
            self.done = done
            if !player.play() { finish(false) }
        }
    }

    private func stop() {
        player?.stop()
        finish(true)
    }

    private func finish(_ isPlayed: Bool) {
        player = nil
        done?.resume(returning: isPlayed)
        done = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully isPlayed: Bool) { over(player, isPlayed) }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) { over(player, false) }
    private nonisolated func over(_ player: AVAudioPlayer, _ isPlayed: Bool) {
        let which = ObjectIdentifier(player)
        Task { @MainActor in if self.player.map(ObjectIdentifier.init) == which { self.finish(isPlayed) } }
    }
}
