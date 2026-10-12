import ShuffleNoteSyncCore
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class CloudSyncControllerTests: XCTestCase {
  func testEnableWillSetStartsSyncWithThePublishedValue() async throws {
    let store = try await makeStore()
    let scope = testScope(account: "ck-enable-will-set")
    let coordinator = RecordingCoordinator()
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForCoordinatorCalls(1, coordinator: coordinator)
    try await waitForSync(controller)

    XCTAssertTrue(preferences.iCloudSyncEnabled)
    XCTAssertEqual(coordinator.callCount, 1)
    XCTAssertNotNil(controller.lastSyncedAt)
    XCTAssertNil(controller.lastError)
  }

  func testSingleTenSecondAutosaveTickReconcilesTheLatestDraft() async throws {
    let store = try await makeStore()
    let note = try await addNote("initial", to: store)
    let scope = testScope(account: "ck-single-ten-second-tick")
    let coordinator = RecordingCoordinator()
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForSync(controller)
    let syncBeforeTick = try XCTUnwrap(controller.lastSyncedAt)
    let session = store.session(for: note)
    store.updateDraft("중간 입력", sessionID: session)
    store.updateDraft("최신 입력", sessionID: session)
    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "initial", "Draft input remains in memory before the shared tick")

    // The autosave controller's real timer fires this method at its 10-second deadline.
    store.autosaveController.tick()
    try await waitForSync(after: syncBeforeTick, controller: controller)

    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "최신 입력")
    XCTAssertEqual(coordinator.callCount, 2)
    XCTAssertNil(controller.lastError)
  }

  func testFailedCloudRunWaitsForTheNextAutosaveTick() async throws {
    let store = try await makeStore()
    let note = try await addNote("initial", to: store)
    let scope = testScope(account: "ck-failed-reconciliation")
    let coordinator = FailingCoordinator()
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForCoordinatorCalls(1, coordinator: coordinator)
    try await waitForFailedSync(controller)
    let session = store.session(for: note)
    store.updateDraft("retry on the next tick", sessionID: session)
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(coordinator.callCount, 1, "A failed network run must not retry in a tight loop")

    store.autosaveController.tick()
    try await waitForCoordinatorCalls(2, coordinator: coordinator)
    try await waitForFailedSync(controller)
    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "retry on the next tick")
    XCTAssertEqual(coordinator.callCount, 2)
  }

  func testPartialFailureStaysVisibleUntilTheNextTickRetries() async throws {
    let store = try await makeStore()
    let note = try await addNote("initial", to: store)
    let scope = testScope(account: "ck-partial-reconciliation")
    let coordinator = RecordingCoordinator(reports: [
      .successfulFixture,
      ShuffleNoteSyncRunReport(
        acknowledgedGenerations: [:],
        failedDocumentIDs: [note.id],
        quarantinedDocumentIDs: [],
        pagesFetched: 0,
        subscriptionReady: true
      ),
      .successfulFixture,
    ])
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForSync(controller)
    let firstSync = try XCTUnwrap(controller.lastSyncedAt)
    let session = store.session(for: note)
    store.updateDraft("partial failure", sessionID: session)
    store.autosaveController.tick()
    try await waitForSync(after: firstSync, controller: controller)
    XCTAssertEqual(controller.lastResult?.failedDocumentIDs, [note.id])
    XCTAssertEqual(coordinator.callCount, 2)
    XCTAssertNotNil(controller.lastError)

    store.updateDraft("retry at the next tick", sessionID: session)
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(coordinator.callCount, 2, "Partial failure must not schedule an immediate retry")
    let partialSync = try XCTUnwrap(controller.lastSyncedAt)
    store.autosaveController.tick()
    try await waitForSync(after: partialSync, controller: controller)

    XCTAssertEqual(controller.lastResult?.failedDocumentIDs, [])
    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "retry at the next tick")
    XCTAssertEqual(coordinator.callCount, 3)
    XCTAssertNil(controller.lastError)
  }

  func testActivatedSyncAdmitsExistingLocalNoteWithoutFalseConflict() async throws {
    let store = try await makeStore()
    let note = try await addNote("기존 맥 노트", to: store)
    let scope = testScope(account: "ck-test")
    let coordinator = RecordingCoordinator()
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForSync(controller)

    XCTAssertEqual(store.notes.first(where: { $0.id == note.id })?.content, "기존 맥 노트")
    XCTAssertEqual(coordinator.callCount, 1)
    XCTAssertNotNil(controller.lastSyncedAt)
    XCTAssertNil(controller.lastError)
  }

  func testGloballyEnabledSyncAppliesRemoteProjection() async throws {
    let store = try await makeStore()
    let scope = testScope(account: "ck-projection")
    let coordinator = ProjectionCoordinator(scope: scope, documentID: "remote-note", text: "원격 노트")
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { repository, _ in
        coordinator.setRepository(repository)
        return coordinator
      }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForSync(controller)

    XCTAssertEqual(store.notes.map(\.id), ["remote-note"])
    XCTAssertEqual(store.notes.first?.content, "원격 노트")
    XCTAssertNil(controller.lastError)
    XCTAssertTrue(store.deletedNoteMarkers().isEmpty)
  }

  func testEnabledSyncWithoutCloudClientReportsCloudKitUnavailable() async throws {
    let store = try await makeStore()
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      clientFactory: { nil }
    )

    preferences.iCloudSyncEnabled = true
    controller.syncNow()

    XCTAssertFalse(controller.syncing)
    XCTAssertEqual(controller.lastError, "이 빌드에서는 iCloud CloudKit 동기화를 사용할 수 없습니다.")
  }

  func testLegacySeedConflictStopsBeforeApplyingProjection() async throws {
    let store = try await makeStore()
    let note = try await addNote("로컬 원본", to: store)
    let scope = testScope(account: "ck-seed-conflict")
    try await store.withSyncRepositoryForTesting { repository in
      _ = try repository.createDocument(scope: scope, id: note.id, text: "다른 계정 원본", context: "remote-fixture")
    }
    let coordinator = RecordingCoordinator()
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForSync(controller)

    XCTAssertEqual(controller.lastError?.contains("검토"), true)
    XCTAssertEqual(coordinator.callCount, 1)
    XCTAssertNotNil(controller.lastSyncedAt)
    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "로컬 원본")
    let accountText = try await store.withSyncRepositoryForTesting { repository in
      try repository.storedDocument(scope: scope, id: note.id).text
    }
    XCTAssertEqual(accountText, "다른 계정 원본")
  }

  func testLocalEditDuringSyncAwaitIsPreservedByProjectionSnapshot() async throws {
    let store = try await makeStore()
    let note = try await addNote("initial local", to: store)
    let scope = testScope(account: "ck-edit-during-sync")
    let gate = SyncCallGate()
    let coordinator = BlockingCoordinator(gate: gate, blockOnCall: 2)
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForSync(controller)
    let initialSync = try XCTUnwrap(controller.lastSyncedAt)
    controller.syncNow()
    await gate.waitUntilEntered()

    try await store.withSyncRepositoryForTesting { repository in
      _ = try repository.editDocument(scope: scope, id: note.id, text: "remote during await", context: "remote-fixture")
    }
    let session = store.session(for: note)
    store.updateDraft("local edit during await", sessionID: session)
    store.autosaveController.tick()
    try await waitForNoteContent("local edit during await", noteID: note.id, store: store)
    await gate.release()

    _ = try await waitForSync(after: initialSync, controller: controller)
    try await waitForCoordinatorCalls(3, coordinator: coordinator)
    await waitUntilNotSyncing(controller)

    let accountText = try await store.withSyncRepositoryForTesting { repository in
      try repository.storedDocument(scope: scope, id: note.id).text
    }
    XCTAssertTrue(store.fetchNote(id: note.id)?.content.contains("local edit during await") == true)
    XCTAssertTrue(store.fetchNote(id: note.id)?.content.contains("remote during await") == true)
    XCTAssertTrue(accountText.contains("remote during await"))
    XCTAssertTrue(accountText.contains("local edit during await"))
    XCTAssertNil(controller.lastError)
  }

  func testStaleScopeEpochCannotApplyAnInFlightProjection() async throws {
    let store = try await makeStore()
    let note = try await addNote("local before epoch change", to: store)
    let scope = testScope(account: "ck-stale-epoch")
    let gate = SyncCallGate()
    let coordinator = BlockingCoordinator(gate: gate, blockOnCall: 1)
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    await gate.waitUntilEntered()
    try await store.withSyncRepositoryForTesting { repository in
      _ = try repository.editDocument(scope: scope, id: note.id, text: "stale in-flight projection", context: "remote-fixture")
      try repository.setAccountEpoch(1, scope: scope)
    }
    await gate.release()
    try await waitForSync(controller)

    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "local before epoch change")
    let accountText = try await store.withSyncRepositoryForTesting { repository in
      try repository.storedDocument(scope: scope, id: note.id).text
    }
    XCTAssertEqual(accountText, "stale in-flight projection")
    XCTAssertNil(controller.lastError)
  }

  private func makeStore() async throws -> NoteStore {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("ShuffleNoteCloudSync-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    let store = NoteStore(databaseURL: directory.appendingPathComponent("shufflenote-test.db"))
    try await store.ensureReady()
    return store
  }

  private func addNote(_ content: String, to store: NoteStore) async throws -> Note {
    let note = await store.addNote(content: content)
    return try XCTUnwrap(note)
  }

  private func makePreferences() -> AppPreferences {
    let defaultsName = "CloudSyncControllerTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsName)!
    addTeardownBlock { defaults.removePersistentDomain(forName: defaultsName) }
    return AppPreferences(defaults: defaults)
  }

  private func waitForSync(_ controller: CloudSyncController) async throws {
    for _ in 0..<500 {
      if controller.lastSyncedAt != nil || controller.lastError != nil { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("cloud sync did not finish")
  }

  @discardableResult
  private func waitForSync(after date: Date, controller: CloudSyncController) async throws -> Date {
    for _ in 0..<500 {
      if let lastSyncedAt = controller.lastSyncedAt, lastSyncedAt > date { return lastSyncedAt }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("cloud sync did not finish after the requested trigger")
    return controller.lastSyncedAt ?? date
  }

  private func waitForCoordinatorCalls(_ count: Int, coordinator: FailingCoordinator) async throws {
    for _ in 0..<500 {
      if coordinator.callCount >= count { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("coordinator did not receive the requested number of calls")
  }

  private func waitForCoordinatorCalls(_ count: Int, coordinator: RecordingCoordinator) async throws {
    for _ in 0..<500 {
      if coordinator.callCount >= count { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("coordinator did not receive the requested number of calls")
  }

  private func waitForCoordinatorCalls(_ count: Int, coordinator: BlockingCoordinator) async throws {
    for _ in 0..<500 {
      if coordinator.callCount >= count { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("coordinator did not receive the requested number of calls")
  }

  private func waitUntilNotSyncing(_ controller: CloudSyncController) async {
    for _ in 0..<500 {
      if !controller.syncing { return }
      try? await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("cloud sync remained active after its requested trigger")
  }

  private func waitForFailedSync(_ controller: CloudSyncController) async throws {
    for _ in 0..<500 {
      if !controller.syncing, controller.lastError != nil { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("cloud sync did not report the fixture failure")
  }

  private func waitForNoteContent(_ content: String, noteID: String, store: NoteStore) async throws {
    for _ in 0..<500 {
      if store.fetchNote(id: noteID)?.content == content { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("local worker did not publish the expected note content")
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

private final class FailingCoordinator: MacSyncCoordinating, @unchecked Sendable {
  private let lock = NSLock()
  private var calls = 0
  var callCount: Int { lock.withLock { calls } }

  func synchronize(expectedScope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
    lock.withLock { calls += 1 }
    throw FixtureSyncError.failed
  }

  private enum FixtureSyncError: LocalizedError {
    case failed
    var errorDescription: String? { "fixture sync failed" }
  }
}

private final class RecordingCoordinator: MacSyncCoordinating, @unchecked Sendable {
  private let lock = NSLock()
  private var calls = 0
  private let reports: [ShuffleNoteSyncRunReport]
  var callCount: Int { lock.withLock { calls } }

  init(reports: [ShuffleNoteSyncRunReport] = [.successfulFixture]) { self.reports = reports }

  func synchronize(expectedScope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
    let index = lock.withLock { () -> Int in
      calls += 1
      return calls - 1
    }
    return reports[min(index, reports.count - 1)]
  }
}

private final class MockSyncClient: ShuffleNoteSyncCloudClient, MacCloudAccountClient, @unchecked Sendable {
  let scope: ShuffleNoteSyncScope
  init(scope: ShuffleNoteSyncScope) { self.scope = scope }
  func currentAccount() async throws -> ShuffleNoteSyncCloudAccount { ShuffleNoteSyncCloudAccount(scope: scope) }
  func ensureZone(scope: ShuffleNoteSyncScope, allowCreate: Bool) async throws {}
  func ensureSubscription(scope: ShuffleNoteSyncScope) async throws {}
  func fetchRecord(scope: ShuffleNoteSyncScope, documentID: String) async throws -> ShuffleNoteSyncCloudRecord? { nil }
  func fetchChanges(scope: ShuffleNoteSyncScope, after tokenData: Data?) async throws -> ShuffleNoteSyncCloudPage {
    ShuffleNoteSyncCloudPage(records: [], nextToken: nil, moreComing: false)
  }
  func save(_ portable: ShuffleNoteSyncCloudRecord, scope: ShuffleNoteSyncScope, policy: ShuffleNoteSyncSavePolicy) async throws -> ShuffleNoteSyncCloudRecord { portable }
}

private actor SyncCallGate {
  private var entered = false
  private var released = false
  private var enteredContinuation: CheckedContinuation<Void, Never>?
  private var releaseContinuation: CheckedContinuation<Void, Never>?

  func pause() async {
    guard !released else { return }
    entered = true
    enteredContinuation?.resume()
    enteredContinuation = nil
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      if released { continuation.resume() }
      else { releaseContinuation = continuation }
    }
  }

  func waitUntilEntered() async {
    if entered { return }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in enteredContinuation = continuation }
  }

  func release() {
    released = true
    releaseContinuation?.resume()
    releaseContinuation = nil
  }
}

private final class BlockingCoordinator: MacSyncCoordinating, @unchecked Sendable {
  private let lock = NSLock()
  private var calls = 0
  private let gate: SyncCallGate
  private let blockOnCall: Int
  var callCount: Int { lock.withLock { calls } }

  init(gate: SyncCallGate, blockOnCall: Int) {
    self.gate = gate
    self.blockOnCall = blockOnCall
  }

  func synchronize(expectedScope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
    let call = lock.withLock { () -> Int in
      calls += 1
      return calls
    }
    if call == blockOnCall { await gate.pause() }
    return .successfulFixture
  }
}

private final class ProjectionCoordinator: MacSyncCoordinating, @unchecked Sendable {
  private let lock = NSLock()
  private var repository: ShuffleNoteSyncRepository?
  private let scope: ShuffleNoteSyncScope
  private let documentID: String
  private let text: String

  init(scope: ShuffleNoteSyncScope, documentID: String, text: String) {
    self.scope = scope
    self.documentID = documentID
    self.text = text
  }

  func setRepository(_ value: ShuffleNoteSyncRepository) { lock.withLock { repository = value } }

  func synchronize(expectedScope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
    let repository = lock.withLock { repository }
    _ = try repository?.createDocument(scope: scope, id: documentID, text: text, context: "test-remote")
    return ShuffleNoteSyncRunReport(
      acknowledgedGenerations: [:],
      failedDocumentIDs: [],
      quarantinedDocumentIDs: [],
      pagesFetched: 1,
      subscriptionReady: true
    )
  }
}

private extension ShuffleNoteSyncRunReport {
  static let successfulFixture = ShuffleNoteSyncRunReport(
    acknowledgedGenerations: [:],
    failedDocumentIDs: [],
    quarantinedDocumentIDs: [],
    pagesFetched: 0,
    subscriptionReady: true
  )
}
