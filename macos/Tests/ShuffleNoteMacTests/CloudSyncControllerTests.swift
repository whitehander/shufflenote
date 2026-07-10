import XCTest
@testable import ShuffleNoteMac

@MainActor
final class CloudSyncControllerTests: XCTestCase {
  func testSyncKeepsRecentDeletionMarkerAndRejectsStaleRemoteNote() async throws {
    let store = makeStore()
    let deletedNote = try XCTUnwrap(store.addNote(content: "삭제할 노트"))

    let staleRemoteNote = CloudNoteSnapshot(
      id: deletedNote.id,
      content: deletedNote.content,
      createdAt: deletedNote.createdAt,
      updatedAt: deletedNote.updatedAt,
      likeScore: deletedNote.likeScore,
      characterCount: deletedNote.characterCount,
      wordCount: deletedNote.wordCount
    )
    let service = StaleNoteSyncService(
      report: CloudSyncReport(
        notes: [staleRemoteNote],
        uploadedCount: 0,
        downloadedCount: 1,
        deletedNoteIDs: [],
        deletedCount: 1,
        clearedDeletedNoteIDs: [deletedNote.id],
        changed: true
      )
    )
    let preferences = makePreferences()
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      serviceFactory: { service }
    )

    preferences.iCloudSyncEnabled = true
    controller.syncNow()
    try await waitForFirstSyncToSuspend(service)
    store.deleteNote(id: deletedNote.id)
    service.resumeFirstSync()
    try await waitForSync(controller)

    XCTAssertTrue(store.notes.isEmpty)
    XCTAssertEqual(store.deletedNoteMarkers().map(\.id), [deletedNote.id])

    controller.syncNow()
    try await waitForSecondSyncRequest(service)
    XCTAssertEqual(service.deletedNoteIDs(at: 1), [deletedNote.id])
  }

  func testSyncableSnapshotsExcludeBlankNotes() {
    let snapshots = [
      CloudNoteSnapshot(
        id: "blank",
        content: " \n\t ",
        createdAt: 1,
        updatedAt: 1,
        likeScore: 0,
        characterCount: 0,
        wordCount: 0
      ),
      CloudNoteSnapshot(
        id: "filled",
        content: "Hello",
        createdAt: 2,
        updatedAt: 2,
        likeScore: 0,
        characterCount: 0,
        wordCount: 0
      ),
    ]

    XCTAssertEqual(CloudSyncController.syncableSnapshots(from: snapshots).map(\.id), ["filled"])
  }

  func testEnabledSyncWithoutCloudEntitlementDoesNotCreateService() {
    let store = makeStore()
    let defaultsName = "CloudSyncControllerTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsName)!
    defer {
      defaults.removePersistentDomain(forName: defaultsName)
    }

    let preferences = AppPreferences(defaults: defaults)
    let controller = CloudSyncController(
      store: store,
      preferences: preferences,
      serviceFactory: { nil }
    )

    preferences.iCloudSyncEnabled = true
    controller.syncNow()

    XCTAssertFalse(controller.syncing)
    XCTAssertEqual(controller.lastError, "iCloud Drive is not available in this build.")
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
      if controller.lastSyncedAt != nil {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("cloud sync did not finish")
  }

  private func waitForFirstSyncToSuspend(_ service: StaleNoteSyncService) async throws {
    for _ in 0..<100 {
      if service.isFirstSyncSuspended {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("first cloud sync did not suspend")
  }

  private func waitForSecondSyncRequest(_ service: StaleNoteSyncService) async throws {
    for _ in 0..<100 {
      if service.requestCount >= 2 {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("second cloud sync did not receive a request")
  }
}

private final class StaleNoteSyncService: CloudNoteSyncService, @unchecked Sendable {
  private let report: CloudSyncReport
  private let lock = NSLock()
  private var deletedNoteIDRequests: [[String]] = []
  private var firstSyncContinuation: CheckedContinuation<CloudSyncReport, Never>?

  init(report: CloudSyncReport) {
    self.report = report
  }

  func syncNotes(
    localNotes: [CloudNoteSnapshot],
    deletedNotes: [DeletedNoteMarker]
  ) async throws -> CloudSyncReport {
    let shouldSuspend = lock.withLock {
      deletedNoteIDRequests.isEmpty
    }
    if shouldSuspend {
      return await withCheckedContinuation { continuation in
        lock.withLock {
          deletedNoteIDRequests.append(deletedNotes.map(\.id))
          firstSyncContinuation = continuation
        }
      }
    }

    lock.withLock {
      deletedNoteIDRequests.append(deletedNotes.map(\.id))
    }
    return report
  }

  var isFirstSyncSuspended: Bool {
    lock.withLock { firstSyncContinuation != nil }
  }

  var requestCount: Int {
    lock.withLock { deletedNoteIDRequests.count }
  }

  func deletedNoteIDs(at index: Int) -> [String] {
    lock.withLock { deletedNoteIDRequests[index] }
  }

  func resumeFirstSync() {
    let continuation = lock.withLock {
      defer { firstSyncContinuation = nil }
      return firstSyncContinuation
    }
    continuation?.resume(returning: report)
  }
}
