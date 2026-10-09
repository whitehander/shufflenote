import AppKit
import Carbon.HIToolbox
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class NoteRowMouseInteractionTests: XCTestCase {
  func testModifierMappingForSingleClicks() {
    let harness = MouseHarness(noteID: "A")

    harness.mouseDown(clickCount: 1, modifiers: [])
    harness.mouseDown(clickCount: 1, modifiers: [.command])
    harness.mouseDown(clickCount: 1, modifiers: [.shift])
    harness.mouseDown(clickCount: 1, modifiers: [.command, .shift])
    harness.mouseDown(clickCount: 1, modifiers: [.option])

    XCTAssertEqual(harness.clicks, [.replace, .toggle, .range, .addRange, .replace])
    XCTAssertEqual(harness.openCount, 0)
  }

  func testPlainDoubleClickOpensQuickInputWithoutSecondSelection() {
    let harness = MouseHarness(noteID: "A")

    harness.mouseDown(clickCount: 1, timestamp: 10)
    harness.mouseDown(clickCount: 2, timestamp: 10 + NSEvent.doubleClickInterval / 2)

    XCTAssertEqual(harness.clicks, [.replace])
    XCTAssertEqual(harness.openCount, 1)
  }

  func testInvalidDoubleClickDoesNotOpen() {
    let harness = MouseHarness(noteID: "A")

    harness.mouseDown(clickCount: 2, timestamp: 10)
    harness.mouseDown(clickCount: 1, timestamp: 20)
    harness.update(noteID: "B")
    harness.mouseDown(clickCount: 2, timestamp: 20 + NSEvent.doubleClickInterval / 2)
    harness.update(noteID: "A")
    harness.mouseDown(clickCount: 1, timestamp: 30)
    harness.mouseDown(clickCount: 2, timestamp: 30 + NSEvent.doubleClickInterval + 0.1)

    XCTAssertEqual(harness.openCount, 0)
  }

  func testDoubleClickConsumptionPreventsDuplicateOpen() {
    let harness = MouseHarness(noteID: "A")

    harness.mouseDown(clickCount: 1, timestamp: 10)
    harness.mouseDown(clickCount: 2, timestamp: 10 + 0.01)
    harness.mouseDown(clickCount: 2, timestamp: 10 + 0.02)

    XCTAssertEqual(harness.clicks, [.replace])
    XCTAssertEqual(harness.openCount, 1)
  }

  func testModifierDoubleClickDoesNotOpenOrToggleTwice() {
    let harness = MouseHarness(noteID: "A")

    harness.mouseDown(clickCount: 1, modifiers: [.command], timestamp: 10)
    harness.mouseDown(clickCount: 2, modifiers: [.command], timestamp: 10.01)

    XCTAssertEqual(harness.clicks, [.toggle])
    XCTAssertEqual(harness.openCount, 0)
  }

  func testModifierChangingBetweenDoubleClickEventsSuppressesOpen() {
    let harness = MouseHarness(noteID: "A")

    harness.mouseDown(clickCount: 1, timestamp: 10)
    harness.mouseDown(clickCount: 2, modifiers: [.shift], timestamp: 10.01)

    XCTAssertEqual(harness.clicks, [.replace])
    XCTAssertEqual(harness.openCount, 0)
  }

  func testTripleClickIsIgnored() {
    let harness = MouseHarness(noteID: "A")

    harness.mouseDown(clickCount: 3)

    XCTAssertTrue(harness.clicks.isEmpty)
    XCTAssertEqual(harness.openCount, 0)
  }

  func testControlClickShowsMenuWithoutSelectionOrOpen() {
    let harness = MouseHarness(noteID: "A")

    harness.mouseDown(clickCount: 1, modifiers: [.control])

    XCTAssertTrue(harness.clicks.isEmpty)
    XCTAssertEqual(harness.openCount, 0)
    XCTAssertEqual(harness.presentedMenuCount, 1)
  }

  func testMenuActionUsesLatestDeleteCallback() throws {
    let harness = MouseHarness(noteID: "A")

    harness.update(noteID: "A")
    harness.deleteCount = 0
    harness.replaceDeleteCallback { harness.deleteCount += 10 }

    let menu = try XCTUnwrap(harness.view.menu(for: harness.event()))
    let item = try XCTUnwrap(menu.items.first)
    XCTAssertTrue(NSApplication.shared.sendAction(item.action!, to: item.target, from: item))

    XCTAssertEqual(harness.deleteCount, 10)
  }

  func testBackspaceAndForwardDeleteUseTheListDeleteCallback() {
    let view = NoteListKeyHandlingView()
    var deleteCount = 0
    view.onDelete = { deleteCount += 1 }

    view.keyDown(with: keyEvent(keyCode: UInt16(kVK_Delete), character: "\u{8}"))
    view.keyDown(with: keyEvent(keyCode: UInt16(kVK_ForwardDelete), character: "\u{7f}"))

    XCTAssertEqual(deleteCount, 2)
  }

  func testUpdateClearsOldDoubleClickStateAndOldClosure() {
    let harness = MouseHarness(noteID: "A")

    harness.mouseDown(clickCount: 1, timestamp: 10)
    harness.update(noteID: "B")
    harness.mouseDown(clickCount: 2, timestamp: 10.01)

    XCTAssertEqual(harness.openCount, 0)

    var oldClosureCount = 0
    harness.replaceClickCallback { _ in oldClosureCount += 1 }
    harness.replaceClickCallback { intent in harness.clicks.append(intent) }
    harness.mouseDown(clickCount: 1, timestamp: 20)

    XCTAssertEqual(oldClosureCount, 0)
    XCTAssertEqual(harness.clicks.last, .replace)
  }

  @MainActor
  private final class MouseHarness {
    let view = SpyNoteRowMouseHandlingView(frame: CGRect(x: 0, y: 0, width: 200, height: 44))
    var clicks: [NoteListSelectionIntent] = []
    var openCount = 0
    var deleteCount = 0

    var presentedMenuCount: Int {
      view.presentedMenuCount
    }

    init(noteID: String) {
      update(noteID: noteID)
    }

    func update(noteID: String) {
      view.configure(
        noteID: noteID,
        onClick: { [weak self] intent in self?.clicks.append(intent) },
        onOpenQuickInput: { [weak self] in self?.openCount += 1 },
        onDelete: { [weak self] in self?.deleteCount += 1 }
      )
    }

    func replaceClickCallback(_ callback: @escaping (NoteListSelectionIntent) -> Void) {
      view.configure(
        noteID: "B",
        onClick: callback,
        onOpenQuickInput: { [weak self] in self?.openCount += 1 },
        onDelete: { [weak self] in self?.deleteCount += 1 }
      )
    }

    func replaceDeleteCallback(_ callback: @escaping () -> Void) {
      view.configure(
        noteID: "A",
        onClick: { [weak self] intent in self?.clicks.append(intent) },
        onOpenQuickInput: { [weak self] in self?.openCount += 1 },
        onDelete: callback
      )
    }

    func mouseDown(
      clickCount: Int,
      modifiers: NSEvent.ModifierFlags = [],
      timestamp: TimeInterval = 10
    ) {
      view.mouseDown(with: event(clickCount: clickCount, modifiers: modifiers, timestamp: timestamp))
    }

    func event(
      clickCount: Int = 1,
      modifiers: NSEvent.ModifierFlags = [],
      timestamp: TimeInterval = 10
    ) -> NSEvent {
      NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: CGPoint(x: 5, y: 5),
        modifierFlags: modifiers,
        timestamp: timestamp,
        windowNumber: 0,
        context: nil,
        eventNumber: 1,
        clickCount: clickCount,
        pressure: 1
      )!
    }
  }

  private final class SpyNoteRowMouseHandlingView: NoteRowMouseHandlingView {
    var presentedMenuCount = 0

    override func presentContextMenu(_ menu: NSMenu, event: NSEvent) {
      presentedMenuCount += 1
    }
  }

  private func keyEvent(keyCode: UInt16, character: String) -> NSEvent {
    NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [],
      timestamp: 10,
      windowNumber: 0,
      context: nil,
      characters: character,
      charactersIgnoringModifiers: character,
      isARepeat: false,
      keyCode: keyCode
    )!
  }
}
