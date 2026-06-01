import XCTest
@testable import ShuffleNoteMac

final class OrganizerSelectionTests: XCTestCase {
  func testDraftSaveTargetDoesNotFallBackToFirstVisibleNoteWithoutSelection() {
    let firstInboxNote = makeNote(id: "inbox-first", content: "지워지면 안 되는 첫 노트", mailbox: .inbox)

    let target = OrganizerSelection.noteForDraftPersistence(
      selectedNoteID: nil,
      notes: [firstInboxNote]
    )

    XCTAssertNil(target)
  }

  func testDraftSaveTargetKeepsSelectedNoteAcrossMailboxFilterChanges() throws {
    let inboxNote = makeNote(id: "inbox-note", content: "인박스 노트", mailbox: .inbox)
    let archiveNote = makeNote(id: "archive-note", content: "보관 노트", mailbox: .archive)

    let target = OrganizerSelection.noteForDraftPersistence(
      selectedNoteID: inboxNote.id,
      notes: [archiveNote, inboxNote]
    )

    XCTAssertEqual(try XCTUnwrap(target).id, inboxNote.id)
  }

  private func makeNote(id: String, content: String, mailbox: NoteMailbox) -> Note {
    Note(
      id: id,
      content: content,
      createdAt: 1,
      updatedAt: 1,
      likeScore: 0,
      mailbox: mailbox,
      characterCount: content.count,
      wordCount: content.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count,
      quickInputX: nil,
      quickInputY: nil
    )
  }
}
