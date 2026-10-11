import XCTest
import ShuffleNoteSyncCore
@testable import ShuffleNoteMac

@MainActor
final class NoteStoreCloudSyncTests: XCTestCase {
  func testDeletingNoteCreatesDeletedMarkerForCloudSync() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "삭제할 노트"))

    store.deleteNote(id: note.id)

    XCTAssertEqual(store.deletedNoteMarkers().map(\.id), [note.id])
    XCTAssertTrue(store.notes.isEmpty)
  }

  func testRemovingSyncedRemoteDeleteDoesNotCreateLocalDeletedMarker() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "원격에서 지울 노트"))

    store.removeSyncedNotes(ids: [note.id])

    XCTAssertTrue(store.notes.isEmpty)
    XCTAssertTrue(store.deletedNoteMarkers().isEmpty)
  }

  func testReplacingSyncedNoteNormalizesKoreanAndKeepsQuickInputPosition() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "기존 노트"))
    store.updateQuickInputPosition(id: note.id, position: WindowPosition(x: 120, y: 240))

    let decomposedContent = "\u{1103}\u{1169}\u{11BC}\u{1100}\u{1175}화 노트"
    store.replaceSyncedNotes([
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

  func testReplacingSyncedNoteUsesRemoteContentWhenLocalNoteIsBlank() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "임시 노트"))
    Thread.sleep(forTimeInterval: 0.01)
    store.updateNote(id: note.id, content: "")
    let blankNote = try XCTUnwrap(store.notes.first)
    XCTAssertGreaterThan(blankNote.updatedAt, note.createdAt)

    store.replaceSyncedNotes([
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

  func testPrepareForSyncRecoversNotesProjectionFromExistingSyncCoreDocument() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    let store = NoteStore(databaseURL: databaseURL)
    let scope = testScope(account: "ck-recovery")
    let note = try XCTUnwrap(store.addNote(content: "stale notes projection"))
    try store.prepareForSync(scope: scope)
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    let local = try repository.storedDocument(scope: localScope(), id: note.id)
    try repository.recordSyncedBaseline(
      scope: localScope(),
      id: note.id,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(local.text)")
    )

    _ = try repository.editDocument(
      scope: scope,
      id: note.id,
      text: "canonical core projection",
      context: "test-core"
    )
    let persistedAt = note.updatedAt + 10_000_000
    store.replaceSyncedNotes([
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
    XCTAssertEqual(restarted.notes.first?.content, "canonical core projection")
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
    try restarted.prepareForSync(scope: scope)
    XCTAssertEqual(restarted.notes.first?.content, "canonical core projection")
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
  }

  func testCleanLocalProjectionIsMirroredWithoutRepeatingEditsOrChangingTimestamp() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    let scope = testScope(account: "ck-stale-clean-local")
    let store = NoteStore(databaseURL: databaseURL)
    let note = try XCTUnwrap(store.addNote(content: "123456789"))
    try store.prepareForSync(scope: scope)
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    let oldLocal = try repository.storedDocument(scope: localScope(), id: note.id)
    try repository.recordSyncedBaseline(
      scope: localScope(),
      id: note.id,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(oldLocal.text)")
    )
    let persistedAt = note.updatedAt + 10_000_000
    _ = try repository.editDocument(scope: scope, id: note.id, text: String(repeating: "R", count: 73), context: "remote-fixture")
    let accountDocument = try repository.storedDocument(scope: scope, id: note.id)
    _ = try repository.admitSeed(
      scope: localScope(),
      id: note.id,
      automergeBytes: accountDocument.automergeBytes,
      isTombstone: false,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(accountDocument.text)"),
      context: "startup-conflict-fixture"
    )
    store.replaceSyncedNotes([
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
    XCTAssertEqual(restarted.notes.first?.content, String(repeating: "R", count: 73))
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
    XCTAssertTrue(try repository.seedPendingItems(scope: localScope(), documentID: note.id).contains { $0.state == .conflict })

    try restarted.prepareForSync(scope: scope)
    let mirrored = try repository.storedDocument(scope: localScope(), id: note.id)
    XCTAssertEqual(mirrored.text, String(repeating: "R", count: 73))
    XCTAssertFalse(try repository.seedPendingItems(scope: localScope(), documentID: note.id).contains { $0.state == .conflict })
    XCTAssertFalse(try repository.recoveryItems(scope: localScope(), documentID: note.id).isEmpty)
    XCTAssertEqual(restarted.notes.first?.content, String(repeating: "R", count: 73))
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
    let generationAfterRepair = mirrored.localGeneration
    let journalAfterRepair = try repository.localEditJournal(scope: localScope(), documentID: note.id).count

    let applySnapshot = try restarted.captureLocalSyncDocuments()
    try restarted.applySyncProjection(scope: scope, localDocumentsAtSyncStart: applySnapshot)
    try restarted.prepareForSync(scope: scope)
    let afterRepeatedPass = try repository.storedDocument(scope: localScope(), id: note.id)
    XCTAssertEqual(afterRepeatedPass.text, String(repeating: "R", count: 73))
    XCTAssertEqual(afterRepeatedPass.localGeneration, generationAfterRepair)
    XCTAssertEqual(try repository.localEditJournal(scope: localScope(), documentID: note.id).count, journalAfterRepair)
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
  }

  func testBaselineFailureAfterSharedHistoryMirrorCanRetryWithoutLosingText() throws {
    let store = makeStore()
    let scope = testScope(account: "ck-baseline-failure")
    let note = try XCTUnwrap(store.addNote(content: "old local"))
    try store.prepareForSync(scope: scope)
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    let local = try repository.storedDocument(scope: localScope(), id: note.id)
    try repository.recordSyncedBaseline(
      scope: localScope(),
      id: note.id,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(local.text)")
    )
    _ = try repository.editDocument(scope: scope, id: note.id, text: "first remote", context: "remote-fixture")
    let snapshot = try store.captureLocalSyncDocuments()
    store.baselineRecorderForTesting = { _, _, _ in throw BaselineFailure.injected }

    XCTAssertThrowsError(try store.mirrorAccountProjectionToLocalScope(scope: scope, localDocumentsAtSyncStart: snapshot))
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: note.id).text, "first remote")
    XCTAssertTrue(try repository.localEditJournal(scope: localScope(), documentID: note.id).contains { $0.text == "old local" })

    _ = try repository.editDocument(scope: scope, id: note.id, text: "second remote", context: "remote-fixture")
    store.baselineRecorderForTesting = nil
    let retrySnapshot = try store.captureLocalSyncDocuments()
    let retryAllowed = try store.mirrorAccountProjectionToLocalScope(scope: scope, localDocumentsAtSyncStart: retrySnapshot)
    XCTAssertTrue(retryAllowed.contains(note.id))
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: note.id).text, "second remote")
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).text, "second remote")
    XCTAssertTrue(try repository.localEditJournal(scope: localScope(), documentID: note.id).contains { $0.text == "first remote" })
  }

  func testStartupKeepsNotesWhenCleanLocalSeedIsStaleAndAccountIsUnknown() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    let store = NoteStore(databaseURL: databaseURL)
    let note = try XCTUnwrap(store.addNote(content: "old local seed"))
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    let local = try repository.storedDocument(scope: localScope(), id: note.id)
    try repository.recordSyncedBaseline(
      scope: localScope(),
      id: note.id,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(local.text)")
    )
    let persistedAt = note.updatedAt + 10_000_000
    store.replaceSyncedNotes([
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

    XCTAssertEqual(restarted.notes.first?.content, "persisted newer account projection")
    XCTAssertEqual(restarted.notes.first?.updatedAt, persistedAt)
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: note.id).text, "old local seed")
  }
  func testPrepareForSyncRemovesNotesProjectionForExistingSyncCoreTombstone() throws {
    let store = makeStore()
    let scope = testScope(account: "ck-tombstone")
    let note = try XCTUnwrap(store.addNote(content: "will be tombstoned"))
    try store.prepareForSync(scope: scope)

    _ = try store.syncRepositoryForCoordinator?.deleteDocument(scope: scope, id: note.id)

    try store.prepareForSync(scope: scope)

    XCTAssertTrue(store.notes.isEmpty)
  }

  func testOfflineEditBeforeCloudScopeIsKnownCommitsLocalScopeThenSeedsCloudScope() throws {
    let store = makeStore()
    let scope = testScope(account: "ck-offline-seed")
    let note = try XCTUnwrap(store.addNote(content: "offline before account"))
    store.updateNote(id: note.id, content: "offline edit before account")

    XCTAssertEqual(try store.syncRepositoryForCoordinator?.storedDocument(scope: localScope(), id: note.id).text, "offline before account")
    try store.flushPendingSyncEdits()

    let localStored = try XCTUnwrap(store.syncRepositoryForCoordinator?.storedDocument(scope: localScope(), id: note.id))
    XCTAssertEqual(localStored.text, "offline edit before account")
    XCTAssertTrue(try XCTUnwrap(store.syncRepositoryForCoordinator?.pendingOutbox(scope: localScope()).isEmpty))

    try store.prepareForSync(scope: scope)

    let cloudStored = try XCTUnwrap(store.syncRepositoryForCoordinator?.storedDocument(scope: scope, id: note.id))
    XCTAssertEqual(cloudStored.text, "offline edit before account")
    XCTAssertEqual(store.notes.first?.content, "offline edit before account")
  }

  func testOfflineRestartEditWithSharedHistoryReachesAccountScope() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    let scope = testScope(account: "ck-stale-offline")

    var store: NoteStore? = NoteStore(databaseURL: databaseURL)
    let note = try XCTUnwrap(store?.addNote(content: "notes projection before crash"))
    try store?.prepareForSync(scope: scope)
    _ = try store?.syncRepositoryForCoordinator?.editDocument(
      scope: localScope(),
      id: note.id,
      text: "sync core canonical before crash",
      context: "test-core"
    )
    _ = try store?.syncRepositoryForCoordinator?.mergeDocument(
      scope: scope,
      id: note.id,
      automergeBytes: try XCTUnwrap(store?.syncRepositoryForCoordinator?.storedDocument(scope: localScope(), id: note.id).automergeBytes),
      isTombstone: false,
      context: "test-core"
    )
    XCTAssertEqual(store?.notes.first?.content, "notes projection before crash")
    store = nil

    let restarted = NoteStore(databaseURL: databaseURL)
    XCTAssertEqual(restarted.notes.first?.content, "sync core canonical before crash")

    restarted.updateNote(id: note.id, content: "offline edit after restart")
    XCTAssertEqual(try restarted.syncRepositoryForCoordinator?.storedDocument(scope: localScope(), id: note.id).text, "sync core canonical before crash")
    try restarted.flushPendingSyncEdits()
    let localAfterOfflineEdit = try XCTUnwrap(restarted.syncRepositoryForCoordinator?.storedDocument(scope: localScope(), id: note.id))
    XCTAssertEqual(localAfterOfflineEdit.text, "offline edit after restart")

    XCTAssertNoThrow(try restarted.prepareForSync(scope: scope))

    let cloudAfterPrepare = try XCTUnwrap(restarted.syncRepositoryForCoordinator?.storedDocument(scope: scope, id: note.id))
    XCTAssertEqual(cloudAfterPrepare.text, "offline edit after restart")
    XCTAssertNil(restarted.syncBridgeError)
    let localAfterPrepare = try XCTUnwrap(restarted.syncRepositoryForCoordinator?.storedDocument(scope: localScope(), id: note.id))
    XCTAssertEqual(localAfterPrepare.text, "offline edit after restart")
    XCTAssertEqual(restarted.notes.first?.content, "offline edit after restart")
  }

  func testCloudSeedConflictDoesNotBlockLocalEditsDeletionOrOtherSyncPreparation() throws {
    let store = makeStore()
    let scope = testScope(account: "ck-local-save-on-conflict")
    let note = try XCTUnwrap(store.addNote(content: "local starting point"))
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    _ = try repository.createDocument(scope: scope, id: note.id, text: "existing cloud version", context: "remote-fixture")
    try store.prepareForSync(scope: scope)

    store.updateNote(id: note.id, content: "first local edit")
    XCTAssertEqual(store.notes.first?.content, "first local edit")
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).text, "existing cloud version")
    try store.prepareForSync(scope: scope)
    let conflictCount = try repository.seedPendingItems(scope: scope, documentID: note.id).filter { $0.state == .conflict }.count
    XCTAssertGreaterThan(conflictCount, 0)

    store.updateNote(id: note.id, content: "later local edit")
    try store.prepareForSync(scope: scope)

    XCTAssertEqual(store.notes.first?.content, "later local edit")
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).text, "existing cloud version")
    let conflicts = try repository.seedPendingItems(scope: scope, documentID: note.id).filter { $0.state == .conflict }
    XCTAssertEqual(conflicts.count, conflictCount + 1)
    XCTAssertEqual(Set(conflicts.map(\.text)), ["local starting point", "first local edit", "later local edit"])

    store.deleteNote(id: note.id)

    XCTAssertTrue(store.notes.isEmpty)
    XCTAssertEqual(store.deletedNoteMarkers().map(\.id), [note.id])
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).text, "existing cloud version")
  }

  func testPreviouslyConflictingSeedIsAdmittedOnceAccountTextMatchesIt() throws {
    let store = makeStore()
    let scope = testScope(account: "ck-resolved-seed-conflict")
    let note = try XCTUnwrap(store.addNote(content: "phone canonical text"))
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    let local = try repository.storedDocument(scope: localScope(), id: note.id)

    _ = try repository.createDocument(scope: scope, id: note.id, text: "older cloud text", context: "remote-fixture")
    let rejected = try repository.admitSeed(
      scope: scope,
      id: note.id,
      automergeBytes: local.automergeBytes,
      isTombstone: false,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(local.text)"),
      context: "mac"
    )
    XCTAssertEqual(rejected.outcome, .conflict)

    _ = try repository.editDocument(scope: scope, id: note.id, text: local.text, context: "phone")
    try store.prepareForSync(scope: scope)

    XCTAssertNil(store.syncBridgeError)
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).text, "phone canonical text")
    XCTAssertFalse(try repository.seedPendingItems(scope: scope, documentID: note.id).contains { $0.state == .conflict })
  }

  func testOrdinaryEditsAndPreviouslyHeldEditsMergeWithoutSeedConflicts() throws {
    let store = makeStore()
    let scope = testScope(account: "ck-edit-merge")
    let note = try XCTUnwrap(store.addNote(content: "base"))
    try store.prepareForSync(scope: scope)
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    _ = try repository.editDocument(scope: localScope(), id: note.id, text: "offline edit", context: "macos-app")
    let local = try repository.storedDocument(scope: localScope(), id: note.id)
    let rejected = try repository.admitSeed(
      scope: scope, id: note.id, automergeBytes: local.automergeBytes,
      isTombstone: false, sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(local.text)"), context: "macos-app"
    )
    XCTAssertEqual(rejected.outcome, .conflict)
    XCTAssertTrue(try repository.pendingOutbox(scope: scope).isEmpty)

    try store.prepareForSync(scope: scope)
    XCTAssertEqual(store.notes.first?.content, "offline edit")
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).text, "offline edit")
    XCTAssertFalse(try repository.seedPendingItems(scope: scope).contains { $0.state == .conflict })
    XCTAssertFalse(try repository.recoveryItems(scope: scope, documentID: note.id).isEmpty)
    XCTAssertEqual(try repository.pendingOutbox(scope: scope).first?.text, "offline edit")

    store.updateNote(id: note.id, content: "later edit")
    try store.prepareForSync(scope: scope)
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).text, "later edit")
    XCTAssertNil(store.syncBridgeError)
    store.deleteNote(id: note.id)
    try store.prepareForSync(scope: scope)
    XCTAssertTrue(try repository.storedDocument(scope: scope, id: note.id).isTombstone)
    XCTAssertFalse(try repository.seedPendingItems(scope: scope).contains { $0.state == .conflict })
  }

  func testConcurrentSharedHistoryInsertionsSurviveReconciliation() throws {
    let store = makeStore()
    let scope = testScope(account: "ck-concurrent")
    let note = try XCTUnwrap(store.addNote(content: "base"))
    try store.prepareForSync(scope: scope)
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    let base = try repository.storedDocument(scope: scope, id: note.id)
    var remote = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("phone"), savedBytes: base.automergeBytes)
    try remote.insert(" remote", at: 4)
    _ = try repository.mergeDocument(scope: scope, id: note.id, automergeBytes: remote.save(), isTombstone: false, context: "phone")
    store.updateNote(id: note.id, content: "base local")
    try store.prepareForSync(scope: scope)
    let text = try repository.storedDocument(scope: scope, id: note.id).text
    XCTAssertTrue(text.contains("local"))
    XCTAssertTrue(text.contains("remote"))
    XCTAssertEqual(store.notes.first?.content, text)
    let generation = try repository.storedDocument(scope: scope, id: note.id).localGeneration
    try store.prepareForSync(scope: scope)
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).localGeneration, generation)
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
