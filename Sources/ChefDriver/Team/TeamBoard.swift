import ChefCore
import Foundation

/// One message between the agents of a team.
struct TeamNote: Codable {
    enum Kind: String, Codable {
        /// Something for a teammate.
        case tell
        /// A step that needs the user's approval, for the lead; `answer` is the user's decision.
        case ask, answer
        /// The agent finished; `text` is what it said last.
        case done
        /// From the lead: the user speaks up, so everybody stands still; and on with it.
        case hold, goOn
    }
    var id = UUID().uuidString
    var at = Date().timeIntervalSince1970
    var kind: Kind
    var from: String
    var to: String
    var text: String
    var approved: Bool?
    /// With `done`: it isn't finished, because of this (`TaskPlace.Interruption`), but it can go on later.
    var left: String?
}

/// Where a team's agents, separate processes, leave each other messages: a private folder with the script and one
/// file that only grows. The lead deletes it at the end.
final class TeamBoard {
    static let everyone = "all"
    let folder: URL
    private var file: URL { folder.appendingPathComponent("notes.jsonl") }
    private var readUpTo: UInt64 = 0

    init(folder: URL) { self.folder = folder }

    static func create(_ script: TeamScript) throws -> TeamBoard {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let board = TeamBoard(folder: support.appendingPathComponent("ChefDriver/teams/\(UUID().uuidString)", isDirectory: true))
        try FileManager.default.createDirectory(at: board.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(script).write(to: board.folder.appendingPathComponent("script.json"))
        FileManager.default.createFile(atPath: board.file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        return board
    }

    var script: TeamScript? {
        (try? Data(contentsOf: folder.appendingPathComponent("script.json"))).flatMap { try? JSONDecoder().decode(TeamScript.self, from: $0) }
    }

    func post(_ note: TeamNote) {
        guard var line = try? JSONEncoder().encode(note) else { return }
        line.append(0x0A)
        let fd = open(file.path, O_WRONLY | O_APPEND) // one write per note: lines of two agents never mix
        guard fd >= 0 else { return }
        _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }

    /// The notes posted since the last call.
    func news() -> [TeamNote] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        try? handle.seek(toOffset: readUpTo)
        guard let data = try? handle.readToEnd(), let end = data.lastIndex(of: 0x0A) else { return [] }
        let whole = data[...end]
        readUpTo += UInt64(whole.count)
        return whole.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(TeamNote.self, from: Data($0)) }
    }

    /// Only one agent gets a window: whoever asks first.
    func claim(window: UInt32) -> Bool {
        let fd = open(folder.appendingPathComponent("window-\(window)").path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    /// The one window the user had open in a program that a team may use. Asked again after a window turned out to be taken, it is still his.
    func claim(usersWindowOf pid: Int32) -> Bool {
        let place = folder.appendingPathComponent("users-\(pid)")
        if (try? String(contentsOf: place, encoding: .utf8)) == "\(getpid())" { return true }
        let fd = open(place.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return false }
        let me = Array("\(getpid())".utf8)
        _ = write(fd, me, me.count)
        close(fd)
        return true
    }

    // Windows that agents opened, also for the teams after this one. The numbers start again with the computer.
    private static let madeFile: URL = {
        var boot = timeval(), size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &boot, &size, nil, 0)
        let started = boot.tv_sec / 600
        return AgentOptions.folder.appendingPathComponent("windows-\(started).txt")
    }()
    func made(window: UInt32) {
        let fd = open(Self.madeFile.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        guard fd >= 0 else { return }
        let line = Array("\(window)\n".utf8)
        _ = write(fd, line, line.count)
        close(fd)
    }
    func wasMade(window: UInt32) -> Bool { (try? String(contentsOf: Self.madeFile, encoding: .utf8))?.split(separator: "\n").contains("\(window)") ?? false }

    func markUsed(_ name: String) { FileManager.default.createFile(atPath: folder.appendingPathComponent("used-\(name)").path, contents: nil) }
    func wasUsed(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("used-\(name)").path) }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}
