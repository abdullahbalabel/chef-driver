import ChefCore
import CryptoKit
import Foundation
import os

/// The recommended speech model on this Mac (`EgyptianEars`): gets it once, starts it when somebody talks, and reads each
/// finished sentence again. Until it is ready, and whenever it can't be used, Apple's text counts. Sound never leaves the Mac.
@MainActor
final class VoiceModelStore: ObservableObject {
    static let shared = VoiceModelStore()

    @Published private(set) var state: VoiceModelState

    nonisolated static var downloadSize: String { L("2.5 GB", "2.5 جيجا") }
    /// How long it stays in memory after the microphone went off.
    private static let keepsFor: Duration = .seconds(600)

    private let log = Logger(subsystem: "app.chefdriver", category: "voice-model")
    private let folder: URL
    private let ears: EgyptianEars
    private var work: Task<Void, Never>?
    private var release: Task<Void, Never>?
    /// Sentences in a row it gave no answer to.
    private var failures = 0

    init(folder: URL = VoiceModelStore.folder, program: URL? = nil) {
        self.folder = folder
        ears = EgyptianEars(folder: folder, program: program)
        state = Self.stateOnDisk(folder)
    }

    /// ~/Library/Application Support/ChefDriver/Models/QwenCleo-ASR. The older model beside it is left alone.
    nonisolated static var folder: URL { AgentOptions.folder.appendingPathComponent("Models/QwenCleo-ASR", isDirectory: true) }

    nonisolated private static func stateOnDisk(_ folder: URL) -> VoiceModelState {
        !EgyptianEars.isBuiltIn ? .failed("Not in this build. Apple's speech recognition is used.") : EgyptianModel.isComplete(in: folder) ? .notLoaded : .notDownloaded
    }

    var isReady: Bool { state == .ready }

    // MARK: - Preparing

    /// Starts the model in the background when it is on this Mac. It is never downloaded without being asked for.
    func prepare() {
        release?.cancel()
        guard work == nil, state != .ready, EgyptianEars.isBuiltIn, EgyptianModel.isComplete(in: folder) else { return }
        work = Task {
            await start()
            work = nil
        }
    }

    /// Settings' buttons.
    func download() {
        guard work == nil, EgyptianEars.isBuiltIn else { return }
        work = Task {
            do {
                state = .downloading(0)
                try await EgyptianDownload.run(into: folder) { part in Task { @MainActor in self.downloaded(part) } }
                await start()
            } catch {
                log.error("Voice model download failed: \(error.localizedDescription, privacy: .public)")
                state = .failed("Couldn't download the voice model: \(Self.describe(error))")
            }
            work = nil
        }
    }

    func retry() { if EgyptianModel.isComplete(in: folder) { prepare() } else { download() } }

    private func start() async {
        state = .preparing
        let started = ContinuousClock.now
        guard await ears.start() else {
            state = .failed("The voice model didn't start. Apple's speech recognition is used.")
            return
        }
        state = .ready
        log.info("Voice model ready in \(String(describing: ContinuousClock.now - started), privacy: .public)")
    }

    /// The microphone is off: the memory is given back after a while.
    func releaseLater() {
        release?.cancel()
        guard work != nil || state == .ready else { return }
        release = Task {
            try? await Task.sleep(for: Self.keepsFor)
            guard !Task.isCancelled, state == .ready else { return }
            end()
        }
    }

    func end() {
        ears.end()
        state = Self.stateOnDisk(folder)
    }

    private func downloaded(_ part: Double) {
        // Updates can arrive out of order; only ever move forward, in whole percent.
        guard case .downloading(let current) = state, Int(part * 100) > Int(current * 100) else { return }
        state = .downloading(part)
    }

