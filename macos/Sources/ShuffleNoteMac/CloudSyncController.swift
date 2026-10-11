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
  static let reconciliationDelay: TimeInterval = 5
  static let activeReconciliationInterval: TimeInterval = 15
  static let maxLocalReconciliationDelay: TimeInterval = 30

  @Published private(set) var syncing = false
  @Published private(set) var lastSyncedAt: Date?
  @Published private(set) var lastError: String?
  @Published private(set) var lastResult: MacSyncRunSummary?

  private let store: NoteStore
  private let preferences: AppPreferences
  private let migrationApproved: @Sendable () -> Bool
  private let now: () -> Date
  private let schedule: (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void
  private let clientFactory: @Sendable () -> (any ShuffleNoteSyncCloudClient & MacCloudAccountClient)?
  private let coordinatorFactory: @Sendable (ShuffleNoteSyncRepository, any ShuffleNoteSyncCloudClient) -> any MacSyncCoordinating
  private var client: (any ShuffleNoteSyncCloudClient & MacCloudAccountClient)?
  private var coordinator: (any MacSyncCoordinating)?
  private var timer: Timer?
  private var reconciliationCancellation: (() -> Void)?
  private var reconciliationToken: UInt64 = 0
  private var firstLocalChangeAt: Date?
  private var lastLocalChangeAt: Date?
  private var activeSyncStartedAt: Date?
  private var localRetryDeferred = false
  private var applyingRemoteProjection = false
  private var activeSyncTask: Task<Void, Never>?
  private var pendingSync = false
  private var cancellables: Set<AnyCancellable> = []

  init(
    store: NoteStore,
    preferences: AppPreferences,
    migrationApproved: @escaping @Sendable () -> Bool = { ShuffleNoteSyncMigrationSafety.cloudSyncApproved },
    now: @escaping () -> Date = { Date() },
    schedule: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = { delay, action in
      let work = DispatchWorkItem { Task { @MainActor in action() } }
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
      return { work.cancel() }
    },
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
    self.now = now
    self.schedule = schedule
    self.clientFactory = clientFactory
    self.coordinatorFactory = coordinatorFactory

    preferences.$iCloudSyncEnabled
      .removeDuplicates()
      .sink { [weak self] enabled in
        self?.setSyncEnabled(enabled)
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: .noteStoreLocalNotesDidChange, object: store)
      .sink { [weak self] _ in
        self?.scheduleReconciliation()
      }
      .store(in: &cancellables)

    if preferences.iCloudSyncEnabled {
      setSyncEnabled(true)
    }
  }

  func syncNow() {
    syncNow(enabled: preferences.iCloudSyncEnabled)
  }

  private func syncNow(enabled: Bool) {
    cancelScheduledReconciliation()
    localRetryDeferred = false

    guard migrationApproved() else {
      pendingSync = false
      syncing = false
      lastError = ShuffleNoteSyncMigrationSafety.holdMessage
      return
    }

    guard enabled else {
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
    cancelScheduledReconciliation()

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
      // Combine publishes from the property's willSet observer. Use the value
      // carried by the publisher because AppPreferences still exposes the old
      // value until its setter finishes.
      syncNow(enabled: true)
    } else {
      timer?.invalidate()
      timer = nil
      pendingSync = false
      firstLocalChangeAt = nil
      lastLocalChangeAt = nil
      localRetryDeferred = false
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
    guard !applyingRemoteProjection,
          preferences.iCloudSyncEnabled,
          migrationApproved() else {
      return
    }

    let changedAt = now()
    if firstLocalChangeAt == nil {
      firstLocalChangeAt = changedAt
    } else if let activeSyncStartedAt,
              let lastLocalChangeAt,
              lastLocalChangeAt <= activeSyncStartedAt {
      // Changes made while an older snapshot is in flight start a fresh
      // reconciliation batch, so an old 30-second deadline cannot fire now.
      firstLocalChangeAt = changedAt
    }
    lastLocalChangeAt = changedAt

    guard !localRetryDeferred else { return }
    scheduleLocalReconciliation()
  }

  private func scheduleLocalReconciliation() {
    guard let firstLocalChangeAt, let lastLocalChangeAt else { return }
    cancelScheduledReconciliation()

    let idleDeadline = lastLocalChangeAt.addingTimeInterval(Self.reconciliationDelay)
    let maximumDeadline = firstLocalChangeAt.addingTimeInterval(Self.maxLocalReconciliationDelay)
    let deadline = min(idleDeadline, maximumDeadline)
    let delay = max(0, deadline.timeIntervalSince(now()))
    let token = reconciliationToken
    reconciliationCancellation = schedule(delay) { [weak self] in
      guard let self, self.reconciliationToken == token else { return }
      self.reconciliationCancellation = nil
      self.syncNow()
    }
  }

  private func cancelScheduledReconciliation() {
    reconciliationCancellation?()
    reconciliationCancellation = nil
    reconciliationToken &+= 1
  }

  private func finishLocalChanges(atSyncStart syncStart: Date) {
    guard let lastLocalChangeAt else { return }
    guard lastLocalChangeAt <= syncStart else {
      localRetryDeferred = false
      if reconciliationCancellation == nil {
        scheduleLocalReconciliation()
      }
      return
    }

    firstLocalChangeAt = nil
    self.lastLocalChangeAt = nil
    localRetryDeferred = false
    cancelScheduledReconciliation()
  }

  private func deferLocalRetryAfterFailure(previousFirstChangeAt: Date?) {
    guard firstLocalChangeAt != nil else { return }
    if let previousFirstChangeAt {
      firstLocalChangeAt = min(firstLocalChangeAt ?? previousFirstChangeAt, previousFirstChangeAt)
    }
    localRetryDeferred = true
    cancelScheduledReconciliation()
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
      activeSyncStartedAt = nil
      if !preferences.iCloudSyncEnabled {
        pendingSync = false
      }
    }

    repeat {
      pendingSync = false
      syncing = true
      lastError = nil
      let syncStartedAt = now()
      let firstLocalChangeAtAtSyncStart = firstLocalChangeAt
      activeSyncStartedAt = syncStartedAt

      do {
        guard let client = resolvedClient(),
              let coordinator = resolvedCoordinator(client: client) else {
          throw NoteStoreSyncBridgeError.repositoryUnavailable("SyncCore repository unavailable")
        }

        let account = try await client.currentAccount()
        try store.flushPendingSyncEdits()
        try store.prepareForSync(scope: account.scope)
        let preparationError = store.syncBridgeError
        let localDocumentsAtSyncStart = try store.captureLocalSyncDocuments()
        let persistedEpoch = try store.accountEpoch(for: account.scope)
        let epoch = max(1, persistedEpoch)
        let report = try await coordinator.synchronize(expectedScope: account.scope, accountEpoch: epoch)
        try store.flushPendingSyncEdits()
        applyingRemoteProjection = true
        try store.applySyncProjection(
          scope: account.scope,
          localDocumentsAtSyncStart: localDocumentsAtSyncStart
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
        lastError = store.syncBridgeError ?? preparationError
        syncing = false
        if report.failedDocumentIDs.isEmpty {
          finishLocalChanges(atSyncStart: syncStartedAt)
        } else {
          // A coordinator can complete the pass while individual documents
          // remain unsynced. Keep the local batch dirty and let the existing
          // 15-second reconciliation (or an explicit trigger) retry it.
          deferLocalRetryAfterFailure(previousFirstChangeAt: firstLocalChangeAtAtSyncStart)
        }
      } catch {
        applyingRemoteProjection = false
        lastError = error.localizedDescription
        syncing = false
        deferLocalRetryAfterFailure(previousFirstChangeAt: firstLocalChangeAtAtSyncStart)
        return
      }
    } while pendingSync && preferences.iCloudSyncEnabled
  }
}
