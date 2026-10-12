import Combine
import Foundation
import ShuffleNoteSyncCore

protocol MacCloudAccountClient: AnyObject, Sendable {
  func currentAccount() async throws -> ShuffleNoteSyncCloudAccount
}

extension ShuffleNoteCloudKitClient: MacCloudAccountClient {}

protocol MacSyncCoordinating: Sendable {
  func synchronize(expectedScope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport
}

extension ShuffleNoteSyncCoordinator: MacSyncCoordinating {}

struct MacSyncRunSummary: Equatable {
  let acknowledgedDocumentCount: Int
  let failedDocumentIDs: [String]
  let quarantinedDocumentIDs: [String]
  let pagesFetched: Int
  let subscriptionReady: Bool
}

struct SyncLease: Sendable {
  let preparation: SyncPreparation
  private let coordinator: any MacSyncCoordinating

  init(preparation: SyncPreparation, coordinator: any MacSyncCoordinating) {
    self.preparation = preparation
    self.coordinator = coordinator
  }

  func synchronize() async throws -> ShuffleNoteSyncRunReport {
    try await coordinator.synchronize(
      expectedScope: preparation.scope,
      accountEpoch: preparation.accountEpoch
    )
  }
}

@MainActor
final class CloudSyncController: ObservableObject {
  @Published private(set) var syncing = false
  @Published private(set) var lastSyncedAt: Date?
  @Published private(set) var lastError: String?
  @Published private(set) var lastResult: MacSyncRunSummary?

  private let store: NoteStore
  private let preferences: AppPreferences
  private let migrationApproved: @Sendable () -> Bool
  private let clientFactory: @Sendable () -> (any ShuffleNoteSyncCloudClient & MacCloudAccountClient)?
  private let coordinatorFactory: @Sendable (ShuffleNoteSyncRepository, any ShuffleNoteSyncCloudClient) -> any MacSyncCoordinating
  private var client: (any ShuffleNoteSyncCloudClient & MacCloudAccountClient)?
  private var activeSyncTask: Task<Void, Never>?
  private var pendingSync = false
  private var applyingRemoteProjection = false
  private var cancellables: Set<AnyCancellable> = []

  init(
    store: NoteStore,
    preferences: AppPreferences,
    migrationApproved: @escaping @Sendable () -> Bool = { ShuffleNoteSyncMigrationSafety.cloudSyncApproved },
    clientFactory: @escaping @Sendable () -> (any ShuffleNoteSyncCloudClient & MacCloudAccountClient)? = {
      ShuffleNoteCloudKitClient(environment: .development)
    },
    coordinatorFactory: @escaping @Sendable (ShuffleNoteSyncRepository, any ShuffleNoteSyncCloudClient) -> any MacSyncCoordinating = { repository, client in
      ShuffleNoteSyncCoordinator(repository: repository, client: client, actorContext: "macos-app")
    }
  ) {
    self.store = store
    self.preferences = preferences
    self.migrationApproved = migrationApproved
    self.clientFactory = clientFactory
    self.coordinatorFactory = coordinatorFactory
    store.autosaveController.didCompleteTick = { [weak self] in self?.syncNow() }

    preferences.$iCloudSyncEnabled
      .removeDuplicates()
      .sink { [weak self] enabled in self?.setSyncEnabled(enabled) }
      .store(in: &cancellables)

    if preferences.iCloudSyncEnabled { setSyncEnabled(true) }
  }

  func syncNow() {
    syncNow(enabled: preferences.iCloudSyncEnabled)
  }

  private func syncNow(enabled: Bool) {
    guard migrationApproved() else {
      lastError = ShuffleNoteSyncMigrationSafety.holdMessage
      pendingSync = false
      return
    }
    guard enabled else { return }
    guard resolvedClient() != nil else {
      lastError = "이 빌드에서는 iCloud CloudKit 동기화를 사용할 수 없습니다."
      return
    }
    if activeSyncTask != nil { pendingSync = true; return }
    activeSyncTask = Task { [weak self] in await self?.runSyncLoop() }
  }

  func applicationDidBecomeActive() {
    Task { [weak self] in
      guard let self else { return }
      _ = await self.store.flushDraft()
      self.syncNow()
    }
  }

  func receivedPushHint() { syncNow() }

  private func setSyncEnabled(_ enabled: Bool) {
    guard enabled else { pendingSync = false; lastError = nil; return }
    guard migrationApproved() else { lastError = ShuffleNoteSyncMigrationSafety.holdMessage; return }
    syncNow(enabled: true)
  }

  private func resolvedClient() -> (any ShuffleNoteSyncCloudClient & MacCloudAccountClient)? {
    if let client { return client }
    guard let value = clientFactory() else { return nil }
    client = value
    return value
  }

  private func runSyncLoop() async {
    defer {
      activeSyncTask = nil
      if !preferences.iCloudSyncEnabled { pendingSync = false }
    }

    repeat {
      pendingSync = false
      syncing = true
      lastError = nil
      do {
        try await store.ensureReady()
        // A conflicted/failed editor session must not prevent unrelated
        // sessions that committed locally from being reconciled with iCloud.
        _ = await store.flushDraft()
        try await store.flushPendingSyncEdits()
        guard let client = resolvedClient() else {
          throw NoteStoreSyncBridgeError.repositoryUnavailable("iCloud CloudKit client unavailable")
        }
        let account = try await client.currentAccount()
        let prepared = try await store.prepareSync(
          scope: account.scope,
          client: client,
          coordinatorFactory: coordinatorFactory
        )
        store.publish(prepared.snapshot)
        let lease = prepared.value
        let report = try await lease.synchronize()
        applyingRemoteProjection = true
        try await store.applySyncProjection(
          scope: account.scope,
          expectedAccountEpoch: lease.preparation.accountEpoch,
          localDocumentsAtSyncStart: lease.preparation.localDocuments
        )
        applyingRemoteProjection = false
        lastResult = MacSyncRunSummary(
          acknowledgedDocumentCount: report.acknowledgedGenerations.count,
          failedDocumentIDs: report.failedDocumentIDs,
          quarantinedDocumentIDs: report.quarantinedDocumentIDs,
          pagesFetched: report.pagesFetched,
          subscriptionReady: report.subscriptionReady
        )
        lastSyncedAt = Date()
        lastError = store.syncBridgeError ?? lease.preparation.preparationError
        syncing = false
        if !report.failedDocumentIDs.isEmpty { lastError = "일부 메모를 동기화하지 못했습니다." }
      } catch {
        applyingRemoteProjection = false
        lastError = error.localizedDescription
        syncing = false
        return
      }
    } while pendingSync && preferences.iCloudSyncEnabled
  }
}
