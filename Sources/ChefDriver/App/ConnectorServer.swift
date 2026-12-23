import Foundation
import Network
import Security

// The connector lets another app (a harness such as OpenBot, Claude Code or any tool that speaks MCP or plain HTTP)
// hand Chef Driver a task and read how it went. It is off until the user turns it on in Settings > Connections,
// listens on this Mac only (127.0.0.1), and answers only requests that carry the secret token.

// MARK: - Token

/// The secret that other apps must send. It lives in a file only the user can read; the Settings window copies it to
/// the clipboard but never shows it.
enum ConnectorToken {
    static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("ChefDriver/connector-token")
    }

    static func current() -> String {
        if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
            let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.count >= 32 { return token }
        }
        return regenerate()
    }

    @discardableResult
    static func regenerate() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: fileURL.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
        return token
    }

    static func matches(_ candidate: String) -> Bool {
        let expected = Array(current().utf8), given = Array(candidate.utf8)
        guard expected.count == given.count else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(expected, given) { difference |= a ^ b }
        return difference == 0
    }
}

// MARK: - Server

/// What the connector can ask the app to do.
@MainActor
struct ConnectorHandlers {
    /// Starts a task; returns its id, or nil when the agent is busy.
    var submit: (String) -> Int?
    var stop: () -> Void
    var status: () -> [String: Any]
    /// A yes or no to the plan he asks about, or a no to a risky step. False when he asks nothing, or something only the user himself may allow.
    /// With the `ask_id` that the status gave.
    var answer: (Bool, String) -> Bool = { _, _ in false }
    /// Listens to the user, as when the microphone is clicked. False while the screen is locked.
    var listen: () -> Bool = { false }
    /// Takes the answer card off the screen. False when there is none.
    var closeCard: () -> Bool = { false }
}

@MainActor
final class ConnectorServer {
    private var listener: NWListener?
    private(set) var port: Int?
    private(set) var lastError: String?
    private let handlers: ConnectorHandlers

    init(handlers: ConnectorHandlers) { self.handlers = handlers }

    var isRunning: Bool { listener != nil }

