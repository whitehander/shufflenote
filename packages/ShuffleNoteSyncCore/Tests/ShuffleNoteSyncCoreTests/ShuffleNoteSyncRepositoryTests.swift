import Foundation
import XCTest
@testable import ShuffleNoteSyncCore

final class ShuffleNoteSyncRepositoryTests: XCTestCase {
  private let cloud = ShuffleNoteSyncScope(
    container: "iCloud.example.app", environment: "Development", accountScope: "account-A", zone: "ShuffleNoteSyncV2"
  )

  func testStableActorAndEmptyDocumentSurviveRepositoryReopen() throws {
    let fixture = try DatabaseFixture()
    var repository: ShuffleNoteSyncRepository? = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let actor = try repository!.stableActorID(context: "device-1")
    XCTAssertEqual(try repository!.stableActorID(context: "device-1"), actor)
    XCTAssertNotEqual(try repository!.stableActorID(context: "device-2"), actor)

    let created = try repository!.createDocument(scope: cloud, id: "empty", text: "", context: "device-1")
    XCTAssertEqual(created.text, "")
    XCTAssertFalse(created.isTombstone)
    XCTAssertEqual(created.localGeneration, 1)
    repository = nil

    let reopened = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    XCTAssertEqual(try reopened.stableActorID(context: "device-1"), actor)
    XCTAssertEqual(try reopened.storedDocument(scope: cloud, id: "empty").text, "")
  }

  func testDuplicateCreatePreservesExistingDocumentHistoryAndOutbox() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let original = try repository.createDocument(scope: cloud, id: "stable-id", text: "original", context: "phone")
    let originalAttempt = try XCTUnwrap(repository.pendingOutbox(scope: cloud).first)

    XCTAssertThrowsError(try repository.createDocument(scope: cloud, id: "stable-id", text: "replacement seed", context: "phone")) { error in
      XCTAssertEqual(error as? ShuffleNoteSyncRepositoryError, .documentAlreadyExists)
    }

