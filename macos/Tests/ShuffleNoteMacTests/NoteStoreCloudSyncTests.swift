import XCTest
import ShuffleNoteSyncCore
@testable import ShuffleNoteMac

@MainActor
final class NoteStoreCloudSyncTests: XCTestCase {
  func testDeletingNoteCreatesDeletedMarkerForCloudSync() async throws {
    let store = makeStore()
    let note = try unwrap(await store.addNote(content: "삭제할 노트"))

    await store.deleteNote(id: note.id)

    XCTAssertEqual(store.deletedNoteMarkers().map(\.id), [note.id])
    XCTAssertTrue(store.notes.isEmpty)
  }

  func testRemovingSyncedRemoteDeleteDoesNotCreateLocalDeletedMarker() async throws {
    let store = makeStore()
    let note = try unwrap(await store.addNote(content: "원격에서 지울 노트"))

    try await store.removeSyncedNotesForTesting(ids: [note.id])

    XCTAssertTrue(store.notes.isEmpty)
    XCTAssertTrue(store.deletedNoteMarkers().isEmpty)
  }

  func testReplacingSyncedNoteNormalizesKoreanAndKeepsQuickInputPosition() async throws {
    let store = makeStore()
    let note = try unwrap(await store.addNote(content: "기존 노트"))
    await store.updateQuickInputPosition(id: note.id, position: WindowPosition(x: 120, y: 240))

    let decomposedContent = "\u{1103}\u{1169}\u{11BC}\u{1100}\u{1175}화 노트"
    try await store.replaceSyncedNotesForTesting([
      CloudNoteSnapshot(
        id: note.id,
        content: decomposedContent,
        createdAt: note.createdAt,
        updatedAt: note.updatedAt + 100,
        likeScore: 2,
        characterCount: decomposedContent.count,
        wordCount: 2
      )
    ])

    let syncedNote = try XCTUnwrap(store.notes.first)
    XCTAssertEqual(syncedNote.content, decomposedContent.precomposedStringWithCanonicalMapping)
    XCTAssertEqual(syncedNote.content.unicodeScalars.first, "\u{B3D9}")
    XCTAssertEqual(syncedNote.quickInputX, 120)
    XCTAssertEqual(syncedNote.quickInputY, 240)
  }

  func testReplacingSyncedNoteUsesRemoteContentWhenLocalNoteIsBlank() async throws {
    let store = makeStore()
    let note = try unwrap(await store.addNote(content: "임시 노트"))
    try await Task.sleep(nanoseconds: 10_000_000)
    await store.updateNote(id: note.id, content: "")
    let blankNote = try XCTUnwrap(store.notes.first)
    XCTAssertGreaterThan(blankNote.updatedAt, note.createdAt)

    try await store.replaceSyncedNotesForTesting([
      CloudNoteSnapshot(
        id: note.id,
        content: "ollama launch codex",
        createdAt: note.createdAt,
        updatedAt: note.createdAt,
        likeScore: 0,
        characterCount: 19,
        wordCount: 3
      )
    ])

    let syncedNote = try XCTUnwrap(store.notes.first)
    XCTAssertEqual(syncedNote.content, "ollama launch codex")
  }

  func testPrepareForSyncRecoversNotesProjectionFromExistingSyncCoreDocument() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    let store = NoteStore(databaseURL: databaseURL)
    let scope = testScope(account: "ck-recovery")
    let repository = SyncRepositoryTestProxy(store: store)
    let note = try unwrap(await store.addNote(content: "stale notes projection"))
    try await store.prepareForSync(scope: scope)
    let local = try await repository.storedDocument(scope: localScope(), id: note.id)
    try await repository.recordSyncedBaseline(
      scope: localScope(),
      id: note.id,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(local.text)")
    )

    _ = try await repository.editDocument(
      scope: scope,
      id: note.id,
      text: "canonical core projection",
      context: "test-core"
    )
    let persistedAt = note.updatedAt + 10_000_000
    try await store.replaceSyncedNotesForTesting([
      CloudNoteSnapshot(
        id: note.id,
        content: "canonical core projection",
        createdAt: note.createdAt,
        updatedAt: persistedAt,
        likeScore: note.likeScore,
        characterCount: "canonical core projection".count,
        wordCount: 3
      )
    ])

