import CryptoKit
import Foundation
import SQLite3

/// No pictures, credentials, event stream or keyboard history in this record.
struct SkydiveRecord: Codable {
    let id: String
    let owner: String
    let delegated: Bool
    private let observation: Bool?
    var observeOnly: Bool { observation ?? false }
    var instruction: String
    private(set) var actionID: String?
    private(set) var windowID: UInt32?
    private(set) var processID: Int32?
    private var expected: Data?
    private(set) var pending = false
    private(set) var verifiedCount = 0
    private var fieldID: Data?
    // A direct edit can affect a canvas with no Accessibility text value. Track
    // the pending dispatch, never the typed characters, until a new picture is read.
    private(set) var pendingGUI: Bool?
    enum DraftSave: String, Codable { case requested, verified }
    private(set) var draftSave: DraftSave?
    // A single request remains consumed across pauses and relaunches.
    enum BrowserLaunch: String, Codable { case requested, opened, observed }
    private(set) var browserLaunch: BrowserLaunch?
    /// Only the task accepted by the user and direct corrections supply authority.
    /// Questions and advisor replies may supply data but never enlarge this list.
    var authorizedInstructions: [String]?
    /// Persisted before the device accepts a proposal. A permission restart can
    /// recover a job that dispatched nothing, distinct from an interrupted edit.
    var awaitingLaunch: Bool?

    init(id: String, owner: String, delegated: Bool, instruction: String, observeOnly: Bool = false) {
        self.id = id
        self.owner = owner
        self.delegated = delegated
        self.observation = observeOnly
        self.instruction = instruction
    }
    mutating func prepareGUI(run: String, action: Int) throws {
        guard !delegated, !observeOnly, !pending, draftSave == nil,
              authorizedInstructions?.contains(where: { !$0.trim.isEmpty }) == true else {
            throw Problem("请先核对上次操作。")
        }
        actionID = "\(run):\(action)"
        pendingGUI = true
        pending = true
    }

    mutating func observedGUI() {
        guard pendingGUI == true else { return }
        pendingGUI = nil
        pending = false
    }

    mutating func prepareBrowser(run: String, action: Int) throws {
        guard !observeOnly, !pending, draftSave == nil, browserLaunch == nil,
              authorizedInstructions?.contains(where: { !$0.trim.isEmpty }) == true else {
            throw Problem("请核对已打开的浏览器。")
        }
        actionID = "\(run):\(action)"
        browserLaunch = .requested
        pending = true
    }

    mutating func verifyBrowser(observedOnly: Bool = false) throws {
        guard browserLaunch == .requested, pending else { throw Problem("没有打开浏览器的请求。") }
        browserLaunch = observedOnly ? .observed : .opened
        pending = false
    }

    mutating func prepareSave(run: String, action: Int, window: UInt32, pid: Int32, authorization: String) throws {
        guard !observeOnly, !pending, draftSave == nil, !authorization.trim.isEmpty,
              authorizedInstructions?.contains(where: { $0.contains(authorization) }) == true else {
            throw Problem("没有新的草稿保存授权。")
        }
        actionID = "\(run):\(action)"
        windowID = window
        processID = pid
        draftSave = .requested
        pending = true
    }
    mutating func verifySave() throws {
        guard draftSave == .requested, pending else { throw Problem("没有可核实的保存请求。") }
        draftSave = .verified
        pending = false
    }

    mutating func prepare(run: String, action: Int, window: UInt32, pid: Int32, field: Data? = nil, value: String) {
        actionID = "\(run):\(action)"
        windowID = window
        processID = pid
        fieldID = field
        expected = Data(SHA256.hash(data: Data(value.utf8)))
        pending = true
    }
    mutating func verify(window: UInt32, pid: Int32, field: Data, value: String) throws -> Bool {
        guard pending, draftSave != .requested, browserLaunch != .requested, window == windowID, pid == processID,
            !field.isEmpty, field == fieldID,
            expected == Data(SHA256.hash(data: Data(value.utf8))) else { return false }
        pending = false
        expected = nil
        fieldID = nil
        verifiedCount += 1
        return true
    }
}

