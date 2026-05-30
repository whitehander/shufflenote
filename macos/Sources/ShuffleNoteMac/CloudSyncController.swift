import CloudKit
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
  private let service: CloudKitNoteSyncService
  private var timer: Timer?
  private var activeSyncTask: Task<Void, Never>?
  private var pendingSync = false
  private var cancellables: Set<AnyCancellable> = []

  init(
    store: NoteStore,
    preferences: AppPreferences,
    service: CloudKitNoteSyncService = CloudKitNoteSyncService()
  ) {
    self.store = store
    self.preferences = preferences
    self.service = service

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

    if activeSyncTask != nil {
      pendingSync = true
      return
    }

    activeSyncTask = Task { [weak self] in
      await self?.runSyncLoop()
    }
  }

  private func setSyncEnabled(_ enabled: Bool) {
    if enabled {
      ensureTimer()
      syncNow()
    } else {
      timer?.invalidate()
      timer = nil
      pendingSync = false
      lastError = nil
    }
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

  private func runSyncLoop() async {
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
          localNotes: store.cloudNoteSnapshots(),
          deletedNotes: store.deletedNoteMarkers()
        )
        store.removeSyncedNotes(ids: report.deletedNoteIDs)
        store.replaceSyncedNotes(report.notes)
        store.clearSyncedDeletedNotes(ids: report.clearedDeletedNoteIDs)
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
}

extension Notification.Name {
  static let cloudSyncWillBegin = Notification.Name("ShuffleNoteCloudSyncWillBegin")
}
