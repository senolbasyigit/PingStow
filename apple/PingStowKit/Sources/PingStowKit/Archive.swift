import CryptoKit
import Foundation

/// Provides the device master key that wraps the archive session key.
public protocol MasterKeyStore {
    func masterKey() throws -> SymmetricKey
}

/// One notification handed over by a Shortcuts automation.
public struct IncomingNotification: Equatable {
    public var app: String
    public var title: String
    public var body: String
    public var time: Int64

    public init(app: String, title: String, body: String, time: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        self.app = app
        self.title = title
        self.body = body
        self.time = time
    }
}

public struct StoredNotification: Equatable {
    public let change: Int64
    public let record: Int64
    public let app: String
    public let source: String
    public let title: String
    public let body: String
    public let time: Int64
}

public enum SaveResult: Equatable {
    case saved(record: Int64)
    case duplicate
    case blocked
    case empty
}

func hash(_ s: String) -> String {
    Data(SHA256.hash(data: Data(s.utf8))).base64EncodedString()
}

func fold(_ s: String) -> String {
    s.lowercased().replacingOccurrences(of: "i\u{307}", with: "i").replacingOccurrences(of: "ı", with: "i")
}

/// Encrypted notification history, file compatible with the Android archive:
/// same tables, AES-GCM blobs laid out as nonce + ciphertext + tag, and the
/// same associated data labels (`archive-v2`, `source:<code>`, `text:<id>`, `search:<first>`).
public final class Archive {
    public static let schemaVersion: Int64 = 3
    static let blockSize: Int64 = 128
    static let blockCap = 524_288
    /// Shortcuts may run an automation twice for one banner. Identical text
    /// from the same app inside this window is stored once.
    static let duplicateWindow: Int64 = 5_000

    let db: Database
    private let session: SymmetricKey
    let lock = NSLock()

    public init(path: String, keys: MasterKeyStore) throws {
        let database = try Database(path: path)
        db = database
        let master = try keys.masterKey()
        let version = try database.scalar("PRAGMA user_version") ?? 0
        if version == 0 {
            session = try database.transaction { try Archive.create(database, master: master) }
        } else {
            guard version == Archive.schemaVersion else { throw ArchiveError.corrupt("schema \(version)") }
            var wrapped: Data?
            try database.query("SELECT wrapped FROM vault") { row in wrapped = row.blob(0) }
            guard let wrapped else { throw ArchiveError.corrupt("vault") }
            session = SymmetricKey(data: try Archive.open(master, "archive-v2", wrapped))
        }
    }

