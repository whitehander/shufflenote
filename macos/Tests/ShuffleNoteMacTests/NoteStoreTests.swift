import XCTest
import SQLite3
import ShuffleNoteSyncCore
@testable import ShuffleNoteMac

@MainActor
final class NoteStoreTests: XCTestCase {
  func testCreateBlankNoteReusesExistingBlankNote() async throws {
    let store = makeStore()
    try await store.ensureReady()

    let firstCreated = await store.createBlankNote()
    let first = try XCTUnwrap(firstCreated)
    let secondCreated = await store.createBlankNote()
    let second = try XCTUnwrap(secondCreated)

    XCTAssertEqual(second.id, first.id)
    XCTAssertEqual(store.notes.count, 1)
  }

  func testCreateBlankNoteCreatesOneAfterBlankNoteHasContent() async throws {
    let store = makeStore()
    try await store.ensureReady()
    let created = await store.createBlankNote()
    let filledNote = try XCTUnwrap(created)
    _ = await store.updateNote(id: filledNote.id, content: "내용 있는 노트")

    let blankCreated = await store.createBlankNote()
    let blankNote = try XCTUnwrap(blankCreated)

    XCTAssertNotEqual(blankNote.id, filledNote.id)
    XCTAssertEqual(store.notes.count, 2)
    XCTAssertEqual(blankNote.content, "")
  }

  func testCreateBlankNoteTreatsWhitespaceOnlyContentAsBlank() async throws {
    let store = makeStore()
    try await store.ensureReady()
    let created = await store.createBlankNote()
    let whitespaceNote = try XCTUnwrap(created)
    _ = await store.updateNote(id: whitespaceNote.id, content: "   \n  ")

    let blankCreated = await store.createBlankNote()
    let blankNote = try XCTUnwrap(blankCreated)

    XCTAssertEqual(blankNote.id, whitespaceNote.id)
    XCTAssertEqual(store.notes.count, 1)
  }

  func testAdjustLikeScorePreservesBodyAndPersistsNegativeScore() async throws {
    let databaseURL = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
      .appendingPathComponent("shufflenote-test.db")
    let store = NoteStore(databaseURL: databaseURL)
    try await store.ensureReady()
    let created = await store.createBlankNote()
    let note = try XCTUnwrap(created)
    _ = await store.updateNote(id: note.id, content: "본문 유지")

    await store.adjustLikeScore(id: note.id, delta: -1)

    let adjusted = try XCTUnwrap(store.notes.first { $0.id == note.id })
    XCTAssertEqual(adjusted.likeScore, -1)
    XCTAssertEqual(adjusted.content, "본문 유지")
    let reloaded = NoteStore(databaseURL: databaseURL)
    try await reloaded.ensureReady()
    XCTAssertEqual(reloaded.notes.first { $0.id == note.id }?.likeScore, -1)
    XCTAssertEqual(reloaded.notes.first { $0.id == note.id }?.content, "본문 유지")
  }

  func testUpdatingWithSameBodyPreservesAllStoredStateAndEmitsNoChangeNotification() async throws {
    let databaseURL = makeDatabaseURL()
    let store = NoteStore(databaseURL: databaseURL)
    try await store.ensureReady()
    let created = await store.createBlankNote()
    let note = try XCTUnwrap(created)
    _ = await store.updateNote(id: note.id, content: "본문 유지\n줄바꿈")
    await store.adjustLikeScore(id: note.id, delta: 3)
    setUpdatedAt(1234, databaseURL: databaseURL, id: note.id)
    await store.reload()

    let before = try XCTUnwrap(store.notes.first)
    let repository = try ShuffleNoteSyncRepository(databaseURL: databaseURL)
    let localScope = testLocalScope()
    let syncBefore = try repository.storedDocument(scope: localScope, id: note.id)
    let journalBefore = try repository.localEditJournal(scope: localScope, documentID: note.id)
    let outboxBefore = try repository.pendingOutbox(scope: localScope)
    let notifications = LockedCounter()
    let token = NotificationCenter.default.addObserver(
      forName: .noteStoreLocalNotesDidChange,
      object: store,
      queue: nil
    ) { _ in notifications.increment() }
    defer { NotificationCenter.default.removeObserver(token) }

    _ = await store.updateNote(id: note.id, content: before.content)

    let after = try XCTUnwrap(store.notes.first)
    let syncAfter = try repository.storedDocument(scope: localScope, id: note.id)
    XCTAssertEqual(after, before)
    XCTAssertEqual(syncAfter.localGeneration, syncBefore.localGeneration)
    XCTAssertEqual(syncAfter.text, syncBefore.text)
    XCTAssertEqual(try repository.localEditJournal(scope: localScope, documentID: note.id), journalBefore)
    XCTAssertEqual(try repository.pendingOutbox(scope: localScope).map(\.generation), outboxBefore.map(\.generation))
    XCTAssertEqual(notifications.value, 0)
  }

