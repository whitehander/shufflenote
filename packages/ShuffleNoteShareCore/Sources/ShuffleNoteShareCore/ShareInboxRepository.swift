import Foundation
import ShareSQLite

public final class ShareInboxRepository {
  private let url: URL
  private let lock = NSRecursiveLock()

  public init(databaseURL: URL) throws {
    url = databaseURL
    try FileManager.default.createDirectory(at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try withDatabase { db in
      let version = try withStatement(db, "PRAGMA user_version") { statement -> Int in
        guard sqlite3_step(statement) == SQLITE_ROW else { throw ShareInboxError.sqlite(String(cString: sqlite3_errmsg(db))) }
        return Int(sqlite3_column_int(statement, 0))
      }
      guard version <= 1 else { throw ShareInboxError.sqlite("Unsupported share inbox schema version \(version)") }
      try execute(db, "PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;")
      try execute(db, """
        CREATE TABLE IF NOT EXISTS share_requests (
          requestId TEXT PRIMARY KEY NOT NULL,
          schemaVersion INTEGER NOT NULL,
          content TEXT NOT NULL,
          createdAt INTEGER NOT NULL,
          sourceKind TEXT NOT NULL CHECK(sourceKind IN ('text','url')),
          openRequested INTEGER NOT NULL DEFAULT 0,
          imported INTEGER NOT NULL DEFAULT 0
        );
        """)
      if version == 0 { try execute(db, "PRAGMA user_version=1") }
    }
  }

  @discardableResult public func enqueue(requestId: String, content: String, createdAt: Int64, sourceKind: String, openRequested: Bool) throws -> ShareRequest {
    guard UUID(uuidString: requestId) != nil, requestId == requestId.lowercased(),
          !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          content.lengthOfBytes(using: .utf8) <= 1_048_576, ["text", "url"].contains(sourceKind) else { throw ShareInboxError.invalidRequest }
    return try withDatabase { db in
      try execute(db, "BEGIN IMMEDIATE")
      do {
        let existing = try find(db, requestId)
        if let existing {
          guard existing.content == content, existing.createdAt == createdAt, existing.sourceKind == sourceKind else { throw ShareInboxError.conflictingRetry }
          try execute(db, "COMMIT")
          return existing
        }
        try withStatement(db, "INSERT INTO share_requests(requestId,schemaVersion,content,createdAt,sourceKind,openRequested,imported) VALUES(?,1,?,?,?,?,0)") { statement in
          bind(requestId, at: 1, to: statement); bind(content, at: 2, to: statement); sqlite3_bind_int64(statement, 3, createdAt); bind(sourceKind, at: 4, to: statement); sqlite3_bind_int(statement, 5, openRequested ? 1 : 0)
          try stepDone(db, statement)
        }
        try execute(db, "COMMIT")
        return ShareRequest(requestId: requestId, schemaVersion: 1, content: content, createdAt: createdAt, sourceKind: sourceKind, openRequested: openRequested, imported: false)
      } catch { try? execute(db, "ROLLBACK"); throw error }
    }
  }

  public func listRequests() throws -> [ShareRequest] {
    try withDatabase { db in
      var rows: [ShareRequest] = []
      try withStatement(db, "SELECT requestId,schemaVersion,content,createdAt,sourceKind,openRequested,imported FROM share_requests ORDER BY createdAt,requestId") { statement in
        while true {
          let result = sqlite3_step(statement)
          if result == SQLITE_DONE { break }
          guard result == SQLITE_ROW else { throw ShareInboxError.sqlite(String(cString: sqlite3_errmsg(db))) }
          rows.append(ShareRequest(requestId: text(statement, 0), schemaVersion: Int(sqlite3_column_int(statement, 1)), content: text(statement, 2), createdAt: sqlite3_column_int64(statement, 3), sourceKind: text(statement, 4), openRequested: sqlite3_column_int(statement, 5) != 0, imported: sqlite3_column_int(statement, 6) != 0))
        }
      }
      return rows
    }
  }

  public func markImported(_ requestId: String) throws {
    try withDatabase { db in
      try execute(db, "BEGIN IMMEDIATE")
      do {
        try withStatement(db, "UPDATE share_requests SET imported=1 WHERE requestId=?") { bind(requestId, at: 1, to: $0); try stepDone(db, $0) }
        try withStatement(db, "DELETE FROM share_requests WHERE requestId=? AND imported=1 AND openRequested=0") { bind(requestId, at: 1, to: $0); try stepDone(db, $0) }
        try execute(db, "COMMIT")
      } catch { try? execute(db, "ROLLBACK"); throw error }
    }
  }

  public func ackOpen(_ requestIds: [String]) throws {
    try withDatabase { db in
      try execute(db, "BEGIN IMMEDIATE")
      do {
        for id in requestIds {
          try withStatement(db, "UPDATE share_requests SET openRequested=0 WHERE requestId=?") { bind(id, at: 1, to: $0); try stepDone(db, $0) }
          try withStatement(db, "DELETE FROM share_requests WHERE requestId=? AND imported=1 AND openRequested=0") { bind(id, at: 1, to: $0); try stepDone(db, $0) }
        }
        try execute(db, "COMMIT")
      } catch { try? execute(db, "ROLLBACK"); throw error }
    }
  }

  private func find(_ db: OpaquePointer, _ id: String) throws -> ShareRequest? {
    try withStatement(db, "SELECT requestId,schemaVersion,content,createdAt,sourceKind,openRequested,imported FROM share_requests WHERE requestId=?") { statement in
      bind(id, at: 1, to: statement)
      let result = sqlite3_step(statement)
      if result == SQLITE_DONE { return nil }
      guard result == SQLITE_ROW else { throw ShareInboxError.sqlite(String(cString: sqlite3_errmsg(db))) }
      return ShareRequest(requestId: text(statement, 0), schemaVersion: Int(sqlite3_column_int(statement, 1)), content: text(statement, 2), createdAt: sqlite3_column_int64(statement, 3), sourceKind: text(statement, 4), openRequested: sqlite3_column_int(statement, 5) != 0, imported: sqlite3_column_int(statement, 6) != 0)
    }
  }

  private func withDatabase<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
    lock.lock(); defer { lock.unlock() }
    var db: OpaquePointer?
    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else { throw ShareInboxError.sqlite("open failed") }
    defer { sqlite3_close(db) }
    sqlite3_busy_timeout(db, 2_000)
    return try body(db)
  }
  private func execute(_ db: OpaquePointer, _ sql: String) throws {
    var error: UnsafeMutablePointer<CChar>?
    guard sqlite3_exec(db, sql, nil, nil, &error) == SQLITE_OK else { let message = error.map { String(cString: $0) } ?? "SQLite error"; sqlite3_free(error); throw ShareInboxError.sqlite(message) }
  }
  private func withStatement<T>(_ db: OpaquePointer, _ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw ShareInboxError.sqlite(String(cString: sqlite3_errmsg(db))) }
    defer { sqlite3_finalize(statement) }; return try body(statement)
  }
  private func stepDone(_ db: OpaquePointer, _ statement: OpaquePointer) throws { guard sqlite3_step(statement) == SQLITE_DONE else { throw ShareInboxError.sqlite(String(cString: sqlite3_errmsg(db))) } }
  private func bind(_ value: String, at index: Int32, to statement: OpaquePointer) { _ = sqlite3_bind_text(statement, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
  private func text(_ statement: OpaquePointer, _ index: Int32) -> String { guard let value = sqlite3_column_text(statement, index) else { return "" }; return String(cString: value) }
}
