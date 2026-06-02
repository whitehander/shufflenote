import XCTest
@testable import ShuffleNoteMac

final class NoteListPresentationTests: XCTestCase {
  func testNoteCountTextUsesSingularAndPluralLabels() {
    XCTAssertEqual(NoteListPresentation.noteCountText(0), "0 notes")
    XCTAssertEqual(NoteListPresentation.noteCountText(1), "1 note")
    XCTAssertEqual(NoteListPresentation.noteCountText(2), "2 notes")
  }

  func testSortSummaryUsesTextPrefixAndCurrentSortLabel() {
    XCTAssertEqual(NoteListPresentation.sortSummaryText(.recent), "Sort: 최신순")
  }
}
