import AVFoundation
import Foundation
import ChefCore
import Speech

/// `ChefDriver --transcribe-bench <dir> [--locale <id>] [--model <folder>] [--no-apple] [--verbose]`: compares speech engines
/// on recorded clips, never the microphone. Every `.wav` / `.aiff` / `.aif` / `.caf` / `.m4a` in `dir`
/// with a sibling `.txt` (the reference transcript) is transcribed by
///   - Apple SpeechAnalyzer + SpeechTranscriber in file mode (macOS 26+), the live engine's model, and
///   - the Egyptian model, which writes the final text (its folder is the app's own, or `--model`),
/// and the word error rate and per-clip time of each are printed, and how sure the model is of each clip. Times are warm.
/// Nothing is downloaded here.
///
/// `--live [count]` then plays the first `count` clips (default 12), in real time and each followed by
/// 1.2 s of quiet (noise at the clip's own floor), through the app's own live path: `SpeechAudioSink` and `UtteranceRecorder`, the
/// SpeechAnalyzer engine's volatile results, and at each pause a commit that sends the recorded audio
/// to `VoiceModelStore` with its own time limit. Only the microphone and the commit timer are left out.
@MainActor
enum TranscribeBench {
    struct Clip {
        let name: String
        let url: URL
        let reference: String
        let samples: [Float]
        var seconds: Double { Double(samples.count) / 16_000 }
    }

    struct EngineRun {
        let name: String
        var texts: [String] = []
        var seconds: [Double] = []
        var setupNotes: [String] = []
        var unavailable: String?
    }

    static func run(arguments: [String]) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let path = DebugOptions.value(after: "--transcribe-bench", in: arguments) else {
            print("usage: ChefDriver --transcribe-bench <dir> [--locale ar-EG] [--model <folder>] [--no-apple] [--verbose] [--live [count]]")
            return 2
        }
        let localeID = DebugOptions.value(after: "--locale", in: arguments) ?? "ar-EG"
        let verbose = arguments.contains("--verbose")
        let clips: [Clip]
        do {
            clips = try loadClips(in: URL(fileURLWithPath: path))
        } catch {
            print("error: \(error.localizedDescription)")
            return 1
        }
        guard !clips.isEmpty else {
            print("No audio files with a sibling .txt in \(path)")
            return 2
        }
        let total = clips.reduce(0) { $0 + $1.seconds }
        print("\(clips.count) clips, \(String(format: "%.1f", total)) s of audio. Locale \(localeID).")
        print("Machine: \(machineDescription())\n")

        var runs: [EngineRun] = []
        if !arguments.contains("--no-apple") { runs.append(await runApple(clips, locale: Locale(identifier: localeID))) }
        let folder = DebugOptions.value(after: "--model", in: arguments).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? VoiceModelStore.folder
        runs.append(await runEgyptian(clips, folder: folder))
        report(clips: clips, runs: runs, verbose: verbose)

