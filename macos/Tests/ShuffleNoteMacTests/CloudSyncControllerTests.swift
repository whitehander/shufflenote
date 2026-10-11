import ShuffleNoteSyncCore
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class CloudSyncControllerTests: XCTestCase {
  func testLocalEditSchedulesFiveSecondIdleReconciliation() async throws {
    let store = makeStore()
    let scope = testScope(account: "ck-idle-reconciliation")
    let client = MockSyncClient(scope: scope)
    let scheduler = VirtualCloudReconciliationScheduler()
    let coordinator = RecordingCoordinator()
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      now: { scheduler.now },
      schedule: { scheduler.schedule(after: $0, action: $1) },
      clientFactory: { client },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForSync(controller)
    _ = try XCTUnwrap(store.addNote(content: "첫 로컬 편집"))

    XCTAssertEqual(scheduler.pendingDelays, [5])
    let syncBeforeReconciliation = try XCTUnwrap(controller.lastSyncedAt)
    scheduler.fireNext()
    try await waitForCoordinatorCalls(2, coordinator: coordinator)
    try await waitForSync(after: syncBeforeReconciliation, controller: controller)
    XCTAssertTrue(scheduler.pendingDelays.isEmpty)
  }

  func testContinuousLocalEditsUseThirtySecondMaximumReconciliationDelay() async throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "initial"))
    let scope = testScope(account: "ck-max-reconciliation")
    let client = MockSyncClient(scope: scope)
    let scheduler = VirtualCloudReconciliationScheduler()
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      now: { scheduler.now },
      schedule: { scheduler.schedule(after: $0, action: $1) },
      clientFactory: { client },
      coordinatorFactory: { _, _ in RecordingCoordinator() }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForSync(controller)
    XCTAssertTrue(store.updateNote(id: note.id, content: "edit-0"))
    XCTAssertEqual(scheduler.pendingDelays.last, 5)

    for elapsed in stride(from: 4.0, through: 28.0, by: 4.0) {
      scheduler.advance(by: 4)
      XCTAssertTrue(store.updateNote(id: note.id, content: "edit-\(Int(elapsed))"))
    }

    XCTAssertEqual(scheduler.pendingDelays.last ?? -1, 2, accuracy: 0.001)
  }

  func testFailedLocalReconciliationWaitsForAnotherExplicitTrigger() async throws {
    let store = makeStore()
    let scope = testScope(account: "ck-failed-reconciliation")
    let scheduler = VirtualCloudReconciliationScheduler()
    let coordinator = FailingCoordinator()
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      now: { scheduler.now },
      schedule: { scheduler.schedule(after: $0, action: $1) },
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForCoordinatorCalls(1, coordinator: coordinator)
    try await waitForFailedSync(controller)
    _ = try XCTUnwrap(store.addNote(content: "retry later"))
    XCTAssertEqual(scheduler.pendingDelays, [5])

    scheduler.fireNext()
    try await waitForCoordinatorCalls(2, coordinator: coordinator)
    try await waitForFailedSync(controller)

    XCTAssertTrue(scheduler.pendingDelays.isEmpty)
    XCTAssertEqual(store.notes.first?.content, "retry later")
  }

  func testPartialCoordinatorFailureKeepsLocalBatchDeferredUntilNextRun() async throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "initial"))
    let scope = testScope(account: "ck-partial-reconciliation")
    let scheduler = VirtualCloudReconciliationScheduler()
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
      now: { scheduler.now },
      schedule: { scheduler.schedule(after: $0, action: $1) },
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForSync(controller)
    XCTAssertTrue(store.updateNote(id: note.id, content: "partial failure"))
    XCTAssertEqual(scheduler.pendingDelays, [5])

    let firstSync = try XCTUnwrap(controller.lastSyncedAt)
    controller.syncNow()
    try await waitForSync(after: firstSync, controller: controller)
    XCTAssertEqual(controller.lastResult?.failedDocumentIDs, [note.id])
    XCTAssertTrue(scheduler.pendingDelays.isEmpty)

    XCTAssertTrue(store.updateNote(id: note.id, content: "still dirty"))
    XCTAssertTrue(scheduler.pendingDelays.isEmpty, "partial failure must defer local retries")

    let partialSync = try XCTUnwrap(controller.lastSyncedAt)
    controller.syncNow()
    try await waitForSync(after: partialSync, controller: controller)
    XCTAssertEqual(controller.lastResult?.failedDocumentIDs, [])
    XCTAssertTrue(scheduler.pendingDelays.isEmpty)
  }

  func testActivatedSyncAdmitsExistingLocalNoteWithoutFalseConflict() async throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "기존 맥 노트"))
    let scope = testScope(account: "ck-test")
    let client = MockSyncClient(scope: scope)
    let coordinator = RecordingCoordinator()
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      clientFactory: { client },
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
    let store = makeStore()
    let scope = testScope(account: "ck-projection")
    let client = MockSyncClient(scope: scope)
    let coordinator = ProjectionCoordinator(scope: scope, documentID: "remote-note", text: "원격 노트")
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      clientFactory: { client },
      coordinatorFactory: { repository, _ in
        coordinator.repository = repository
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

  func testEnabledSyncWithoutCloudClientReportsCloudKitUnavailable() {
    let store = makeStore()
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

  func testLegacySeedConflictStopsBeforeCoordinatorAndPreservesBothScopes() async throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "로컬 원본"))
    let scope = testScope(account: "ck-seed-conflict")
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    _ = try repository.createDocument(scope: scope, id: note.id, text: "다른 계정 원본", context: "remote-fixture")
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
    XCTAssertEqual(store.notes.first(where: { $0.id == note.id })?.content, "로컬 원본")
    XCTAssertEqual(try repository.storedDocument(scope: scope, id: note.id).text, "다른 계정 원본")
  }

  func testLocalEditDuringSyncAwaitIsPreservedByProjectionSnapshot() async throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "initial local"))
    let scope = testScope(account: "ck-edit-during-sync")
    let repository = try XCTUnwrap(store.syncRepositoryForCoordinator)
    let scheduler = VirtualCloudReconciliationScheduler()
    let injectRemoteOnce = MainActorOneShot()
    let coordinator = RecordingCoordinator {
      guard injectRemoteOnce.consume() else { return }
      _ = try? repository.editDocument(scope: scope, id: note.id, text: "remote during await", context: "remote-fixture")
      scheduler.advance(by: 1)
      store.updateNote(id: note.id, content: "local edit during await")
    }
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      migrationApproved: { true },
      now: { scheduler.now },
      schedule: { scheduler.schedule(after: $0, action: $1) },
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    try await waitForSync(controller)

    XCTAssertEqual(store.notes.first(where: { $0.id == note.id })?.content, "local edit during await")
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: note.id).text, "local edit during await")
    XCTAssertEqual(scheduler.pendingDelays, [5])
    let lastSyncBeforeNextRun = try XCTUnwrap(controller.lastSyncedAt)
    controller.syncNow()
    try await waitForSync(after: lastSyncBeforeNextRun, controller: controller)
    let accountText = try repository.storedDocument(scope: scope, id: note.id).text
    XCTAssertTrue(accountText.contains("remote during await"))
    XCTAssertTrue(accountText.contains("local edit during await"))
    XCTAssertNil(controller.lastError)
  }

  private func makeStore() -> NoteStore {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    return NoteStore(databaseURL: databaseURL)
  }

  private func makePreferences() -> AppPreferences {
    let defaultsName = "CloudSyncControllerTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsName)!
    addTeardownBlock {
      defaults.removePersistentDomain(forName: defaultsName)
    }
    return AppPreferences(defaults: defaults)
  }

  private func waitForSync(_ controller: CloudSyncController) async throws {
    for _ in 0..<100 {
      if controller.lastSyncedAt != nil || controller.lastError != nil {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("cloud sync did not finish")
  }

  private func waitForSync(after date: Date, controller: CloudSyncController) async throws {
    for _ in 0..<100 {
      if let lastSyncedAt = controller.lastSyncedAt, lastSyncedAt > date {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("cloud sync did not finish after the requested trigger")
  }

  private func waitForCoordinatorCalls(_ count: Int, coordinator: FailingCoordinator) async throws {
    for _ in 0..<100 {
      if coordinator.callCount >= count { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("coordinator did not receive the requested number of calls")
  }

  private func waitForCoordinatorCalls(_ count: Int, coordinator: RecordingCoordinator) async throws {
    for _ in 0..<100 {
      if coordinator.callCount >= count { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("coordinator did not receive the requested number of calls")
  }

  private func waitForFailedSync(_ controller: CloudSyncController) async throws {
    for _ in 0..<100 {
      if !controller.syncing, controller.lastError != nil { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("cloud sync did not report the fixture failure")
  }

  private func testScope(account: String) -> ShuffleNoteSyncScope {
    ShuffleNoteSyncScope(
      container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
      environment: "development",
      accountScope: account,
      zone: ShuffleNoteSyncCloudKitContract.zoneName
    )
  }

  private func localScope() -> ShuffleNoteSyncScope {
    ShuffleNoteSyncScope.local(
      container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
      zone: ShuffleNoteSyncCloudKitContract.zoneName
    )
  }
}

@MainActor
private final class VirtualCloudReconciliationScheduler {
  private(set) var now = Date(timeIntervalSince1970: 1_800_000_000)
  private var jobs: [Job] = []

  var pendingDelays: [TimeInterval] {
    jobs.filter { !$0.cancelled }.map(\.delay)
  }

  func advance(by interval: TimeInterval) {
    now = now.addingTimeInterval(interval)
  }

  func fireNext() {
    guard let index = jobs.firstIndex(where: { !$0.cancelled }) else { return }
    let job = jobs.remove(at: index)
    job.cancelled = true
    now = now.addingTimeInterval(job.delay)
    job.action()
  }

  func schedule(after delay: TimeInterval, action: @escaping @MainActor () -> Void) -> () -> Void {
    let job = Job(delay: delay, action: action)
    jobs.append(job)
    return { job.cancelled = true }
  }

  private final class Job {
    let delay: TimeInterval
    let action: @MainActor () -> Void
    var cancelled = false

    init(delay: TimeInterval, action: @escaping @MainActor () -> Void) {
      self.delay = delay
      self.action = action
    }
  }
}

@MainActor
private final class MainActorOneShot {
  private var consumed = false

  func consume() -> Bool {
    guard !consumed else { return false }
    consumed = true
    return true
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

private final class MockSyncClient: ShuffleNoteSyncCloudClient, MacCloudAccountClient, @unchecked Sendable {
  let scope: ShuffleNoteSyncScope

  init(scope: ShuffleNoteSyncScope) {
    self.scope = scope
  }

  func currentAccount() async throws -> ShuffleNoteSyncCloudAccount {
    ShuffleNoteSyncCloudAccount(scope: scope)
  }

  func ensureZone(scope: ShuffleNoteSyncScope, allowCreate: Bool) async throws {}
  func ensureSubscription(scope: ShuffleNoteSyncScope) async throws {}
  func fetchRecord(scope: ShuffleNoteSyncScope, documentID: String) async throws -> ShuffleNoteSyncCloudRecord? { nil }
  func fetchChanges(scope: ShuffleNoteSyncScope, after tokenData: Data?) async throws -> ShuffleNoteSyncCloudPage {
    ShuffleNoteSyncCloudPage(records: [], nextToken: nil, moreComing: false)
  }
  func save(_ portable: ShuffleNoteSyncCloudRecord, scope: ShuffleNoteSyncScope, policy: ShuffleNoteSyncSavePolicy) async throws -> ShuffleNoteSyncCloudRecord {
    portable
  }
}

private final class RecordingCoordinator: MacSyncCoordinating, @unchecked Sendable {
  private let lock = NSLock()
  private var calls = 0
  private let beforeReturn: (@MainActor @Sendable () -> Void)?
  private let reports: [ShuffleNoteSyncRunReport]

  init(
    beforeReturn: (@MainActor @Sendable () -> Void)? = nil,
    reports: [ShuffleNoteSyncRunReport] = [.successfulFixture]
  ) {
    self.beforeReturn = beforeReturn
    self.reports = reports
  }

  var callCount: Int {
    lock.withLock { calls }
  }

  func synchronize(expectedScope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
    let callIndex = lock.withLock { () -> Int in
      calls += 1
      return calls - 1
    }
    await beforeReturn?()
    return reports[min(callIndex, reports.count - 1)]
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

private final class ProjectionCoordinator: MacSyncCoordinating, @unchecked Sendable {
  var repository: ShuffleNoteSyncRepository?
  private let scope: ShuffleNoteSyncScope
  private let documentID: String
  private let text: String

  init(scope: ShuffleNoteSyncScope, documentID: String, text: String) {
    self.scope = scope
    self.documentID = documentID
    self.text = text
  }

  func synchronize(expectedScope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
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
