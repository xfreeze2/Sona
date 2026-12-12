import Foundation
import SQLite3

/// One connection per process. The app owns writes; the stdio process only opens read-only handles.
public final class ThoughtStore {
    public enum Failure: LocalizedError {
        case open, read, write, version

        public var errorDescription: String? {
            switch self {
            case .open: return "Couldn't open the local Thought Stream."
            case .read: return "Couldn't read the local Thought Stream."
            case .write: return "Couldn't save this thought. Check available disk space."
            case .version: return "This library needs a newer version of Sona."
            }
        }
    }

    public static var location: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sona", isDirectory: true).appendingPathComponent("Stream.sqlite")
    }

    private let db: OpaquePointer
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()
    private let readOnly: Bool

    public convenience init(file: URL = ThoughtStore.location, readOnly: Bool = false) throws {
        if !readOnly {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        try self.init(path: file.path, readOnly: readOnly)
    }

    public static func inMemory() throws -> ThoughtStore {
        try ThoughtStore(path: ":memory:", readOnly: false)
    }

    private init(path: String, readOnly: Bool) throws {
        var handle: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Failure.open
        }
        db = handle
        self.readOnly = readOnly
        sqlite3_busy_timeout(handle, 250)
        let version = try statement("PRAGMA user_version") { query -> Int32 in
            guard sqlite3_step(query) == SQLITE_ROW else { throw Failure.open }
            return sqlite3_column_int(query, 0)
        }
        guard version <= 1 else { throw Failure.version }
        if !readOnly {
            guard sqlite3_exec(handle, "PRAGMA secure_delete = ON;", nil, nil, nil) == SQLITE_OK else {
                throw Failure.open
            }
            if version == 0 {
                let schema = """
                    BEGIN IMMEDIATE;
                    CREATE TABLE thoughts (
                        id TEXT PRIMARY KEY,
                        created REAL NOT NULL,
                        body BLOB NOT NULL,
                        search TEXT NOT NULL,
                        shared INTEGER NOT NULL DEFAULT 0
                    );
                    CREATE INDEX chronology ON thoughts(created DESC, id);
                    CREATE INDEX published ON thoughts(created DESC, id) WHERE shared = 1;
                    PRAGMA user_version = 1;
                    COMMIT;
                    """
                guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else { throw Failure.open }
            }
        }
    }

    deinit { sqlite3_close(db) }

    /// A new revision always revokes sharing, even if a caller forgot to clear its UI flag.
    public func save(_ item: Thought) throws {
        guard !readOnly else { throw Failure.write }
        var revision = item
        revision.shared = false
        let data = try encoder.encode(revision)
        var fields = [item.text, item.origin, item.kind.rawValue]
        if let brief = item.brief {
            fields += [brief.title, brief.summary] + brief.actions + brief.questions + brief.decisions
        }
        try statement("INSERT OR REPLACE INTO thoughts(id, created, body, search) VALUES(?, ?, ?, ?)") { query in
            try bind(item.id.uuidString, at: 1, to: query)
            sqlite3_bind_double(query, 2, item.created.timeIntervalSince1970)
            let stored = data.withUnsafeBytes {
                sqlite3_bind_blob(query, 3, $0.baseAddress, Int32($0.count), Self.transient)
            }
            guard stored == SQLITE_OK else { throw Failure.write }
            try bind(Self.fold(fields.joined(separator: "\n")), at: 4, to: query)
            guard sqlite3_step(query) == SQLITE_DONE else { throw Failure.write }
        }
    }

    public func setSharing(_ shared: Bool, id: UUID) throws {
        try change("UPDATE thoughts SET shared = \(shared ? 1 : 0) WHERE id = ?", id: id)
    }

    public func delete(_ id: UUID) throws {
        try change("DELETE FROM thoughts WHERE id = ?", id: id)
    }

    private func change(_ sql: String, id: UUID) throws {
        guard !readOnly else { throw Failure.write }
        try statement(sql) { query in
            try bind(id.uuidString, at: 1, to: query)
            guard sqlite3_step(query) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw Failure.write }
        }
    }

    public func thought(_ id: UUID, sharedOnly: Bool = false) throws -> Thought? {
        let scope = sharedOnly ? " AND shared = 1" : ""
        return try statement("SELECT body, shared FROM thoughts WHERE id = ?" + scope) { query in
            try bind(id.uuidString, at: 1, to: query)
            return try next(query)
        }
    }

    public func page(search: String = "", sharedOnly: Bool = false, limit: Int = 40,
                     offset: Int = 0) throws -> [Thought] {
        let term = Self.fold(search.trimmingCharacters(in: .whitespacesAndNewlines))
        var clauses: [String] = []
        if sharedOnly { clauses.append("shared = 1") }
        if !term.isEmpty { clauses.append("instr(search, ?1) > 0") }
        let scope = clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")
        return try statement("SELECT body, shared FROM thoughts" + scope
                             + " ORDER BY created DESC, id LIMIT ?2 OFFSET ?3") { query in
            if !term.isEmpty { try bind(term, at: 1, to: query) }
            sqlite3_bind_int64(query, 2, Int64(max(0, limit)))
            sqlite3_bind_int64(query, 3, Int64(max(0, offset)))
            var results: [Thought] = []
            while let item = try next(query) { results.append(item) }
            return results
        }
    }

    private func next(_ query: OpaquePointer) throws -> Thought? {
        switch sqlite3_step(query) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW:
            guard let blob = sqlite3_column_blob(query, 0) else { throw Failure.read }
            let length = Int(sqlite3_column_bytes(query, 0))
            var item = try decoder.decode(Thought.self, from: Data(bytes: blob, count: length))
            item.shared = sqlite3_column_int(query, 1) == 1
            return item
        default: throw Failure.read
        }
    }

    private func statement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK, let query else { throw Failure.open }
        defer { sqlite3_finalize(query) }
        return try body(query)
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func bind(_ text: String, at index: Int32, to query: OpaquePointer) throws {
        guard sqlite3_bind_text(query, index, text, Int32(text.utf8.count), Self.transient) == SQLITE_OK
        else { throw Failure.write }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
