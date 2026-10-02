import AppKit
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class EditorActionControllerTests: XCTestCase {
  func testCutAlwaysCopiesAndClearsTheWholeBodyAndUndoRestoresIt() throws {
    let window = makeWindow()
    defer { window.orderOut(nil) }
    let textView = makeTextView(in: window)
    seed("첫 줄 🧑‍💻\n- 항목\n마지막 한글", in: textView)
    textView.setSelectedRange(NSRange(location: 12, length: 2))
    let pasteboard = NSPasteboard.general
    let previous = pasteboard.string(forType: .string)
    defer {
      pasteboard.clearContents()
      if let previous { pasteboard.setString(previous, forType: .string) }
    }

    let controller = EditorActionController()
    controller.attach(to: textView, documentKey: "note-a")
    controller.execute(.cut)

    XCTAssertEqual(textView.string, "")
    XCTAssertEqual(pasteboard.string(forType: .string), "첫 줄 🧑‍💻\n- 항목\n마지막 한글")
    controller.execute(.undo)
    XCTAssertEqual(textView.string, "첫 줄 🧑‍💻\n- 항목\n마지막 한글")
    XCTAssertEqual(textView.selectedRange(), NSRange(location: 12, length: 2))
  }

  func testDeleteIsUndoableAndRedoClearsTheWholeBodyAgain() {
    let window = makeWindow()
    defer { window.orderOut(nil) }
    let textView = makeTextView(in: window)
    seed("first\nsecond", in: textView)
    textView.setSelectedRange(NSRange(location: 0, length: 2))
    let controller = EditorActionController()
    controller.attach(to: textView, documentKey: "note-a")

    controller.execute(.delete)
    XCTAssertEqual(textView.string, "")
    controller.execute(.undo)
    XCTAssertEqual(textView.string, "first\nsecond")
    controller.execute(.redo)
    XCTAssertEqual(textView.string, "")
  }

  func testFindUsesCaseInsensitiveRangesAndCyclesWithUTF16Offsets() {
    let window = makeWindow()
    defer { window.orderOut(nil) }
    let textView = makeTextView(in: window)
    seed("🌙 find FIND find", in: textView)
    let controller = EditorActionController()
    controller.attach(to: textView, documentKey: "note-a")
    controller.findQuery = "find"

    XCTAssertEqual(controller.findRanges.count, 3)
    XCTAssertEqual(controller.findRanges[0], NSRange(location: 3, length: 4))
    XCTAssertEqual(textView.selectedRange(), NSRange(location: 3, length: 4))
    controller.moveFind(by: 1)
    XCTAssertEqual(textView.selectedRange(), NSRange(location: 8, length: 4))
    controller.moveFind(by: 1)
    XCTAssertEqual(textView.selectedRange(), NSRange(location: 13, length: 4))
    controller.moveFind(by: 1)
    XCTAssertEqual(textView.selectedRange(), NSRange(location: 3, length: 4))
    XCTAssertEqual(textView.string, "🌙 find FIND find")
  }

  private func makeWindow() -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
      styleMask: [.titled],
      backing: .buffered,
      defer: false
    )
    window.makeKeyAndOrderFront(nil)
    return window
  }

  private func makeTextView(in window: NSWindow) -> CurrentLineTextView {
    let scrollView = NSScrollView(frame: window.contentView?.bounds ?? .zero)
    let textView = CurrentLineTextView(frame: .zero)
    textView.allowsUndo = true
    scrollView.documentView = textView
    window.contentView = scrollView
    return textView
  }

  private func seed(_ value: String, in textView: CurrentLineTextView) {
    textView.allowsUndo = false
    textView.string = value
    textView.allowsUndo = true
    textView.undoManager?.removeAllActions()
  }
}
