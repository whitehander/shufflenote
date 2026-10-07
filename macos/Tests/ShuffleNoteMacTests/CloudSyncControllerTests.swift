import ShuffleNoteSyncCore
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class CloudSyncControllerTests: XCTestCase {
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
    controller.syncNow()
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
    controller.syncNow()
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
    controller.syncNow()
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
    let coordinator = RecordingCoordinator {
      _ = try? repository.editDocument(scope: scope, id: note.id, text: "remote during await", context: "remote-fixture")
      store.updateNote(id: note.id, content: "local edit during await")
    }
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      clientFactory: { MockSyncClient(scope: scope) },
      coordinatorFactory: { _, _ in coordinator }
    )

    preferences.iCloudSyncEnabled = true
    controller.syncNow()
    try await waitForSync(controller)

    XCTAssertEqual(store.notes.first(where: { $0.id == note.id })?.content, "local edit during await")
    XCTAssertEqual(try repository.storedDocument(scope: localScope(), id: note.id).text, "local edit during await")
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

  init(beforeReturn: (@MainActor @Sendable () -> Void)? = nil) {
    self.beforeReturn = beforeReturn
  }

  var callCount: Int {
    lock.withLock { calls }
  }

  func synchronize(expectedScope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
    lock.withLock { calls += 1 }
    await beforeReturn?()
    return ShuffleNoteSyncRunReport(
      acknowledgedGenerations: [:],
      failedDocumentIDs: [],
      quarantinedDocumentIDs: [],
      pagesFetched: 0,
      subscriptionReady: true
    )
  }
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
