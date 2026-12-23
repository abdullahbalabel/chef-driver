import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Network)
import Network
import os
#endif

/// The user's own voice server, on this computer or another one: any that reads aloud the way OpenAI's does (`/v1/audio/speech`).
/// It only speaks; the ears stay here. The text of what Chef says goes to its address and nowhere else.
public struct SpeechServer: Sendable, Equatable {
    public var address, model, voice: String
    public init(address: String, model: String = "", voice: String = "") { (self.address, self.model, self.voice) = (Self.whole(address), model, voice) }

    public struct Problem: Error, Sendable, Equatable {
        public let words: String
        init(_ words: String) { self.words = words }
    }

    // Never on to another address: the text is for this one only.
    private static let web: URLSession = {
        let set = URLSessionConfiguration.ephemeral
        set.timeoutIntervalForRequest = 45
        return URLSession(configuration: set, delegate: StaysThere(), delegateQueue: nil)
    }()
    private final class StaysThere: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
    }

    /// The address as it is used: "home-pc:8000" is http://home-pc:8000/v1. Empty when it is none.
    public static func whole(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return "" }
        if !text.contains("://") { text = "http://" + text }
        guard let url = URLComponents(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty else { return "" }
        var path = url.path
        while path.hasSuffix("/") { path.removeLast() }
        for ending in ["/audio/speech", "/audio/voices", "/models"] where path.hasSuffix(ending) { path.removeLast(ending.count) }
        return "\(scheme)://\(host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host)" + (url.port.map { ":\($0)" } ?? "") + (path.isEmpty ? "/v1" : path)
    }

    /// A text in pieces, so that he begins after the first sentence and the next is made while he speaks.
    static func pieces(_ text: String, most: Int = 280) -> [String] {
        var all: [String] = []
        for sentence in LiveWords.sentences(text).flatMap({ cut($0, most: most) }) {
            // The first one alone, unless it is only a word: then the voice would stop for the second right away.
            if let last = all.last, all.count == 1 ? last.count < 25 : last.count + sentence.count < most { all[all.count - 1] += " " + sentence } else { all.append(sentence) }
        }
        return all
    }

    /// A sentence without an end, at its commas or at least between words.
    private static func cut(_ sentence: String, most: Int) -> [String] {
        var (parts, rest): ([String], Substring) = ([], sentence[...])
        while rest.count > most {
            let start = rest.prefix(most)
            let at = start.lastIndex { "،,;؛:".contains($0) } ?? start.lastIndex(of: " ") ?? start.index(before: start.endIndex)
            parts.append(rest[...at].trimmingCharacters(in: .whitespaces))
            rest = rest[rest.index(after: at)...]
        }
        return (parts + [rest.trimmingCharacters(in: .whitespaces)]).filter { $0.contains { $0.isLetter || $0.isNumber } }
    }

    /// The sound of a text.
    public func say(_ text: String) async throws -> Data {
        guard !address.isEmpty, let url = URL(string: address + "/audio/speech") else { throw Problem("it has no address") }
        var ask = ["input": text, "response_format": "wav"]
        if !model.isEmpty { ask["model"] = model }
        if !voice.isEmpty { ask["voice"] = voice }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ask)
        try await Self.reach(url)
        let (sound, answer) = try await Self.web.data(for: request)
        let status = (answer as? HTTPURLResponse)?.statusCode ?? 0, type = answer.mimeType ?? ""
        guard (200..<300).contains(status) else { throw Problem("it answered \(status)") }
        guard sound.count >= 100, !type.contains("json"), !type.hasPrefix("text/") else { throw Problem("it sent no sound") }
        return sound
    }

    public struct Choice: Sendable, Equatable {
        public let id, name: String
        init(_ id: String, _ name: String) { (self.id, self.name) = (id, name) }
    }
    /// What it has to choose from; `problem` in words when nothing answers there.
    public struct Offer: Sendable, Equatable {
        public var models: [Choice] = [], voices: [Choice] = []
        public var problem: String?
        public init() {}
    }

    public func look() async -> Offer {
        var offer = Offer()
        guard !address.isEmpty else { offer.problem = "Enter the address of the server, for example http://127.0.0.1:8000/v1"; return offer }
        async let models = list("/models", "models"), voices = list("/audio/voices", "voices")
        do {
            offer.models = try await models.filter { one in !["asr", "stt", "whisper", "transcri", "embed"].contains { one.id.lowercased().contains($0) } }
            offer.voices = try await voices
        } catch {
            offer = Offer()
            // Apple lets apps use plain http only for numbers and names of the own network.
            offer.problem = (error as NSError).code == -1022 ? "macOS wants https for this name. Enter an https address, or the number of that computer (such as http://192.168.1.20:8000)." : "Nothing answers at this address. Is the server on, and this computer in the same network?"
        }
        return offer
    }

    private func list(_ path: String, _ name: String) async throws -> [Choice] {
        guard let url = URL(string: address + path) else { return [] }
        try await Self.reach(url)
        let (body, answer) = try await Self.web.data(for: URLRequest(url: url, timeoutInterval: 12))
        // A server without this list can still speak: the name is typed then.
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return Self.list(try? JSONSerialization.jsonObject(with: body), name)
    }

    /// A computer that is off doesn't say no, it says nothing: that is found out in seconds, before the text is sent.
    private static func reach(_ url: URL) async throws {
        #if canImport(Network)
        guard let name = url.host, let port = NWEndpoint.Port(rawValue: UInt16(clamping: url.port ?? (url.scheme == "https" ? 443 : 80))) else { return }
        let line = NWConnection(host: .init(name), port: port, using: .tcp)
        defer { line.cancel() }
        let isThere = await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                let once = OSAllocatedUnfairLock(initialState: false)
                @Sendable func end(_ isThere: Bool) { if once.withLock({ let first = !$0; $0 = true; return first }) { done.resume(returning: isThere) } }
                line.stateUpdateHandler = { state in
                    switch state {
                    case .ready: end(true)
                    case .failed, .waiting, .cancelled: end(false)
                    default: break
                    }
                }
                line.start(queue: .global())
                DispatchQueue.global().asyncAfter(deadline: .now() + 6) { end(false) }
            }
        } onCancel: { line.cancel() }
        try Task.checkCancellation()
        if !isThere { throw Problem("nothing answers at its address") }
        #endif
    }

    /// The servers write their lists in different ways: names alone, or things with an id, in the open or under a name.
    static func list(_ known: Any?, _ name: String) -> [Choice] {
        let all = known as? [Any] ?? (known as? [String: Any]).flatMap { $0["data"] as? [Any] ?? $0[name] as? [Any] } ?? []
        var seen: Set<String> = []
        return all.compactMap { one in
            let thing = one as? [String: Any]
            func text(_ key: String) -> String? { (thing?[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
            guard let id = one as? String ?? text("id") ?? text("voice_id") ?? text("name"), !id.isEmpty, seen.insert(id).inserted else { return nil }
            return Choice(id, text("name") ?? id)
        }
    }
}

/// Says texts with the user's own server, one after the other. When it can't, it says why, and no other voice comes in.
@MainActor
public final class ServerVoice {
    /// The loudspeaker: `play` comes back when the sound is over or was stopped, with false when it can't be played.
    public struct Sound {
        public var play: @MainActor (Data) async -> Bool
        public var stop: @MainActor () -> Void
        public init(play: @escaping @MainActor (Data) async -> Bool, stop: @escaping @MainActor () -> Void) { (self.play, self.stop) = (play, stop) }
    }

    /// The server began to speak, or couldn't, and why.
    public var began: () -> Void = {}
    public var failed: (String) -> Void = { _ in }
    /// A sound begins now.
    public var sounds: () -> Void = {}
    /// He doesn't talk over somebody.
    public var waits: () -> Bool = { false }
    private let make: @Sendable (SpeechServer, String) async throws -> Data
    private let server: () -> SpeechServer
    private let sound: Sound
    private var waiting: [String] = [], turn = 0, isRunning = false, isSounding = false
    private var making: Task<Data, any Error>?
    private var words = "", quietAt: TimeInterval = -10

    public init(server: @escaping () -> SpeechServer, sound: Sound, make: @escaping @Sendable (SpeechServer, String) async throws -> Data = { try await $0.say($1) }) {
        (self.server, self.sound, self.make) = (server, sound, make)
    }

    /// What he says now, or said until a moment ago (the microphone still hears it).
    public var saying: String? { isSounding || ProcessInfo.processInfo.systemUptime - quietAt < 0.6 ? words : nil }
    /// Something is being said or waits to be.
    public var isBusy: Bool { isRunning }

    public func speak(_ text: String, afterwards: Bool = false) {
        if !afterwards { stop() }
        waiting.append(text)
        guard !isRunning else { return }
        isRunning = true
        let mine = turn
        Task { await run(mine) }
    }

    /// Quiet at once.
    public func stop() {
        turn += 1
        waiting = []
        making?.cancel()
        making = nil
        if isSounding { (isSounding, quietAt) = (false, ProcessInfo.processInfo.systemUptime) }
        isRunning = false
        sound.stop()
    }

    private func run(_ mine: Int) async {
        while mine == turn, !waiting.isEmpty {
            let text = waiting.removeFirst(), pieces = SpeechServer.pieces(text), server = server()
            do {
                for (i, piece) in pieces.enumerated() {
                    let data = try await (making ?? ask(server, piece)).value
                    guard mine == turn else { return }
                    // The next one is made while he says this one.
                    making = i + 1 < pieces.count ? ask(server, pieces[i + 1]) : nil
                    if i == 0 { began() }
                    for _ in 0..<60 where waits() { try? await Task.sleep(nanoseconds: 100_000_000); guard mine == turn else { return } }
                    (words, isSounding) = (text, true)
                    sounds()
                    let isPlayed = await sound.play(data)
                    guard mine == turn else { return }
                    (isSounding, quietAt) = (false, ProcessInfo.processInfo.systemUptime)
                    if !isPlayed { throw SpeechServer.Problem("its sound can't be played") }
                }
            } catch {
                guard mine == turn else { return } // he was told to be quiet
                stop()
                failed((error as? SpeechServer.Problem)?.words ?? error.localizedDescription)
                return
            }
        }
        if mine == turn { isRunning = false }
    }

    private func ask(_ server: SpeechServer, _ piece: String) -> Task<Data, any Error> {
        let task = Task { [make] in try await make(server, piece) }
        making = task
        return task
    }
}