        if arguments.contains("--live") {
            let count = Int(DebugOptions.value(after: "--live", in: arguments) ?? "") ?? 12
            await simulateLive(clips: Array(clips.prefix(count)), locale: Locale(identifier: localeID), folder: folder)
        }
        return 0
    }

    // MARK: - Clips

    private static func loadClips(in directory: URL) throws -> [Clip] {
        let audioExtensions: Set<String> = ["wav", "aiff", "aif", "caf", "m4a"]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { audioExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var clips: [Clip] = []
        for url in files {
            let referenceURL = url.deletingPathExtension().appendingPathExtension("txt")
            guard let reference = try? String(contentsOf: referenceURL, encoding: .utf8) else { continue }
            let samples = try samples(of: url)
            clips.append(Clip(name: url.deletingPathExtension().lastPathComponent, url: url,
                              reference: reference.trimmingCharacters(in: .whitespacesAndNewlines), samples: samples))
        }
        return clips
    }

    private static func samples(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let whole = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return [] }
        try file.read(into: whole)
        let converter = StreamingAudioConverter(outputFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(UtteranceRecorder.sampleRate), channels: 1, interleaved: false)!)
        guard let converted = converter.convert(whole), let data = converted.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(converted.frameLength)))
    }

    // MARK: - Engines

    private static func runApple(_ clips: [Clip], locale: Locale) async -> EngineRun {
        var run = EngineRun(name: "Apple SpeechAnalyzer")
        #if compiler(>=6.2)
        guard #available(macOS 26, *) else {
            run.unavailable = "needs macOS 26"
            return run
        }
        print("Apple SpeechAnalyzer: preparing…")
        do {
            guard SpeechTranscriber.isAvailable,
                  let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
                run.unavailable = "no SpeechTranscriber for \(locale.identifier)"
                return run
            }
            run.setupNotes.append("locale \(supported.identifier)")
            let probe = SpeechTranscriber(locale: supported, preset: .transcription)
            if await AssetInventory.status(forModules: [probe]) != .installed {
                let started = ContinuousClock.now
                if let request = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
                    try await request.downloadAndInstall()
                }
                run.setupNotes.append("model download \(format(ContinuousClock.now - started))")
            }
            let first = try await timed { try await appleTranscribe(clips[0].url, locale: supported) }
            run.setupNotes.append("first call \(format(first.seconds))")
            for clip in clips {
                let result = try await timed { try await appleTranscribe(clip.url, locale: supported) }
                run.texts.append(result.value)
                run.seconds.append(result.seconds)
            }
        } catch {
            run.unavailable = "failed: \(error.localizedDescription)"
        }
        #else
        run.unavailable = "built without the macOS 26 SDK"
        #endif
        return run
    }

    #if compiler(>=6.2)
    @available(macOS 26, *)
    private static func appleTranscribe(_ url: URL, locale: Locale) async throws -> String {
        let file = try AVAudioFile(forReading: url)
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let results = transcriber.results
        let collector = Task { () throws -> String in
            var parts: [String] = []
            for try await result in results where result.isFinal {
                parts.append(String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return parts.filter { !$0.isEmpty }.joined(separator: " ")
        }
        let analyzer = try await SpeechAnalyzer(inputAudioFile: file, modules: [transcriber], finishAfterFile: true)
        let text = try await collector.value
        withExtendedLifetime(analyzer) {}
        return text
    }
    #endif

    private static func runEgyptian(_ clips: [Clip], folder: URL) async -> EngineRun {
        var run = EngineRun(name: "Egyptian model")
        guard EgyptianEars.isBuiltIn, EgyptianModel.isComplete(in: folder) else {
            run.unavailable = EgyptianEars.isBuiltIn ? "it isn't in \(folder.path)" : "not in this build (scripts/build_ears.sh)"
            return run
        }
        let ears = EgyptianEars(folder: folder)
        let start = await timed { await ears.start() }
        run.setupNotes.append("\(start.value ? "ready" : "didn't start") after \(format(start.seconds))")
        print("clip | sure | text")
        for clip in clips {
            let result = await timed { await ears.hear(clip.samples) }
            guard let heard = result.value else { run.unavailable = "no answer for \(clip.name)"; break }
            print("\(clip.name) | \(heard.sure) | \(heard.text)")
            run.texts.append(heard.text)
            run.seconds.append(result.seconds)
        }
        ears.end()
        return run
    }

    // MARK: - Live path

    /// See the type's documentation (`--live`).
    private static func simulateLive(clips: [Clip], locale: Locale, folder: URL) async {
        print("\nLive path (\(clips.count) clips played in real time through SpeechAudioSink, SpeechAnalyzer and VoiceModelStore):")
        #if compiler(>=6.2)
        guard #available(macOS 26, *) else {
            print("needs macOS 26")
            return
        }
        let store = VoiceModelStore(folder: folder)
        store.prepare()
        let waitStarted = ContinuousClock.now
        while !store.isReady, ContinuousClock.now - waitStarted < .seconds(600) {
            if case .failed(let message) = store.state {
                print(message)
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        print("VoiceModelStore ready after \(format(ContinuousClock.now - waitStarted)) (load and warm-up in this process)")

        // Not for Arabic: then the clips go the same way without Apple's words.
        let engine: AnalyzerSpeechEngine?
        do {
            engine = try await AnalyzerSpeechEngine.make(locale: locale, waitForModel: true)
            if engine == nil { print("SpeechAnalyzer can't serve \(locale.identifier)") }
        } catch {
            print("SpeechAnalyzer failed: \(error.localizedDescription)")
            return
        }
        let recorder = UtteranceRecorder()
        let sink = SpeechAudioSink(recorder: recorder, levelHandler: { _ in })
        var liveText = ""
        var partials = 0
        engine?.onText = { text in
            liveText = text
            partials += 1
        }
        engine?.onFailure = { message in print("engine failure: \(message)") }
        engine?.attach(sink)
        recorder.restart()

        var appleErrors = 0, finalErrors = 0, words = 0, fromModel = 0
        var modelTimes: [Double] = []
        print("clip | live partials | Apple live WER | final WER | final from | model ms | final text")
        for clip in clips {
            partials = 0
            do {
                try await play(clip.url, silenceAfter: 1.2, into: sink)
            } catch {
                print("\(clip.name): couldn't play: \(error.localizedDescription)")
                continue
            }
            // What SpeechListener.commitUncommittedText does at a pause.
            let apple = liveText
            let audio = recorder.takeUtterance()
            liveText = ""
            engine?.startNextUtterance()
            let started = ContinuousClock.now
            var outcome = ModelTranscriptOutcome.audioUnavailable
            if let audio { outcome = await store.transcribe(audio) }
            let modelSeconds = seconds(ContinuousClock.now - started)
            let audioSeconds = Double(audio?.count ?? 0) / Double(UtteranceRecorder.sampleRate)
            let choice = FinalTranscriptDecision.choose(apple: apple, model: outcome, audioSeconds: audioSeconds)

            let appleCounts = WordErrorRate.counts(reference: clip.reference, hypothesis: apple)
            let finalCounts = WordErrorRate.counts(reference: clip.reference, hypothesis: choice.text)
            appleErrors += appleCounts.errors
            finalErrors += finalCounts.errors
            words += finalCounts.words
            if choice.source == .model { fromModel += 1 }
            modelTimes.append(modelSeconds)
            let source = choice.source == .model ? "model" : "Apple (\(choice.fallbackReason ?? ""))"
            let appleRate = Double(appleCounts.errors) / Double(max(1, appleCounts.words)) * 100
            let finalRate = Double(finalCounts.errors) / Double(max(1, finalCounts.words)) * 100
            var cells: [String] = [clip.name, "\(partials)"]
            cells.append(String(format: "%.1f", appleRate))
            cells.append(String(format: "%.1f", finalRate))
            cells.append(source)
            cells.append(String(format: "%.0f", modelSeconds * 1000))
            cells.append(choice.text + String(format: " [%.1f s audio]", audioSeconds))
            cells.append("live: " + apple)
            print(cells.joined(separator: " | "))
        }
        engine?.end()
        store.end()
        let totalWords = max(1, words)
        let rate: (Int) -> String = { errors in
            let percent = Double(errors) / Double(totalWords) * 100
            return String(format: "%.2f%% (%d/%d)", percent, errors, words)
        }
        let meanWait = modelTimes.reduce(0, +) / Double(max(1, modelTimes.count)) * 1000
        print("Live Apple WER \(rate(appleErrors)); sent text WER \(rate(finalErrors)); "
              + "\(fromModel)/\(clips.count) from the model; model wait mean \(String(format: "%.0f", meanWait)) ms")
        #else
        print("built without the macOS 26 SDK")
        #endif
    }

    /// Feeds a file to the sink in 100 ms buffers at real-time pace, then `silenceAfter` seconds of
    /// "silence": noise at the level of the file's quietest 100 ms, as a microphone keeps hearing the room
    /// (digital zeros after a noisy clip would skew the model's feature normalization).
    private static func play(_ url: URL, silenceAfter: Double, into sink: SpeechAudioSink) async throws {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let chunk = AVAudioFrameCount(format.sampleRate / 10)
        var quietestRMS = Float.greatestFiniteMagnitude
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
            try file.read(into: buffer, frameCount: chunk)
            guard buffer.frameLength > 0 else { break }
            if buffer.frameLength == chunk { quietestRMS = min(quietestRMS, rms(of: buffer)) }
            sink.consume(buffer)
            try? await Task.sleep(for: .milliseconds(100))
        }
        let level = quietestRMS == .greatestFiniteMagnitude ? 0 : quietestRMS
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<Int(silenceAfter * 10) {
            guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk),
                  let channels = silence.floatChannelData else { return }
            silence.frameLength = chunk
            for channel in 0..<Int(format.channelCount) {
                for frame in 0..<Int(chunk) {
                    // Sum of uniforms: roughly Gaussian with standard deviation `level`.
                    var sum: Float = 0
                    for _ in 0..<3 { sum += Float.random(in: -1...1, using: &generator) }
                    channels[channel][frame] = sum * level
                }
            }
            sink.consume(silence)
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func rms(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for frame in 0..<Int(buffer.frameLength) { sum += data[0][frame] * data[0][frame] }
        return (sum / Float(buffer.frameLength)).squareRoot()
    }

    // MARK: - Report

    private static func report(clips: [Clip], runs: [EngineRun], verbose: Bool) {
        let usable = runs.filter { $0.unavailable == nil && $0.texts.count == clips.count }
        print("")
        for run in runs {
            let notes = run.unavailable ?? run.setupNotes.joined(separator: "; ")
            print("\(run.name): \(notes)")
        }

        print("\nPer clip (WER %, warm ms):")
        let header = ["clip", "words"] + usable.flatMap { ["\(shortName($0)) WER", "\(shortName($0)) ms"] }
        print(header.joined(separator: " | "))
        for (index, clip) in clips.enumerated() {
            var cells = [clip.name, "\(WordErrorRate.normalizedWords(clip.reference).count)"]
            for run in usable {
                let rate = WordErrorRate.rate(reference: clip.reference, hypothesis: run.texts[index])
                cells.append(String(format: "%.1f", rate * 100))
                cells.append(String(format: "%.0f", run.seconds[index] * 1000))
            }
            print(cells.joined(separator: " | "))
        }

        // Groups by the voice tag after the clip number ("03-rishi-en_IN" → "rishi-en_IN").
        let groups = Dictionary(grouping: clips.indices) { index -> String in
            let parts = clips[index].name.split(separator: "-", maxSplits: 1)
            return parts.count == 2 ? String(parts[1]) : "all"
        }
        print("\nWER by voice (errors / reference words):")
        print((["voice"] + usable.map(shortName)).joined(separator: " | "))
        for key in groups.keys.sorted() {
            let indices = groups[key] ?? []
            var cells = [key]
            for run in usable { cells.append(aggregate(clips: clips, run: run, indices: indices)) }
            print(cells.joined(separator: " | "))
        }
        var totalCells = ["ALL"]
        for run in usable { totalCells.append(aggregate(clips: clips, run: run, indices: Array(clips.indices))) }
        print(totalCells.joined(separator: " | "))

        print("\nWarm latency per clip (ms): mean / median / max")
        for run in usable {
            let ms = run.seconds.map { $0 * 1000 }.sorted()
            let mean = ms.reduce(0, +) / Double(ms.count)
            print("\(run.name): \(String(format: "%.0f / %.0f / %.0f", mean, ms[ms.count / 2], ms.last ?? 0))")
        }

        print("\nTranscripts that differ from the reference:")
        for (index, clip) in clips.enumerated() {
            var lines: [String] = []
            for run in usable {
                let text = run.texts[index]
                let errors = WordErrorRate.counts(reference: clip.reference, hypothesis: text).errors
                if verbose || errors > 0 { lines.append("  \(shortName(run)) [\(errors)]: \(text)") }
            }
            guard !lines.isEmpty else { continue }
            print("\(clip.name)  ref: \(clip.reference)")
            lines.forEach { print($0) }
        }
    }

    private static func aggregate(clips: [Clip], run: EngineRun, indices: [Int]) -> String {
        var errors = 0
        var words = 0
        for index in indices {
            let counts = WordErrorRate.counts(reference: clips[index].reference, hypothesis: run.texts[index])
            errors += counts.errors
            words += counts.words
        }
        let rate = words == 0 ? 0 : Double(errors) / Double(words) * 100
        return String(format: "%.2f%% (%d/%d)", rate, errors, words)
    }

    private static func shortName(_ run: EngineRun) -> String {
        String(run.name.split(separator: " ").first ?? Substring(run.name))
    }

    // MARK: - Helpers

    private static func timed<T>(_ work: () async throws -> T) async rethrows -> (value: T, seconds: Double) {
        let started = ContinuousClock.now
        let value = try await work()
        let elapsed = ContinuousClock.now - started
        return (value, Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    }

    private static func format(_ duration: Duration) -> String {
        format(seconds(duration))
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private static func format(_ seconds: Double) -> String {
        seconds >= 10 ? String(format: "%.1f s", seconds) : String(format: "%.0f ms", seconds * 1000)
    }

    private static func machineDescription() -> String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var chars = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &chars, &size, nil, 0)
        let chip = String(cString: chars)
        let memory = ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory)
        return "\(chip), \(memory), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }
}
