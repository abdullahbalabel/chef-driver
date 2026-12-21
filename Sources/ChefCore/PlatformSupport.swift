import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// What ChefCore uses from Apple-only modules, for platforms that don't have them (Windows).
// On macOS the real `os` types are used and most of this file compiles to nothing.

#if !canImport(os)

/// Stands in for `os.Logger`. Writes to stderr only when CHEF_LOG=1; values marked private are never written.
struct Logger: Sendable {
    private let category: String
    private static let enabled = ProcessInfo.processInfo.environment["CHEF_LOG"] == "1"

    init(subsystem: String, category: String) { self.category = category }

    func debug(_ message: @autoclosure () -> LogMessage) { write("debug", message) }
    func info(_ message: @autoclosure () -> LogMessage) { write("info", message) }
    func notice(_ message: @autoclosure () -> LogMessage) { write("notice", message) }
    func warning(_ message: @autoclosure () -> LogMessage) { write("warning", message) }
    func error(_ message: @autoclosure () -> LogMessage) { write("error", message) }
    func fault(_ message: @autoclosure () -> LogMessage) { write("fault", message) }

    private func write(_ level: String, _ message: () -> LogMessage) {
        guard Self.enabled else { return }
        FileHandle.standardError.write(Data("[\(category)] \(level): \(message().text)\n".utf8))
    }
}

struct LogMessage: ExpressibleByStringInterpolation, Sendable {
    enum Privacy: Sendable { case `public`, `private`, sensitive, auto }
    enum FloatFormat: Sendable { case fixed(precision: Int) }

    let text: String

    init(stringLiteral value: String) { text = value }
    init(stringInterpolation: Interpolation) { text = stringInterpolation.text }

    struct Interpolation: StringInterpolationProtocol {
        var text = ""
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ literal: String) { text += literal }
        /// Like `os.Logger`: numbers are public by default, everything else is private.
        mutating func appendInterpolation<T>(_ value: T, privacy: Privacy = .auto) {
            let isPublic = privacy == .public || (privacy == .auto && value is any Numeric)
            text += isPublic ? "\(value)" : "<private>"
        }
        mutating func appendInterpolation(_ value: Double, format: FloatFormat, privacy: Privacy = .auto) {
            switch format {
            case .fixed(let precision): text += String(format: "%.\(precision)f", value)
            }
        }
    }
}

/// Stands in for `os.OSAllocatedUnfairLock`.
final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private let lock = NSLock()
    private var state: State

    init(initialState: State) { state = initialState }

    func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }
}

#endif

/// Process control that differs between POSIX and Windows.
enum PlatformProcess {
    /// Ends a process that ignored `terminate()`.
    static func forceKill(_ process: Process) {
        guard process.isRunning else { return }
        #if os(Windows)
        process.terminate() // TerminateProcess: it can't be ignored.
        #else
        kill(process.processIdentifier, SIGKILL)
        #endif
    }

    /// A write to a process that has gone must be an error, not a signal that ends the app.
    static let ignoreBrokenPipes: Void = {
        #if !os(Windows)
        signal(SIGPIPE, SIG_IGN)
        #endif
    }()

    #if os(Windows)
    /// Where installers put a command-line tool on Windows, most common first. Only real programs: npm's
    /// `.cmd` shims can't be started without a shell.
    static func windowsCandidates(command: String, home: String) -> [String] {
        let home = home.replacingOccurrences(of: "/", with: "\\")
        let env = ProcessInfo.processInfo.environment
        let local = env["LOCALAPPDATA"] ?? home + "\\AppData\\Local"
        let roaming = env["APPDATA"] ?? home + "\\AppData\\Roaming"
        return [
            "\(home)\\.local\\bin\\\(command).exe",
            "\(home)\\.\(command)\\local\\\(command).exe",
            "\(home)\\.\(command)\\bin\\\(command).exe",
            "\(local)\\Programs\\\(command)\\\(command).exe",
            "\(local)\\Microsoft\\WinGet\\Links\\\(command).exe",
            "\(home)\\scoop\\shims\\\(command).exe",
            "\(home)\\.bun\\bin\\\(command).exe",
        ] + npmPrograms(command: command, npmRoot: roaming + "\\npm")
    }

    /// The program inside a global npm package, for tools that ship one next to their script.
    private static func npmPrograms(command: String, npmRoot: String) -> [String] {
        switch command {
        case "opencode":
            return ["\(npmRoot)\\node_modules\\opencode-ai\\node_modules\\opencode-windows-x64\\bin\\opencode.exe",
                    "\(npmRoot)\\node_modules\\opencode-windows-x64\\bin\\opencode.exe",
                    "\(npmRoot)\\node_modules\\opencode-ai\\bin\\opencode.exe"]
        default: return []
        }
    }

    /// `command`.exe in one of the PATH folders. Relative entries are skipped, so a program in the current
    /// folder is never picked up.
    static func findOnPath(_ command: String) -> String? {
        let env = ProcessInfo.processInfo.environment
        let path = env.first { $0.key.lowercased() == "path" }?.value ?? ""
        return path.split(separator: ";")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
            .filter { $0.dropFirst().hasPrefix(":") }
            .map { ($0.hasSuffix("\\") ? $0 : $0 + "\\") + command + ".exe" }
            .first { ClaudeCLI.isExecutableFile($0) }
    }

    static func systemTool(_ name: String) -> String {
        (ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows") + "\\System32\\" + name
    }
    #endif
}
