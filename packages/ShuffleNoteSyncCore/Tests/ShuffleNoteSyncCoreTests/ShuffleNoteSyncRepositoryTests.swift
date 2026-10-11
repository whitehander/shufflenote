import Foundation
import CSQLite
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

  func testMinimalEditNoOpPreservesGenerationOutboxAndJournal() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let initialText = "café 👨‍👩‍👧‍👦\r\n"
    let created = try repository.createDocument(scope: cloud, id: "minimal-noop", text: initialText, context: "phone")
    let originalOutbox = try XCTUnwrap(repository.pendingOutbox(scope: cloud).first)
    let originalJournal = try repository.localEditJournal(scope: cloud, documentID: "minimal-noop")

    let unchanged = try repository.editDocument(
      scope: cloud,
      id: "minimal-noop",
      text: initialText,
      context: "mac",
      minimizingTextChanges: true
    )

    XCTAssertEqual(unchanged.localGeneration, created.localGeneration)
    XCTAssertEqual(unchanged.automergeBytes, created.automergeBytes)
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).map(\.generation), [originalOutbox.generation])
    let unchangedOutbox = try XCTUnwrap(repository.pendingOutbox(scope: cloud).first)
    XCTAssertEqual(unchangedOutbox.automergeBytes, originalOutbox.automergeBytes)
    XCTAssertEqual(try repository.localEditJournal(scope: cloud, documentID: "minimal-noop"), originalJournal)
  }

  func testMinimalEditPreservesScalarDistinctCanonicalTextAndSingleMiddleChange() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let seed = "before café 👨‍👩‍👧‍👦 middle\r\n\n after"
    _ = try repository.createDocument(scope: cloud, id: "minimal-middle", text: seed, context: "phone")

    let replacement = "before cafe\u{301} 👨‍👩‍👧‍👦 changed\r\n\n after"
    let edited = try repository.editDocument(
      scope: cloud,
      id: "minimal-middle",
      text: replacement,
      context: "mac",
      minimizingTextChanges: true
    )

    XCTAssertEqual(Array(edited.text.unicodeScalars), Array(replacement.unicodeScalars))
    XCTAssertEqual(edited.localGeneration, 2)
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).map(\.generation), [2])
    XCTAssertEqual(try repository.localEditJournal(scope: cloud, documentID: "minimal-middle").map(\.generation), [1, 2])
  }

  func testMinimalNoOpDoesNotHideMalformedStoredAutomergeBytes() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: cloud, id: "malformed-noop", text: "same text", context: "phone")

    var database: OpaquePointer?
    XCTAssertEqual(sqlite3_open(fixture.url.path, &database), SQLITE_OK)
    defer { sqlite3_close(database) }
    XCTAssertEqual(
      sqlite3_exec(database, "UPDATE sn_sync_documents SET automerge=x'00010203' WHERE document_id='malformed-noop'", nil, nil, nil),
      SQLITE_OK
    )

    XCTAssertThrowsError(try repository.editDocument(
      scope: cloud,
      id: "malformed-noop",
      text: "same text",
      context: "mac",
      minimizingTextChanges: true
    ))
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).map(\.generation), [1])
    XCTAssertEqual(try repository.localEditJournal(scope: cloud, documentID: "malformed-noop").map(\.generation), [1])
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

  func testMergeDocumentSeedsCloudScopeFromLocalBytesAndCreatesCloudOutbox() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let local = ShuffleNoteSyncScope.local()
    let localDocument = try repository.createDocument(scope: local, id: "seed", text: "local canonical", context: "mac")

    let cloudDocument = try repository.mergeDocument(
      scope: cloud,
      id: localDocument.id,
      automergeBytes: localDocument.automergeBytes,
      isTombstone: false,
      context: "mac"
    )

    XCTAssertEqual(cloudDocument.text, "local canonical")
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).map(\.text), ["local canonical"])
    XCTAssertTrue(try repository.pendingOutbox(scope: local).isEmpty)
  }

  func testSeedAdmissionCreatesOnceAndPersistsIdempotencyLedger() throws {
    let fixture = try DatabaseFixture()
    var repository: ShuffleNoteSyncRepository? = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let seed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("legacy-seed"), text: "canonical")
    let first = try repository!.admitSeed(scope: cloud, id: "seed-admission", automergeBytes: seed.save(), isTombstone: false, sourcePayloadHash: "sha256:canonical", context: "phone")
    XCTAssertEqual(first.outcome, .created)
    XCTAssertEqual(first.document.text, "canonical")
    let originalOutbox = try XCTUnwrap(repository!.pendingOutbox(scope: cloud).first)
    repository = nil

    let reopened = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let repeatAdmission = try reopened.admitSeed(scope: cloud, id: "seed-admission", automergeBytes: seed.save(), isTombstone: false, sourcePayloadHash: "sha256:canonical", context: "phone")
    XCTAssertEqual(repeatAdmission.outcome, .alreadyAdmitted)
    XCTAssertEqual(repeatAdmission.document.automergeBytes, first.document.automergeBytes)
    let pending = try XCTUnwrap(reopened.pendingOutbox(scope: cloud).first)
    XCTAssertEqual(pending.generation, originalOutbox.generation)
    XCTAssertEqual(pending.automergeBytes, originalOutbox.automergeBytes)
    XCTAssertEqual(pending.seedSourceHash, "sha256:canonical")
    XCTAssertNotNil(pending.seedHeads)
    XCTAssertEqual(try reopened.seedPendingItems(scope: cloud, documentID: "seed-admission").map(\.state), [.admitted])
  }

  func testSeedAdmissionRefusesDifferentSourceWithoutChangingDocumentOrOutbox() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let first = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("legacy-one"), text: "first source")
    let other = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("legacy-two"), text: "second source")
    let admitted = try repository.admitSeed(scope: cloud, id: "seed-conflict", automergeBytes: first.save(), isTombstone: false, sourcePayloadHash: "hash-one", context: "phone")
    let originalOutbox = try XCTUnwrap(repository.pendingOutbox(scope: cloud).first)

    let conflict = try repository.admitSeed(scope: cloud, id: "seed-conflict", automergeBytes: other.save(), isTombstone: false, sourcePayloadHash: "hash-two", context: "mac")
    XCTAssertEqual(conflict.outcome, .conflict)
    XCTAssertEqual(conflict.document.automergeBytes, admitted.document.automergeBytes)
    XCTAssertEqual(conflict.document.text, "first source")
    XCTAssertEqual(conflict.document.localGeneration, 1)
    XCTAssertTrue(try repository.pendingOutbox(scope: cloud).isEmpty, "A conflicted document must be held from CloudKit upload.")
    XCTAssertEqual(originalOutbox.text, "first source")
    let recovery = try XCTUnwrap(repository.recoveryItems(scope: cloud, documentID: "seed-conflict").last)
    XCTAssertEqual(recovery.text, "second source")
    XCTAssertTrue(recovery.reason.contains("hash-two"))
    let pendingSeeds = try repository.seedPendingItems(scope: cloud, documentID: "seed-conflict")
    XCTAssertEqual(pendingSeeds.map(\.sourcePayloadHash).sorted(), ["hash-one", "hash-two"])
    XCTAssertEqual(pendingSeeds.first(where: { $0.sourcePayloadHash == "hash-two" })?.state, .conflict)
  }

  func testSeedAdmissionAcceptsIdenticalTextFromDifferentSourceWithoutCreatingConflict() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let original = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("phone-seed"), text: "same canonical content")
    let mirrored = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("mac-mirror"), text: "same canonical content")
    let admitted = try repository.admitSeed(
      scope: cloud,
      id: "same-content-seed",
      automergeBytes: original.save(),
      isTombstone: false,
      sourcePayloadHash: "phone-source",
      context: "phone"
    )
    let originalOutbox = try XCTUnwrap(repository.pendingOutbox(scope: cloud).first)

    let sameContent = try repository.admitSeed(
      scope: cloud,
      id: "same-content-seed",
      automergeBytes: mirrored.save(),
      isTombstone: false,
      sourcePayloadHash: "mac-source",
      context: "mac"
    )

    XCTAssertEqual(admitted.outcome, .created)
    XCTAssertEqual(sameContent.outcome, .alreadyAdmitted)
    XCTAssertEqual(sameContent.document.automergeBytes, admitted.document.automergeBytes)
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).first?.automergeBytes, originalOutbox.automergeBytes)
    XCTAssertTrue(try repository.pendingOutbox(scope: cloud).isEmpty == false)
    XCTAssertEqual(try repository.seedPendingItems(scope: cloud, documentID: "same-content-seed").map(\.state).sorted { $0.rawValue < $1.rawValue }, [.admitted, .admitted])
  }

  func testSeedConflictHoldsOnlyThatDocumentFromOutbox() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let existing = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("existing"), text: "kept")
    let conflicting = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("conflicting"), text: "held")
    _ = try repository.admitSeed(scope: cloud, id: "held-note", automergeBytes: existing.save(), isTombstone: false, sourcePayloadHash: "existing", context: "mac")
    _ = try repository.admitSeed(scope: cloud, id: "held-note", automergeBytes: conflicting.save(), isTombstone: false, sourcePayloadHash: "conflict", context: "phone")
    _ = try repository.createDocument(scope: cloud, id: "independent-note", text: "send me", context: "mac")

    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).map(\.documentID), ["independent-note"])
  }

  func testResolvingSeedConflictAcceptsChosenSnapshotAndPreservesRecoveryCopy() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let phone = try repository.createDocument(scope: cloud, id: "baseline-note", text: "phone baseline", context: "phone")
    let mac = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("mac"), text: "mac version")
    let conflict = try repository.admitSeed(
      scope: cloud,
      id: "baseline-note",
      automergeBytes: mac.save(),
      isTombstone: false,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:mac version"),
      context: "mac"
    )

    XCTAssertEqual(conflict.outcome, .conflict)
    XCTAssertTrue(try repository.pendingOutbox(scope: cloud).isEmpty)

    try repository.resolveSeedConflicts(scope: cloud, using: phone, context: "phone-baseline-reset")

    XCTAssertFalse(try repository.seedPendingItems(scope: cloud, documentID: "baseline-note").contains { $0.state == .conflict })
    XCTAssertEqual(try repository.seedPendingItems(scope: cloud, documentID: "baseline-note").filter { $0.state == .resolved }.count, 1)
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).map(\.text), ["phone baseline"])
    XCTAssertEqual(try repository.recoveryItems(scope: cloud, documentID: "baseline-note").map(\.text), ["mac version"])
    XCTAssertEqual(try repository.admitSeed(
      scope: cloud,
      id: "baseline-note",
      automergeBytes: phone.automergeBytes,
      isTombstone: false,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:phone baseline"),
      context: "mac"
    ).outcome, .alreadyAdmitted)
  }

  func testRecordingSyncedBaselinePreservesLocalEditsAndGeneration() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: cloud, id: "baseline", text: "initial", context: "phone")
    let edited = try repository.editDocument(scope: cloud, id: "baseline", text: "edited locally", context: "phone")
    let conflictingSeed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("stale-seed"), text: "stale")
    _ = try repository.admitSeed(
      scope: cloud,
      id: "baseline",
      automergeBytes: conflictingSeed.save(),
      isTombstone: false,
      sourcePayloadHash: "stale-seed-hash",
      context: "stale-seed"
    )

    try repository.recordSyncedBaseline(
      scope: cloud,
      id: "baseline",
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:edited locally")
    )

    let current = try repository.storedDocument(scope: cloud, id: "baseline")
    XCTAssertEqual(current.text, "edited locally")
    XCTAssertEqual(current.localGeneration, edited.localGeneration)
    XCTAssertEqual(current.sentGeneration, edited.sentGeneration)
    XCTAssertEqual(current.seedSourceHash, ShuffleNoteSyncSeedHash.sha256("live:edited locally"))
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).last?.text, "edited locally")
    XCTAssertFalse(try repository.seedPendingItems(scope: cloud, documentID: "baseline").contains { $0.state == .conflict })
  }

  func testRepeatedSeedConflictDoesNotDuplicateRecoveryCopy() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let existing = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("existing"), text: "kept")
    let rejected = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("rejected"), text: "recovery")
    _ = try repository.admitSeed(scope: cloud, id: "repeat-conflict", automergeBytes: existing.save(), isTombstone: false, sourcePayloadHash: "existing-hash", context: "mac")

    for _ in 0..<3 {
      let result = try repository.admitSeed(scope: cloud, id: "repeat-conflict", automergeBytes: rejected.save(), isTombstone: false, sourcePayloadHash: "rejected-hash", context: "phone")
      XCTAssertEqual(result.outcome, .conflict)
    }

    let recovery = try repository.recoveryItems(scope: cloud, documentID: "repeat-conflict")
    XCTAssertEqual(recovery.filter { $0.reason == "seed-conflict-rejected-hash" }.count, 1)
    XCTAssertEqual(try repository.storedDocument(scope: cloud, id: "repeat-conflict").text, "kept")
  }

  func testDivergentDriveSeedPreservesLosingOriginalAsRecoveryWithoutMerging() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let emptyMac = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("mac-empty"), text: "")
    let driveBody = "drive has text that must not be logged or merged"
    let driveSeed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("drive-non-empty"), text: driveBody)

    _ = try repository.admitSeed(scope: cloud, id: "same-id", automergeBytes: emptyMac.save(), isTombstone: false, sourcePayloadHash: "mac-empty-hash", context: "mac")
    let conflict = try repository.admitSeed(scope: cloud, id: "same-id", automergeBytes: driveSeed.save(), isTombstone: false, sourcePayloadHash: "drive-body-hash", context: "drive")

    XCTAssertEqual(conflict.outcome, .conflict)
    XCTAssertEqual(conflict.document.text, "")
    let recovery = try XCTUnwrap(repository.recoveryItems(scope: cloud, documentID: "same-id").last)
    XCTAssertEqual(recovery.reason, "seed-conflict-drive-body-hash")
    XCTAssertEqual(recovery.text, driveBody)
    XCTAssertEqual(try repository.seedPendingItems(scope: cloud, documentID: "same-id").first(where: { $0.sourcePayloadHash == "drive-body-hash" })?.state, .conflict)
    XCTAssertTrue(try repository.pendingOutbox(scope: cloud).isEmpty)
  }

  func testSeedAdmissionLetsTombstonesDominateAndNeverResurrects() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let seed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("legacy-live"), text: "live text")
    _ = try repository.admitSeed(scope: cloud, id: "seed-delete", automergeBytes: seed.save(), isTombstone: false, sourcePayloadHash: "live-hash", context: "phone")
    let deletion = try repository.admitSeed(scope: cloud, id: "seed-delete", automergeBytes: seed.save(), isTombstone: true, sourcePayloadHash: "live-hash", context: "mac")
    XCTAssertEqual(deletion.outcome, .tombstoneDominates)
    XCTAssertTrue(deletion.document.isTombstone)
    XCTAssertTrue(try XCTUnwrap(repository.pendingOutbox(scope: cloud).first).isTombstone)

    let laterLive = try repository.admitSeed(scope: cloud, id: "seed-delete", automergeBytes: seed.save(), isTombstone: false, sourcePayloadHash: "later-live", context: "phone")
    XCTAssertEqual(laterLive.outcome, .tombstoneDominates)
    XCTAssertTrue(laterLive.document.isTombstone)
    XCTAssertTrue(try XCTUnwrap(repository.pendingOutbox(scope: cloud).first).isTombstone)
    XCTAssertEqual(try repository.seedPendingItems(scope: cloud, documentID: "seed-delete").first(where: { $0.sourcePayloadHash == "live-hash" })?.state, .tombstone)
  }

  func testLocalEditJournalReplaysLatestSnapshotIdempotentlyAfterRestart() throws {
    let fixture = try DatabaseFixture()
    var repository: ShuffleNoteSyncRepository? = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository!.createDocument(scope: cloud, id: "journal-note", text: "one", context: "phone")
    _ = try repository!.editDocument(scope: cloud, id: "journal-note", text: "two", context: "phone")
    let before = try repository!.localEditJournal(scope: cloud, documentID: "journal-note")
    XCTAssertEqual(before.map(\.generation), [1, 2])
    repository = nil

    let reopened = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let firstReplay = try reopened.replayLocalEditJournal(scope: cloud, documentID: "journal-note")
    let secondReplay = try reopened.replayLocalEditJournal(scope: cloud, documentID: "journal-note")
    XCTAssertEqual(firstReplay.text, "two")
    XCTAssertEqual(secondReplay.localGeneration, firstReplay.localGeneration)
    XCTAssertEqual(try reopened.localEditJournal(scope: cloud, documentID: "journal-note"), before)
    XCTAssertEqual(try reopened.pendingOutbox(scope: cloud).map(\.generation), [2])
  }

  func testJournalReplayNeverOverwritesNewerMergedDocument() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: cloud, id: "journal-newer", text: "local base", context: "phone")
    _ = try repository.editDocument(scope: cloud, id: "journal-newer", text: "local edit", context: "phone")
    let remote = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("remote-history"), text: "remote branch")
    let merged = try repository.mergeDocument(scope: cloud, id: "journal-newer", automergeBytes: remote.save(), isTombstone: false, context: "mac")

    let replayed = try repository.replayLocalEditJournal(scope: cloud, documentID: "journal-newer")

    XCTAssertEqual(replayed.localGeneration, merged.localGeneration)
    XCTAssertEqual(replayed.automergeBytes, merged.automergeBytes)
    XCTAssertEqual(replayed.text, merged.text)
  }

  func testSeedHeadMetadataSurvivesLocalReplayAndACK() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let seed = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("legacy-seed"), text: "metadata")
    _ = try repository.admitSeed(scope: cloud, id: "seed-metadata", automergeBytes: seed.save(), isTombstone: false, sourcePayloadHash: "hash-metadata", context: "phone")
    let originalHeads = try XCTUnwrap(try repository.storedDocument(scope: cloud, id: "seed-metadata").seedHeads)
    XCTAssertEqual(originalHeads, seed.headData)
    XCTAssertEqual(originalHeads.count, 32)

    _ = try repository.editDocument(scope: cloud, id: "seed-metadata", text: "metadata edited", context: "phone")
    let replayed = try repository.replayLocalEditJournal(scope: cloud, documentID: "seed-metadata")
    XCTAssertEqual(replayed.seedSourceHash, "hash-metadata")
    XCTAssertEqual(replayed.seedHeads, originalHeads)

    let attempt = try XCTUnwrap(repository.pendingOutbox(scope: cloud).first)
    XCTAssertEqual(attempt.seedSourceHash, "hash-metadata")
    XCTAssertEqual(attempt.seedHeads, originalHeads)
    try repository.acknowledge(attempt, serverSystemFields: Data([0x55]))
    XCTAssertEqual(try repository.storedDocument(scope: cloud, id: "seed-metadata").seedHeads, originalHeads)
  }

  func testMigrationLedgerRecordsInventoryAndResumesWithoutReplayingCompletedItems() throws {
    let fixture = try DatabaseFixture()
    var repository: ShuffleNoteSyncRepository? = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let inventory = try ShuffleNoteSyncMigrationInventory(sourceKind: "iCloudDriveMarkdown", items: [
      ShuffleNoteSyncMigrationSourceItem(documentID: "a", sourcePayloadHash: String(repeating: "a", count: 64), isTombstone: false),
      ShuffleNoteSyncMigrationSourceItem(documentID: "b", sourcePayloadHash: String(repeating: "b", count: 64), isTombstone: true)
    ])
    let first = try repository!.beginMigrationLedger(scope: cloud, migrationID: "legacy-drive-20260925",
                                                     inventory: inventory)
    XCTAssertEqual(first.run.state, .inventoryRecorded)
    XCTAssertEqual(first.run.sourceKind, inventory.sourceKind)
    XCTAssertEqual(first.run.sourceInventoryFingerprint, inventory.fingerprint)
    XCTAssertEqual(first.items.map(\.state), [.inventoried, .inventoried])
    XCTAssertEqual(first.items.map(\.sourcePayloadHash), inventory.items.map(\.sourcePayloadHash))
    XCTAssertEqual(first.items.map(\.documentID), inventory.items.map(\.documentID))
    XCTAssertTrue(first.items.allSatisfy { $0.sourceInventoryFingerprint == inventory.fingerprint })
    XCTAssertTrue(try repository!.pendingOutbox(scope: cloud).isEmpty)

    _ = try repository!.transitionMigrationItem(scope: cloud, migrationID: "legacy-drive-20260925",
                                                documentID: "a", sourcePayloadHash: inventory.items[0].sourcePayloadHash, to: .ready)
    let authorization = try ShuffleNoteSyncMigrationAuthorization(explicitlyApprovedBy: "synthetic-test")
    _ = try repository!.transitionMigrationItem(scope: cloud, migrationID: "legacy-drive-20260925",
                                                documentID: "a", sourcePayloadHash: inventory.items[0].sourcePayloadHash, to: .importing,
                                                authorization: authorization)
    let completed = try repository!.transitionMigrationItem(scope: cloud, migrationID: "legacy-drive-20260925",
                                                           documentID: "a", sourcePayloadHash: inventory.items[0].sourcePayloadHash, to: .completed,
                                                           authorization: authorization)
    XCTAssertEqual(completed.state, .completed)
    XCTAssertEqual(completed.attemptCount, 3)
    repository = nil

    let reopened = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let resumed = try reopened.beginMigrationLedger(scope: cloud, migrationID: "legacy-drive-20260925",
                                                    inventory: inventory)
    let itemA = try XCTUnwrap(resumed.items.first { $0.documentID == "a" })
    XCTAssertEqual(itemA.state, .completed)
    XCTAssertEqual(itemA.attemptCount, 3)
    XCTAssertEqual(resumed.items.count, 2)
    XCTAssertTrue(try reopened.projectedDocuments(scope: cloud).isEmpty)
  }

  func testMigrationLedgerRefusesChangedSourceFingerprintAndMissingApprovalForWritingStates() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let inventory = try ShuffleNoteSyncMigrationInventory(sourceKind: "LegacyCloudKitReadOnly", items: [
      ShuffleNoteSyncMigrationSourceItem(documentID: "note", sourcePayloadHash: String(repeating: "c", count: 64), isTombstone: false)
    ])
    _ = try repository.beginMigrationLedger(scope: cloud, migrationID: "legacy-cloudkit",
                                            inventory: inventory)

    let changedInventory = try ShuffleNoteSyncMigrationInventory(sourceKind: "LegacyCloudKitReadOnly", items: [
      ShuffleNoteSyncMigrationSourceItem(documentID: "note", sourcePayloadHash: String(repeating: "d", count: 64), isTombstone: false)
    ])
    XCTAssertThrowsError(try repository.beginMigrationLedger(scope: cloud, migrationID: "legacy-cloudkit",
                                                             inventory: changedInventory)) { error in
      XCTAssertEqual(error as? ShuffleNoteSyncRepositoryError, .migrationFingerprintChanged)
    }
    XCTAssertThrowsError(try repository.transitionMigrationItem(scope: cloud, migrationID: "legacy-cloudkit",
                                                               documentID: "note", sourcePayloadHash: inventory.items[0].sourcePayloadHash,
                                                               to: .importing)) { error in
      XCTAssertEqual(error as? ShuffleNoteSyncRepositoryError, .migrationApprovalRequired)
    }
    XCTAssertThrowsError(try repository.transitionMigrationRun(scope: cloud, migrationID: "legacy-cloudkit",
                                                              to: .importing)) { error in
      XCTAssertEqual(error as? ShuffleNoteSyncRepositoryError, .migrationApprovalRequired)
    }
    XCTAssertThrowsError(try repository.transitionMigrationItem(scope: cloud, migrationID: "legacy-cloudkit",
                                                               documentID: "note", sourcePayloadHash: inventory.items[0].sourcePayloadHash,
                                                               to: .completed,
                                                               authorization: try ShuffleNoteSyncMigrationAuthorization(explicitlyApprovedBy: "synthetic-test"))) { error in
      XCTAssertEqual(error as? ShuffleNoteSyncRepositoryError, .migrationInvalidTransition)
    }
    let ledger = try repository.migrationLedger(scope: cloud, migrationID: "legacy-cloudkit")
    XCTAssertEqual(ledger.run.state, .inventoryRecorded)
    XCTAssertEqual(ledger.items.map(\.state), [.inventoried])
  }

  func testMigrationLedgerPersistsFailureRetryAndRollbackAcrossReopen() throws {
    let fixture = try DatabaseFixture()
    var repository: ShuffleNoteSyncRepository? = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let inventory = try ShuffleNoteSyncMigrationInventory(sourceKind: "Synthetic", items: [
      .init(documentID: "note", sourcePayloadHash: String(repeating: "e", count: 64), isTombstone: false)
    ])
    _ = try repository!.beginMigrationLedger(scope: cloud, migrationID: "rollback-ledger",
                                             inventory: inventory)
    repository!.injectFailureBeforeNextCommit()
    XCTAssertThrowsError(try repository!.transitionMigrationItem(scope: cloud, migrationID: "rollback-ledger",
                                                                 documentID: "note", sourcePayloadHash: inventory.items[0].sourcePayloadHash,
                                                                 to: .ready))
    repository = nil

    let reopened = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    var ledger = try reopened.migrationLedger(scope: cloud, migrationID: "rollback-ledger")
    XCTAssertEqual(ledger.items.map(\.state), [.inventoried])
    XCTAssertEqual(ledger.items.map(\.attemptCount), [0])

    let retryAfter = Date(timeIntervalSince1970: 1_800_000_000)
    let failed = try reopened.transitionMigrationItem(scope: cloud, migrationID: "rollback-ledger",
                                                     documentID: "note", sourcePayloadHash: inventory.items[0].sourcePayloadHash,
                                                     to: .failed, failureMessage: "synthetic failure",
                                                     retryAfter: retryAfter)
    XCTAssertEqual(failed.state, .failed)
    XCTAssertEqual(failed.failureMessage, "synthetic failure")
    XCTAssertEqual(failed.retryAfter, retryAfter)

    _ = try reopened.transitionMigrationRun(scope: cloud, migrationID: "rollback-ledger",
                                            to: .failed, failureMessage: "inventory stopped",
                                            retryAfter: retryAfter)
    ledger = try reopened.migrationLedger(scope: cloud, migrationID: "rollback-ledger")
    XCTAssertEqual(ledger.run.state, .failed)
    XCTAssertEqual(ledger.run.failureMessage, "inventory stopped")
    XCTAssertEqual(ledger.run.retryAfter, retryAfter)
    XCTAssertEqual(ledger.run.attemptCount, 1)
  }

  func testMergeDocumentPropagatesLocalTombstoneToCloudScope() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let local = ShuffleNoteSyncScope.local()
    let localDocument = try repository.createDocument(scope: local, id: "delete-me", text: "delete this", context: "mac")
    _ = try repository.mergeDocument(scope: cloud, id: localDocument.id, automergeBytes: localDocument.automergeBytes, isTombstone: false, context: "mac")
    _ = try repository.deleteDocument(scope: local, id: localDocument.id)
    let localTombstone = try repository.storedDocument(scope: local, id: localDocument.id)

    let cloudTombstone = try repository.mergeDocument(
      scope: cloud,
      id: localTombstone.id,
      automergeBytes: localTombstone.automergeBytes,
      isTombstone: true,
      context: "mac"
    )

    XCTAssertTrue(cloudTombstone.isTombstone)
    let pending = try repository.pendingOutbox(scope: cloud)
    XCTAssertEqual(pending.map(\.isTombstone), [true])
  }


  func testMergeDocumentMergesConcurrentLocalAndCloudEditsAcrossScopes() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let local = ShuffleNoteSyncScope.local()
    let localSeed = try repository.createDocument(scope: local, id: "concurrent", text: "base", context: "local")
    _ = try repository.mergeDocument(scope: cloud, id: localSeed.id, automergeBytes: localSeed.automergeBytes, isTombstone: false, context: "cloud")

    let cloudAttempt = try XCTUnwrap(repository.pendingOutbox(scope: cloud).first)
    try repository.acknowledge(cloudAttempt, serverSystemFields: Data([0xCA]))

    let localEdited = try repository.editDocument(scope: local, id: localSeed.id, text: "base local", context: "local")
    _ = try repository.editDocument(scope: cloud, id: localSeed.id, text: "base cloud", context: "cloud")

    let merged = try repository.mergeDocument(
      scope: cloud,
      id: localEdited.id,
      automergeBytes: localEdited.automergeBytes,
      isTombstone: false,
      context: "scope-merge"
    )

    XCTAssertTrue(merged.text.contains("local"), "merged cloud projection should retain the local offline edit")
    XCTAssertTrue(merged.text.contains("cloud"), "merged cloud projection should retain the existing cloud edit")
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).last?.text, merged.text)
  }

  func testMergeDocumentLocalTombstoneWinsOverUnsentCloudEditAndKeepsRecovery() throws {
    let fixture = try DatabaseFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let local = ShuffleNoteSyncScope.local()
    let localSeed = try repository.createDocument(scope: local, id: "delete-concurrent", text: "base", context: "local")
    _ = try repository.mergeDocument(scope: cloud, id: localSeed.id, automergeBytes: localSeed.automergeBytes, isTombstone: false, context: "cloud")

    let cloudAttempt = try XCTUnwrap(repository.pendingOutbox(scope: cloud).first)
    try repository.acknowledge(cloudAttempt, serverSystemFields: Data([0xCB]))

    _ = try repository.editDocument(scope: cloud, id: localSeed.id, text: "cloud unsent edit", context: "cloud")
    _ = try repository.deleteDocument(scope: local, id: localSeed.id)
    let localTombstone = try repository.storedDocument(scope: local, id: localSeed.id)

    let cloudTombstone = try repository.mergeDocument(
      scope: cloud,
      id: localTombstone.id,
      automergeBytes: localTombstone.automergeBytes,
      isTombstone: true,
      context: "scope-merge"
    )

    XCTAssertTrue(cloudTombstone.isTombstone)
    XCTAssertEqual(try repository.recoveryItems(scope: cloud, documentID: localSeed.id).last?.text, "cloud unsent edit")
    XCTAssertEqual(try repository.pendingOutbox(scope: cloud).last?.isTombstone, true)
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
