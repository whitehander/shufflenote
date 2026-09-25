import Foundation
import XCTest
@testable import ShuffleNoteSyncCore
#if canImport(CloudKit)
import CloudKit
import CoreLocation
#endif

final class CloudKitSyncTransportTests: XCTestCase {
  private let scope = ShuffleNoteSyncScope(container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
                                            environment: "development", accountScope: "ck-test-account",
                                            zone: ShuffleNoteSyncCloudKitContract.zoneName)

  func testRecordIdentityIsDeterministicAndReversible() {
    let id = "note/한글?🙂"
    let name = ShuffleNoteSyncCloudKitContract.recordName(for: id)
    XCTAssertEqual(name, ShuffleNoteSyncCloudKitContract.recordName(for: id))
    XCTAssertEqual(ShuffleNoteSyncCloudKitContract.documentID(fromRecordName: name), id)
    XCTAssertNil(ShuffleNoteSyncCloudKitContract.documentID(fromRecordName: "legacy-id"))
  }

  func testPartialFailureDoesNotDiscardOtherRecordACK() async throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: scope, id: "failed", text: "left", context: "phone")
    _ = try repository.createDocument(scope: scope, id: "saved", text: "right", context: "phone")
    let client = MockCloudClient(scope: scope)
    await client.script("failed", outcomes: [.failure(.permanent("quota"))])
    let report = try await coordinator(repository, client).synchronize(expectedScope: scope, accountEpoch: 1)

    XCTAssertEqual(report.acknowledgedGenerations["saved"], 1)
    XCTAssertEqual(report.failedDocumentIDs, ["failed"])
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: "saved").sentGeneration, 1)
    XCTAssertEqual(try repository.pendingOutbox(scope: scope).map(\.documentID), ["failed"])
    let policies = await client.savePolicies()
    XCTAssertTrue(policies.allSatisfy { $0 == .ifServerRecordUnchanged })
  }

  func testFailureInEarlierOutboxPageDoesNotBlockLaterDocuments() async throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: scope, id: "a-failed", text: "first", context: "phone")
    _ = try repository.createDocument(scope: scope, id: "z-saved", text: "later", context: "phone")
    let client = MockCloudClient(scope: scope)
    await client.script("a-failed", outcomes: [.failure(.permanent("offline"))])
    let coordinator = ShuffleNoteSyncCoordinator(repository: repository, client: client, actorContext: "sync-test", batchLimit: 1)

    let report = try await coordinator.synchronize(expectedScope: scope, accountEpoch: 1)
    XCTAssertEqual(report.failedDocumentIDs, ["a-failed"])
    XCTAssertEqual(report.acknowledgedGenerations["z-saved"], 1)
    XCTAssertEqual(try repository.pendingOutbox(scope: scope).map(\.documentID), ["a-failed"])
  }

  func testCASConflictMergesServerRecordAndRetriesWithNewSystemFields() async throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: scope, id: "note", text: "local", context: "phone")
    let remote = try cloudRecord(documentID: "note", text: "remote", actor: "mac", systemFields: Data("server-v1".utf8))
    let client = MockCloudClient(scope: scope)
    await client.script("note", outcomes: [.conflict(remote), .success])
    let report = try await coordinator(repository, client).synchronize(expectedScope: scope, accountEpoch: 1)

    XCTAssertEqual(report.acknowledgedGenerations["note"], 2)
    let saves = await client.saveCalls()
    XCTAssertEqual(saves.count, 2)
    XCTAssertNil(saves[0].record.systemFields)
    XCTAssertEqual(saves[1].record.systemFields, Data("server-v1".utf8))
    XCTAssertTrue(saves.allSatisfy { $0.policy == .ifServerRecordUnchanged })
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: "note").sentGeneration, 2)
  }

  func testUnknownItemOnUpdateRereadsServerAndNeverRetriesAsCreate() async throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: scope, id: "note", text: "seed", context: "phone")
    let initial = try XCTUnwrap(repository.pendingOutbox(scope: scope).first)
    try repository.acknowledge(initial, serverSystemFields: Data("old-fields".utf8))
    _ = try repository.editDocument(scope: scope, id: "note", text: "local edit", context: "phone")
    let remote = try cloudRecord(documentID: "note", text: "server latest", actor: "mac", systemFields: Data("remote-fields".utf8))
    let client = MockCloudClient(scope: scope)
    await client.storeRecord(remote)
    await client.script("note", outcomes: [.failure(.unknownItem), .success])

    _ = try await coordinator(repository, client).synchronize(expectedScope: scope, accountEpoch: 1)
    let saves = await client.saveCalls()
    XCTAssertEqual(saves.count, 2)
    XCTAssertEqual(saves[0].record.systemFields, Data("old-fields".utf8))
    XCTAssertEqual(saves[1].record.systemFields, Data("remote-fields".utf8))
  }

  func testACKTracksCapturedGenerationWhenNewEditArrivesDuringSave() async throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: scope, id: "note", text: "one", context: "phone")
    let edited = LockedFlag()
    let syncScope = scope
    let client = MockCloudClient(scope: scope, beforeFirstSave: {
      if edited.claim() { _ = try? repository.editDocument(scope: syncScope, id: "note", text: "two", context: "phone") }
    })
    let report = try await coordinator(repository, client).synchronize(expectedScope: scope, accountEpoch: 1)

    XCTAssertEqual(report.acknowledgedGenerations["note"], 2)
    let saveCalls = await client.saveCalls()
    XCTAssertEqual(saveCalls.count, 2)
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: "note").localGeneration, 2)
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: "note").sentGeneration, 2)
    XCTAssertTrue(try repository.pendingOutbox(scope: scope).isEmpty)
  }

  func testMoreComingPagesUseEachCommittedOpaqueTokenInOrder() async throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let first = try cloudRecord(documentID: "one", text: "first", actor: "mac-1")
    let second = try cloudRecord(documentID: "two", text: "second", actor: "mac-2")
    let client = MockCloudClient(scope: scope, pages: [
      .init(records: [first], nextToken: Data("token-1".utf8), moreComing: true),
      .init(records: [second], nextToken: Data("token-2".utf8), moreComing: false)
    ])
    let report = try await coordinator(repository, client).synchronize(expectedScope: scope, accountEpoch: 1)

    XCTAssertEqual(report.pagesFetched, 2)
    let fetchTokens = await client.fetchTokens()
    XCTAssertEqual(fetchTokens, [nil, Data("token-1".utf8)])
    XCTAssertEqual(try repository.zoneState(scope: scope).token, Data("token-2".utf8))
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: "one").text, "first")
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: "two").text, "second")
  }

  func testExpiredTokenIsClearedForFullScanWithoutDiscardingLocalOutbox() async throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: scope, id: "offline", text: "keep me", context: "phone")
    try repository.setAccountEpoch(1, scope: scope)
    try repository.persistInboxPage(scope: scope, pageID: "initial", accountEpoch: 1, records: [], nextToken: Data("expired".utf8))
    let fullScanRecord = try cloudRecord(documentID: "remote", text: "full scan", actor: "mac")
    let client = MockCloudClient(scope: scope, pages: [.init(records: [fullScanRecord], nextToken: Data("fresh".utf8), moreComing: false)],
                                 fetchErrors: [.changeTokenExpired])
    await client.script("offline", outcomes: [.failure(.permanent("offline"))])

    _ = try await coordinator(repository, client).synchronize(expectedScope: scope, accountEpoch: 1)
    let tokens = await client.fetchTokens()
    XCTAssertEqual(tokens, [Data("expired".utf8), nil])
    XCTAssertEqual(try repository.zoneState(scope: scope).token, Data("fresh".utf8))
    XCTAssertEqual(try repository.pendingOutbox(scope: scope).map(\.documentID), ["offline"])
  }

  func testFailedPageTransactionLeavesQuarantineAndTokenUncommitted() throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    try repository.setAccountEpoch(1, scope: scope)
    let quarantined = ShuffleNoteSyncQuarantineRecord(documentID: "bad", reason: "unknown version", wireBytes: Data([0x41, 0x42]))
    _ = try repository.stableActorID(context: "inbox-validation")
    repository.injectFailureBeforeNextCommit()

    XCTAssertThrowsError(try repository.persistInboxPage(scope: scope, pageID: "p1", accountEpoch: 1,
                                                          records: [], quarantinedRecords: [quarantined], nextToken: Data("next".utf8)))
    XCTAssertTrue(try repository.quarantineItems(scope: scope).isEmpty)
    XCTAssertNil(try repository.zoneState(scope: scope).token)
  }

  func testMalformedPageRecordIsByteExactlyQuarantinedWhileValidRecordsAndTokenCommit() async throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: scope, id: "bad", text: "must stay local", context: "phone")
    let good = try cloudRecord(documentID: "good", text: "valid", actor: "mac")
    let raw = Data([0x00, 0xFA, 0x01, 0x7F])
    let bad = ShuffleNoteSyncCloudRecord(documentID: "bad", schemaVersion: 99, isTombstone: false,
                                         payload: Data("untrusted".utf8), payloadHash: "wrong", systemFields: nil, wireBytes: raw)
    let client = MockCloudClient(scope: scope, pages: [.init(records: [good, bad], nextToken: Data("advanced".utf8), moreComing: false)])
    let report = try await coordinator(repository, client).synchronize(expectedScope: scope, accountEpoch: 1)

    XCTAssertEqual(report.quarantinedDocumentIDs, ["bad"])
    XCTAssertEqual(try repository.quarantineItems(scope: scope, documentID: "bad").first?.wireBytes, raw)
    XCTAssertEqual(try repository.zoneState(scope: scope).token, Data("advanced".utf8))
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: "good").text, "valid")
    XCTAssertEqual(try repository.pendingOutbox(scope: scope).map(\.documentID), [])
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: "bad").text, "must stay local")
  }

  func testStaleAccountEpochCallbackCannotPersistPageOrACK() async throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    let incoming = try cloudRecord(documentID: "remote", text: "late", actor: "mac")
    let syncScope = scope
    let client = MockCloudClient(scope: scope, pages: [.init(records: [incoming], nextToken: Data("late".utf8), moreComing: false)],
                                 beforeFetch: { try? repository.setAccountEpoch(2, scope: syncScope) })

    do {
      _ = try await coordinator(repository, client).synchronize(expectedScope: scope, accountEpoch: 1)
      XCTFail("Expected stale epoch rejection")
    } catch let error as ShuffleNoteSyncRepositoryError {
      XCTAssertEqual(error, .staleAccountEpoch)
    }
    XCTAssertNil(try repository.zoneState(scope: scope).token)
    XCTAssertThrowsError(try repository.storedDocument(scope: scope, id: "remote"))
  }

  func testRetryAfterIsHonoredAndSubscriptionFailureStillReconciles() async throws {
    let fixture = try SyncFixture()
    let repository = try ShuffleNoteSyncRepository(databaseURL: fixture.url)
    _ = try repository.createDocument(scope: scope, id: "note", text: "upload", context: "phone")
    let client = MockCloudClient(scope: scope, subscriptionError: .permanent("push unavailable"))
    await client.script("note", outcomes: [.failure(.retryable(retryAfter: 7)), .success])
    let sleeper = RecordingSleeper()
    let report = try await coordinator(repository, client, sleeper: sleeper).synchronize(expectedScope: scope, accountEpoch: 1)

    XCTAssertFalse(report.subscriptionReady)
    XCTAssertEqual(report.acknowledgedGenerations["note"], 1)
    let delays = await sleeper.delays()
    let fetchTokens = await client.fetchTokens()
    XCTAssertEqual(delays, [7])
    XCTAssertEqual(fetchTokens, [nil])
  }

  func testStagedAssetLivesThroughOperationAndCleansUpOnceFinished() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sync-asset-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let stager = ShuffleNoteSyncTemporaryAssetStager(directory: directory)
    var staged: ShuffleNoteSyncStagedAsset? = try stager.stage(Data("asset-bytes".utf8))
    let url = try XCTUnwrap(staged?.fileURL)
    XCTAssertEqual(try Data(contentsOf: url), Data("asset-bytes".utf8))
    staged?.cleanup()
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    staged?.cleanup()
    staged = nil
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
  }

  func testPortableCloudRecordSerializesSeedMetadata() throws {
    let payload = Data("seed payload".utf8)
    let seedHeads = Data(repeating: 0xA1, count: 32)
    let record = ShuffleNoteSyncCloudRecord(documentID: "seed-cloud", isTombstone: false, payload: payload,
                                            payloadHash: ShuffleNoteSyncCloudKitContract.sha256(payload),
                                            systemFields: Data([0x01]), seedSourceHash: "source-hash",
                                            seedHeads: seedHeads)
    let valid = try record.validated()
    XCTAssertEqual(valid.seedSourceHash, "source-hash")
    XCTAssertEqual(valid.seedHeads, seedHeads)
  }

  func testPortableCloudRecordRejectsMalformedSeedHeadData() throws {
    let payload = Data("seed payload".utf8)
    let malformed = ShuffleNoteSyncCloudRecord(documentID: "bad-seed-cloud", isTombstone: false, payload: payload,
                                               payloadHash: ShuffleNoteSyncCloudKitContract.sha256(payload),
                                               systemFields: nil, seedSourceHash: "source-hash", seedHeads: Data([0x01]))
    XCTAssertThrowsError(try malformed.validated())
  }

  #if canImport(CloudKit)
  func testCloudKitPortableRecordRoundTripsSeedFieldsWithoutNetwork() throws {
    let zone = CKRecordZone.ID(zoneName: ShuffleNoteSyncCloudKitContract.zoneName, ownerName: CKCurrentUserDefaultName)
    let id = "seed-cloudkit"
    let record = CKRecord(recordType: ShuffleNoteSyncCloudKitContract.recordType,
                          recordID: CKRecord.ID(recordName: ShuffleNoteSyncCloudKitContract.recordName(for: id), zoneID: zone))
    let payload = Data("seed payload".utf8)
    let assetURL = FileManager.default.temporaryDirectory.appendingPathComponent("seed-payload-\(UUID().uuidString).asset")
    try payload.write(to: assetURL)
    defer { try? FileManager.default.removeItem(at: assetURL) }
    record["schemaVersion"] = NSNumber(value: ShuffleNoteSyncCloudKitContract.schemaVersion)
    record["payloadVersion"] = NSNumber(value: ShuffleNoteSyncCloudKitContract.payloadVersion)
    record["isDeleted"] = NSNumber(value: 0)
    record["payloadHash"] = ShuffleNoteSyncCloudKitContract.sha256(payload) as CKRecordValue
    record["payloadAsset"] = CKAsset(fileURL: assetURL)
    record["seedSourceHash"] = "source-hash" as CKRecordValue
    let seedHeads = Data(repeating: 0x10, count: 32)
    record["seedHeads"] = seedHeads as CKRecordValue

    let wire = try ShuffleNoteCloudKitRecordEnvelope.encode(record: record, systemFields: Data([0x01]), assetBytes: payload)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String: Any])
    let fields = try XCTUnwrap(object["fields"] as? [String: Any])
    XCTAssertEqual((fields["seedSourceHash"] as? [String: Any])?["value"] as? String, "source-hash")
    XCTAssertEqual((fields["seedHeads"] as? [String: Any])?["value"] as? String, seedHeads.base64EncodedString())
  }

  func testCloudKitQuarantineEnvelopeUsesTypedDeterministicValuesAndExactAssetBytes() throws {
    let zone = CKRecordZone.ID(zoneName: ShuffleNoteSyncCloudKitContract.zoneName, ownerName: CKCurrentUserDefaultName)
    let record = CKRecord(recordType: "FutureRecord", recordID: CKRecord.ID(recordName: "future-id", zoneID: zone))
    record["text"] = "value" as CKRecordValue
    record["integer"] = NSNumber(value: Int64(9_007_199_254_740_991))
    record["boolean"] = NSNumber(value: true)
    record["date"] = Date(timeIntervalSinceReferenceDate: 123.25)
    record["bytes"] = Data([0x00, 0xFE, 0x7F]) as CKRecordValue
    record["location"] = CLLocation(latitude: 37.5, longitude: -122.25)

    let assetBytes = Data([0x00, 0xFA, 0x01, 0x7F])
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sync-observed-asset-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let assetURL = directory.appendingPathComponent("payload.bin")
    try assetBytes.write(to: assetURL)
    record["payloadAsset"] = CKAsset(fileURL: assetURL)

    let first = try ShuffleNoteCloudKitRecordEnvelope.encode(record: record, systemFields: Data([0x01, 0x02]), assetBytes: assetBytes)
    let second = try ShuffleNoteCloudKitRecordEnvelope.encode(record: record, systemFields: Data([0x01, 0x02]), assetBytes: assetBytes)
    XCTAssertEqual(first, second)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: first) as? [String: Any])
    let fields = try XCTUnwrap(object["fields"] as? [String: Any])
    XCTAssertEqual((fields["text"] as? [String: Any])?["type"] as? String, "string")
    XCTAssertEqual((fields["integer"] as? [String: Any])?["decimal"] as? String, "9007199254740991")
    XCTAssertEqual((fields["integer"] as? [String: Any])?["encoding"] as? String, "q")
    XCTAssertEqual((fields["boolean"] as? [String: Any])?["type"] as? String, "boolean")
    XCTAssertEqual((fields["date"] as? [String: Any])?["secondsSinceReferenceDateBits"] as? String,
                   String(Date(timeIntervalSinceReferenceDate: 123.25).timeIntervalSinceReferenceDate.bitPattern, radix: 16))
    XCTAssertEqual((fields["bytes"] as? [String: Any])?["value"] as? String, Data([0x00, 0xFE, 0x7F]).base64EncodedString())
    XCTAssertEqual((fields["location"] as? [String: Any])?["type"] as? String, "location")
    XCTAssertEqual((fields["payloadAsset"] as? [String: Any])?["value"] as? String, assetBytes.base64EncodedString())
    XCTAssertEqual(object["format"] as? String, "ShuffleNote.CloudKitRecordObservation.v1")
  }
  #endif

  private func coordinator(_ repository: ShuffleNoteSyncRepository, _ client: MockCloudClient,
                           sleeper: any ShuffleNoteSyncRetrySleeper = NoopSleeper()) -> ShuffleNoteSyncCoordinator {
    .init(repository: repository, client: client, actorContext: "sync-test", sleeper: sleeper)
  }

  private func cloudRecord(documentID: String, text: String, actor: String, systemFields: Data? = nil) throws -> ShuffleNoteSyncCloudRecord {
    let doc = try ShuffleNoteSyncDocument(actor: .init(actor), text: text)
    let bytes = doc.save()
    return .init(documentID: documentID, isTombstone: false, payload: bytes,
                 payloadHash: ShuffleNoteSyncCloudKitContract.sha256(bytes), systemFields: systemFields)
  }
}