    func start(port: Int) {
        stop()
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready: self.lastError = nil
                    case let .failed(error): self.lastError = "\(error)"; self.listener = nil; self.port = nil
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
            self.listener = listener
            self.port = port
        } catch {
            lastError = "\(error)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = nil
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                var buffer = buffer
                if let data { buffer.append(data) }
                if buffer.count > 262_144 { self.respond(connection, 413, ["error": "request too large"]); return }
                switch Self.parse(buffer) {
                case let .complete(request): self.handle(request, on: connection)
                case .incomplete:
                    if error != nil || isComplete { connection.cancel() } else { self.receive(connection, buffer: buffer) }
                case .invalid: self.respond(connection, 400, ["error": "bad request"])
                }
            }
        }
    }

    struct Request {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data
    }

    enum Parsed { case complete(Request), incomplete, invalid }

    nonisolated static func parse(_ data: Data) -> Parsed {
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else { return .incomplete }
        guard let head = String(data: data[..<separator.lowerBound], encoding: .utf8) else { return .invalid }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = separator.upperBound
        guard data.count - bodyStart >= length else { return .incomplete }
        let body = data[bodyStart..<(bodyStart + length)]
        return .complete(Request(method: String(requestLine[0]), path: String(requestLine[1]), headers: headers, body: Data(body)))
    }

    private func handle(_ request: Request, on connection: NWConnection) {
        // Only a request addressed to this Mac, with the secret, is answered (browsers and rebinding tricks cannot
        // send the secret).
        let host = (request.headers["host"] ?? "").lowercased()
        guard host.hasPrefix("127.0.0.1") || host.hasPrefix("localhost") else {
            respond(connection, 403, ["error": "forbidden"]); return
        }
        let auth = request.headers["authorization"] ?? ""
        guard auth.hasPrefix("Bearer "), ConnectorToken.matches(String(auth.dropFirst(7))) else {
            respond(connection, 401, ["error": "missing or wrong token"]); return
        }
        let path = request.path.split(separator: "?").first.map(String.init) ?? request.path
        switch (request.method, path) {
        case ("GET", "/v1/status"):
            respond(connection, 200, handlers.status())
        case ("GET", "/v1/manifest"):
            respond(connection, 200, Self.manifest)
        case ("POST", "/v1/tasks"):
            guard let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
                  let task = (object["task"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !task.isEmpty
            else { respond(connection, 400, ["error": "send JSON like {\"task\": \"open Safari\"}"]); return }
            if let id = handlers.submit(task) {
                respond(connection, 202, ["accepted": true, "task_id": id])
            } else {
                respond(connection, 409, ["accepted": false, "error": "the agent is busy with another task"])
            }
        case ("POST", "/v1/stop"):
            handlers.stop()
            respond(connection, 200, ["stopped": true])
        case ("POST", "/v1/answer"):
            guard let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any], let answer = object["answer"] as? String, ["yes", "no"].contains(answer), let id = object["ask_id"] as? String
            else { respond(connection, 400, ["error": "send JSON like {\"answer\": \"yes\", \"ask_id\": \"…\"}"]); return }
            if handlers.answer(answer == "yes", id) { respond(connection, 200, ["answered": true]) }
            else { respond(connection, 409, ["answered": false, "error": "there is no plan to agree to; a risky step is answered by the user on the Mac"]) }
        case ("POST", "/v1/listen"):
            if handlers.listen() { respond(connection, 200, ["listening": true]) } else { respond(connection, 409, ["listening": false, "error": "the screen is locked"]) }
        case ("POST", "/v1/card/close"):
            respond(connection, 200, ["closed": handlers.closeCard()])
        default:
            respond(connection, 404, ["error": "unknown endpoint"])
        }
    }

    static let manifest: [String: Any] = [
        "name": "Chef Driver",
        "description": "Operates this Mac's apps on request (open, click, type, read the screen). One task at a time.",
        "auth": "Authorization: Bearer <token> (copy it in Settings > Connections)",
        "endpoints": [
            ["method": "POST", "path": "/v1/tasks", "body": "{\"task\": \"plain-language instruction\"}", "returns": "202 {task_id}, or 409 when busy"],
            ["method": "GET", "path": "/v1/status", "returns": "{state, busy, task_id, task, reply, error, now, listens, asks, ask_id}; state is idle, starting, thinking, acting, confirming, paused or error; now is the running task; listens is awake or name while the microphone is on; asks is plan (see /v1/answer), risk or value (only the user answers those, on the Mac)"],
            ["method": "POST", "path": "/v1/stop", "returns": "stops the current task"],
            ["method": "POST", "path": "/v1/answer", "body": "{\"answer\": \"yes\", \"ask_id\": \"from the status\"}", "returns": "starts or drops the plan he asks about; a risky step can only be answered with no; 409 otherwise"],
            ["method": "POST", "path": "/v1/listen", "returns": "opens the microphone, as a click on it does; it closes again when nothing is said"],
            ["method": "POST", "path": "/v1/card/close", "returns": "takes the answer card off the screen"],
        ],
        "mcp": "Run `ChefDriver --mcp-stdio` as an MCP server to use the same three actions as tools: run_task, get_status, stop_task.",
        "notes": "Risky steps (sending, paying, deleting) still ask the user for approval on the Mac.",
    ]

    private func respond(_ connection: NWConnection, _ status: Int, _ object: [String: Any]) {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        let reason = [200: "OK", 202: "Accepted", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found",
                      409: "Conflict", 413: "Payload Too Large"][status] ?? "OK"
        var head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        head += ""
        var data = Data(head.utf8)
        data.append(body)
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
    }
}

// MARK: - MCP over stdio

