import XCTest
@testable import ShuffleNoteMac

@MainActor
final class NoteStoreCloudSyncTests: XCTestCase {
  func testDeletingNoteCreatesDeletedMarkerForCloudSync() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "삭제할 노트"))

    store.deleteNote(id: note.id)

    XCTAssertEqual(store.deletedNoteMarkers().map(\.id), [note.id])
    XCTAssertTrue(store.notes.isEmpty)
  }

  func testRemovingSyncedRemoteDeleteDoesNotCreateLocalDeletedMarker() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "원격에서 지울 노트"))

    store.removeSyncedNotes(ids: [note.id])

    XCTAssertTrue(store.notes.isEmpty)
    XCTAssertTrue(store.deletedNoteMarkers().isEmpty)
  }

  func testReplacingSyncedNoteNormalizesKoreanAndKeepsQuickInputPosition() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "기존 노트"))
    store.updateQuickInputPosition(id: note.id, position: WindowPosition(x: 120, y: 240))

    let decomposedContent = "\u{1103}\u{1169}\u{11BC}\u{1100}\u{1175}화 노트"
    store.replaceSyncedNotes([
      CloudNoteSnapshot(
        id: note.id,
        content: decomposedContent,
        createdAt: note.createdAt,
        updatedAt: note.updatedAt + 100,
        likeScore: 2,
        characterCount: decomposedContent.count,
        wordCount: 2
      )
    ])

    let syncedNote = try XCTUnwrap(store.notes.first)
    XCTAssertEqual(syncedNote.content, decomposedContent.precomposedStringWithCanonicalMapping)
    XCTAssertEqual(syncedNote.content.unicodeScalars.first, "\u{B3D9}")
    XCTAssertEqual(syncedNote.quickInputX, 120)
    XCTAssertEqual(syncedNote.quickInputY, 240)
  }

  func testReplacingSyncedNoteUsesRemoteContentWhenLocalNoteIsBlank() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "임시 노트"))
    Thread.sleep(forTimeInterval: 0.01)
    store.updateNote(id: note.id, content: "")
    let blankNote = try XCTUnwrap(store.notes.first)
    XCTAssertGreaterThan(blankNote.updatedAt, note.createdAt)

    store.replaceSyncedNotes([
      CloudNoteSnapshot(
        id: note.id,
        content: "ollama launch codex",
        createdAt: note.createdAt,
        updatedAt: note.createdAt,
        likeScore: 0,
        characterCount: 19,
        wordCount: 3
      )
    ])

    let syncedNote = try XCTUnwrap(store.notes.first)
    XCTAssertEqual(syncedNote.content, "ollama launch codex")
  }

  private func makeStore() -> NoteStore {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    return NoteStore(databaseURL: databaseURL)
  }
}
