import AppKit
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
    let origin = quickInputPanel(from: controller).frame.origin
    quickInputDraft(from: controller).content = "Reopen by shortcut"
    controller.toggle()

    XCTAssertFalse(controller.isVisible)
    XCTAssertEqual(store.notes.count, 1)
    XCTAssertEqual(quickInputDraft(from: controller).content, "Reopen by shortcut")
    guard let savedNote = store.notes.first else {
      XCTFail("Expected quick input to save one note")
      return
    }
    XCTAssertEqual(savedNote.quickInputX ?? .nan, Double(origin.x), accuracy: 0.5)
    XCTAssertEqual(savedNote.quickInputY ?? .nan, Double(origin.y), accuracy: 0.5)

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

  func testScheduledDelayedReopenFocusesBlankQuickInput() {
    let store = makeStore()
    let defaultsName = "QuickInputControllerTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsName)!
    defer {
      defaults.removePersistentDomain(forName: defaultsName)
    }

    let preferences = AppPreferences(defaults: defaults)
    preferences.quickCloseMode = .delayed
    preferences.quickReopenDelaySeconds = 0.5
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
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    quickInputDraft(from: controller).content = "Wait for scheduled blank input"
    controller.toggle()

    XCTAssertFalse(controller.isVisible)

    RunLoop.main.run(until: Date().addingTimeInterval(0.7))

    let panel = quickInputPanel(from: controller)
    let textView = quickInputTextView(in: panel)
    XCTAssertTrue(controller.isVisible)
    XCTAssertEqual(quickInputDraft(from: controller).content, "")
    XCTAssertTrue(panel.firstResponder === textView)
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

  private func quickInputPanel(from controller: QuickInputController) -> QuickInputPanel {
    let mirror = Mirror(reflecting: controller)
    guard let panel = mirror.children.first(where: { $0.label == "panel" })?.value as? QuickInputPanel else {
      XCTFail("Expected QuickInputController to keep a QuickInputPanel")
      return QuickInputPanel(
        contentRect: .zero,
        styleMask: [],
        backing: .buffered,
        defer: false
      )
    }
    return panel
  }

  private func quickInputTextView(in panel: QuickInputPanel) -> CurrentLineTextView? {
    findTextView(in: panel.contentView)
  }

  private func findTextView(in view: NSView?) -> CurrentLineTextView? {
    guard let view else {
      return nil
    }
    if let textView = view as? CurrentLineTextView {
      return textView
    }
    for subview in view.subviews {
      if let textView = findTextView(in: subview) {
        return textView
      }
    }
    return nil
  }
}
