import SQLite3
import XCTest
import ShuffleNoteSyncCore
@testable import ShuffleNoteMac

@MainActor
final class NoteStorePendingSyncTests: XCTestCase {
  func testUpdateImmediatelyPersistsOnlyTheNoteAndPendingRevision() async throws {
    let url = makeDatabaseURL()
    let store = NoteStore(databaseURL: url)
    try await store.ensureReady()
    let created = await store.createBlankNote()
    let note = try XCTUnwrap(created)
    let repository = try ShuffleNoteSyncRepository(databaseURL: url)
    let before = try repository.storedDocument(scope: localScope(), id: note.id)

    let updated = await store.updateNote(id: note.id, content: "한글 😀\r\n본문", expectedContent: "")
    XCTAssertTrue(updated)

    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "한글 😀\r\n본문")
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: note.id).localGeneration, before.localGeneration)
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 1)
    XCTAssertEqual(try scalarInt("SELECT revision FROM mac_pending_sync_edits WHERE note_id='\(note.id)'", in: url), 1)

    try await store.flushPendingSyncEdits()
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: note.id).text, "한글 😀\r\n본문")
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 0)
  }

  func testPendingEditDrainsBeforeProjectionRecoveryAfterStoreRecreation() async throws {
    let url = makeDatabaseURL()
    let noteID: String
    do {
      let store = NoteStore(databaseURL: url)
      try await store.ensureReady()
      let created = await store.addNote(content: "초기")
      let note = try XCTUnwrap(created)
      noteID = note.id
      let updated = await store.updateNote(id: note.id, content: "최신 오프라인 본문")
      XCTAssertTrue(updated)
      XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 1)
    }

    let restarted = NoteStore(databaseURL: url)
    try await restarted.ensureReady()
    XCTAssertEqual(restarted.fetchNote(id: noteID)?.content, "최신 오프라인 본문")
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 0)
    let stored = try ShuffleNoteSyncRepository(databaseURL: url).storedDocument(scope: localScope(), id: noteID)
    XCTAssertEqual(stored.text, "최신 오프라인 본문")
  }

  func testLocalNotesAndPendingTransactionRollsBackWhenPendingWriteFails() async throws {
    let url = makeDatabaseURL()
    let store = NoteStore(databaseURL: url)
    try await store.ensureReady()
    let created = await store.createBlankNote()
    let note = try XCTUnwrap(created)
    try executeSQL("""
      CREATE TRIGGER fail_pending_insert BEFORE INSERT ON mac_pending_sync_edits
      BEGIN SELECT RAISE(ABORT, 'fixture pending failure'); END;
      """, in: url)

    let didUpdate = await store.updateNote(id: note.id, content: "저장 실패", expectedContent: "")
    XCTAssertFalse(didUpdate)
    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "")
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 0)
  }

  func testCrashAfterSyncCoreCommitDoesNotDuplicateGeneration() async throws {
    let url = makeDatabaseURL()
    let store = NoteStore(databaseURL: url)
    try await store.ensureReady()
    let created = await store.addNote(content: "처음")
    let note = try XCTUnwrap(created)
    let updated = await store.updateNote(id: note.id, content: "두 번째")
    XCTAssertTrue(updated)
    let repository = try ShuffleNoteSyncRepository(databaseURL: url)
    let scope = localScope()
    try executeSQL("""
      CREATE TRIGGER fail_pending_delete BEFORE DELETE ON mac_pending_sync_edits
      BEGIN SELECT RAISE(ABORT, 'fixture pending delete failure'); END;
      """, in: url)

    do {
      try await store.flushPendingSyncEdits()
      XCTFail("Expected pending deletion failure")
    } catch { }
    let committedGeneration = try repository.storedDocument(scope: scope, id: note.id).localGeneration
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 1)
    try executeSQL("DROP TRIGGER fail_pending_delete", in: url)

    let restarted = NoteStore(databaseURL: url)
    try await restarted.ensureReady()
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).localGeneration, committedGeneration)
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits", in: url), 0)
    XCTAssertEqual(restarted.fetchNote(id: note.id)?.content, "두 번째")
  }

  func testCompareAndSwapFailurePreservesCurrentBodyAndRejectsStaleDraft() async throws {
    let store = NoteStore(databaseURL: makeDatabaseURL())
    try await store.ensureReady()
    let created = await store.addNote(content: "원본")
    let note = try XCTUnwrap(created)
    let quickUpdated = await store.updateNote(id: note.id, content: "QuickInput 변경", expectedContent: "원본")
    XCTAssertTrue(quickUpdated)

    let staleUpdated = await store.updateNote(id: note.id, content: "오래된 메인 draft", expectedContent: "원본")
    XCTAssertFalse(staleUpdated)
    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "QuickInput 변경")
    XCTAssertTrue(store.syncBridgeError?.contains("다른 편집창") == true)
  }

  func testOneSessionFailureDoesNotBlockAnotherSessionFromDraining() async throws {
    let url = makeDatabaseURL()
    let store = NoteStore(databaseURL: url)
    try await store.ensureReady()
    let createdAValue = await store.addNote(content: "A0")
    let createdA = try XCTUnwrap(createdAValue)
    let createdBValue = await store.addNote(content: "B0")
    let createdB = try XCTUnwrap(createdBValue)
    try await store.flushPendingSyncEdits()

    try executeSQL("""
      CREATE TRIGGER fail_note_update BEFORE UPDATE ON notes
      WHEN OLD.id='\(createdA.id)'
      BEGIN SELECT RAISE(ABORT, 'fixture pending failure'); END;
      """, in: url)

    let sessionA = store.session(for: createdA)
    let sessionB = store.session(for: createdB)
    store.updateDraft("A1", sessionID: sessionA)
    store.updateDraft("B1", sessionID: sessionB)
    store.autosaveController.tick()
    await store.autosaveController.waitForCurrentBatchForTesting()

    XCTAssertEqual(store.fetchNote(id: createdA.id)?.content, "A0")
    XCTAssertEqual(store.fetchNote(id: createdB.id)?.content, "B1")
    XCTAssertTrue(store.autosaveController.sessions[sessionA]?.isDirty == true)
    XCTAssertFalse(store.autosaveController.sessions[sessionB]?.isDirty ?? true)
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits WHERE note_id='\(createdB.id)'", in: url), 0)
    XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM mac_pending_sync_edits WHERE note_id='\(createdA.id)'", in: url), 0)

    let repository = try ShuffleNoteSyncRepository(databaseURL: url)
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: createdB.id).text, "B1")
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: createdA.id).text, "A0")
    try executeSQL("DROP TRIGGER fail_note_update", in: url)
    store.unregisterDraft(sessionA)
    store.unregisterDraft(sessionB)
  }

  func testCompareAndSwapAfterRemoteDeleteReportsConflictAndKeepsDraftAvailable() async throws {
    let store = NoteStore(databaseURL: makeDatabaseURL())
    try await store.ensureReady()
    let created = await store.addNote(content: "원본")
    let note = try XCTUnwrap(created)
    let deleted = await store.deleteNote(id: note.id)
    XCTAssertTrue(deleted)

    let staleUpdated = await store.updateNote(id: note.id, content: "보존할 초안", expectedContent: "원본")
    XCTAssertFalse(staleUpdated)
    XCTAssertTrue(store.syncBridgeError?.contains("다른 편집창") == true)
    let preserved = await store.preserveDraftAsNewNote(content: "보존할 초안")
    XCTAssertEqual(preserved?.content, "보존할 초안")
    XCTAssertNil(store.fetchNote(id: note.id))
  }

  func testDeleteTransactionFailureDoesNotLeaveTombstoneOrLoseNote() async throws {
    for failure in ["note-row", "delete-marker"] {
      let url = makeDatabaseURL()
      let store = NoteStore(databaseURL: url)
      try await store.ensureReady()
      let created = await store.addNote(content: "보존할 본문")
      let note = try XCTUnwrap(created)
      let trigger = failure == "note-row"
        ? "CREATE TRIGGER fail_note_delete BEFORE DELETE ON notes WHEN OLD.id='\(note.id)' BEGIN SELECT RAISE(ABORT, 'fixture note delete failure'); END;"
        : "CREATE TRIGGER fail_marker_insert BEFORE INSERT ON deleted_notes BEGIN SELECT RAISE(ABORT, 'fixture marker insert failure'); END;"
      try executeSQL(trigger, in: url)

      let deleted = await store.deleteNote(id: note.id)
      XCTAssertFalse(deleted, "\(failure) failure must report local delete failure")
      XCTAssertEqual(store.fetchNote(id: note.id)?.content, "보존할 본문")
      XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM deleted_notes WHERE id='\(note.id)'", in: url), 0)
      XCTAssertFalse(try ShuffleNoteSyncRepository(databaseURL: url)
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
