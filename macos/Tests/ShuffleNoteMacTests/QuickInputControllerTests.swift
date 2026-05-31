import XCTest
@testable import ShuffleNoteMac

@MainActor
final class QuickInputControllerTests: XCTestCase {
  func testShortcutReopensQuickInputWhileDelayedReopenIsPending() {
    let store = makeStore()
    let defaultsName = "QuickInputControllerTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsName)!
    defer {
      defaults.removePersistentDomain(forName: defaultsName)
    }

    let preferences = AppPreferences(defaults: defaults)
    preferences.quickCloseMode = .delayed
    preferences.quickReopenDelaySeconds = 60
    let cloudSyncController = CloudSyncController(
      store: store,
      preferences: preferences,
      serviceFactory: { nil }
    )
    let controller = QuickInputController(
      store: store,
      preferences: preferences,
      cloudSyncController: cloudSyncController
    )

    controller.showAndFocus()
    quickInputDraft(from: controller).content = "Reopen by shortcut"
    controller.toggle()

    XCTAssertFalse(controller.isVisible)
    XCTAssertEqual(store.notes.count, 1)
    XCTAssertEqual(quickInputDraft(from: controller).content, "Reopen by shortcut")

    controller.toggle()

    XCTAssertTrue(controller.isVisible)
    XCTAssertEqual(quickInputDraft(from: controller).content, "Reopen by shortcut")

    controller.toggle()

    XCTAssertFalse(controller.isVisible)
    XCTAssertEqual(store.notes.count, 1)
  }

  func testCloudSyncWillBeginDoesNotSaveNewQuickInputDraft() {
    let store = makeStore()
    let defaultsName = "QuickInputControllerTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsName)!
    defer {
      defaults.removePersistentDomain(forName: defaultsName)
    }

    let preferences = AppPreferences(defaults: defaults)
    let cloudSyncController = CloudSyncController(
      store: store,
      preferences: preferences,
      serviceFactory: { nil }
    )
    let controller = QuickInputController(
      store: store,
      preferences: preferences,
      cloudSyncController: cloudSyncController
    )
    quickInputDraft(from: controller).content = "Draft that should not sync yet"

    NotificationCenter.default.post(name: .cloudSyncWillBegin, object: cloudSyncController)

    XCTAssertTrue(store.notes.isEmpty)
  }

  private func makeStore() -> NoteStore {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    return NoteStore(databaseURL: databaseURL)
  }

  private func quickInputDraft(from controller: QuickInputController) -> QuickInputDraft {
    let mirror = Mirror(reflecting: controller)
    guard let draft = mirror.children.first(where: { $0.label == "draft" })?.value as? QuickInputDraft else {
      XCTFail("Expected QuickInputController to keep a QuickInputDraft")
      return QuickInputDraft()
    }
    return draft
  }
}
