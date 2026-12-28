#if os(macOS) && CODEX_DESKTOP
import CryptoKit
import Darwin
import Foundation
import SQLite3

/// Separate from the built-in chat database, drawing files, sync and exports.
/// No database is created by opening a drawing or by sending a temporary turn.
final class CodexHistoryStore {
    struct State: Equatable {
        var epoch: UUID?
        var current: UUID?
        var count = 0
        var saving: Bool { epoch != nil }
    }

    // A missing settings row means automatic saving. All windows use the same
    // initial generation until the first write for this scope. An existing
    // row with a NULL epoch is an explicit choice to stay temporary.
    private static let automatic = State(epoch:UUID())

    struct Summary: Identifiable, Equatable {
        let id: UUID
        let version: UUID
        let title: String
        let updated: Date
        let count: Int
    }

    struct Thread {
        let summary: Summary
        let turns: [CodexHistoryTurn]
    }

    static let changed = CodexIssue.problem("其他窗口已更改对话或保存设置。请重新打开历史，当前内容尚未保存。")
    static let damaged = CodexIssue.problem("无法读取这段历史，原记录已保留。可选择其他对话或新建。")
    private static let unavailable = CodexIssue.problem("本机对话历史不可用，请检查磁盘空间和文件权限。")
    private let database: URL
    private let scope: String
    private var db: OpaquePointer?

