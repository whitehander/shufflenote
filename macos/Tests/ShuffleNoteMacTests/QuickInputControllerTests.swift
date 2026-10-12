import AppKit
import Carbon.HIToolbox
import SQLite3
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class QuickInputControllerTests: XCTestCase {
  func testFirstInputStaysProvisionalUntilAutosaveTickAcknowledgesIt() async throws {
    let (store, databaseURL) = makeStore()
    try await store.ensureReady()
    let harness = makeController(store: store)
    harness.controller.showAndFocus()
    await waitUntil { harness.controller.isVisible && !quickInputDraft(from: harness.controller).isTransitioning }

    let draft = quickInputDraft(from: harness.controller)
    draft.content = "첫 입력은 메모리 세션에만 남습니다"
    draft.content = "10초 저장 tick에서 승인될 본문"

    let sessionID = try XCTUnwrap(draftSessionID(from: harness.controller))
    let sessionBeforeTick = try XCTUnwrap(store.autosaveController.sessions[sessionID])
    XCTAssertFalse(draft.canAdjustScore)
    XCTAssertEqual(sessionBeforeTick.kind, .provisional)
    XCTAssertEqual(sessionBeforeTick.draftContent, "10초 저장 tick에서 승인될 본문")
    XCTAssertTrue(sessionBeforeTick.isDirty)
    XCTAssertTrue(store.notes.isEmpty)
    let rowsBeforeTick = try await noteRowCount(in: databaseURL)
    XCTAssertEqual(rowsBeforeTick, 0, "QuickInput must not INSERT on the first keystroke")

    store.autosaveController.tick()
    await waitUntil {
      store.fetchNote(id: sessionBeforeTick.noteID)?.content == "10초 저장 tick에서 승인될 본문"
        && store.autosaveController.sessions[sessionID]?.kind == .existing
        && store.autosaveController.sessions[sessionID]?.isDirty == false
        && draft.canAdjustScore
    }

    let rowsAfterAck = try await noteRowCount(in: databaseURL)
    XCTAssertEqual(rowsAfterAck, 1)
  }

  func testLifecycleGateDisablesAndReenablesNativeQuickInputEditing() async throws {
    let (store, _) = makeStore()
    try await store.ensureReady()
    let harness = makeController(store: store)
    harness.controller.showAndFocus()
    await waitUntil { harness.controller.isVisible && !quickInputDraft(from: harness.controller).isTransitioning }
    let panel = quickInputPanel(from: harness.controller)
    defer { panel.orderOut(nil) }
    let textView = try XCTUnwrap(findTextView(in: panel.contentView))
    XCTAssertTrue(textView.isEditable)

    harness.controller.setLifecyclePending(true)
    await waitUntil { !textView.isEditable }
    harness.controller.setLifecyclePending(false)
    await waitUntil { textView.isEditable }
  }

  func testCleanQuickInputDraftRefreshesFromAnotherEditor() async throws {
    let (store, _) = makeStore()
    try await store.ensureReady()
    let created = await store.addNote(content: "초기 내용")
    let note = try XCTUnwrap(created)
    let harness = makeController(store: store)

    harness.controller.show(note: note)
    await waitUntil { quickInputDraft(from: harness.controller).content == "초기 내용" }
    let updated = await store.updateNote(id: note.id, content: "다른 창 저장", expectedContent: "초기 내용")
    XCTAssertTrue(updated)

    await waitUntil { quickInputDraft(from: harness.controller).content == "다른 창 저장" }
    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "다른 창 저장")
  }

  func testDirtyQuickInputDraftSurvivesAnotherEditorChange() async throws {
    let (store, _) = makeStore()
    try await store.ensureReady()
    let created = await store.addNote(content: "초기 내용")
    let note = try XCTUnwrap(created)
    let harness = makeController(store: store)
    harness.controller.show(note: note)
    await waitUntil { quickInputDraft(from: harness.controller).content == "초기 내용" }

    quickInputDraft(from: harness.controller).content = "아직 저장 전 QuickInput 초안"
    let updated = await store.updateNote(id: note.id, content: "다른 창 저장", expectedContent: "초기 내용")
    XCTAssertTrue(updated)

    let sessionID = try XCTUnwrap(draftSessionID(from: harness.controller))
    XCTAssertEqual(store.autosaveController.sessions[sessionID]?.conflict, .changed)
    XCTAssertEqual(quickInputDraft(from: harness.controller).content, "아직 저장 전 QuickInput 초안")
    XCTAssertEqual(store.fetchNote(id: note.id)?.content, "다른 창 저장")
  }

  func testDirtyQuickInputDraftSurvivesAnotherEditorDeletingNote() async throws {
    let (store, _) = makeStore()
    try await store.ensureReady()
    let created = await store.addNote(content: "삭제 전 내용")
    let note = try XCTUnwrap(created)
    let harness = makeController(store: store)
    harness.controller.show(note: note)
    await waitUntil { quickInputDraft(from: harness.controller).content == "삭제 전 내용" }

    quickInputDraft(from: harness.controller).content = "삭제되어도 보존할 QuickInput 초안"
    let deleted = await store.deleteNote(id: note.id)
    XCTAssertTrue(deleted)

    let sessionID = try XCTUnwrap(draftSessionID(from: harness.controller))
    XCTAssertEqual(store.autosaveController.sessions[sessionID]?.conflict, .deleted)
    XCTAssertEqual(quickInputDraft(from: harness.controller).content, "삭제되어도 보존할 QuickInput 초안")
    XCTAssertNil(store.fetchNote(id: note.id))
  }

  func testEmptyProvisionalDraftAndCloudSyncDoNotCreateBlankNote() async throws {
    let (store, databaseURL) = makeStore()
    try await store.ensureReady()
    let harness = makeController(store: store)
    harness.controller.showAndFocus()
    await waitUntil { harness.controller.isVisible && !quickInputDraft(from: harness.controller).isTransitioning }

    let sessionID = try XCTUnwrap(draftSessionID(from: harness.controller))
    XCTAssertEqual(store.autosaveController.sessions[sessionID]?.kind, .provisional)
    XCTAssertTrue(store.autosaveController.sessions[sessionID]?.isDirty == false)
    let didFlush = await store.flushDraft(sessionID)
    XCTAssertTrue(didFlush, "Local acknowledgement of an empty provisional draft should succeed")
    harness.cloudSyncController.syncNow()

    let rows = try await noteRowCount(in: databaseURL)
    XCTAssertEqual(rows, 0)
    XCTAssertTrue(store.notes.isEmpty)
  }

  func testClearingSavedQuickInputDeletesItOnNextAutosaveTick() async throws {
    let (store, databaseURL) = makeStore()
    try await store.ensureReady()
    let harness = makeController(store: store)
    harness.controller.showAndFocus()
    await waitUntil { harness.controller.isVisible && !quickInputDraft(from: harness.controller).isTransitioning }
    quickInputDraft(from: harness.controller).content = "저장한 뒤 지울 임시 메모"

    let sessionID = try XCTUnwrap(draftSessionID(from: harness.controller))
    store.autosaveController.tick()
    await waitUntil { store.autosaveController.sessions[sessionID]?.kind == .existing }
    XCTAssertEqual(store.notes.count, 1)

    quickInputDraft(from: harness.controller).content = ""
    store.autosaveController.tick()
    await waitUntil {
      store.notes.isEmpty
        && (store.autosaveController.sessions[sessionID]?.isDirty == false
          || store.autosaveController.sessions[sessionID] == nil)
    }

    let rows = try await noteRowCount(in: databaseURL)
    XCTAssertEqual(rows, 0)
  }

  func testClosingFlushesLocalAckThenReopeningStartsBlank() async throws {
    let (store, databaseURL) = makeStore()
    try await store.ensureReady()
    let harness = makeController(store: store)
    harness.controller.showAndFocus()
    await waitUntil { harness.controller.isVisible && !quickInputDraft(from: harness.controller).isTransitioning }
    let origin = quickInputPanel(from: harness.controller).frame.origin
    quickInputDraft(from: harness.controller).content = "닫을 때 local ACK로 보존"

    harness.controller.toggle()
    await waitUntil { !harness.controller.isVisible && quickInputDraft(from: harness.controller).content.isEmpty }

    let saved = try XCTUnwrap(store.notes.first)
    XCTAssertEqual(saved.content, "닫을 때 local ACK로 보존")
    XCTAssertEqual(saved.quickInputX ?? .nan, Double(origin.x), accuracy: 0.5)
    XCTAssertEqual(saved.quickInputY ?? .nan, Double(origin.y), accuracy: 0.5)
    let rowsAfterClose = try await noteRowCount(in: databaseURL)
    XCTAssertEqual(rowsAfterClose, 1)

    harness.controller.toggle()
    await waitUntil { harness.controller.isVisible && !quickInputDraft(from: harness.controller).isTransitioning }
    XCTAssertEqual(quickInputDraft(from: harness.controller).content, "")
    XCTAssertEqual(store.notes.map(\.content), ["닫을 때 local ACK로 보존"])
  }

  func testCommandEnterFlushesLocallyAndClearsBeforeNextOpen() async throws {
    let (store, _) = makeStore()
    try await store.ensureReady()
    let harness = makeController(store: store, closeMode: .delayed, reopenDelay: 60)
    harness.controller.showAndFocus()
    await waitUntil { harness.controller.isVisible && !quickInputDraft(from: harness.controller).isTransitioning }
    quickInputDraft(from: harness.controller).content = "Command Enter local ACK"
    let panel = quickInputPanel(from: harness.controller)
    let event = try XCTUnwrap(commandEnterEvent(windowNumber: panel.windowNumber))

    XCTAssertTrue(panel.performKeyEquivalent(with: event))
    await waitUntil { !harness.controller.isVisible && quickInputDraft(from: harness.controller).content.isEmpty }
    XCTAssertEqual(store.notes.map(\.content), ["Command Enter local ACK"])

    harness.controller.toggle()
    await waitUntil { harness.controller.isVisible && !quickInputDraft(from: harness.controller).isTransitioning }
    XCTAssertEqual(quickInputDraft(from: harness.controller).content, "")
  }

  private struct ControllerHarness {
    let controller: QuickInputController
    let cloudSyncController: CloudSyncController
  }

  private func makeController(
    store: NoteStore,
    closeMode: QuickCloseMode = .immediate,
    reopenDelay: TimeInterval = 1
  ) -> ControllerHarness {
    let defaultsName = "QuickInputControllerTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsName)!
    let preferences = AppPreferences(defaults: defaults)
    preferences.quickCloseMode = closeMode
    preferences.quickReopenDelaySeconds = reopenDelay
    let cloudSyncController = CloudSyncController(
      store: store,
      preferences: preferences,
      clientFactory: { nil }
    )
    let controller = QuickInputController(
      store: store,
      preferences: preferences,
      cloudSyncController: cloudSyncController
    )
    return ControllerHarness(controller: controller, cloudSyncController: cloudSyncController)
  }

  private func makeStore() -> (NoteStore, URL) {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    return (NoteStore(databaseURL: databaseURL), databaseURL)
  }

  private func noteRowCount(in url: URL) async throws -> Int {
    try await Task.detached {
      var db: OpaquePointer?
      guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
        throw NSError(domain: "QuickInputControllerTests.SQLite", code: 1)
      }
      defer { sqlite3_close(db) }
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM notes", -1, &statement, nil) == SQLITE_OK,
            let statement else {
        throw NSError(domain: "QuickInputControllerTests.SQLite", code: 2)
      }
      defer { sqlite3_finalize(statement) }
      guard sqlite3_step(statement) == SQLITE_ROW else {
        throw NSError(domain: "QuickInputControllerTests.SQLite", code: 3)
      }
      return Int(sqlite3_column_int64(statement, 0))
    }.value
  }

  private func draftSessionID(from controller: QuickInputController) -> DraftSessionID? {
    Mirror(reflecting: controller).children.first(where: { $0.label == "draftSessionID" })?.value as? DraftSessionID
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
      return QuickInputPanel(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)
    }
    return panel
  }

  private func findTextView(in view: NSView?) -> CurrentLineTextView? {
    guard let view else { return nil }
    if let textView = view as? CurrentLineTextView { return textView }
    for subview in view.subviews {
      if let textView = findTextView(in: subview) { return textView }
    }
    return nil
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

  private func waitUntil(
    timeout: TimeInterval = 3,
    condition: @MainActor () -> Bool,
    file: StaticString = #filePath,
    line: UInt = #line
  ) async {
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    while !condition(), ProcessInfo.processInfo.systemUptime < deadline {
      try? await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertTrue(condition(), "Condition was not met before timeout", file: file, line: line)
  }
}