    let current = try repository.storedDocument(scope: cloud, id: "stable-id")
    let pending = try XCTUnwrap(repository.pendingOutbox(scope: cloud).first)
    XCTAssertEqual(current.automergeBytes, original.automergeBytes)
    XCTAssertEqual(current.text, "original")
    XCTAssertEqual(current.localGeneration, 1)
    XCTAssertEqual(pending.generation, originalAttempt.generation)
    XCTAssertEqual(pending.automergeBytes, originalAttempt.automergeBytes)
    XCTAssertEqual(pending.text, originalAttempt.text)
  }

  func testOutboxAcknowledgesOnlyCapturedGenerationAndSurvivesRestart() throws {
    let fixture = try DatabaseFixture()
    var repository: ShuffleNoteSyncRepository? = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository!.createDocument(scope: cloud, id: "note", text: "one", context: "phone")
    let attempt1 = try XCTUnwrap(repository!.pendingOutbox(scope: cloud).first)
    XCTAssertEqual(attempt1.generation, 1)

    _ = try repository!.editDocument(scope: cloud, id: "note", text: "two", context: "phone")
    XCTAssertEqual(try repository!.pendingOutbox(scope: cloud).map(\.generation), [2])
    try repository!.acknowledge(attempt1, serverSystemFields: Data([0x01, 0x02]))
    XCTAssertEqual(try repository!.storedDocument(scope: cloud, id: "note").sentGeneration, 1)
    repository = nil

    let reopened = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let remaining = try reopened.pendingOutbox(scope: cloud)
    XCTAssertEqual(remaining.map(\.generation), [2])
    XCTAssertEqual(remaining[0].text, "two")
    XCTAssertEqual(remaining[0].serverSystemFields, Data([0x01, 0x02]))
    try reopened.acknowledge(remaining[0], serverSystemFields: Data([0x03]))
    XCTAssertTrue(try reopened.pendingOutbox(scope: cloud).isEmpty)
    XCTAssertEqual(try reopened.storedDocument(scope: cloud, id: "note").sentGeneration, 2)
  }

  func testScopeIsolationAndLocalOnlyOutboxCannotLeakIntoCloud() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let local = ShuffleNoteSyncScope.local()
    let otherAccount = ShuffleNoteSyncScope(container: cloud.container, environment: cloud.environment, accountScope: "account-B", zone: cloud.zone)
    _ = try repository.createDocument(scope: local, id: "same-id", text: "private local", context: "phone")
    _ = try repository.createDocument(scope: cloud, id: "same-id", text: "account A", context: "phone")
    _ = try repository.createDocument(scope: otherAccount, id: "same-id", text: "account B", context: "phone")

    XCTAssertTrue(try repository.pendingOutbox(scope: local).isEmpty)
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).map(\.text), ["account A"])
    XCTAssertEqual(try repository.storedDocument(scope: otherAccount, id: "same-id").text, "account B")
    XCTAssertEqual(try repository.storedDocument(scope: local, id: "same-id").text, "private local")
  }

  func testDeletePreservesUnsentEditInRecoveryAndPreventsRecreation() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: cloud, id: "note", text: "unsent draft", context: "phone")
    let deleted = try repository.deleteDocument(scope: cloud, id: "note")
    XCTAssertTrue(deleted.isTombstone)
    XCTAssertEqual(deleted.localGeneration, 2)
    XCTAssertEqual(try repository.recoveryCount(scope: cloud, documentID: "note"), 1)
    XCTAssertEqual(try repository.recoveryItems(scope: cloud, documentID: "note").first?.text, "unsent draft")
    let attempts = try repository.pendingOutbox(scope: cloud)
    XCTAssertEqual(attempts.map(\.generation), [2])
    XCTAssertTrue(attempts[0].isTombstone)
    XCTAssertThrowsError(try repository.editDocument(scope: cloud, id: "note", text: "resurrect", context: "phone"))
  }

  func testInboxPageTokenAndRecordsCommitTogetherThenReplayIdempotentlyAfterRestart() throws {
    let fixture = try DatabaseFixture()
    var repository: ShuffleNoteSyncRepository? = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    try repository!.setAccountEpoch(7, scope: cloud)

    let seed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("remote-seed"), text: "base")
    let base = seed.save()
    var remote = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("remote-actor"), savedBytes: base)
    try remote.insert(" remote", at: 4)
    try repository!.persistInboxPage(
      scope: cloud, pageID: "page-1", accountEpoch: 7,
      records: [.init(documentID: "remote-note", automergeBytes: remote.save(), isTombstone: false, serverSystemFields: Data([9]))],
      nextToken: Data([0xAA, 0xBB])
    )
    XCTAssertEqual(try repository!.zoneState(scope: cloud).token, Data([0xAA, 0xBB]))
    repository = nil // Simulates death after the durable page/token boundary.

    let reopened = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    try reopened.applyPendingInbox(scope: cloud, context: "phone")
    XCTAssertEqual(try reopened.storedDocument(scope: cloud, id: "remote-note").text, "base remote")
    XCTAssertTrue(try reopened.pendingOutbox(scope: cloud).isEmpty)
    try reopened.applyPendingInbox(scope: cloud, context: "phone")
    XCTAssertEqual(try reopened.storedDocument(scope: cloud, id: "remote-note").localGeneration, 1)
    XCTAssertEqual(try reopened.zoneState(scope: cloud).token, Data([0xAA, 0xBB]))
  }

  func testApplyingExactRemoteBytesAcknowledgesMatchingLocalOutboxGeneration() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    try repository.setAccountEpoch(1, scope: cloud)
    let local = try repository.createDocument(scope: cloud, id: "same", text: "shared", context: "phone")
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).map(\.generation), [1])

    try repository.persistInboxPage(scope: cloud, pageID: "exact", accountEpoch: 1,
                                    records: [.init(documentID: "same", automergeBytes: local.automergeBytes,
                                                    isTombstone: false, serverSystemFields: Data([7]))],
                                    nextToken: Data([1]))
    try repository.applyPendingInbox(scope: cloud, context: "phone")

    XCTAssertEqual(try repository.storedDocument(scope: cloud, id: "same").sentGeneration, 1)
    XCTAssertTrue(try repository.pendingOutbox(scope: cloud).isEmpty)
  }

  func testReplayedInboxPageMustMatchAndCannotRewindANewerToken() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    try repository.setAccountEpoch(5, scope: cloud)
    let first = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("remote-1"), text: "first")
    let second = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("remote-2"), text: "second")
    let pageOne = [ShuffleNoteSyncInboxRecord(documentID: "one", automergeBytes: first.save(), isTombstone: false)]
    try repository.persistInboxPage(scope: cloud, pageID: "page-1", accountEpoch: 5, records: pageOne, nextToken: Data([1]))
    try repository.persistInboxPage(scope: cloud, pageID: "page-2", accountEpoch: 5,
                                    records: [.init(documentID: "two", automergeBytes: second.save(), isTombstone: false)],
                                    nextToken: Data([2]))

    // Exact replay is accepted as a no-op even after the zone token has moved on.
    try repository.persistInboxPage(scope: cloud, pageID: "page-1", accountEpoch: 5, records: pageOne, nextToken: Data([1]))
    XCTAssertEqual(try repository.zoneState(scope: cloud).token, Data([2]))

    XCTAssertThrowsError(try repository.persistInboxPage(scope: cloud, pageID: "page-1", accountEpoch: 5, records: pageOne, nextToken: Data([9])))
    let changedRecords = [ShuffleNoteSyncInboxRecord(documentID: "one", automergeBytes: second.save(), isTombstone: false)]
    XCTAssertThrowsError(try repository.persistInboxPage(scope: cloud, pageID: "page-1", accountEpoch: 5, records: changedRecords, nextToken: Data([1])))
    XCTAssertEqual(try repository.zoneState(scope: cloud).token, Data([2]))
  }

  func testConcurrentEditsSerializeGenerationsAndLeaveOneConsistentPendingSnapshot() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: cloud, id: "race", text: "start", context: "phone")
    let scope = cloud
    let failures = LockedErrors()

    DispatchQueue.concurrentPerform(iterations: 12) { index in
      do {
        _ = try repository.editDocument(scope: scope, id: "race", text: "edit-\(index)", context: "phone")
      } catch {
        failures.append(String(describing: error))
      }
    }

    XCTAssertTrue(failures.values.isEmpty, failures.values.joined(separator: ", "))
    let stored = try repository.storedDocument(scope: cloud, id: "race")
    XCTAssertEqual(stored.localGeneration, 13)
    let pending = try XCTUnwrap(repository.pendingOutbox(scope: cloud).first)
    XCTAssertEqual(pending.generation, stored.localGeneration)
    XCTAssertEqual(pending.automergeBytes, stored.automergeBytes)
    XCTAssertEqual(pending.text, stored.text)
  }

  func testInboxRejectsStaleEpochAndMalformedPageWithoutMovingToken() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    try repository.setAccountEpoch(4, scope: cloud)
    XCTAssertThrowsError(try repository.persistInboxPage(scope: cloud, pageID: "stale", accountEpoch: 3, records: [], nextToken: Data([3])))
    XCTAssertThrowsError(try repository.persistInboxPage(
      scope: cloud, pageID: "malformed", accountEpoch: 4,
      records: [.init(documentID: "broken", automergeBytes: Data("bad".utf8), isTombstone: false)], nextToken: Data([4])
    ))
    XCTAssertNil(try repository.zoneState(scope: cloud).token)
  }

  func testAccountEpochTokenStateIsIsolatedAndSameEpochDoesNotClearToken() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let other = ShuffleNoteSyncScope(container: cloud.container, environment: "Production", accountScope: "account-A", zone: cloud.zone)
    try repository.setAccountEpoch(2, scope: cloud)
    try repository.setAccountEpoch(8, scope: other)
    try repository.persistInboxPage(scope: cloud, pageID: "dev-page", accountEpoch: 2, records: [], nextToken: Data([0x44]))
    try repository.setAccountEpoch(2, scope: cloud)
    XCTAssertEqual(try repository.zoneState(scope: cloud).token, Data([0x44]))
    XCTAssertNil(try repository.zoneState(scope: other).token)
    try repository.setAccountEpoch(3, scope: cloud)
    XCTAssertNil(try repository.zoneState(scope: cloud).token)
    XCTAssertEqual(try repository.zoneState(scope: other).accountEpoch, 8)
    XCTAssertThrowsError(try repository.setAccountEpoch(1, scope: cloud))
  }

  func testInboxPageFromPriorAccountEpochCannotApplyAfterSwitch() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let doc = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("remote"), text: "stale")
    try repository.setAccountEpoch(10, scope: cloud)
    try repository.persistInboxPage(scope: cloud, pageID: "old-account-page", accountEpoch: 10,
                                    records: [.init(documentID: "old", automergeBytes: doc.save(), isTombstone: false)],
                                    nextToken: Data([10]))
    try repository.setAccountEpoch(11, scope: cloud)
    XCTAssertThrowsError(try repository.applyPendingInbox(scope: cloud, context: "phone"))
    XCTAssertThrowsError(try repository.storedDocument(scope: cloud, id: "old"))
    XCTAssertNil(try repository.zoneState(scope: cloud).token)
  }

  func testInjectedTransactionFailureRollsBackLocalWriteAndInboxToken() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    repository.injectFailureBeforeNextCommit()
    XCTAssertThrowsError(try repository.createDocument(scope: cloud, id: "rolled-back", text: "value", context: "phone"))
    XCTAssertThrowsError(try repository.storedDocument(scope: cloud, id: "rolled-back"))
    XCTAssertTrue(try repository.pendingOutbox(scope: cloud).isEmpty)

    try repository.setAccountEpoch(1, scope: cloud)
    repository.injectFailureBeforeNextCommit()
    XCTAssertThrowsError(try repository.persistInboxPage(scope: cloud, pageID: "failed", accountEpoch: 1, records: [], nextToken: Data([1])))
    XCTAssertNil(try repository.zoneState(scope: cloud).token)
  }

  private struct DatabaseFixture {
    let directory: URL
    let url: URL
    init() throws {
      directory = FileManager.default.temporaryDirectory.appendingPathComponent("ShuffleNoteSync-\(UUID().uuidString)", isDirectory: true)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      url = directory.appendingPathComponent("store.sqlite")
    }
    func cleanup() { try? FileManager.default.removeItem(at: directory) }
  }

  private final class LockedErrors: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    func append(_ value: String) { lock.lock(); storage.append(value); lock.unlock() }
    var values: [String] { lock.lock(); defer { lock.unlock() }; return storage }
  }
}