    private static func describe(_ error: Error) -> String {
        if let urlError = error as? URLError, urlError.code == .notConnectedToInternet { return "you're offline. Connect to the internet and retry." }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: - Reading

    /// The model's text for one utterance (16 kHz mono, at most 35 s). Gives up after `FinalTranscriptDecision.wait`.
    /// `forWord`: one certain word is asked for, so a less sure reading is good enough.
    func transcribe(_ samples: [Float], forWord: Bool = false) async -> ModelTranscriptOutcome {
        guard state == .ready else {
            // One that failed is started again when listening begins or from Settings, not on every sentence.
            if case .failed = state { return .notReady }
            prepare()
            return .notReady
        }
        let ears = self.ears
        let seconds = Double(samples.count) / Double(UtteranceRecorder.sampleRate)
        guard let heard = await firstResult(within: FinalTranscriptDecision.wait(audioSeconds: seconds), { await ears.hear(samples) }) else { return .timedOut }
        guard let heard else {
            failures += 1
            // It isn't started again and again for nothing; Settings has a button for that.
            state = failures < 3 ? Self.stateOnDisk(folder) : .failed("The voice model stopped working. Apple's speech recognition is used.")
            return .failed("no answer")
        }
        failures = 0
        return heard.sure >= (forWord ? EgyptianEars.sureOfTheWord : EgyptianEars.sure) ? .text(heard.text) : .failed("not sure of the words (\(heard.sure))")
    }
}

/// Gets the model's files, goes on where a lost connection stopped it, and keeps nothing but the exact files.
private final class EgyptianDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    struct Problem: LocalizedError { let errorDescription: String? }
    private static let tries = 6

    private let progress: @Sendable (Int64) -> Void
    private let kept: URL
    private var done: CheckedContinuation<Void, Error>?
    private var failure: Error?

    private init(kept: URL, progress: @escaping @Sendable (Int64) -> Void) { (self.kept, self.progress) = (kept, progress) }

    static func run(into folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let all = EgyptianModel.files.reduce(0) { $0 + $1.bytes }
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free < all + 1_000_000_000 {
            throw Problem(errorDescription: "it needs 2.5 GB of free space.")
        }
        var before: Int64 = 0
        for file in EgyptianModel.files {
            let place = folder.appendingPathComponent(file.name), part = folder.appendingPathComponent(file.name + ".part"), start = before
            before += file.bytes
            if (try? FileManager.default.attributesOfItem(atPath: place.path)[.size] as? Int64) == file.bytes { continue }
            try await get(EgyptianModel.source.appendingPathComponent(file.name), to: part) { progress(Double(start + $0) / Double(all)) }
            guard try await Task.detached(operation: { try Self.fingerprint(part) }).value == file.sha256 else {
                try? FileManager.default.removeItem(at: part)
                throw Problem(errorDescription: "the file that came isn't the right one.")
            }
            _ = try? FileManager.default.removeItem(at: place)
            try FileManager.default.moveItem(at: part, to: place)
        }
    }

    private static func get(_ url: URL, to part: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        var rest: Data?
        for attempt in 1...tries {
            let one = EgyptianDownload(kept: part, progress: progress)
            let session = URLSession(configuration: .ephemeral, delegate: one, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            do {
                return try await withCheckedThrowingContinuation { done in
                    one.done = done
                    (rest.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)).resume()
                }
            } catch {
                rest = (error as? URLError)?.downloadTaskResumeData
                guard attempt < tries, error is URLError, !Task.isCancelled else { throw error }
                try await Task.sleep(for: .seconds(2 * attempt))
            }
        }
    }

    static func fingerprint(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let piece = try file.read(upToCount: 8 << 20), !piece.isEmpty else { return false }
            hash.update(data: piece)
            return true
        }) {}
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) { progress(totalBytesWritten) }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            if let answer = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(answer.statusCode) { throw Problem(errorDescription: "the server answered \(answer.statusCode).") }
            _ = try? FileManager.default.removeItem(at: kept)
            try FileManager.default.moveItem(at: location, to: kept)
        } catch { failure = error }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error ?? failure { done?.resume(throwing: error) } else { done?.resume() }
        done = nil
    }
}
