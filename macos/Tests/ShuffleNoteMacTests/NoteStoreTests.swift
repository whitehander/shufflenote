import XCTest
@testable import ShuffleNoteMac

@MainActor
final class NoteStoreTests: XCTestCase {
  func testCreateBlankNoteReusesExistingBlankNote() throws {
    let store = makeStore()

    let first = try XCTUnwrap(store.createBlankNote())
    let second = try XCTUnwrap(store.createBlankNote())

    XCTAssertEqual(second.id, first.id)
    XCTAssertEqual(store.notes.count, 1)
    XCTAssertEqual(second.mailbox, .inbox)
  }

  func testCreateBlankNoteCreatesOneAfterBlankNoteHasContent() throws {
    let store = makeStore()
    let filledNote = try XCTUnwrap(store.createBlankNote())
    store.updateNote(id: filledNote.id, content: "내용 있는 노트")

    let blankNote = try XCTUnwrap(store.createBlankNote())

    XCTAssertNotEqual(blankNote.id, filledNote.id)
    XCTAssertEqual(store.notes.count, 2)
    XCTAssertEqual(blankNote.content, "")
    XCTAssertEqual(blankNote.mailbox, .inbox)
  }

  func testCreateBlankNoteTreatsWhitespaceOnlyContentAsBlank() throws {
    let store = makeStore()
    let whitespaceNote = try XCTUnwrap(store.createBlankNote())
    store.updateNote(id: whitespaceNote.id, content: "   \n  ")

    let blankNote = try XCTUnwrap(store.createBlankNote())

    XCTAssertEqual(blankNote.id, whitespaceNote.id)
    XCTAssertEqual(store.notes.count, 1)
  }

  func testCreateBlankNoteDoesNotReuseArchivedBlankNote() throws {
    let store = makeStore()
    let archivedBlankNote = try XCTUnwrap(store.createBlankNote())
    store.moveNote(id: archivedBlankNote.id, to: .archive)

    let inboxBlankNote = try XCTUnwrap(store.createBlankNote())

    XCTAssertNotEqual(inboxBlankNote.id, archivedBlankNote.id)
    XCTAssertEqual(inboxBlankNote.mailbox, .inbox)
    XCTAssertEqual(store.notes.count, 2)
  }

  private func makeStore() -> NoteStore {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    return NoteStore(databaseURL: databaseURL)
  }
}
