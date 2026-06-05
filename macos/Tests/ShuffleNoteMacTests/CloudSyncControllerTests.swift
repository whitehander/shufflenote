import XCTest
@testable import ShuffleNoteMac

@MainActor
final class CloudSyncControllerTests: XCTestCase {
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
    XCTAssertEqual(controller.lastError, "iCloud entitlement is not available in this build.")
  }

  private func makeStore() -> NoteStore {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    return NoteStore(databaseURL: databaseURL)
  }
}
