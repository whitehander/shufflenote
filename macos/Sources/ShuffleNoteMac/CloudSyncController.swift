import Combine
import Foundation

@MainActor
final class CloudSyncController: ObservableObject {
  static let syncInterval: TimeInterval = 10

  @Published private(set) var syncing = false
  @Published private(set) var lastSyncedAt: Date?
  @Published private(set) var lastError: String?
  @Published private(set) var lastResult: CloudKitSyncReport?

  private let store: NoteStore
  private let preferences: AppPreferences
  private let serviceFactory: () -> (any CloudNoteSyncService)?
  private var service: (any CloudNoteSyncService)?
  private var timer: Timer?
  private var activeSyncTask: Task<Void, Never>?
  private var pendingSync = false
  private var cancellables: Set<AnyCancellable> = []

  init(
    store: NoteStore,
    preferences: AppPreferences,
    serviceFactory: @escaping () -> (any CloudNoteSyncService)? = { CloudDriveNoteSyncService.makeIfAvailable() }
  ) {
    self.store = store
    self.preferences = preferences
    self.serviceFactory = serviceFactory

    preferences.$iCloudSyncEnabled
      .removeDuplicates()
      .sink { [weak self] enabled in
        self?.setSyncEnabled(enabled)
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: .noteStoreLocalNotesDidChange)
      .sink { [weak self] _ in
        guard self?.preferences.iCloudSyncEnabled == true else {
          return
        }
        self?.ensureTimer()
      }
      .store(in: &cancellables)

    if preferences.iCloudSyncEnabled {
      setSyncEnabled(true)
    }
  }

  func syncNow() {
    guard preferences.iCloudSyncEnabled else {
      pendingSync = false
      return
    }

    guard let service = resolvedService() else {
      pendingSync = false
      syncing = false
      lastError = "iCloud Drive is not available in this build."
      return
    }

    if activeSyncTask != nil {
      pendingSync = true
      return
    }

    activeSyncTask = Task { [weak self, service] in
      await self?.runSyncLoop(service: service)
    }
  }

  private func setSyncEnabled(_ enabled: Bool) {
    if enabled {
      guard resolvedService() != nil else {
        timer?.invalidate()
        timer = nil
        pendingSync = false
        syncing = false
        lastError = "iCloud Drive is not available in this build."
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

  private func resolvedService() -> (any CloudNoteSyncService)? {
    if let service {
      return service
    }

    guard let service = serviceFactory() else {
      return nil
    }

    self.service = service
    return service
  }

  private func ensureTimer() {
    guard timer == nil else {
      return
    }

    timer = Timer.scheduledTimer(withTimeInterval: Self.syncInterval, repeats: true) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.syncNow()
      }
    }
  }

  private func runSyncLoop(service: any CloudNoteSyncService) async {
    defer {
      activeSyncTask = nil
      if !preferences.iCloudSyncEnabled {
        pendingSync = false
      }
    }

    repeat {
      pendingSync = false
      NotificationCenter.default.post(name: .cloudSyncWillBegin, object: self)
      syncing = true
      lastError = nil

      do {
        let report = try await service.syncNotes(
          localNotes: Self.syncableSnapshots(from: store.cloudNoteSnapshots()),
          deletedNotes: store.deletedNoteMarkers()
        )
        let latestDeletedNotes = store.deletedNoteMarkers()
        let retainedDeletedNoteIDSet = Set(
          CloudNoteDeletionProtection.retainedDeletedNoteIDs(
            from: latestDeletedNotes,
            clearedDeletedNoteIDs: report.clearedDeletedNoteIDs
          )
        )
        let clearedDeletedNoteIDs = report.clearedDeletedNoteIDs.filter {
          !retainedDeletedNoteIDSet.contains($0)
        }
        let latestDeletedNoteIDs = latestDeletedNotes.map(\.id)

        store.removeSyncedNotes(ids: report.deletedNoteIDs + latestDeletedNoteIDs)
        store.replaceSyncedNotes(
          CloudNoteDeletionProtection.excludingDeletedNotes(
            report.notes,
            deletedNotes: latestDeletedNotes
          )
        )
        store.clearSyncedDeletedNotes(ids: clearedDeletedNoteIDs)
        lastResult = report
        lastSyncedAt = Date()
        syncing = false
      } catch {
        lastError = error.localizedDescription
        syncing = false
        return
      }
    } while pendingSync && preferences.iCloudSyncEnabled
  }

  static func syncableSnapshots(from snapshots: [CloudNoteSnapshot]) -> [CloudNoteSnapshot] {
    snapshots.filter { !$0.isBlank }
  }
}

extension Notification.Name {
  static let cloudSyncWillBegin = Notification.Name("ShuffleNoteCloudSyncWillBegin")
}
