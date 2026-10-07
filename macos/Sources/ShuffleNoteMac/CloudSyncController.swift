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

@MainActor
final class CloudSyncController: ObservableObject {
  static let reconciliationDelay: TimeInterval = 1
  static let activeReconciliationInterval: TimeInterval = 15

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
  private var coordinator: (any MacSyncCoordinating)?
  private var timer: Timer?
  private var pendingWorkItem: DispatchWorkItem?
  private var activeSyncTask: Task<Void, Never>?
  private var pendingSync = false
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

    preferences.$iCloudSyncEnabled
      .removeDuplicates()
      .sink { [weak self] enabled in
        self?.setSyncEnabled(enabled)
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: .noteStoreLocalNotesDidChange)
      .sink { [weak self] _ in
        self?.scheduleReconciliation()
      }
      .store(in: &cancellables)

    if preferences.iCloudSyncEnabled {
      setSyncEnabled(true)
    }
  }

  func syncNow() {
    pendingWorkItem?.cancel()
    pendingWorkItem = nil

    guard migrationApproved() else {
      pendingSync = false
      syncing = false
      lastError = ShuffleNoteSyncMigrationSafety.holdMessage
      return
    }

    guard preferences.iCloudSyncEnabled else {
      pendingSync = false
      return
    }

    guard resolvedClient() != nil else {
      pendingSync = false
      syncing = false
      lastError = "이 빌드에서는 iCloud CloudKit 동기화를 사용할 수 없습니다."
      return
    }

    if activeSyncTask != nil {
      pendingSync = true
      return
    }

    activeSyncTask = Task { [weak self] in
      await self?.runSyncLoop()
    }
  }

  func applicationDidBecomeActive() {
    syncNow()
  }

  func receivedPushHint() {
    syncNow()
  }

  private func setSyncEnabled(_ enabled: Bool) {
    pendingWorkItem?.cancel()
    pendingWorkItem = nil

    if enabled {
      guard migrationApproved() else {
        timer?.invalidate()
        timer = nil
        pendingSync = false
        syncing = false
        lastError = ShuffleNoteSyncMigrationSafety.holdMessage
        return
      }
      guard resolvedClient() != nil else {
        timer?.invalidate()
        timer = nil
        pendingSync = false
        syncing = false
        lastError = "이 빌드에서는 iCloud CloudKit 동기화를 사용할 수 없습니다."
        return
      }
      ensureTimer()
      syncNow()
    } else {
      timer?.invalidate()
      timer = nil
      pendingSync = false
      lastError = nil
    }
  }

  private func resolvedClient() -> (any ShuffleNoteSyncCloudClient & MacCloudAccountClient)? {
    if let client {
      return client
    }

    guard let client = clientFactory() else {
      return nil
    }

    self.client = client
    return client
  }

  private func resolvedCoordinator(client: any ShuffleNoteSyncCloudClient) -> (any MacSyncCoordinating)? {
    if let coordinator {
      return coordinator
    }

    guard let repository = store.syncRepositoryForCoordinator else {
      return nil
    }

    let coordinator = coordinatorFactory(repository, client)
    self.coordinator = coordinator
    return coordinator
  }

  private func scheduleReconciliation() {
    guard preferences.iCloudSyncEnabled, migrationApproved() else {
      return
    }

    pendingWorkItem?.cancel()
    let workItem = DispatchWorkItem { [weak self] in
      self?.pendingWorkItem = nil
      self?.syncNow()
    }
    pendingWorkItem = workItem
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.reconciliationDelay, execute: workItem)
  }

  private func ensureTimer() {
    guard timer == nil else {
      return
    }

    timer = Timer.scheduledTimer(withTimeInterval: Self.activeReconciliationInterval, repeats: true) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.syncNow()
      }
    }
  }

  private func runSyncLoop() async {
    defer {
      activeSyncTask = nil
      if !preferences.iCloudSyncEnabled {
        pendingSync = false
      }
    }

    repeat {
      pendingSync = false
      syncing = true
      lastError = nil

      do {
        guard let client = resolvedClient(),
              let coordinator = resolvedCoordinator(client: client) else {
          throw NoteStoreSyncBridgeError.repositoryUnavailable("SyncCore repository unavailable")
        }

        let account = try await client.currentAccount()
        try store.prepareForSync(scope: account.scope)
        let localDocumentsAtSyncStart = try store.captureLocalSyncDocuments()
        let persistedEpoch = try store.accountEpoch(for: account.scope)
        let epoch = max(1, persistedEpoch)
        let report = try await coordinator.synchronize(expectedScope: account.scope, accountEpoch: epoch)
        try store.applySyncProjection(
          scope: account.scope,
          localDocumentsAtSyncStart: localDocumentsAtSyncStart
        )
        lastResult = MacSyncRunSummary(
          acknowledgedDocumentCount: report.acknowledgedGenerations.count,
          failedDocumentIDs: report.failedDocumentIDs,
          quarantinedDocumentIDs: report.quarantinedDocumentIDs,
          pagesFetched: report.pagesFetched,
          subscriptionReady: report.subscriptionReady
        )
        lastSyncedAt = Date()
        lastError = store.syncBridgeError
        syncing = false
      } catch {
        lastError = error.localizedDescription
        syncing = false
        return
      }
    } while pendingSync && preferences.iCloudSyncEnabled
  }
}
