import AVFoundation
import ChefCore
import Foundation
import HandCore
import QuartzCore

/// Hears what is said while the finger is up, and only then. The sound stays in memory and is dropped once it is text.
final class HandEars {
    /// The speech model is on this Mac.
    static var isReady: Bool { EgyptianEars.isBuiltIn && EgyptianModel.isComplete(in: VoiceModelStore.folder) }
    static let rate = 16000.0
    /// Something was said, from when to when (`CACurrentMediaTime`).
    var said: (_ text: String, _ from: Double, _ to: Double) -> Void = { _, _, _ in }
    /// On the main thread: until when what was said counts no more.
    private(set) var droppedAt = 0.0
    var hears: (Bool) -> Void = { _ in }
    /// Somebody speaks right now, or no more.
    var voice: (Bool) -> Void = { _ in }
    /// What became of each sound that could have been a sentence. Never the words.
    enum Fate: String { case knock, unsure, late, dropped, noModel, words }
    var fate: (_ what: Fate, _ loudest: Double, _ room: Double, _ seconds: Double) -> Void = { _, _, _, _ in }

    /// A new one each time: headphones come and go, and with them the kind of sound.
    private var engine: AVAudioEngine?, changed: NSObjectProtocol?
    /// Goes up when everything that was said so far counts no more.
    private var round = 0, restarts: [Double] = []
    private let queue = DispatchQueue(label: "app.chefdriver.hands.ears", qos: .userInitiated)
    private var sound: [Float] = [], gate = Gate(), wasVoice = false
    /// Read at the first short silence: a quick command is done then and there, and anything else is ready when the sentence ends.
    private var early: (key: Double, text: String??)?
    private var isOpen = false, closesAt: Double?

    static func allowed() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    /// Chef's own speech model: the one he listens with, once in memory. Empty: something was heard, but not clearly. Nil: nobody answered.
    private func read(_ samples: [Float]) async -> String? {
        switch await VoiceModelStore.shared.transcribe(samples) {
        case .text(let text): text
        case .failed(let why) where why.hasPrefix("not sure"): ""
        default: nil
        }
    }

    func open() { queue.async { self.closesAt = nil; if !self.isOpen { self.begin() } } }
    /// The finger went down. Who is in the middle of a sentence is heard out, and who is about to say one has a moment.
    func close() { queue.async { if self.isOpen, self.closesAt == nil { self.closesAt = CACurrentMediaTime() + 1.5 } } }

    /// Stop, the lock screen, the switch: at once, and what was said is forgotten.
    func drop() { droppedAt = CACurrentMediaTime(); queue.async { self.round += 1; if self.isOpen { self.end() } } }

    private func begin() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.rate, channels: 1, interleaved: false), let converter = AVAudioConverter(from: format, to: mono) else { return }
        (self.engine, sound, isOpen) = (engine, [], true)
        gate.open(); tune()
        changed = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async { guard let self, self.isOpen, self.engine === engine else { return }; let closes = self.closesAt; self.end()
                // Opening the microphone can itself change the headphones: not again and again.
                self.restarts.removeAll { CACurrentMediaTime() - $0 > 10 }
                if closes == nil, self.restarts.count < 3 { self.restarts.append(CACurrentMediaTime()); self.begin() }
            }
        }
        input.installTap(onBus: 0, bufferSize: 1600, format: format) { [weak self] buffer, _ in
            guard let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * Self.rate / format.sampleRate) + 64) else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true; status.pointee = .haveData; return buffer
            }
            guard let data = out.floatChannelData?[0], out.frameLength > 0 else { return }
            let piece = Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
            self?.queue.async { self?.take(piece) }
        }
        do { try engine.start(); hears(true) } catch { end() }
    }

    /// Tests: a recording (16 kHz, one channel) at its own pace, as if it was said while the finger is up.
    func play(_ samples: [Float]) {
        queue.async { (self.sound, self.isOpen) = ([], true); self.gate.open(); self.tune() }
        for at in stride(from: 0, to: samples.count, by: 800) { let piece = Array(samples[at..<min(samples.count, at + 800)]); queue.async { self.take(piece) }; usleep(50000) }
    }

    private func end() {
        if let changed { NotificationCenter.default.removeObserver(changed) }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        (engine, changed) = (nil, nil)
        (isOpen, closesAt, sound) = (false, nil, [])
        gate.open(); early = nil
        if wasVoice { wasVoice = false; voice(false) }
        hears(false)
    }

    private func tune() {
        let over = HandKeep.store.double(forKey: "voiceOver"), least = HandKeep.store.double(forKey: "voiceLeast")
        if over > 0 { gate.over = over }
        if least > 0 { gate.least = least }
    }

    private func take(_ piece: [Float]) {
        guard isOpen, !piece.isEmpty else { return }
        let now = CACurrentMediaTime(), seconds = Double(piece.count) / Self.rate
        let level = Double((piece.reduce(0) { $0 + $1 * $1 } / Float(piece.count)).squareRoot())
        let ended = gate.take(level, seconds: seconds, now: now)
        sound += piece
        if gate.isVoice != wasVoice { wasVoice = gate.isVoice; voice(wasVoice) }
        if let (sentence, counts) = ended {
            let samples = sound, round = round, loudest = gate.loudest, room = gate.room, before = early
            (sound, early) = ([], nil)
            if !counts { fate(.knock, loudest, room, sentence.to - sentence.from) }
            else if let before, before.key == sentence.to {
                let tell = { (text: String?) in self.tell(text, sentence, round, loudest, room) }
                if let text = before.text { tell(text) } else { waits[before.key] = tell }
            } else { Task { let text = await self.read(samples); self.queue.async { self.tell(text, sentence, round, loudest, room) } } }
        }
        // Only for something short, which could be a command, and one at a time: a long talk is read once, at its end.
        else if let from = gate.from, gate.last - from < 3.5, !isReading, gate.rests(0.28, now: now), early?.key != gate.last {
            isReading = true
            let samples = sound, round = round, key = gate.last, loudest = gate.loudest, room = gate.room
            early = (key, nil)
            Task { let text = await self.read(samples); self.queue.async {
                self.isReading = false
                if let tell = self.waits.removeValue(forKey: key) { return tell(text) }
                guard self.early?.key == key else { return }
                self.early!.text = .some(text)
                // Nothing more was said since.
                guard round == self.round, self.gate.from == from, self.gate.last == key, let text, Quick.of(text) != nil else { return }
                self.gate.cut(); (self.sound, self.early) = ([], nil)
                self.tell(text, .init(from: from, to: key), round, loudest, room)
            } }
        }
        // A moment from before the voice belongs to the sentence: words begin softly.
        else if gate.from == nil, sound.count > Int(Self.rate * 0.5) { sound.removeFirst(sound.count - Int(Self.rate * 0.5)) }
        if let closesAt, now > closesAt, gate.from == nil { end() }
    }

    private var isReading = false
    /// Sentences that ended before the model had read their early part.
    private var waits: [Double: (String?) -> Void] = [:]

    private func tell(_ text: String?, _ sentence: Gate.Sentence, _ round: Int, _ loudest: Double, _ room: Double) {
        // An answer that comes long after (the model was still loading) could do something nobody expects any more.
        let waited = CACurrentMediaTime() - sentence.to
        let what: Fate = text == nil ? .noModel : round != self.round ? .dropped : waited > 8 ? .late : text == "" ? .unsure : .words
        fate(what, loudest, room, sentence.to - sentence.from)
        if what == .words, let text { said(text, sentence.from, sentence.to) }
    }
}
