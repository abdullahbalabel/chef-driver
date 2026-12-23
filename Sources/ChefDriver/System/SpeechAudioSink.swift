import AVFoundation
import Foundation
import ChefCore

/// Bridges the audio tap thread and the main actor: hands each captured buffer to the current
/// recognizer (`setConsumer`), turns buffers into a smoothed 0...1 input level at about 20 Hz, keeps a
/// simple voice-activity signal (energy well above an adaptive noise floor) and, when the final text
/// comes from the on-device model, records the audio for it (`UtteranceRecorder`).
final class SpeechAudioSink: @unchecked Sendable {
    typealias Consumer = @Sendable (AVAudioPCMBuffer) -> Void

    /// Seconds between level updates.
    private static let levelInterval: TimeInterval = 0.05
    /// How far above the noise floor (on the 0...1 level scale, ~7.5 dB) counts as voice.
    private static let voiceMargin: Float = 0.15
    /// Per-window rate at which the noise floor creeps up toward louder steady noise.
    private static let noiseFloorRise: Float = 0.01

    private let levelHandler: @Sendable (Float) -> Void
    private let recorder: UtteranceRecorder?
    /// Takes the sound as well, 16,000 numbers a second, while it wants any. On the tap's thread.
    private let taker: SoundTaker?
    private let small = StreamingAudioConverter(outputFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(UtteranceRecorder.sampleRate), channels: 1, interleaved: false)!)
    private let lock = NSLock()
    // Guarded by `lock`.
    private var consumer: Consumer?
    private var smoothedLevel: Float = 0
    private var lastLevelDue: TimeInterval = 0
    private var noiseFloor: Float?
    private var lastVoiceTime: TimeInterval = -.infinity

    init(recorder: UtteranceRecorder?, taker: SoundTaker? = nil, levelHandler: @escaping @Sendable (Float) -> Void) {
        self.recorder = recorder
        self.taker = taker
        self.levelHandler = levelHandler
    }

    /// Where captured audio goes (nil: nowhere, e.g. while a recognizer restarts).
    func setConsumer(_ consumer: Consumer?) {
        lock.lock()
        self.consumer = consumer
        lock.unlock()
    }

    /// True if a buffer within the last `interval` seconds contained voice-level energy.
    func heardVoice(within interval: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return ProcessInfo.processInfo.systemUptime - lastVoiceTime < interval
    }

    /// Called on the tap's thread for every captured buffer.
    func consume(_ buffer: AVAudioPCMBuffer) {
        let windows = Self.windowLevels(of: buffer)
        let windowFrames = Self.windowFrames(for: buffer.format)
        let now = ProcessInfo.processInfo.systemUptime
        var updates: [(delay: TimeInterval, level: Float)] = []
        var voicedOffsets: [Int] = []

        lock.lock()
        let consumer = self.consumer
        // macOS usually delivers ~100 ms buffers; each is split into 50 ms windows whose levels
        // are spread out over time, so the meter moves at ~20 Hz instead of ~10 Hz.
        for (index, raw) in windows.enumerated() {
            // The floor follows quiet windows down at once and louder steady noise up slowly.
            let floor = noiseFloor.map { raw < $0 ? raw : $0 + (raw - $0) * Self.noiseFloorRise } ?? raw
            noiseFloor = floor
            if raw > floor + Self.voiceMargin {
                lastVoiceTime = now
                voicedOffsets.append(index * windowFrames)
            }
            // Fast attack, slower release: the meter jumps with speech and settles gently.
            smoothedLevel += (raw - smoothedLevel) * (raw > smoothedLevel ? 0.6 : 0.25)
            let due = now + Double(index) * Self.levelInterval
            if due - lastLevelDue >= Self.levelInterval * 0.9 {
                lastLevelDue = due
                updates.append((due - now, smoothedLevel))
            }
        }
        lock.unlock()

        consumer?(buffer)
        recorder?.record(buffer, voicedFrameOffsets: voicedOffsets)
        if let taker, taker.isOn, let less = small.convert(buffer), let data = less.floatChannelData { taker.take(Array(UnsafeBufferPointer(start: data[0], count: Int(less.frameLength)))) }

        let handler = levelHandler
        for update in updates {
            let level = update.level
            if update.delay <= 0 {
                DispatchQueue.main.async { handler(level) }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + update.delay) { handler(level) }
            }
        }
    }

    private static func windowFrames(for format: AVAudioFormat) -> Int {
        max(1, Int(format.sampleRate * levelInterval))
    }

    /// RMS level of each ~50 ms window of the first channel, mapped to 0...1.
    private static func windowLevels(of buffer: AVAudioPCMBuffer) -> [Float] {
        guard let channels = buffer.floatChannelData, buffer.format.channelCount > 0 else { return [] }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return [] }
        let samples = channels[0]
        let windowFrames = windowFrames(for: buffer.format)

        var levels: [Float] = []
        levels.reserveCapacity(frames / windowFrames + 1)
        var start = 0
        while start < frames {
            let end = min(frames, start + windowFrames)
            var sumOfSquares: Float = 0
            for i in start..<end { sumOfSquares += samples[i] * samples[i] }
            levels.append(normalizedLevel(rms: (sumOfSquares / Float(end - start)).squareRoot()))
            start = end
        }
        return levels
    }

    /// Maps RMS amplitude onto a -50...0 dBFS scale, which follows perceived loudness: room
    /// noise sits near 0 and normal speech lands around the middle.
    private static func normalizedLevel(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        return min(1, max(0, (20 * log10(rms) + 50) / 50))
    }
}