/// `ChefDriver --mcp-stdio`: speaks the Model Context Protocol on stdin/stdout so an MCP-capable harness can use
/// Chef Driver as a tool. It only forwards to the running app's connector (same token, same safety rules).
enum ConnectorMCP {
    private static let tools: [[String: Any]] = [
        ["name": "run_task",
         "description": "Ask Chef Driver to do something on the user's Mac (open apps, click, type, read the screen) and wait for the result. One task at a time. Risky steps still need the user's approval on the Mac.",
         "inputSchema": ["type": "object",
                         "properties": ["task": ["type": "string", "description": "The instruction in plain language"],
                                        "wait_seconds": ["type": "number", "description": "How long to wait for the result (default 120)"]],
                         "required": ["task"]]],
        ["name": "get_status",
         "description": "Shows whether Chef Driver is idle or busy and the last reply.",
         "inputSchema": ["type": "object", "properties": [String: Any]()]],
        ["name": "stop_task",
         "description": "Stops the task Chef Driver is working on.",
         "inputSchema": ["type": "object", "properties": [String: Any]()]],
    ]

    static func run() async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty, let data = line.data(using: .utf8),
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let id = message["id"]
            let method = message["method"] as? String ?? ""
            let params = message["params"] as? [String: Any] ?? [:]
            guard id != nil else { continue } // notifications need no answer
            switch method {
            case "initialize":
                reply(id, ["protocolVersion": params["protocolVersion"] as? String ?? "2024-11-05",
                           "capabilities": ["tools": [String: Any]()],
                           "serverInfo": ["name": "chef-driver", "version": "0.1.0"]])
            case "ping":
                reply(id, [String: Any]())
            case "tools/list":
                reply(id, ["tools": tools])
            case "tools/call":
                let name = params["name"] as? String ?? ""
                let text = await call(name, params["arguments"] as? [String: Any] ?? [:])
                reply(id, ["content": [["type": "text", "text": text.message]], "isError": text.isError])
            default:
                send(["jsonrpc": "2.0", "id": id as Any, "error": ["code": -32601, "message": "method not found"]])
            }
        }
        return 0
    }

    private static func reply(_ id: Any?, _ result: [String: Any]) {
        send(["jsonrpc": "2.0", "id": id as Any, "result": result])
    }

    private static func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object), let text = String(data: data, encoding: .utf8) else { return }
        print(text)
    }

    private static func call(_ name: String, _ arguments: [String: Any]) async -> (message: String, isError: Bool) {
        switch name {
        case "get_status":
            return await request("GET", "/v1/status", nil)
        case "stop_task":
            return await request("POST", "/v1/stop", Data("{}".utf8))
        case "run_task":
            guard let task = arguments["task"] as? String, !task.isEmpty else { return ("task is required", true) }
            let started = await request("POST", "/v1/tasks", try? JSONSerialization.data(withJSONObject: ["task": task]))
            if started.isError { return started }
            let limit = Date().addingTimeInterval(min(600, max(5, arguments["wait_seconds"] as? Double ?? 120)))
            var last = started
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            while Date() < limit {
                last = await request("GET", "/v1/status", nil)
                if last.isError { return last }
                if let data = last.message.data(using: .utf8), let status = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   status["busy"] as? Bool == false {
                    return ((status["reply"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (status["error"] as? String) ?? "Done.",
                            (status["error"] as? String) != nil)
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            return ("Still working after the wait time. Ask again with get_status.", false)
        default:
            return ("unknown tool \(name)", true)
        }
    }

    private static func request(_ method: String, _ path: String, _ body: Data?) async -> (message: String, isError: Bool) {
        guard let url = URL(string: "http://127.0.0.1:\(AgentOptions.connectorPort)\(path)") else { return ("bad address", true) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("Bearer \(ConnectorToken.current())", forHTTPHeaderField: "Authorization")
        if let body { request.httpBody = body; request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (String(data: data, encoding: .utf8) ?? "", code >= 400)
        } catch {
            return ("Chef Driver is not reachable. Open the app and turn on Settings > Connections > Let other apps send tasks.", true)
        }
    }
}