  func testBodyComparisonUsesExactUTF8WhileWhitespaceChangesPersist() async throws {
    let databaseURL = makeDatabaseURL()
    let store = NoteStore(databaseURL: databaseURL)
    try await store.ensureReady()
    let created = await store.addNote(content: "동기화 메모")
    let note = try XCTUnwrap(created)
    let decomposed = "\u{1103}\u{1169}\u{11BC}\u{1100}\u{1175}화 메모"
    setUpdatedAt(5678, databaseURL: databaseURL, id: note.id)
    await store.reload()

    _ = await store.updateNote(id: note.id, content: decomposed)

    XCTAssertNotEqual(store.notes.first?.updatedAt, 5678)
    XCTAssertEqual(Array(try XCTUnwrap(store.notes.first?.content).unicodeScalars), Array(decomposed.unicodeScalars))

    _ = await store.updateNote(id: note.id, content: "동기화 메모\n")
    XCTAssertEqual(store.notes.first?.content, "동기화 메모\n")
    XCTAssertNotEqual(store.notes.first?.updatedAt, 5678)
    _ = await store.updateNote(id: note.id, content: "")
    XCTAssertEqual(store.notes.first?.content, "")
    _ = await store.updateNote(id: note.id, content: "동기화 메모\n")
    XCTAssertEqual(store.notes.first?.content, "동기화 메모\n")
  }

  func testUpdatingMissingNoteDoesNotCreateSyncDocument() async throws {
    let databaseURL = makeDatabaseURL()
    let store = NoteStore(databaseURL: databaseURL)
    try await store.ensureReady()

    _ = await store.updateNote(id: "missing-note", content: "should not exist")

    XCTAssertTrue(store.notes.isEmpty)
    XCTAssertThrowsError(try ShuffleNoteSyncRepository(databaseURL: databaseURL)
      .storedDocument(scope: testLocalScope(), id: "missing-note"))
  }

  private func makeStore() -> NoteStore {
    NoteStore(databaseURL: makeDatabaseURL())
  }

  private func makeDatabaseURL() -> URL {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    return directory.appendingPathComponent("shufflenote-test.db")
  }

  private func setUpdatedAt(_ value: Int64, databaseURL: URL, id: String) {
    var database: OpaquePointer?
    XCTAssertEqual(sqlite3_open(databaseURL.path, &database), SQLITE_OK)
    defer { sqlite3_close(database) }
    var statement: OpaquePointer?
    XCTAssertEqual(sqlite3_prepare_v2(database, "UPDATE notes SET updatedAt=? WHERE id=?", -1, &statement, nil), SQLITE_OK)
    defer { sqlite3_finalize(statement) }
    sqlite3_bind_int64(statement, 1, value)
    sqlite3_bind_text(statement, 2, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
  }

  private func testLocalScope() -> ShuffleNoteSyncScope {
    ShuffleNoteSyncScope.local(
      container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
      zone: ShuffleNoteSyncCloudKitContract.zoneName
    )
  }
}

private final class LockedCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0

  var value: Int { lock.withLock { count } }
  func increment() { lock.withLock { count += 1 } }
}