/// A synchronous SQLite commit must succeed before sending a field change to another app.
final class SkydiveJournal {
    private let db: OpaquePointer
    private let controlPath: String
    private var lock: Int32 = -1
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let error = Problem("未能安全保存本机任务记录，已暂停。请检查磁盘空间和权限。")

    init(folder: URL? = nil) throws {
        let root = try folder ?? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("site.mortyyjt.leapashore.desktop/MiniSkydive", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Darwin aliases /var to /private/var. Resolve the containing directory
        // first so SQLite can still reject a symlink in place of the database.
        guard let path = realpath(root.path, nil) else { throw Self.error }
        defer { free(path) }
        controlPath = String(cString: path) + "/execution.lock"
        let file = String(cString: path) + "/local.sqlite3"
        var conn: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(file, &conn, flags, nil) == SQLITE_OK, let conn else {
            sqlite3_close(conn)
            throw Self.error
        }
        db = conn
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        let setup = """
            PRAGMA synchronous=FULL;
            PRAGMA secure_delete=ON;
            CREATE TABLE IF NOT EXISTS tasks (
                owner TEXT NOT NULL, id TEXT NOT NULL, delegated INTEGER NOT NULL,
                record BLOB NOT NULL, PRIMARY KEY (owner, id)
            );
            """
        guard sqlite3_exec(db, setup, nil, nil, nil) == SQLITE_OK else { throw Self.error }
    }
    deinit {
        releaseControl()
        sqlite3_close(db)
    }

    /// A second copy of the client (even on another account) must not act concurrently.
    func acquireControl() throws {
        let fd = open(controlPath, O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_RDWR, 0o600)
        guard fd >= 0 else { throw Self.error }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw Problem("此 Mac 已有任务正在操作，请先暂停或结束它。")
        }
        lock = fd
    }
    func releaseControl() {
        if lock >= 0 { close(lock); lock = -1 }
    }

    private func query(_ sql: String, _ fields: [String], payload: Data? = nil) throws -> Data? {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let prepared else { throw Self.error }
        defer { sqlite3_finalize(prepared) }
        for (index, value) in fields.enumerated() {
            guard sqlite3_bind_text(prepared, Int32(index + 1), value, -1, Self.transient) == SQLITE_OK else { throw Self.error }
        }
        if let payload {
            let bound = payload.withUnsafeBytes {
                sqlite3_bind_blob(prepared, Int32(fields.count + 1), $0.baseAddress, Int32($0.count), Self.transient)
            }
            guard bound == SQLITE_OK else { throw Self.error }
        }
        switch sqlite3_step(prepared) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW:
            guard let bytes = sqlite3_column_blob(prepared, 0) else { throw Self.error }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(prepared, 0)))
        default: throw Self.error
        }
    }
    func save(_ record: SkydiveRecord) throws {
        _ = try query("INSERT OR REPLACE INTO tasks (owner,id,delegated,record) VALUES (?,?,?,?)",
            [record.owner, record.id, record.delegated ? "1" : "0"], payload: JSONEncoder().encode(record))
    }
    func load(id: String, owner: String) throws -> SkydiveRecord? {
        try query("SELECT record FROM tasks WHERE owner=? AND id=?", [owner, id]).map {
            try JSONDecoder().decode(SkydiveRecord.self, from: $0)
        }
    }
    func latest(owner: String) throws -> SkydiveRecord? {
        try query("SELECT record FROM tasks WHERE owner=? AND delegated=0 ORDER BY rowid DESC LIMIT 1", [owner]).map {
            try JSONDecoder().decode(SkydiveRecord.self, from: $0)
        }
    }
    func remove(id: String, owner: String) throws {
        _ = try query("DELETE FROM tasks WHERE owner=? AND id=?", [owner, id])
    }
    func removeAll(owner: String) throws {
        _ = try query("DELETE FROM tasks WHERE owner=?", [owner])
    }
}
