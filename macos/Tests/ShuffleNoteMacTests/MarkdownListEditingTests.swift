import Foundation
import XCTest
@testable import ShuffleNoteMac

final class MarkdownListEditingTests: XCTestCase {
  func testEnterContinuesDashList() throws {
    let text = "- first"
    let change = try XCTUnwrap(MarkdownListEditingTransform.enter(
      in: text,
      selectedRange: NSRange(location: (text as NSString).length, length: 0)
    ))

    XCTAssertEqual(change.replacementRange, NSRange(location: 7, length: 0))
    XCTAssertEqual(change.replacementString, "\n- ")
    XCTAssertEqual(change.selectedRange, NSRange(location: 10, length: 0))
    XCTAssertEqual(applying(change, to: text), "- first\n- ")
  }

  func testEnterExitsEmptyDashList() throws {
    let text = "Intro\n- "
    let change = try XCTUnwrap(MarkdownListEditingTransform.enter(
      in: text,
      selectedRange: NSRange(location: (text as NSString).length, length: 0)
    ))

    XCTAssertEqual(change.replacementRange, NSRange(location: 6, length: 2))
    XCTAssertEqual(change.replacementString, "")
    XCTAssertEqual(change.selectedRange, NSRange(location: 6, length: 0))
    XCTAssertEqual(applying(change, to: text), "Intro\n")
  }

  func testEnterIgnoresPlainText() {
    let text = "Plain note"
    let change = MarkdownListEditingTransform.enter(
      in: text,
      selectedRange: NSRange(location: (text as NSString).length, length: 0)
    )

    XCTAssertNil(change)
  }

  func testMarkdownListPreviewLineUsesBulletMarker() {
    XCTAssertEqual(markdownListPreviewLine("- first"), "• first")
    XCTAssertEqual(markdownListPreviewLine("* second"), "• second")
    XCTAssertEqual(markdownListPreviewLine("plain"), "plain")
  }

  private func applying(_ change: MarkdownListTextChange, to text: String) -> String {
    let mutableText = NSMutableString(string: text)
    mutableText.replaceCharacters(in: change.replacementRange, with: change.replacementString)
    return mutableText as String
  }
}
