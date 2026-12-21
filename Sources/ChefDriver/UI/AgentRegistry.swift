import Foundation

/// What one running Chef Driver process tells the others.
struct AgentRecord: Codable {
    var pid: Int32
    var name: String
    /// Index in `AgentSkin.palette`, or -1 for Chef (green, reserved).
    var paletteIndex: Int
    var start: Double
    var working: Bool
    /// Where it stands (Quartz points), so teammates can look at it.
    var x: Double?
    var y: Double?
}

/// Who is running, shared between Chef Driver processes through one small file per process, so that every
/// agent gets its own colour and the screen glow can be split between the agents that are working.
enum AgentRegistry {
    /// When this process started (the order in which agents get their part of the screen glow).
    static let startTime = Date().timeIntervalSince1970
    nonisolated(unsafe) private static var exitHookInstalled = false

    nonisolated(unsafe) private static var claimedSlot: Int?

    /// Reserves a colour slot for this process, atomically (an exclusive file create), so agents that start in
    /// the same instant never get the same colour. Starts at `preferred` and takes the next free slot.
    static func claimSlot(preferred: Int, count: Int) -> Int {
        if let claimedSlot { return claimedSlot }
        guard let dir = directory, count > 0 else { return preferred }
        for offset in 0..<count {
            let index = (preferred + offset) % count
            let url = dir.appendingPathComponent("slot-\(index).lock")
            for _ in 0..<2 {
                let fd = open(url.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
                if fd >= 0 {
                    let text = "\(getpid())"
                    _ = text.withCString { Darwin.write(fd, $0, strlen($0)) }
                    close(fd)
                    claimedSlot = index
                    return index
                }
                // Taken. Free it only if its owner is gone; a half-written file counts as taken.
                if let owner = (try? String(contentsOf: url, encoding: .utf8)).flatMap({ Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }),
                   kill(owner, 0) != 0, errno == ESRCH {
                    try? FileManager.default.removeItem(at: url)
                    continue
                }
                break
            }
        }
        return preferred
    }

    private static var directory: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = support.appendingPathComponent("ChefDriver/agents", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func write(_ record: AgentRecord) {
        guard let dir = directory, let data = try? JSONEncoder().encode(record) else { return }
        try? data.write(to: dir.appendingPathComponent("\(record.pid).json"), options: .atomic)
        if !exitHookInstalled {
            exitHookInstalled = true
            atexit { AgentRegistry.removeOwn() }
        }
    }

    static func removeOwn() {
        guard let dir = directory else { return }
        if let slot = claimedSlot { try? FileManager.default.removeItem(at: dir.appendingPathComponent("slot-\(slot).lock")) }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(getpid()).json"))
    }

    /// The agents whose process is still alive (stale files from crashed processes are deleted).
    static func live() -> [AgentRecord] {
        guard let dir = directory,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var records: [AgentRecord] = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(AgentRecord.self, from: data) else { continue }
            if kill(record.pid, 0) != 0, errno == ESRCH {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            records.append(record)
        }
        return records
    }
}
