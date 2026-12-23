import Foundation
import SQLite3
import CryptoKit

// Single writer per workspace. Separate immutable photo bytes from frequently edited metadata.
final class SQLiteVault {
    let directory: URL
    private var revision: String?
    var file: URL { directory.appendingPathComponent(".planner/Planner.sqlite") }
    init(directory: URL) { self.directory = directory }
    private let invalid = PlannerError.invalidBackup("無法讀寫完整的 Planner 資料庫，請檢查空間或還原副本。")

    private func access<T>(_ writing: Bool, compact: Bool = false, _ body: (OpaquePointer) throws -> T) throws -> T {
        let scoped = directory.startAccessingSecurityScopedResource()
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        var folder = file.deletingLastPathComponent()
        if writing {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        }
        var handle: OpaquePointer?
        let flags = writing ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE : SQLITE_OPEN_READONLY
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(file.path, &handle, flags, nil) == SQLITE_OK, let db = handle else { throw invalid }
        sqlite3_busy_timeout(db, 2500)
        try run(db, "PRAGMA trusted_schema=OFF")
        try run(db, writing ? "BEGIN IMMEDIATE" : "BEGIN")
        defer { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }
        let result = try body(db)
        try run(db, "COMMIT")
        if compact { try? run(db, "VACUUM") }
        return result
    }

    private func run(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw invalid }
    }
    private func read(_ db: OpaquePointer, _ key: String) throws -> Data? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT value FROM records WHERE key=?", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_bind_text(stmt, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else { throw invalid }
        let status = sqlite3_step(stmt)
        if status == SQLITE_DONE { return nil }
        guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else { throw invalid }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
    }
    private func write(_ db: OpaquePointer, _ key: String, _ data: Data) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO records VALUES (?,?)", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_bind_text(stmt, 1, key, -1, transient) == SQLITE_OK,
              data.count < Int(Int32.max),
              data.withUnsafeBytes({ sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32(data.count), transient) }) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_DONE else { throw invalid }
    }
    private struct Header: Codable {
        var version = 1
        var revision = UUID().uuidString
        var document: PlannerDocument
        var keys: [UUID: String] = [:]
    }
    private func header(_ db: OpaquePointer) throws -> Header? {
        guard let bytes = try read(db, "document") else { return nil }
        let result = try JSONDecoder().decode(Header.self, from: bytes)
        guard result.version == 1 else { throw invalid }
        return result
    }
    static func digest(_ data: Data) -> String { Data(SHA256.hash(data: data)).base64EncodedString() }

    func save(_ document: PlannerDocument) throws {
        let next = try access(true, compact: document.hasRemotePages) { db in
            try run(db, "CREATE TABLE IF NOT EXISTS records(key TEXT PRIMARY KEY, value BLOB NOT NULL)")
            let previous = try header(db)
            guard previous?.revision == revision else { throw PlannerError.invalidBackup("資料已在別處更新，請先匯出修改並重新載入。") }
            var result = Header(document: try document.validated())
            let old = Set(previous?.keys.values.map { $0 } ?? [])
            func attach(_ id: UUID, _ bytes: Data) throws {
                let key = Self.digest(bytes)
                guard result.keys[id] == nil else { throw invalid }
                result.keys[id] = key
                if !old.contains(key) { try write(db, key, bytes) }
            }
            for (i, entry) in document.journal.enumerated() {
                for (j, image) in (entry.images ?? []).enumerated() {
                    try attach(image.id, image.jpeg)
                    result.document.journal[i].images?[j].jpeg = Data()
                }
            }
            for (i, person) in document.contacts.enumerated() {
                if let bytes = person.avatar {
                    try attach(person.id, bytes)
                    result.document.contacts[i].avatar = nil
                }
            }
            for key in old.subtracting(result.keys.values) {
                guard key == Data(base64Encoded: key)?.base64EncodedString() else { throw invalid }
                try run(db, "DELETE FROM records WHERE key='\(key)'")
            }
            try write(db, "document", JSONEncoder().encode(result))
            return result.revision
        }
        revision = next
    }

    func load() throws -> PlannerDocument? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let result = try access(false) { db -> Header in
            guard var header = try header(db) else { throw invalid }
            func bytes(_ id: UUID) throws -> Data {
                guard let key = header.keys[id], let value = try read(db, key), Self.digest(value) == key else { throw invalid }
                return value
            }
            for (i, entry) in header.document.journal.enumerated() {
                for (j, image) in (entry.images ?? []).enumerated() {
                    let jpeg = try bytes(image.id)
                    header.document.journal[i].images?[j].jpeg = jpeg
                }
            }
            for (i, person) in header.document.contacts.enumerated() where header.keys[person.id] != nil {
                let avatar = try bytes(person.id)
                header.document.contacts[i].avatar = avatar
            }
            _ = try header.document.validated()
            return header
        }
        revision = result.revision
        return result.document
    }
}

