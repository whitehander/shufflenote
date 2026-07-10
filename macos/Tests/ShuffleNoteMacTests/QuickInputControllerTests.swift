import AppKit
import Carbon.HIToolbox
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class QuickInputControllerTests: XCTestCase {
  func testFirstQuickInputTextCreatesAndUpdatesNoteImmediately() {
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

    controller.showAndFocus()
    XCTAssertTrue(store.notes.isEmpty)

    quickInputDraft(from: controller).content = "첫"
    XCTAssertEqual(store.notes.map(\.content), ["첫"])

    quickInputDraft(from: controller).content = "첫 번째 빠른 입력"
    XCTAssertEqual(store.notes.map(\.content), ["첫 번째 빠른 입력"])
  }

  func testClearingNewQuickInputRemovesItsNoteImmediately() {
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

    controller.showAndFocus()
    quickInputDraft(from: controller).content = "임시 입력"
    XCTAssertEqual(store.notes.map(\.content), ["임시 입력"])

    quickInputDraft(from: controller).content = ""
    XCTAssertTrue(store.notes.isEmpty)
  }

  func testShortcutResumesDraftWhileDelayedSaveIsPending() {
    let store = makeStore()
    let defaultsName = "QuickInputControllerTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsName)!
    defer {
      defaults.removePersistentDomain(forName: defaultsName)
    }

    let preferences = AppPreferences(defaults: defaults)
    preferences.quickCloseMode = .delayed
    preferences.quickReopenDelaySeconds = 1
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
    XCTAssertEqual(store.notes.map(\.content), ["Reopen by shortcut"])
    XCTAssertEqual(quickInputDraft(from: controller).content, "Reopen by shortcut")

    controller.toggle()

    XCTAssertTrue(controller.isVisible)
    XCTAssertEqual(quickInputDraft(from: controller).content, "Reopen by shortcut")
    RunLoop.main.run(until: Date().addingTimeInterval(0.7))
    XCTAssertEqual(store.notes.map(\.content), ["Reopen by shortcut"])

    controller.toggle()

    XCTAssertFalse(controller.isVisible)
    RunLoop.main.run(until: Date().addingTimeInterval(1.1))
    XCTAssertEqual(store.notes.count, 1)
    guard let savedNote = store.notes.first else {
      XCTFail("Expected quick input to save one note")
      return
    }
    XCTAssertEqual(savedNote.content, "Reopen by shortcut")
    XCTAssertEqual(savedNote.quickInputX ?? .nan, Double(origin.x), accuracy: 0.5)
    XCTAssertEqual(savedNote.quickInputY ?? .nan, Double(origin.y), accuracy: 0.5)
    XCTAssertEqual(quickInputDraft(from: controller).content, "")
  }

  func testOpeningQuickInputAndBeginningCloudSyncDoesNotCreateBlankNote() {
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
    controller.showAndFocus()

    NotificationCenter.default.post(name: .cloudSyncWillBegin, object: cloudSyncController)

    XCTAssertTrue(store.notes.isEmpty)
  }

  func testScheduledDelayedSaveLeavesQuickInputHiddenAndBlankForNextOpen() {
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

    XCTAssertFalse(controller.isVisible)
    XCTAssertEqual(store.notes.first?.content, "Wait for scheduled blank input")
    XCTAssertEqual(quickInputDraft(from: controller).content, "")
    controller.toggle()

    let panel = quickInputPanel(from: controller)
    let textView = quickInputTextView(in: panel)
    XCTAssertTrue(controller.isVisible)
    XCTAssertTrue(panel.firstResponder === textView)
  }

  func testCommandEnterSavesImmediatelyAndBypassesDelayedSave() throws {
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
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    quickInputDraft(from: controller).content = "Keyboard submit bypasses delay"
    let panel = quickInputPanel(from: controller)
    let event = try XCTUnwrap(commandEnterEvent(windowNumber: panel.windowNumber))
    let handled = panel.performKeyEquivalent(with: event)

    XCTAssertTrue(handled)
    XCTAssertFalse(controller.isVisible)
    XCTAssertEqual(store.notes.map(\.content), ["Keyboard submit bypasses delay"])
    XCTAssertEqual(quickInputDraft(from: controller).content, "")

    controller.toggle()

    XCTAssertTrue(controller.isVisible)
    XCTAssertEqual(quickInputDraft(from: controller).content, "")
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

  private func commandEnterEvent(windowNumber: Int) -> NSEvent? {
    NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [.command],
      timestamp: 0,
      windowNumber: windowNumber,
      context: nil,
      characters: "\r",
      charactersIgnoringModifiers: "\r",
      isARepeat: false,
      keyCode: UInt16(kVK_Return)
    )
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