    /// Default location inside the app's Application Support folder.
    public static func defaultPath() throws -> String {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("PingStow", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder.appendingPathComponent("history.db")
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url.path
    }

    private static func create(_ db: Database, master: SymmetricKey) throws -> SymmetricKey {
        try db.exec("CREATE TABLE vault(wrapped BLOB NOT NULL)")
        let secret = SymmetricKey(size: .bits256)
        let raw = secret.withUnsafeBytes { Data($0) }
        try db.run("INSERT INTO vault VALUES(?)", [.blob(try seal(master, "archive-v2", raw))])
        try db.exec("""
            CREATE TABLE sources(code TEXT PRIMARY KEY,info BLOB NOT NULL,hidden INTEGER DEFAULT 0,blocked INTEGER DEFAULT 0);
            CREATE TABLE records(id INTEGER PRIMARY KEY AUTOINCREMENT,uuid TEXT UNIQUE NOT NULL,token TEXT,source TEXT NOT NULL,removed INTEGER,favorite INTEGER DEFAULT 0);
            CREATE INDEX active ON records(token,removed);
            CREATE INDEX origin ON records(source);
            CREATE TABLE changes(id INTEGER PRIMARY KEY AUTOINCREMENT,record INTEGER NOT NULL,at INTEGER NOT NULL,body BLOB NOT NULL,picture BLOB,uuid TEXT UNIQUE NOT NULL);
            CREATE TABLE IF NOT EXISTS search_blocks(first_id INTEGER PRIMARY KEY, payload BLOB NOT NULL);
            CREATE TRIGGER IF NOT EXISTS invalidate_search AFTER DELETE ON changes
                BEGIN DELETE FROM search_blocks WHERE first_id=1+((OLD.id-1)/128)*128; END;
            CREATE INDEX timeline ON changes(at DESC,id DESC);
            CREATE INDEX versionsByRecord ON changes(record,at DESC,id DESC);
            CREATE TABLE events(id INTEGER PRIMARY KEY AUTOINCREMENT,kind TEXT NOT NULL,at INTEGER NOT NULL,info BLOB NOT NULL);
            CREATE INDEX eventType ON events(kind,id);
            PRAGMA user_version=3;
            """)
        return secret
    }

    static func seal(_ key: SymmetricKey, _ aad: String, _ plain: Data) throws -> Data {
        guard let combined = try AES.GCM.seal(plain, using: key, authenticating: Data(aad.utf8)).combined else {
            throw ArchiveError.corrupt("seal")
        }
        return combined
    }

    static func open(_ key: SymmetricKey, _ aad: String, _ sealed: Data) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key, authenticating: Data(aad.utf8))
    }

    func pack(_ aad: String, _ plain: Data) throws -> Data { try Archive.seal(session, aad, plain) }
    func unpack(_ aad: String, _ sealed: Data) throws -> Data { try Archive.open(session, aad, sealed) }

    func decode(_ record: Int64, _ body: Data) throws -> [String: Any] {
        let plain = try unpack("text:\(record)", body)
        guard let object = try JSONSerialization.jsonObject(with: plain) as? [String: Any] else {
            throw ArchiveError.corrupt("text:\(record)")
        }
        return object
    }

    /// iOS reports the sending app by display name only, so the source key
    /// is namespaced to keep it apart from Android package names.
    static func sourceKey(_ app: String) -> String { "ios:" + app }

    func source(_ key: String, label: String) throws -> String {
        let code = hash(key)
        if try db.scalar("SELECT 1 FROM sources WHERE code=?", [.text(code)]) != nil { return code }
        let info = try JSONSerialization.data(withJSONObject: ["source": key, "app": label], options: [.sortedKeys])
        try db.run("INSERT OR IGNORE INTO sources(code,info) VALUES(?,?)", [.text(code), .blob(try pack("source:\(code)", info))])
        return code
    }

    /// Stores one notification. Safe to call from several threads.
    public func save(_ item: IncomingNotification) throws -> SaveResult {
        let app = item.app.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty && body.isEmpty { return .empty }
        let label = app.isEmpty ? "Bilinmeyen uygulama" : app
        let key = Archive.sourceKey(label)
        let code = hash(key)
        lock.lock()
        defer { lock.unlock() }
        return try db.transaction { () throws -> SaveResult in
            if try db.scalar("SELECT blocked FROM sources WHERE code=?", [.text(code)]) == 1 { return .blocked }
            var previous: (record: Int64, body: Data, at: Int64)?
            try db.query("""
                SELECT v.record,v.body,v.at FROM changes v JOIN records r ON r.id=v.record
                WHERE r.source=? ORDER BY v.id DESC LIMIT 1
                """, [.text(code)]) { row in previous = (row.int(0), row.blob(1), row.int(2)) }
            if let previous, abs(item.time - previous.at) < Archive.duplicateWindow {
                let last = try decode(previous.record, previous.body)
                if last["title"] as? String == title && last["body"] as? String == body { return .duplicate }
            }
            let sourceCode = try source(key, label: label)
            try db.run("INSERT INTO records(uuid,token,source) VALUES(?,NULL,?)", [.text(UUID().uuidString.lowercased()), .text(sourceCode)])
            let record = db.lastInsertID
            let data: [String: Any] = [
                "app": label, "source": key, "title": title, "body": body,
                "time": item.time, "posted": item.time, "observed": false, "image": "",
            ]
            let json = try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
            try db.run("INSERT INTO changes(record,at,body,picture,uuid) VALUES(?,?,?,NULL,?)",
                       [.int(record), .int(item.time), .blob(try pack("text:\(record)", json)), .text(UUID().uuidString.lowercased())])
            let inserted = db.lastInsertID
            if inserted % Archive.blockSize == 0 { try writeBlock(last: inserted) }
            return .saved(record: record)
        }
    }

    func normalized(_ data: [String: Any]) -> String {
        fold(["app", "source", "title", "body"].map { data[$0] as? String ?? "" }.joined(separator: "\u{0}"))
    }

    /// Same layout as Android SearchIndex: big-endian Int64 id, Int32 length, UTF-8 text.
    func writeBlock(last: Int64) throws {
        let first = last - Archive.blockSize + 1
        var bytes = Data()
        var overflow = false
        try db.query("SELECT id,record,body FROM changes WHERE id BETWEEN ? AND ? ORDER BY id", [.int(first), .int(last)]) { row in
            if overflow { return }
            let text = Data(normalized(try decode(row.int(1), row.blob(2))).utf8)
            if bytes.count + text.count + 12 > Archive.blockCap { overflow = true; return }
            withUnsafeBytes(of: row.int(0).bigEndian) { bytes.append(contentsOf: $0) }
            withUnsafeBytes(of: Int32(text.count).bigEndian) { bytes.append(contentsOf: $0) }
            bytes.append(text)
        }
        if overflow || bytes.isEmpty { return }
        try db.run("INSERT OR REPLACE INTO search_blocks VALUES(?,?)", [.int(first), .blob(try pack("search:\(first)", bytes))])
    }

    /// Newest first, for the app screen and tests.
    public func recent(limit: Int = 50) throws -> [StoredNotification] {
        lock.lock()
        defer { lock.unlock() }
        var rows: [StoredNotification] = []
        try db.query("SELECT v.id,v.record,v.body FROM changes v ORDER BY v.at DESC,v.id DESC LIMIT ?", [.int(Int64(max(1, min(limit, 250))))]) { row in
            let data = try decode(row.int(1), row.blob(2))
            rows.append(StoredNotification(
                change: row.int(0), record: row.int(1),
                app: data["app"] as? String ?? "", source: data["source"] as? String ?? "",
                title: data["title"] as? String ?? "", body: data["body"] as? String ?? "",
                time: (data["time"] as? NSNumber)?.int64Value ?? 0))
        }
        return rows
    }

    /// Ids of changes whose app, title or body contains the folded query.
    public func search(_ query: String) throws -> Set<Int64> {
        lock.lock()
        defer { lock.unlock() }
        return try matches(fold(query.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// Caller holds the lock. `term` is already folded.
    func matches(_ term: String) throws -> Set<Int64> {
        let needle = Data(term.utf8)
        var result = Set<Int64>()
        try db.query("SELECT first_id,payload FROM search_blocks") { row in
            let first = row.int(0)
            let bytes = [UInt8](try unpack("search:\(first)", row.blob(1)))
            var pos = 0
            while pos + 12 <= bytes.count {
                let id = bytes[pos..<pos + 8].reduce(Int64(0)) { $0 << 8 | Int64($1) }
                let length = Int(bytes[pos + 8..<pos + 12].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
                let start = pos + 12
                let end = start + length
                guard end <= bytes.count else { throw ArchiveError.corrupt("search:\(first)") }
                if needle.isEmpty || Data(bytes[start..<end]).range(of: needle) != nil { result.insert(id) }
                pos = end
            }
        }
        try db.query("""
            SELECT id,record,body FROM changes v WHERE NOT EXISTS
            (SELECT 1 FROM search_blocks b WHERE b.first_id=1+((v.id-1)/128)*128)
            """) { row in
            if try term.isEmpty || normalized(decode(row.int(1), row.blob(2))).contains(term) { result.insert(row.int(0)) }
        }
        return result
    }
}
