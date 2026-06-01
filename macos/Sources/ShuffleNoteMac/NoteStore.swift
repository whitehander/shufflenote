import Combine
import Foundation
import SQLite3

@MainActor
final class NoteStore: ObservableObject {
  @Published private(set) var notes: [Note] = []

  private var db: OpaquePointer?
  private let databaseURL: URL

  init(databaseURL: URL = NoteStore.defaultDatabaseURL()) {
    self.databaseURL = databaseURL
    openDatabase()
    bootstrapDatabase()
    migrateDatabase()
    reload()
  }

  func reload() {
    notes = fetchNotes()
  }

  @discardableResult
  func addNote(content: String) -> Note? {
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return nil
    }

    return createNote(content: content)
  }

  @discardableResult
  func createBlankNote() -> Note? {
    if let existingBlankNote = notes.first(where: {
      $0.mailbox == .inbox && $0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }) {
      return existingBlankNote
    }

    return createNote(content: "")
  }

  private func createNote(content: String) -> Note? {
    let now = currentTimestamp()
    let counts = createCounts(for: content)
    let note = Note(
      id: UUID().uuidString,
      content: content,
      createdAt: now,
      updatedAt: now,
      likeScore: 0,
      mailbox: .inbox,
      characterCount: counts.characters,
      wordCount: counts.words,
      quickInputX: nil,
      quickInputY: nil
    )

    execute(
      """
      INSERT OR REPLACE INTO notes
      (id, content, createdAt, updatedAt, likeScore, mailbox, characterCount, wordCount)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      """,
      bindings: [
        .text(note.id),
        .text(note.content),
        .int64(note.createdAt),
        .int64(note.updatedAt),
        .int(note.likeScore),
        .text(note.mailbox.rawValue),
        .int(note.characterCount),
        .int(note.wordCount)
      ]
    )
    reload()
    notifyLocalNotesChanged()
    return note
  }

  func updateNote(id: String, content: String) {
    let counts = createCounts(for: content)
    execute(
      """
      UPDATE notes
      SET content = ?,
          characterCount = ?,
          wordCount = ?,
          updatedAt = ?
      WHERE id = ?
      """,
      bindings: [
        .text(content),
        .int(counts.characters),
        .int(counts.words),
        .int64(currentTimestamp()),
        .text(id)
      ]
    )
    reload()
    notifyLocalNotesChanged()
  }

  func deleteNote(id: String) {
    moveNote(id: id, to: .trash)
  }

  func moveNote(id: String, to mailbox: NoteMailbox) {
    execute(
      """
      UPDATE notes
      SET mailbox = ?,
          updatedAt = ?
      WHERE id = ?
      """,
      bindings: [
        .text(mailbox.rawValue),
        .int64(currentTimestamp()),
        .text(id)
      ]
    )
    reload()
    notifyLocalNotesChanged()
  }

  func permanentlyDeleteNote(id: String) {
    let deletedAt = currentTimestamp()
    execute("DELETE FROM notes WHERE id = ?", bindings: [.text(id)])
    execute(
      """
      INSERT INTO deleted_notes (id, deletedAt)
      VALUES (?, ?)
      ON CONFLICT(id) DO UPDATE SET deletedAt = excluded.deletedAt
      """,
      bindings: [
        .text(id),
        .int64(deletedAt)
      ]
    )
    reload()
    notifyLocalNotesChanged()
  }

  func adjustLikeScore(id: String, delta: Int) {
    execute(
      """
      UPDATE notes
      SET likeScore = likeScore + ?,
          updatedAt = ?
      WHERE id = ?
      """,
      bindings: [
        .int(delta),
        .int64(currentTimestamp()),
        .text(id)
      ]
    )
    reload()
    notifyLocalNotesChanged()
  }

  func updateQuickInputPosition(id: String, position: WindowPosition) {
    execute(
      """
      UPDATE notes
      SET quickInputX = ?,
          quickInputY = ?
      WHERE id = ?
      """,
      bindings: [
        .double(position.x),
        .double(position.y),
        .text(id)
      ]
    )
    reload()
  }

  func cloudNoteSnapshots() -> [CloudNoteSnapshot] {
    notes.map(CloudNoteSnapshot.init(note:))
  }

  func deletedNoteMarkers() -> [DeletedNoteMarker] {
    var statement: OpaquePointer?
    let sql = """
    SELECT id, deletedAt
    FROM deleted_notes
    ORDER BY deletedAt ASC
    """

    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
      return []
    }
    defer { sqlite3_finalize(statement) }

    var result: [DeletedNoteMarker] = []
    while sqlite3_step(statement) == SQLITE_ROW {
      result.append(
        DeletedNoteMarker(
          id: columnText(statement, 0),
          deletedAt: sqlite3_column_int64(statement, 1)
        )
      )
    }
    return result
  }

  func replaceSyncedNotes(_ snapshots: [CloudNoteSnapshot]) {
    guard !snapshots.isEmpty else {
      return
    }

    for snapshot in snapshots.map({ $0.normalizedForStorage() }) {
      execute(
        """
        INSERT INTO notes
        (id, content, createdAt, updatedAt, likeScore, mailbox, characterCount, wordCount)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          content = excluded.content,
          createdAt = excluded.createdAt,
          updatedAt = excluded.updatedAt,
          likeScore = excluded.likeScore,
          mailbox = excluded.mailbox,
          characterCount = excluded.characterCount,
          wordCount = excluded.wordCount
        WHERE excluded.updatedAt >= notes.updatedAt
        """,
        bindings: [
          .text(snapshot.id),
          .text(snapshot.content),
          .int64(snapshot.createdAt),
          .int64(snapshot.updatedAt),
          .int(snapshot.likeScore),
          .text(snapshot.mailbox.rawValue),
          .int(snapshot.characterCount),
          .int(snapshot.wordCount)
        ]
      )
    }
    reload()
  }

  func removeSyncedNotes(ids: [String]) {
    guard !ids.isEmpty else {
      return
    }

    for id in ids {
      execute("DELETE FROM notes WHERE id = ?", bindings: [.text(id)])
    }
    reload()
  }

  func clearSyncedDeletedNotes(ids: [String]) {
    guard !ids.isEmpty else {
      return
    }

    for id in ids {
      execute("DELETE FROM deleted_notes WHERE id = ?", bindings: [.text(id)])
    }
  }

  private func openDatabase() {
    do {
      try FileManager.default.createDirectory(
        at: databaseURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
    } catch {
      fatalError("Failed to create database directory: \(error)")
    }

    if sqlite3_open(databaseURL.path, &db) != SQLITE_OK {
      fatalError("Failed to open database at \(databaseURL.path)")
    }
  }

  private func bootstrapDatabase() {
    exec(
      """
      PRAGMA journal_mode = WAL;
      CREATE TABLE IF NOT EXISTS notes (
        id TEXT PRIMARY KEY NOT NULL,
        content TEXT NOT NULL,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL DEFAULT 0,
        likeScore INTEGER DEFAULT 0,
        mailbox TEXT NOT NULL DEFAULT 'inbox',
        latitude REAL,
        longitude REAL,
        characterCount INTEGER DEFAULT 0,
        wordCount INTEGER DEFAULT 0
      );
      CREATE TABLE IF NOT EXISTS deleted_notes (
        id TEXT PRIMARY KEY NOT NULL,
        deletedAt INTEGER NOT NULL
      );
      """
    )
  }

  private func migrateDatabase() {
    let columns = noteTableColumns()

    if !columns.contains("quickInputX") {
      exec("ALTER TABLE notes ADD COLUMN quickInputX REAL;")
    }

    if !columns.contains("quickInputY") {
      exec("ALTER TABLE notes ADD COLUMN quickInputY REAL;")
    }

    if !columns.contains("mailbox") {
      exec("ALTER TABLE notes ADD COLUMN mailbox TEXT NOT NULL DEFAULT 'inbox';")
    }

    execute(
      """
      UPDATE notes
      SET mailbox = 'inbox'
      WHERE mailbox IS NULL OR mailbox NOT IN ('inbox', 'archive', 'trash')
      """
    )
  }

  private func noteTableColumns() -> Set<String> {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, "PRAGMA table_info(notes)", -1, &statement, nil) == SQLITE_OK else {
      return []
    }
    defer { sqlite3_finalize(statement) }

    var columns = Set<String>()
    while sqlite3_step(statement) == SQLITE_ROW {
      columns.insert(columnText(statement, 1))
    }
    return columns
  }

  private func fetchNotes() -> [Note] {
    var statement: OpaquePointer?
    let sql = """
    SELECT id, content, createdAt, updatedAt, likeScore, mailbox, characterCount, wordCount, quickInputX, quickInputY
    FROM notes
    ORDER BY createdAt DESC
    """

    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
      return []
    }
    defer { sqlite3_finalize(statement) }

    var result: [Note] = []
    while sqlite3_step(statement) == SQLITE_ROW {
      let id = columnText(statement, 0)
      let content = columnText(statement, 1)
      let createdAt = sqlite3_column_int64(statement, 2)
      let updatedAt = sqlite3_column_int64(statement, 3)
      let likeScore = Int(sqlite3_column_int(statement, 4))
      let mailbox = NoteMailbox.normalized(columnText(statement, 5))
      let characterCount = Int(sqlite3_column_int(statement, 6))
      let wordCount = Int(sqlite3_column_int(statement, 7))
      let quickInputX = columnDouble(statement, 8)
      let quickInputY = columnDouble(statement, 9)

      result.append(
        Note(
          id: id,
          content: content,
          createdAt: createdAt,
          updatedAt: updatedAt,
          likeScore: likeScore,
          mailbox: mailbox,
          characterCount: characterCount,
          wordCount: wordCount,
          quickInputX: quickInputX,
          quickInputY: quickInputY
        )
      )
    }

    return result
  }

  private func exec(_ sql: String) {
    var errorMessage: UnsafeMutablePointer<CChar>?
    if sqlite3_exec(db, sql, nil, nil, &errorMessage) != SQLITE_OK {
      let message = errorMessage.map { String(cString: $0) } ?? "unknown SQLite error"
      sqlite3_free(errorMessage)
      assertionFailure(message)
    }
  }

  private func execute(_ sql: String, bindings: [SQLiteBinding]) {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
      return
    }
    defer { sqlite3_finalize(statement) }

    for (index, binding) in bindings.enumerated() {
      bind(binding, to: statement, at: Int32(index + 1))
    }

    if sqlite3_step(statement) != SQLITE_DONE {
      assertionFailure(lastErrorMessage)
    }
  }

  private func execute(_ sql: String) {
    execute(sql, bindings: [])
  }

  private func bind(_ binding: SQLiteBinding, to statement: OpaquePointer?, at index: Int32) {
    switch binding {
    case .text(let value):
      sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
    case .int(let value):
      sqlite3_bind_int(statement, index, Int32(value))
    case .int64(let value):
      sqlite3_bind_int64(statement, index, value)
    case .double(let value):
      sqlite3_bind_double(statement, index, value)
    }
  }

  private func columnText(_ statement: OpaquePointer?, _ index: Int32) -> String {
    guard let value = sqlite3_column_text(statement, index) else {
      return ""
    }
    return String(cString: value)
  }

  private func columnDouble(_ statement: OpaquePointer?, _ index: Int32) -> Double? {
    guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
      return nil
    }
    return sqlite3_column_double(statement, index)
  }

  private var lastErrorMessage: String {
    guard let message = sqlite3_errmsg(db) else {
      return "unknown SQLite error"
    }
    return String(cString: message)
  }

  private func currentTimestamp() -> Int64 {
    Int64(Date().timeIntervalSince1970 * 1000)
  }

  static func defaultDatabaseURL() -> URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return support
      .appendingPathComponent("ShuffleNoteMac", isDirectory: true)
      .appendingPathComponent("shufflenote.db")
  }

  private func notifyLocalNotesChanged() {
    NotificationCenter.default.post(name: .noteStoreLocalNotesDidChange, object: self)
  }
}

extension Notification.Name {
  static let noteStoreLocalNotesDidChange = Notification.Name("ShuffleNoteNoteStoreLocalNotesDidChange")
}

private enum SQLiteBinding {
  case text(String)
  case int(Int)
  case int64(Int64)
  case double(Double)
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