    let restarted = NoteStore(databaseURL: databaseURL)
    try await restarted.ensureReady()
    repository.attach(to: restarted)
    XCTAssertEqual(restarted.notes.first?.content, "canonical core projection")
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
    try await restarted.prepareForSync(scope: scope)
    XCTAssertEqual(restarted.notes.first?.content, "canonical core projection")
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
  }

  func testCleanLocalProjectionIsMirroredWithoutRepeatingEditsOrChangingTimestamp() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    let scope = testScope(account: "ck-stale-clean-local")
    let store = NoteStore(databaseURL: databaseURL)
    let note = try unwrap(await store.addNote(content: "123456789"))
    try await store.prepareForSync(scope: scope)
    let repository = SyncRepositoryTestProxy(store: store)
    let oldLocal = try await repository.storedDocument(scope: localScope(), id: note.id)
    try await repository.recordSyncedBaseline(
      scope: localScope(),
      id: note.id,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(oldLocal.text)")
    )
    let persistedAt = note.updatedAt + 10_000_000
    _ = try await repository.editDocument(scope: scope, id: note.id, text: String(repeating: "R", count: 73), context: "remote-fixture")
    let accountDocument = try await repository.storedDocument(scope: scope, id: note.id)
    _ = try await repository.admitSeed(
      scope: localScope(),
      id: note.id,
      automergeBytes: accountDocument.automergeBytes,
      isTombstone: false,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(accountDocument.text)"),
      context: "startup-conflict-fixture"
    )
    try await store.replaceSyncedNotesForTesting([
      CloudNoteSnapshot(
        id: note.id,
        content: String(repeating: "R", count: 73),
        createdAt: note.createdAt,
        updatedAt: persistedAt,
        likeScore: note.likeScore,
        characterCount: 73,
        wordCount: 1
      )
    ])

    let restarted = NoteStore(databaseURL: databaseURL)
    try await restarted.ensureReady()
    repository.attach(to: restarted)
    XCTAssertEqual(restarted.notes.first?.content, String(repeating: "R", count: 73))
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
    checkTrue(try await repository.seedPendingItems(scope: localScope(), documentID: note.id).contains { $0.state == .conflict })

    try await restarted.prepareForSync(scope: scope)
    let mirrored = try await repository.storedDocument(scope: localScope(), id: note.id)
    XCTAssertEqual(mirrored.text, String(repeating: "R", count: 73))
    checkFalse(try await repository.seedPendingItems(scope: localScope(), documentID: note.id).contains { $0.state == .conflict })
    checkFalse(try await repository.recoveryItems(scope: localScope(), documentID: note.id).isEmpty)
    XCTAssertEqual(restarted.notes.first?.content, String(repeating: "R", count: 73))
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
    let generationAfterRepair = mirrored.localGeneration
    let journalAfterRepair = try await repository.localEditJournal(scope: localScope(), documentID: note.id).count

    let applySnapshot = try await restarted.captureLocalSyncDocumentsForTesting()
    let syncPreparation = try await restarted.prepareForSync(scope: scope)
    try await restarted.applySyncProjection(
      scope: scope,
      expectedAccountEpoch: syncPreparation.value.accountEpoch,
      localDocumentsAtSyncStart: applySnapshot
    )
    try await restarted.prepareForSync(scope: scope)
    let afterRepeatedPass = try await repository.storedDocument(scope: localScope(), id: note.id)
    XCTAssertEqual(afterRepeatedPass.text, String(repeating: "R", count: 73))
    XCTAssertEqual(afterRepeatedPass.localGeneration, generationAfterRepair)
    checkEqual(try await repository.localEditJournal(scope: localScope(), documentID: note.id).count, journalAfterRepair)
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
  }

  func testBaselineFailureAfterSharedHistoryMirrorCanRetryWithoutLosingText() async throws {
    let store = makeStore()
    let scope = testScope(account: "ck-baseline-failure")
    let note = try unwrap(await store.addNote(content: "old local"))
    try await store.prepareForSync(scope: scope)
    let repository = SyncRepositoryTestProxy(store: store)
    let local = try await repository.storedDocument(scope: localScope(), id: note.id)
    try await repository.recordSyncedBaseline(
      scope: localScope(),
      id: note.id,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(local.text)")
    )
    _ = try await repository.editDocument(scope: scope, id: note.id, text: "first remote", context: "remote-fixture")
    let snapshot = try await store.captureLocalSyncDocumentsForTesting()
    try await store.setBaselineRecorderForTesting { _, _, _ in throw BaselineFailure.injected }

    do {
      _ = try await store.mirrorAccountProjectionToLocalScopeForTesting(scope: scope, localDocumentsAtSyncStart: snapshot)
      XCTFail("Expected baseline recorder failure")
    } catch { }
    checkEqual(try await repository.storedDocument(scope: localScope(), id: note.id).text, "first remote")
    checkTrue(try await repository.localEditJournal(scope: localScope(), documentID: note.id).contains { $0.text == "old local" })

    _ = try await repository.editDocument(scope: scope, id: note.id, text: "second remote", context: "remote-fixture")
    try await store.setBaselineRecorderForTesting(nil)
    let retrySnapshot = try await store.captureLocalSyncDocumentsForTesting()
    let retryAllowed = try await store.mirrorAccountProjectionToLocalScopeForTesting(scope: scope, localDocumentsAtSyncStart: retrySnapshot)
    XCTAssertTrue(retryAllowed.contains(note.id))
    checkEqual(try await repository.storedDocument(scope: localScope(), id: note.id).text, "second remote")
    checkEqual(try await repository.storedDocument(scope: scope, id: note.id).text, "second remote")
    checkTrue(try await repository.localEditJournal(scope: localScope(), documentID: note.id).contains { $0.text == "first remote" })
  }

  func testStartupKeepsNotesWhenCleanLocalSeedIsStaleAndAccountIsUnknown() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    let store = NoteStore(databaseURL: databaseURL)
    let note = try unwrap(await store.addNote(content: "old local seed"))
    let repository = SyncRepositoryTestProxy(store: store)
    let local = try await repository.storedDocument(scope: localScope(), id: note.id)
    try await repository.recordSyncedBaseline(
      scope: localScope(),
      id: note.id,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(local.text)")
    )
    let persistedAt = note.updatedAt + 10_000_000
    try await store.replaceSyncedNotesForTesting([
      CloudNoteSnapshot(
        id: note.id,
        content: "persisted newer account projection",
        createdAt: note.createdAt,
        updatedAt: persistedAt,
        likeScore: note.likeScore,
        characterCount: 34,
        wordCount: 3
      )
    ])

    let restarted = NoteStore(databaseURL: databaseURL)
    try await restarted.ensureReady()
    repository.attach(to: restarted)

    XCTAssertEqual(restarted.notes.first?.content, "persisted newer account projection")
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
    checkEqual(try await repository.storedDocument(scope: localScope(), id: note.id).text, "old local seed")
  }
  func testPrepareForSyncRemovesNotesProjectionForExistingSyncCoreTombstone() async throws {
    let store = makeStore()
    let repository = SyncRepositoryTestProxy(store: store)
    let scope = testScope(account: "ck-tombstone")
    let note = try unwrap(await store.addNote(content: "will be tombstoned"))
    try await store.prepareForSync(scope: scope)

    _ = try await repository.deleteDocument(scope: scope, id: note.id)

    try await store.prepareForSync(scope: scope)

    XCTAssertTrue(store.notes.isEmpty)
  }

  func testOfflineEditBeforeCloudScopeIsKnownCommitsLocalScopeThenSeedsCloudScope() async throws {
    let store = makeStore()
    let repository = SyncRepositoryTestProxy(store: store)
    let scope = testScope(account: "ck-offline-seed")
    let note = try unwrap(await store.addNote(content: "offline before account"))
    await store.updateNote(id: note.id, content: "offline edit before account")

    checkEqual(try await repository.storedDocument(scope: localScope(), id: note.id).text, "offline before account")
    try await store.flushPendingSyncEdits()

    let localStored = try await repository.storedDocument(scope: localScope(), id: note.id)
    XCTAssertEqual(localStored.text, "offline edit before account")
    let localOutbox = try await repository.pendingOutbox(scope: localScope())
    XCTAssertTrue(localOutbox.isEmpty)

    try await store.prepareForSync(scope: scope)

    let cloudStored = try await repository.storedDocument(scope: scope, id: note.id)
    XCTAssertEqual(cloudStored.text, "offline edit before account")
    XCTAssertEqual(store.notes.first?.content, "offline edit before account")
  }

  func testOfflineRestartEditWithSharedHistoryReachesAccountScope() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    let scope = testScope(account: "ck-stale-offline")

    var store: NoteStore? = NoteStore(databaseURL: databaseURL)
    let repository = SyncRepositoryTestProxy(store: store!)
    let note = try unwrap(await store?.addNote(content: "notes projection before crash"))
    try await store?.prepareForSync(scope: scope)
    _ = try await repository.editDocument(
      scope: localScope(),
      id: note.id,
      text: "sync core canonical before crash",
      context: "test-core"
    )
    _ = try await repository.mergeDocument(
      scope: scope,
      id: note.id,
      automergeBytes: try await repository.storedDocument(scope: localScope(), id: note.id).automergeBytes,
      isTombstone: false,
      context: "test-core"
    )
    XCTAssertEqual(store?.notes.first?.content, "notes projection before crash")
    store = nil

    let restarted = NoteStore(databaseURL: databaseURL)
    try await restarted.ensureReady()
    repository.attach(to: restarted)
    XCTAssertEqual(restarted.notes.first?.content, "sync core canonical before crash")

    await restarted.updateNote(id: note.id, content: "offline edit after restart")
    checkEqual(try await repository.storedDocument(scope: localScope(), id: note.id).text, "sync core canonical before crash")
    try await restarted.flushPendingSyncEdits()
    let localAfterOfflineEdit = try await repository.storedDocument(scope: localScope(), id: note.id)
    XCTAssertEqual(localAfterOfflineEdit.text, "offline edit after restart")

    try await restarted.prepareForSync(scope: scope)

    let cloudAfterPrepare = try await repository.storedDocument(scope: scope, id: note.id)
    XCTAssertEqual(cloudAfterPrepare.text, "offline edit after restart")
    XCTAssertNil(restarted.syncBridgeError)
    let localAfterPrepare = try await repository.storedDocument(scope: localScope(), id: note.id)
    XCTAssertEqual(localAfterPrepare.text, "offline edit after restart")
    XCTAssertEqual(restarted.notes.first?.content, "offline edit after restart")
  }

  func testCloudSeedConflictDoesNotBlockLocalEditsDeletionOrOtherSyncPreparation() async throws {
    let store = makeStore()
    let repository = SyncRepositoryTestProxy(store: store)
    let scope = testScope(account: "ck-local-save-on-conflict")
    let note = try unwrap(await store.addNote(content: "local starting point"))
    _ = try await repository.createDocument(scope: scope, id: note.id, text: "existing cloud version", context: "remote-fixture")
    try await store.prepareForSync(scope: scope)

    await store.updateNote(id: note.id, content: "first local edit")
    XCTAssertEqual(store.notes.first?.content, "first local edit")
    checkEqual(try await repository.storedDocument(scope: scope, id: note.id).text, "existing cloud version")
    try await store.prepareForSync(scope: scope)
    let conflictCount = try await repository.seedPendingItems(scope: scope, documentID: note.id).filter { $0.state == .conflict }.count
    XCTAssertGreaterThan(conflictCount, 0)

    await store.updateNote(id: note.id, content: "later local edit")
    try await store.prepareForSync(scope: scope)

    XCTAssertEqual(store.notes.first?.content, "later local edit")
    checkEqual(try await repository.storedDocument(scope: scope, id: note.id).text, "existing cloud version")
    let conflicts = try await repository.seedPendingItems(scope: scope, documentID: note.id).filter { $0.state == .conflict }
    XCTAssertEqual(conflicts.count, conflictCount + 1)
    XCTAssertEqual(Set(conflicts.map(\.text)), ["local starting point", "first local edit", "later local edit"])

    await store.deleteNote(id: note.id)

    XCTAssertTrue(store.notes.isEmpty)
    XCTAssertEqual(store.deletedNoteMarkers().map(\.id), [note.id])
    checkEqual(try await repository.storedDocument(scope: scope, id: note.id).text, "existing cloud version")
  }

  func testPreviouslyConflictingSeedIsAdmittedOnceAccountTextMatchesIt() async throws {
    let store = makeStore()
    let repository = SyncRepositoryTestProxy(store: store)
    let scope = testScope(account: "ck-resolved-seed-conflict")
    let note = try unwrap(await store.addNote(content: "phone canonical text"))
    let local = try await repository.storedDocument(scope: localScope(), id: note.id)

    _ = try await repository.createDocument(scope: scope, id: note.id, text: "older cloud text", context: "remote-fixture")
    let rejected = try await repository.admitSeed(
      scope: scope,
      id: note.id,
      automergeBytes: local.automergeBytes,
      isTombstone: false,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(local.text)"),
      context: "mac"
    )
    XCTAssertEqual(rejected.outcome, .conflict)

    _ = try await repository.editDocument(scope: scope, id: note.id, text: local.text, context: "phone")
    try await store.prepareForSync(scope: scope)

    XCTAssertNil(store.syncBridgeError)
    checkEqual(try await repository.storedDocument(scope: scope, id: note.id).text, "phone canonical text")
    checkFalse(try await repository.seedPendingItems(scope: scope, documentID: note.id).contains { $0.state == .conflict })
  }

  func testOrdinaryEditsAndPreviouslyHeldEditsMergeWithoutSeedConflicts() async throws {
    let store = makeStore()
    let repository = SyncRepositoryTestProxy(store: store)
    let scope = testScope(account: "ck-edit-merge")
    let note = try unwrap(await store.addNote(content: "base"))
    try await store.prepareForSync(scope: scope)
    _ = try await repository.editDocument(scope: localScope(), id: note.id, text: "offline edit", context: "macos-app")
    let local = try await repository.storedDocument(scope: localScope(), id: note.id)
    let rejected = try await repository.admitSeed(
      scope: scope, id: note.id, automergeBytes: local.automergeBytes,
      isTombstone: false, sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(local.text)"), context: "macos-app"
    )
    XCTAssertEqual(rejected.outcome, .conflict)
    checkTrue(try await repository.pendingOutbox(scope: scope).isEmpty)

    try await store.prepareForSync(scope: scope)
    XCTAssertEqual(store.notes.first?.content, "offline edit")
    checkEqual(try await repository.storedDocument(scope: scope, id: note.id).text, "offline edit")
    checkFalse(try await repository.seedPendingItems(scope: scope).contains { $0.state == .conflict })
    checkFalse(try await repository.recoveryItems(scope: scope, documentID: note.id).isEmpty)
    checkEqual(try await repository.pendingOutbox(scope: scope).first?.text, "offline edit")

    await store.updateNote(id: note.id, content: "later edit")
    try await store.prepareForSync(scope: scope)
    checkEqual(try await repository.storedDocument(scope: scope, id: note.id).text, "later edit")
    XCTAssertNil(store.syncBridgeError)
    await store.deleteNote(id: note.id)
    try await store.prepareForSync(scope: scope)
    checkTrue(try await repository.storedDocument(scope: scope, id: note.id).isTombstone)
    checkFalse(try await repository.seedPendingItems(scope: scope).contains { $0.state == .conflict })
  }

  func testConcurrentSharedHistoryInsertionsSurviveReconciliation() async throws {
    let store = makeStore()
    let repository = SyncRepositoryTestProxy(store: store)
    let scope = testScope(account: "ck-concurrent")
    let note = try unwrap(await store.addNote(content: "base"))
    try await store.prepareForSync(scope: scope)
    let base = try await repository.storedDocument(scope: scope, id: note.id)
    var remote = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("phone"), savedBytes: base.automergeBytes)
    try remote.insert(" remote", at: 4)
    _ = try await repository.mergeDocument(scope: scope, id: note.id, automergeBytes: remote.save(), isTombstone: false, context: "phone")
    await store.updateNote(id: note.id, content: "base local")
    try await store.prepareForSync(scope: scope)
    let text = try await repository.storedDocument(scope: scope, id: note.id).text
    XCTAssertTrue(text.contains("local"))
    XCTAssertTrue(text.contains("remote"))
    XCTAssertEqual(store.notes.first?.content, text)
    let generation = try await repository.storedDocument(scope: scope, id: note.id).localGeneration
    try await store.prepareForSync(scope: scope)
    checkEqual(try await repository.storedDocument(scope: scope, id: note.id).localGeneration, generation)
    XCTAssertNil(store.syncBridgeError)
  }

  private func makeStore() -> NoteStore {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    return NoteStore(databaseURL: databaseURL)
  }

  private enum BaselineFailure: Error { case injected }

  private func localScope() -> ShuffleNoteSyncScope {
    ShuffleNoteSyncScope.local(
      container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
      zone: ShuffleNoteSyncCloudKitContract.zoneName
    )
  }

  private func testScope(account: String) -> ShuffleNoteSyncScope {
    ShuffleNoteSyncScope(
      container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
      environment: "development",
      accountScope: account,
      zone: ShuffleNoteSyncCloudKitContract.zoneName
    )
  }
}

private func unwrap<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
  try XCTUnwrap(value, file: file, line: line)
}

private func checkEqual<T: Equatable>(_ actual: T, _ expected: T, file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertEqual(actual, expected, file: file, line: line)
}

private func checkTrue(_ value: Bool, file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertTrue(value, file: file, line: line)
}

private func checkFalse(_ value: Bool, file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertFalse(value, file: file, line: line)
}
