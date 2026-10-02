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
  }

  func testCreateBlankNoteCreatesOneAfterBlankNoteHasContent() throws {
    let store = makeStore()
    let filledNote = try XCTUnwrap(store.createBlankNote())
    store.updateNote(id: filledNote.id, content: "내용 있는 노트")

    let blankNote = try XCTUnwrap(store.createBlankNote())

    XCTAssertNotEqual(blankNote.id, filledNote.id)
    XCTAssertEqual(store.notes.count, 2)
    XCTAssertEqual(blankNote.content, "")
  }

  func testCreateBlankNoteTreatsWhitespaceOnlyContentAsBlank() throws {
    let store = makeStore()
    let whitespaceNote = try XCTUnwrap(store.createBlankNote())
    store.updateNote(id: whitespaceNote.id, content: "   \n  ")

    let blankNote = try XCTUnwrap(store.createBlankNote())

    XCTAssertEqual(blankNote.id, whitespaceNote.id)
    XCTAssertEqual(store.notes.count, 1)
  }

  func testAdjustLikeScorePreservesBodyAndPersistsNegativeScore() throws {
    let databaseURL = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
      .appendingPathComponent("shufflenote-test.db")
    let store = NoteStore(databaseURL: databaseURL)
    let note = try XCTUnwrap(store.createBlankNote())
    store.updateNote(id: note.id, content: "본문 유지")

    store.adjustLikeScore(id: note.id, delta: -1)

    let adjusted = try XCTUnwrap(store.notes.first { $0.id == note.id })
    XCTAssertEqual(adjusted.likeScore, -1)
    XCTAssertEqual(adjusted.content, "본문 유지")
    let reloaded = NoteStore(databaseURL: databaseURL)
    XCTAssertEqual(reloaded.notes.first { $0.id == note.id }?.likeScore, -1)
    XCTAssertEqual(reloaded.notes.first { $0.id == note.id }?.content, "본문 유지")
  }

  private func makeStore() -> NoteStore {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    return NoteStore(databaseURL: databaseURL)
  }
}
