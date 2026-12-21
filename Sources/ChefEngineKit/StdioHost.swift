import Foundation

/// The host at the other end of stdin/stdout: one JSON object per line, UTF-8.
///
/// Engine to host: `{"type":"call","id":7,"method":"click",…}` (answered with `{"type":"reply","id":7,"result":{…}}`
/// or `{"type":"reply","id":7,"error":"…"}`) and `{"type":"event","event":"said",…}`.
@MainActor
public final class StdioHost: DesktopHost {
    private var nextID = 1
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private let output = FileHandle.standardOutput

    public init() {}

    public func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        let id = nextID
        nextID += 1
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            write(["type": "call", "id": id, "method": method, "params": params])
        }
    }

    public func notify(_ event: String, _ params: [String: Any]) {
        write(["type": "event", "event": event, "params": params])
    }

    private func write(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        // The host went away: nothing is left to drive or to ask, so stop at once.
        do { try output.write(contentsOf: data) } catch { exit(0) }
    }

    /// True when the message answered a call.
    private func settle(_ message: [String: Any]) -> Bool {
        guard message["type"] as? String == "reply" else { return false }
        guard let id = JSON.int(message["id"]), let continuation = waiting.removeValue(forKey: id) else { return true }
        if let error = message["error"] as? String {
            continuation.resume(throwing: HostError(error))
        } else {
            continuation.resume(returning: message["result"] as? [String: Any] ?? [:])
        }
        return true
    }

    /// Reads stdin on its own thread and hands each message to `engine` on the main actor, in order. The process
    /// ends when stdin closes, so it never outlives its app.
    public func run(_ engine: Engine) {
        let thread = Thread {
            while let line = readLine(strippingNewline: true) {
                let data = Data(line.utf8)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                              !self.settle(message) else { return }
                        Task { await engine.receive(message) }
                    }
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Task {
                        await engine.receive(["type": "shutdown"])
                        exit(0)
                    }
                }
            }
        }
        thread.name = "stdin"
        thread.start()
        notify("ready", ["protocol": Engine.protocolVersion])
    }
}
