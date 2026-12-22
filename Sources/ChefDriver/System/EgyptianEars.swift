import CEars
import Foundation

/// QwenCleo-ASR, a speech model made for Egyptian Arabic, on this Mac's graphics chip. It runs in a process of its own
/// (this app once more, with `--egyptian-ears <folder>`): what goes wrong there doesn't touch the app, and ending it gives
/// some 2.7 GB of memory back. One request on its stdin (a JSON line, then the sound as 32-bit floats, 16,000 a second),
/// one JSON line back. No port, nothing written, nothing sent. The same way as on Windows (`EgyptianEars.cs`).
final class EgyptianEars: @unchecked Sendable {
    static let flag = "--egyptian-ears"
    /// Below this the model is making words up: noise comes to 0.65 at most, clear words to 0.72 and more.
    static let sure = 0.7
    /// Enough where only one certain word counts: noise is never exactly that word.
    static let sureOfTheWord = 0.3
    /// Whether this build has the runtime (scripts/build_ears.sh).
    static let isBuiltIn = chef_ears_built_in() == 1

    struct Heard: Equatable, Sendable { var text: String, sure: Double }

    /// `hear` blocks, so it has a thread of its own. Everything below is used on it only.
    private let queue = DispatchQueue(label: "app.chefdriver.egyptian-ears", qos: .userInitiated)
    private let program: URL
    private let folder: URL
    private var helper: Process?
    private var into: FileHandle?, from: FileHandle?
    private var rest = Data()

    init(folder: URL, program: URL? = nil) {
        self.folder = folder
        self.program = program ?? Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    }

    deinit { helper?.terminate() }

    /// Starts the model when it isn't running. False when it can't be.
    func start() async -> Bool {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.running()) } }
    }

    /// The words in `samples`, or nil when the model can't be used.
    func hear(_ samples: [Float], limit: TimeInterval = 12) async -> Heard? {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.answer(samples, limit)) } }
    }

    /// Gives the memory back.
    func end() { queue.async { self.stop() } }

    private func running() -> Bool {
        if helper?.isRunning == true { return true }
        stop()
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = program
        process.arguments = [Self.flag, folder.path]
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
        // Writing to a helper that is gone is an error, not the end of the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? process.run()) != nil else { return false }
        (helper, into, from, rest) = (process, input.fileHandleForWriting, output.fileHandleForReading, Data())
        // The very first time, macOS prepares the graphics chip's programs for it.
        if let ready = line(within: 120), ready["ready"] as? Bool == true { return true }
        stop()
        return false
    }

    private func answer(_ samples: [Float], _ limit: TimeInterval) -> Heard? {
        guard !samples.isEmpty, running(), let into else { return nil }
        do {
            try into.write(contentsOf: Data("{\"count\":\(samples.count)}\n".utf8) + samples.withUnsafeBytes { Data($0) })
        } catch {
            stop()
            return nil
        }
        guard let said = line(within: limit) else { stop(); return nil }
        guard let text = said["text"] as? String else { return nil }
        return Heard(text: text.trimmingCharacters(in: .whitespacesAndNewlines), sure: said["sure"] as? Double ?? 0)
    }

    /// The helper's next line. One that takes too long is ended, which ends the wait as well.
    private func line(within limit: TimeInterval) -> [String: Any]? {
        guard let from, let helper else { return nil }
        let tooLate = DispatchWorkItem { helper.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: tooLate)
        defer { tooLate.cancel() }
        while true {
            if let end = rest.firstIndex(of: 10) {
                let line = Data(rest[..<end])
                rest = Data(rest[rest.index(after: end)...])
                return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
            }
            guard rest.count < 1_000_000 else { return nil }
            let more = from.availableData
            guard !more.isEmpty else { return nil }
            rest.append(more)
        }
    }

    private func stop() {
        if let helper, helper.isRunning { helper.terminate() }
        try? into?.close()
        (helper, into, from, rest) = (nil, nil, nil, Data())
    }

    // MARK: The helper itself

    /// `ChefDriver --egyptian-ears <folder>`: until stdin ends. Only this app starts it, so nobody can have a file of his
    /// own read under the app's name.
    @MainActor
    static func runHelper(folder: String) -> Never {
        guard isBuiltIn, TeamRun.isChildOfItself() else { exit(2) }
        let answers = FileHandle(fileDescriptor: dup(1), closeOnDealloc: false)
        dup2(2, 1) // what the libraries print is no answer
        func tell(_ what: [String: Any]) { try? answers.write(contentsOf: (try! JSONSerialization.data(withJSONObject: what)) + Data([10])) }
        let model = URL(fileURLWithPath: folder, isDirectory: true)
        guard chef_ears_load(model.appendingPathComponent(EgyptianModel.words.name).path, model.appendingPathComponent(EgyptianModel.sound.name).path) == 0 else { _exit(1) }
        tell(["ready": true])
        while let ask = readLine(), let request = (try? JSONSerialization.jsonObject(with: Data(ask.utf8))) as? [String: Any], let count = request["count"] as? Int, (1...16_000 * 60).contains(count) {
            var samples = [Float](repeating: 0, count: count)
            guard fread(&samples, 4, count, stdin) == count else { break }
            var text = [CChar](repeating: 0, count: 32_768), sure = 0.0
            // Left to find the language itself, it is surer of short words, and noise stays below them.
            let length = chef_ears_hear(samples, Int32(count), nil, &text, Int32(text.count), &sure)
            tell(length < 0 ? ["error": "it couldn't be read"] : ["text": String(cString: text), "sure": (sure * 1000).rounded() / 1000])
        }
        // Without the libraries' own goodbye, which can fail while the graphics chip still holds the model.
        _exit(0)
    }
}

/// The model's two files: https://huggingface.co/mohammedaly22/QwenCleo-ASR (Apache-2.0) as llama.cpp reads it, always the
/// same version and never other bytes.
enum EgyptianModel {
    struct File: Sendable { let name: String, bytes: Int64, sha256: String }
    static let words = File(name: "qwencleo-asr-q8_0.gguf", bytes: 1_834_422_272, sha256: "688edc534393359c220da73f5e8e68b303e9df33ab1bd27e1c7d52b99e2a993a")
    static let sound = File(name: "mmproj-qwencleo-asr-f16.gguf", bytes: 641_773_888, sha256: "0e6c7fc08901ea3a6deb7892b9a2bde2a17f5a087b982f6d4e68e507a8b09a22")
    static let files = [sound, words]
    static let source = URL(string: "https://huggingface.co/bluewake-labs/QwenCleo-ASR-GGUF/resolve/ae122c749fd0960dba2eb13ce5e86b567791bf89/")!

    static func isComplete(in folder: URL) -> Bool {
        files.allSatisfy { (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent($0.name).path)[.size] as? Int64) == $0.bytes }
    }
}
