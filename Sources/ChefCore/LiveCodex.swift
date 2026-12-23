import Foundation

/// Why something that goes through ChatGPT can't be used now.
public enum LiveTrouble: Sendable, CaseIterable {
    case noCodex, oldCodex, notSignedIn, planLimit, dayLimit, network, changed, sound, microphone
    /// No part of the live voice: the user's own server doesn't speak.
    case voiceServer

    private static let another = LivePattern(#"unknown (field|variant|parameter)|missing field|invalid (params|type|request)|not found|experimentalApi|unsupported|unrecognized"#)
    private static let signIn = LivePattern(#"\b401\b|unauthorized|not signed in|sign in|log ?in|api key auth|refresh token"#)
    private static let limit = LivePattern(#"\b429\b|usage limit|rate limit|quota|limit reached|out of credits"#)
    private static let line = LivePattern(#"network|connect|dns|timed? ?out|timeout|stream|offline|unreachable|\b50\d\b|transport"#)

    /// What an error from Codex or OpenAI means for the user.
    static func meaning(_ error: String) -> LiveTrouble {
        func has(_ pattern: LivePattern) -> Bool { !pattern.matches(error).isEmpty }
        return has(another) ? .changed : has(signIn) ? .notSignedIn : has(limit) ? .planLimit : has(line) ? .network : .changed
    }
}

public struct LiveProblem: Error, Sendable {
    public let kind: LiveTrouble
    public let details: String
    /// When it is over, where that is known.
    public let backAt: Date?
    public init(_ kind: LiveTrouble, _ details: String = "", backAt: Date? = nil) { (self.kind, self.details, self.backAt) = (kind, details, backAt) }
}

/// What ChatGPT says about the plan's limits: how much of the fullest one is used, when that one begins again, and whether the
/// user has bought credits.
struct LiveLimits {
    var used: Int?
    var backAt: Date?
    var hasCredits = false

    init(_ known: [String: Any]) {
        let all = known["rateLimits"] as? [String: Any] ?? [:]
        let windows = ["primary", "secondary"].compactMap { name -> (used: Double, back: Double)? in
            guard let one = all[name] as? [String: Any], let used = (one["usedPercent"] as? NSNumber)?.doubleValue else { return nil }
            return (used, (one["resetsAt"] as? NSNumber)?.doubleValue ?? 0)
        }
        // With both used up, it is the later one that counts.
        guard let fullest = windows.max(by: { (min($0.used, 100), $0.back) < (min($1.used, 100), $1.back) }) else { return }
        used = Int(fullest.used)
        if fullest.used >= 100, fullest.back > 0 { backAt = Date(timeIntervalSince1970: fullest.back) }
        let credits = all["credits"] as? [String: Any]
        hasCredits = credits?["hasCredits"] as? Bool == true || credits?["unlimited"] as? Bool == true
    }
}

/// What the live voice needs from Codex. Tests put a pretend one here.
@MainActor
public protocol LiveCodex: AnyObject {
    /// What Codex says by itself, in order.
    var heard: ((_ method: String, _ params: [String: Any]) -> Void)? { get set }
    /// It ended by itself.
    var ended: (() -> Void)? { get set }
    /// Throws a `LiveProblem`.
    func ask(_ method: String, _ fields: [String: Any], seconds: Double) async throws -> [String: Any]
    func stop()
}

extension LiveCodex {
    public func ask(_ method: String, _ fields: [String: Any]) async throws -> [String: Any] { try await ask(method, fields, seconds: 25) }
}

struct CodexVersion: Comparable, CustomStringConvertible, Sendable {
    let major: Int, minor: Int, patch: Int
    var description: String { "\(major).\(minor).\(patch)" }
    static func < (a: CodexVersion, b: CodexVersion) -> Bool { (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch) }

    init(_ major: Int, _ minor: Int, _ patch: Int) { (self.major, self.minor, self.patch) = (major, minor, patch) }

    init?(in text: String) {
        guard let found = Self.pattern.matches(text).first else { return nil }
        let parts = found.whole.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        self.init(parts[0], parts[1], parts[2])
    }

    private static let pattern = LivePattern(#"\b\d+\.\d+\.\d+"#)
}

/// The user's own Codex, with the user's own ChatGPT sign-in, for the live voice. Chef never sees the sign-in: Codex keeps it, and
/// only Codex uses it.
@MainActor
public final class CodexLink: LiveCodex {
    /// The oldest one the live voice was tried with.
    nonisolated static let least = CodexVersion(0, 166, 0)

    public var heard: ((_ method: String, _ params: [String: Any]) -> Void)?
    public var ended: (() -> Void)?
    private let client: CodexClient

    private init(_ client: CodexClient) {
        self.client = client
        client.heard = { [weak self] in self?.heard?($0, $1) }
        client.ended = { [weak self] in self?.ended?() }
    }

    /// Starts it, and makes sure that it is signed in with ChatGPT: an API key would be another bill.
    public static func open() async throws -> CodexLink { try await open(path: { try await newest() }, launch: CodexProcess.launch) }

    static func open(path: () async throws -> String, launch: CodexLaunch) async throws -> CodexLink {
        do {
            return CodexLink(try await CodexClient.open(path: try await path(), launch: launch) { $0.understand = { LiveProblem(.meaning($0), $0) } })
        } catch { throw problem(error) }
    }

    public func ask(_ method: String, _ fields: [String: Any], seconds: Double) async throws -> [String: Any] {
        do { return try await client.ask(method, fields, seconds: seconds) } catch {
            let problem = Self.problem(error)
            throw LiveProblem(problem.kind, "\(method): \(problem.details)")
        }
    }

    public func stop() { client.stop() }

    private static func problem(_ error: Error) -> LiveProblem {
        if let problem = error as? LiveProblem { return problem }
        switch error as? CodexError {
        case .notInstalled: return LiveProblem(.noCodex)
        case .tooOld: return LiveProblem(.oldCodex)
        case .notSignedIn: return LiveProblem(.notSignedIn)
        case .limit: return LiveProblem(.planLimit)
        case .offline: return LiveProblem(.network)
        case .noAnswer: return LiveProblem(.network, "no answer")
        case .ended: return LiveProblem(.changed, "Codex ended")
        // What Codex itself says is understood above: this one couldn't be started.
        case .failed(let text): return LiveProblem(.noCodex, text)
        default: return LiveProblem(.changed, "\(error)")
        }
    }

    // MARK: Which Codex

    /// The newest one that can be started.
    nonisolated static func newest(of places: @escaping @Sendable () -> [String] = { CodexCLI.candidatePaths().filter(ClaudeCLI.isExecutableFile) + [CodexCLI.onPath()].compactMap { $0 } },
                                   version: @escaping @Sendable (String) -> CodexVersion? = { versions.of($0) }) async throws -> String {
        let best = await Task.detached(priority: .userInitiated) {
            var seen = Set<String>()
            return places().filter { seen.insert($0).inserted }.compactMap { path in version(path).map { (path: path, version: $0) } }.max { $0.version < $1.version }
        }.value
        guard let best else { throw LiveProblem(.noCodex) }
        guard best.version >= least else { throw LiveProblem(.oldCodex, best.version.description) }
        return best.path
    }

    nonisolated private static let versions = Versions()

    /// Each program is asked once, and again after an update.
    private final class Versions: @unchecked Sendable {
        private let lock = NSLock()
        private var known: [String: CodexVersion?] = [:]

        func of(_ path: String) -> CodexVersion? {
            let date = (try? FileManager.default.attributesOfItem(atPath: (path as NSString).resolvingSymlinksInPath))?[.modificationDate] as? Date
            let key = "\(path) \(date?.timeIntervalSince1970 ?? 0)"
            if let version = lock.withLock({ known[key] }) { return version }
            let output = ClaudeProcessRunner.run(path, ["--version"], environment: CodexCLI.environment(ProcessInfo.processInfo.environment, path: path), timeout: 15)
            if output?.timedOut == true { return nil }
            let version = output.flatMap { CodexVersion(in: $0.stdout) }
            lock.withLock { known[key] = .some(version) }
            return version
        }
    }
}