/// Hands the microphone's sound on to the main actor, only while somebody there wants it.
final class SoundTaker: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    private let handler: @Sendable ([Float]) -> Void
    init(_ handler: @escaping @Sendable ([Float]) -> Void) { self.handler = handler }
    var isOn: Bool { get { lock.lock(); defer { lock.unlock() }; return on } set { lock.lock(); on = newValue; lock.unlock() } }
    func take(_ sound: [Float]) { DispatchQueue.main.async { [handler] in handler(sound) } }
}

/// Converts a stream of captured buffers to one format, keeping the resampler's state between
/// buffers. Rebuilds itself when the input format changes (another microphone). Not thread-safe.
final class StreamingAudioConverter {
    let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    init(outputFormat: AVAudioFormat) {
        self.outputFormat = outputFormat
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0 else { return nil }
        if inputFormat != buffer.format {
            inputFormat = buffer.format
            converter = AVAudioConverter(from: buffer.format, to: outputFormat)
            // Several input channels (an aggregate device) are mixed rather than all but one dropped.
            converter?.downmix = true
        }
        guard let converter else { return nil }
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }
}

/// Keeps the last 35 s of microphone audio as 16 kHz mono Float32 and remembers where the current
/// utterance began, so a finished utterance can be transcribed again by the on-device model.
/// `record` runs on the tap's thread; `takeUtterance` and `restart` on the main actor.
final class UtteranceRecorder: @unchecked Sendable {
    static let sampleRate = 16_000

    private let lock = NSLock()
    // Guarded by `lock`.
    private var ring = AudioRing(capacity: Int(UtteranceAudioWindow.maxSeconds) * UtteranceRecorder.sampleRate)
    private let converter = StreamingAudioConverter(
        outputFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(UtteranceRecorder.sampleRate),
                                    channels: 1, interleaved: false)!)
    private var utteranceStart: Int64 = 0
    private var firstVoice: Int64?
    private var wordsBegan: Int64?

    /// Appends a captured buffer. `voicedFrameOffsets`: frame offsets (in the buffer's own rate) of
    /// the windows that sounded like speech.
    func record(_ buffer: AVAudioPCMBuffer, voicedFrameOffsets: [Int]) {
        lock.lock()
        defer { lock.unlock() }
        guard let converted = converter.convert(buffer), let data = converted.floatChannelData else { return }
        let position = ring.totalWritten
        if firstVoice == nil, let offset = voicedFrameOffsets.first {
            let scale = Double(Self.sampleRate) / buffer.format.sampleRate
            firstVoice = position + Int64((Double(offset) * scale).rounded())
        }
        ring.append(UnsafeBufferPointer(start: data[0], count: Int(converted.frameLength)))
    }

    /// The audio of the utterance that just ended (nil if it is longer than the model's window or its
    /// start is no longer held); the next utterance starts here.
    func takeUtterance() -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        let end = ring.totalWritten
        let selection = UtteranceAudioWindow.select(utteranceStart: utteranceStart, firstVoice: firstVoice, wordsBegan: wordsBegan, end: end,
                                                    oldestAvailable: ring.oldestAvailable, sampleRate: Self.sampleRate)
        utteranceStart = end
        (firstVoice, wordsBegan) = (nil, nil)
        guard case .samples(let range) = selection else { return nil }
        return ring.samples(in: range)
    }

    /// The live recognizer has the first word of the current utterance.
    func wordsBegin() {
        lock.lock()
        wordsBegan = ring.totalWritten
        lock.unlock()
    }

    /// Starts a new utterance at the current position (listening started).
    func restart() {
        lock.lock()
        utteranceStart = ring.totalWritten
        (firstVoice, wordsBegan) = (nil, nil)
        lock.unlock()
    }
}