private struct SyncFixture {
  let url: URL
  init() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sync-core-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    url = directory.appendingPathComponent("sync.sqlite")
  }
}

private final class LockedFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var claimed = false
  func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if claimed { return false }; claimed = true; return true }
}

private actor MockCloudClient: ShuffleNoteSyncCloudClient {
  struct SaveCall: Sendable { let record: ShuffleNoteSyncCloudRecord; let policy: ShuffleNoteSyncSavePolicy }
  enum Outcome: Sendable { case success, conflict(ShuffleNoteSyncCloudRecord), failure(ShuffleNoteSyncTransportError) }
  private let account: ShuffleNoteSyncCloudAccount
  private var pages: [ShuffleNoteSyncCloudPage]
  private var nextPage = 0
  private var tokenInputs: [Data?] = []
  private var scripts: [String: [Outcome]] = [:]
  private var saves: [SaveCall] = []
  private var remoteRecords: [String: ShuffleNoteSyncCloudRecord] = [:]
  private var subscriptionError: ShuffleNoteSyncTransportError?
  private var fetchErrors: [ShuffleNoteSyncTransportError]
  private let beforeFetch: (@Sendable () async -> Void)?
  private let beforeFirstSave: (@Sendable () async -> Void)?
  private var didFirstSave = false

  init(scope: ShuffleNoteSyncScope, pages: [ShuffleNoteSyncCloudPage] = [],
       subscriptionError: ShuffleNoteSyncTransportError? = nil,
       fetchErrors: [ShuffleNoteSyncTransportError] = [],
       beforeFetch: (@Sendable () async -> Void)? = nil,
       beforeFirstSave: (@Sendable () async -> Void)? = nil) {
    account = .init(scope: scope); self.pages = pages; self.subscriptionError = subscriptionError; self.fetchErrors = fetchErrors
    self.beforeFetch = beforeFetch; self.beforeFirstSave = beforeFirstSave
  }

  func script(_ documentID: String, outcomes: [Outcome]) { scripts[documentID] = outcomes }
  func storeRecord(_ record: ShuffleNoteSyncCloudRecord) { remoteRecords[record.documentID] = record }
  func currentAccount() async throws -> ShuffleNoteSyncCloudAccount { account }
  func ensureZone(scope: ShuffleNoteSyncScope, allowCreate: Bool) async throws {}
  func ensureSubscription(scope: ShuffleNoteSyncScope) async throws { if let subscriptionError { throw subscriptionError } }
  func fetchRecord(scope: ShuffleNoteSyncScope, documentID: String) async throws -> ShuffleNoteSyncCloudRecord? { remoteRecords[documentID] }

  func fetchChanges(scope: ShuffleNoteSyncScope, after token: Data?) async throws -> ShuffleNoteSyncCloudPage {
    await beforeFetch?()
    tokenInputs.append(token)
    if !fetchErrors.isEmpty { throw fetchErrors.removeFirst() }
    guard nextPage < pages.count else { return .init(records: [], nextToken: token, moreComing: false) }
    defer { nextPage += 1 }
    return pages[nextPage]
  }

  func save(_ record: ShuffleNoteSyncCloudRecord, scope: ShuffleNoteSyncScope, policy: ShuffleNoteSyncSavePolicy) async throws -> ShuffleNoteSyncCloudRecord {
    if !didFirstSave { didFirstSave = true; await beforeFirstSave?() }
    saves.append(.init(record: record, policy: policy))
    var script = scripts[record.documentID] ?? []
    if !script.isEmpty {
      let outcome = script.removeFirst(); scripts[record.documentID] = script
      switch outcome {
      case .conflict(let server): throw ShuffleNoteSyncTransportError.serverRecordChanged(server)
      case .failure(let error): throw error
      case .success: break
      }
    }
    return .init(documentID: record.documentID, isTombstone: record.isTombstone, payload: record.payload,
                 payloadHash: record.payloadHash, systemFields: Data("system-\(saves.count)".utf8))
  }

  func saveCalls() -> [SaveCall] { saves }
  func savePolicies() -> [ShuffleNoteSyncSavePolicy] { saves.map(\.policy) }
  func fetchTokens() -> [Data?] { tokenInputs }
}

private actor RecordingSleeper: ShuffleNoteSyncRetrySleeper {
  private var recorded: [TimeInterval] = []
  func sleep(for delay: TimeInterval) async throws { recorded.append(delay) }
  func delays() -> [TimeInterval] { recorded }
}

private struct NoopSleeper: ShuffleNoteSyncRetrySleeper {
  func sleep(for delay: TimeInterval) async throws {}
}