    static var folder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("ExcalidrawZ Codex",isDirectory:true)
            .appendingPathComponent("ChatHistory",isDirectory:true)
    }

    init(document: String, folder: URL = CodexHistoryStore.folder) {
        database = folder.appendingPathComponent("history.sqlite")
        scope = Data(SHA256.hash(data: Data(document.utf8))).base64EncodedString()
    }

    deinit { sqlite3_close(db) }

    #if !CODEX_RUNTIME_TEST
    static func key(for file: AIConversationFileScope) -> String? {
        switch file.kind {
        case .libraryFile: return "library:" + file.id
        case .localFile, .temporaryFile:
            guard let url = URL(string:file.id), url.isFileURL else { return nil }
            return "local:" + url.standardizedFileURL.absoluteString
        case .collaborationFile, .cloudStorageFile: return nil
        }
    }
    #endif

    /// The existing file lifecycle calls this for in-app moves and permanent
    /// deletions. Closing an external editor tab is not a file deletion.
    func move(to document: String?) throws {
        guard db != nil || FileManager.default.fileExists(atPath:database.path) else { return }
        try connect()
        try transaction {
            guard let source = try storedState() else { return }
            if let document {
                let target = CodexHistoryStore(document:document,folder:database.deletingLastPathComponent()).scope
                guard target != scope else { return }
                try execute("UPDATE conversations SET scope=? WHERE scope=?",[target,scope])
                try execute("INSERT OR IGNORE INTO documents(scope,epoch,current) VALUES(?,?,?)",
                            [target,source.saving ? UUID().uuidString : nil,source.current?.uuidString])
            } else {
                try execute("DELETE FROM conversations WHERE scope=?",[scope])
            }
            try execute("DELETE FROM documents WHERE scope=?",[scope])
        }
    }

    private func connect() throws {
        if db != nil { return }
        var directory = database.deletingLastPathComponent()
        let files = FileManager.default
        do {
            try files.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            // macOS may expose the support volume through an alias (e.g. /var).
            // Resolve just the parent and reject a symlink at the database itself.
            guard let parent = realpath(directory.path,nil) else { throw Self.unavailable }
            defer { free(parent) }
            let path = String(cString:parent) + "/" + database.lastPathComponent
            guard sqlite3_open_v2(path,&db,SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW,nil) == SQLITE_OK
            else { throw Self.unavailable }
            try files.setAttributes([.posixPermissions:0o600],ofItemAtPath:database.path)
            sqlite3_busy_timeout(db,250)
            let version = try rows("PRAGMA user_version") { sqlite3_column_int($0,0) }.first
            guard version == 0 || version == 1 else { throw Self.unavailable }
            try execute("PRAGMA secure_delete = ON")
            try execute("PRAGMA temp_store = MEMORY")
            if version == 0 {
                try transaction {
                    try execute("CREATE TABLE IF NOT EXISTS documents (scope TEXT PRIMARY KEY, epoch TEXT, current TEXT)")
                    try execute("""
                        CREATE TABLE IF NOT EXISTS conversations (
                            scope TEXT NOT NULL, id TEXT NOT NULL, version TEXT NOT NULL, title TEXT NOT NULL,
                            modified REAL NOT NULL, count INTEGER NOT NULL, body TEXT NOT NULL, PRIMARY KEY(scope,id)
                        )
                        """)
                    try execute("CREATE INDEX IF NOT EXISTS recency ON conversations(scope,modified DESC)")
                    try execute("PRAGMA user_version = 1")
                }
            }
        } catch {
            sqlite3_close(db)
            db = nil
            throw Self.unavailable
        }
    }

    private func rows<T>(_ sql: String, _ values: [String?] = [], read: (OpaquePointer) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&statement,nil) == SQLITE_OK, let statement else { throw Self.unavailable }
        defer { sqlite3_finalize(statement) }
        for (i,value) in values.enumerated() {
            let index = Int32(i+1)
            let result: Int32
            if let value {
                result = sqlite3_bind_text(statement,index,value,Int32(value.utf8.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self))
            } else { result = sqlite3_bind_null(statement,index) }
            guard result == SQLITE_OK else { throw Self.unavailable }
        }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(try read(statement))
            case SQLITE_DONE: return result
            default: throw Self.unavailable
            }
        }
    }

    private func execute(_ sql: String, _ values: [String?] = []) throws {
        _ = try rows(sql,values) { _ in () }
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private static func text(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let start = sqlite3_column_text(stmt,index) else { return "" }
        return String(decoding:UnsafeBufferPointer(start:start,count:Int(sqlite3_column_bytes(stmt,index))),as:UTF8.self)
    }

    func state() throws -> State {
        try storedState() ?? Self.automatic
    }

    private func storedState() throws -> State? {
        if db == nil && !FileManager.default.fileExists(atPath:database.path) { return nil }
        try connect()
        return try rows("""
            SELECT epoch,current,(SELECT count(*) FROM conversations WHERE scope=?) FROM documents WHERE scope=?
            """,[scope,scope]) { stmt in
                State(epoch:UUID(uuidString:Self.text(stmt,0)),current:UUID(uuidString:Self.text(stmt,1)),
                      count:Int(sqlite3_column_int(stmt,2)))
            }.first
    }

    /// Changing the mode invalidates every outstanding writer for this drawing.
    /// Re-enabling always starts a fresh thread, never backfills temporary text.
    func setSaving(_ enabled: Bool, from prior: State) throws -> State {
        try connect()
        return try transaction {
            guard try state().epoch == prior.epoch else { throw Self.changed }
            try execute("INSERT OR REPLACE INTO documents(scope,epoch,current) VALUES(?,?,NULL)",
                        [scope,enabled ? UUID().uuidString : nil])
            return try state()
        }
    }

    func select(_ id: UUID?, from prior: State) throws -> State {
        if id == nil, prior == Self.automatic, try storedState() == nil { return Self.automatic }
        try connect()
        return try transaction {
            guard let epoch = prior.epoch, try state().epoch == epoch else { throw Self.changed }
            if let id, try summaries(id:id).isEmpty { throw Self.changed }
            try execute("UPDATE documents SET current=? WHERE scope=?",[id?.uuidString,scope])
            return try state()
        }
    }

    private static func summary(_ stmt: OpaquePointer) throws -> Summary {
        guard let id = UUID(uuidString:text(stmt,0)), let version = UUID(uuidString:text(stmt,1)) else { throw damaged }
        return Summary(id:id,version:version,title:text(stmt,2),updated:Date(timeIntervalSince1970:sqlite3_column_double(stmt,3)),
                       count:Int(sqlite3_column_int(stmt,4)))
    }

    func summaries(id: UUID? = nil, matching filter: String = "") throws -> [Summary] {
        if db == nil && !FileManager.default.fileExists(atPath:database.path) { return [] }
        try connect()
        var sql = "SELECT id,version,title,modified,count FROM conversations WHERE scope=?"
        var values: [String?] = [scope]
        if let id { sql += " AND id=?"; values.append(id.uuidString) }
        let query = filter.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            // Literal substrings, including % and _. Only search visible text,
            // never internal IDs, attachment flags or JSON field names.
            sql += """
                 AND (instr(lower(title),?) OR EXISTS (
                    SELECT 1 FROM json_each(conversations.body) AS turn
                    WHERE instr(lower(turn.value ->> 'prompt'),?) OR instr(lower(turn.value ->> 'searchText'),?)
                 ))
                """
            values += [query,query,query]
        }
        return try rows(sql+" ORDER BY modified DESC",values,read:Self.summary)
    }

    func load(_ id: UUID) throws -> Thread {
        try connect()
        let found = try rows("SELECT id,version,title,modified,count,body FROM conversations WHERE scope=? AND id=?",
                             [scope,id.uuidString]) { stmt -> Thread in
            let header = try Self.summary(stmt)
            guard let turns = try? JSONDecoder().decode([CodexHistoryTurn].self,from:Data(Self.text(stmt,5).utf8)),
                  !turns.isEmpty, header.count == turns.count, Set(turns.map(\.id)).count == turns.count
            else { throw Self.damaged }
            return Thread(summary:header,turns:turns)
        }
        guard let thread = found.first else { throw Self.changed }
        return thread
    }

    func save(_ turns: [CodexHistoryTurn], replacing previous: Summary?, from prior: State) throws -> (State,Summary) {
        guard let epoch = prior.epoch, let first = turns.first else { throw Self.changed }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let body = String(decoding:try encoder.encode(turns),as:UTF8.self)
        let id = previous?.id ?? UUID()
        let version = UUID().uuidString
        let modified = String(Date().timeIntervalSince1970)
        try connect()
        return try transaction {
            guard try state().epoch == epoch else { throw Self.changed }
            if let previous {
                try execute("""
                    UPDATE conversations SET version=?,modified=?,count=?,body=?,
                        title=CASE WHEN count=1 AND title=? THEN ? ELSE title END
                    WHERE scope=? AND id=? AND version=?
                    """,[version,modified,String(turns.count),body,first.promptTitle,first.defaultTitle,
                          scope,id.uuidString,previous.version.uuidString])
                guard sqlite3_changes(db) == 1 else { throw Self.changed }
            } else {
                try execute("INSERT INTO conversations VALUES(?,?,?,?,?,?,?)",
                            [scope,id.uuidString,version,first.defaultTitle,modified,String(turns.count),body])
            }
            // Create the settings row and select the first conversation in
            // the same transaction. Opening a drawing alone leaves no record.
            try execute("""
                INSERT INTO documents(scope,epoch,current) VALUES(?,?,?)
                ON CONFLICT(scope) DO UPDATE SET current=excluded.current
                """,[scope,epoch.uuidString,id.uuidString])
            guard let summary = try summaries(id:id).first else { throw Self.changed }
            return (try state(),summary)
        }
    }

    func rename(_ item: Summary, to title: String) throws {
        let value = title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...80).contains(value.count) else { throw CodexIssue.problem("请输入 1 到 80 个字的对话名称。") }
        try connect()
        try execute("UPDATE conversations SET title=? WHERE scope=? AND id=? AND version=?",
                    [value,scope,item.id.uuidString,item.version.uuidString])
        guard sqlite3_changes(db) == 1 else { throw Self.changed }
    }

    /// Deleting turns never calls an editor API. A stale writer cannot recreate a deleted row.
    func delete(_ item: Summary?) throws -> State {
        try connect()
        return try transaction {
            if let item {
                try execute("DELETE FROM conversations WHERE scope=? AND id=? AND version=?",
                            [scope,item.id.uuidString,item.version.uuidString])
                guard sqlite3_changes(db) == 1 else { throw Self.changed }
                try execute("UPDATE documents SET current=NULL WHERE scope=? AND current=?",[scope,item.id.uuidString])
            } else {
                try execute("DELETE FROM conversations WHERE scope=?",[scope])
                try execute("UPDATE documents SET current=NULL, epoch=CASE WHEN epoch IS NULL THEN NULL ELSE ? END WHERE scope=?",
                            [UUID().uuidString,scope])
            }
            return try state()
        }
    }
}
#endif
