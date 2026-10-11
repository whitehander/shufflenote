import SQLite3
import XCTest
import ShuffleNoteSyncCore
@testable import ShuffleNoteMac

@MainActor
final class NoteStorePendingSyncTests: XCTestCase {
  func testUpdateImmediatelyPersistsOnlyTheNoteAndPendingRevision() throws {
    let url = makeDatabaseURL()
    let store = NoteStore(databaseURL: url)
    let note = try XCTUnwrap(store.createBlankNote())
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    let before = try repository.storedDocument(scope: localScope(), id: note.id)

    XCTAssertTrue(store.updateNote(id: note.id, content: "한글 😀\r\n본문", expectedContent: ""))

    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "한글 😀\r\n본문")
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: note.id).localGeneration, before.localGeneration)
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 1)
    XCTAssertEqual(try scalarInt("SELECT revision FROM mac_pending_sync_edits WHERE note_id='\(note.id)'", in: url), 1)

    try store.flushPendingSyncEdits()
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: note.id).text, "한글 😀\r\n본문")
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 0)
  }

  func testPendingEditDrainsBeforeProjectionRecoveryAfterStoreRecreation() throws {
    let url = makeDatabaseURL()
    let noteID: String
    do {
      let store = NoteStore(databaseURL: url)
      let note = try XCTUnwrap(store.addNote(content: "초기"))
      noteID = note.id
      XCTAssertTrue(store.updateNote(id: note.id, content: "최신 오프라인 본문"))
      XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 1)
    }

    let restarted = NoteStore(databaseURL: url)
    XCTAssertEqual(restarted.fetchNote(id: noteID)?.content, "최신 오프라인 본문")
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 0)
    let stored = try XCTUnwrap(restarted.syncRepositoryForCoordinator)
      .storedDocument(scope: localScope(), id: noteID)
    XCTAssertEqual(stored.text, "최신 오프라인 본문")
  }

  func testLocalNotesAndPendingTransactionRollsBackWhenPendingWriteFails() throws {
    let url = makeDatabaseURL()
    let store = NoteStore(databaseURL: url)
    let note = try XCTUnwrap(store.createBlankNote())
    try executeSQL("""
      CREATE TRIGGER fail_pending_insert BEFORE INSERT ON mac_pending_sync_edits
      BEGIN SELECT RAISE(ABORT, 'fixture pending failure'); END;
      """, in: url)

    XCTAssertFalse(store.updateNote(id: note.id, content: "저장 실패", expectedContent: ""))
    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "")
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 0)
  }

  func testCrashAfterSyncCoreCommitDoesNotDuplicateGeneration() throws {
    let url = makeDatabaseURL()
    let store = NoteStore(databaseURL: url)
    let note = try XCTUnwrap(store.addNote(content: "처음"))
    XCTAssertTrue(store.updateNote(id: note.id, content: "두 번째"))
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    let scope = localScope()
    try executeSQL("""
      CREATE TRIGGER fail_pending_delete BEFORE DELETE ON mac_pending_sync_edits
      BEGIN SELECT RAISE(ABORT, 'fixture pending delete failure'); END;
      """, in: url)

    XCTAssertThrowsError(try store.flushPendingSyncEdits())
    let committedGeneration = try repository.storedDocument(scope: scope, id: note.id).localGeneration
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 1)
    try executeSQL("DROP TRIGGER fail_pending_delete", in: url)

    let restarted = NoteStore(databaseURL: url)
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).localGeneration, committedGeneration)
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 0)
    XCTAssertEqual(restarted.fetchNote(id: note.id)?.content, "두 번째")
  }

  func testCompareAndSwapFailurePreservesCurrentBodyAndRejectsStaleDraft() throws {
    let store = NoteStore(databaseURL: makeDatabaseURL())
    let note = try XCTUnwrap(store.addNote(content: "원본"))
    XCTAssertTrue(store.updateNote(id: note.id, content: "QuickInput 변경", expectedContent: "원본"))

    XCTAssertFalse(store.updateNote(id: note.id, content: "오래된 메인 draft", expectedContent: "원본"))
    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "QuickInput 변경")
    XCTAssertTrue(store.syncBridgeError?.contains("다른 편집창") == true)
  }

  func testCompareAndSwapAfterRemoteDeleteReportsConflictAndKeepsDraftAvailable() throws {
    let store = NoteStore(databaseURL: makeDatabaseURL())
    let note = try XCTUnwrap(store.addNote(content: "원본"))
    XCTAssertTrue(store.deleteNote(id: note.id))

    XCTAssertFalse(store.updateNote(id: note.id, content: "보존할 초안", expectedContent: "원본"))
    XCTAssertTrue(store.syncBridgeError?.contains("다른 편집창") == true)
    XCTAssertEqual(store.preserveDraftAsNewNote(content: "보존할 초안")?.content, "보존할 초안")
    XCTAssertNil(store.fetchNote(id: note.id))
  }

  func testDeleteTransactionFailureDoesNotLeaveTombstoneOrLoseNote() throws {
    for failure in ["note-row", "delete-marker"] {
      let url = makeDatabaseURL()
      let store = NoteStore(databaseURL: url)
      let note = try XCTUnwrap(store.addNote(content: "보존할 본문"))
      let trigger = failure == "note-row"
        ? "CREATE TRIGGER fail_note_delete BEFORE DELETE ON notes WHEN OLD.id='\(note.id)' BEGIN SELECT RAISE(ABORT, 'fixture note delete failure'); END;"
        : "CREATE TRIGGER fail_marker_insert BEFORE INSERT ON deleted_notes BEGIN SELECT RAISE(ABORT, 'fixture marker insert failure'); END;"
      try executeSQL(trigger, in: url)

      XCTAssertFalse(store.deleteNote(id: note.id), "\(failure) failure must report local delete failure")
      XCTAssertEqual(store.fetchNote(id: note.id)?.content, "보존할 본문")
      XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM deleted_notes WHERE id='\(note.id)'", in: url), 0)
      XCTAssertFalse(try XCTUnwrap(store.syncRepositoryForCoordinator)
        .storedDocument(scope: localScope(), id: note.id).isTombstone)
    }
  }

  private func makeDatabaseURL() -> URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
      .appendingPathComponent("notes.db")
  }

  private func localScope() -> ShuffleNoteSyncScope {
    .local(container: ShuffleNoteSyncCloudKitContract.containerIdentifier, zone: ShuffleNoteSyncCloudKitContract.zoneName)
  }

  private func executeSQL(_ sql: String, in url: URL) throws {
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
    defer { sqlite3_close(db) }
    var error: UnsafeMutablePointer<CChar>?
    guard sqlite3_exec(db, sql, nil, nil, &error) == SQLITE_OK else {
      let message = error.map { String(cString: UnsafePointer($0)) } ?? "unknown SQLite error"
      sqlite3_free(error)
      throw NSError(domain: "NoteStorePendingSyncTests", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
  }

  private func scalarInt(_ sql: String, in url: URL) throws -> Int64 {
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
    defer { sqlite3_close(db) }
    var statement: OpaquePointer?
    XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &statement, nil), SQLITE_OK)
    defer { sqlite3_finalize(statement) }
    XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
    return sqlite3_column_int64(statement, 0)
  }
}
