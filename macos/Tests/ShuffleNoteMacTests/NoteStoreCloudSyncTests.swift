import XCTest
@testable import ShuffleNoteMac

@MainActor
final class NoteStoreCloudSyncTests: XCTestCase {
  func testDeletingNoteMovesToTrashWithoutDeletedMarker() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "삭제할 노트"))

    store.deleteNote(id: note.id)

    XCTAssertEqual(store.notes.map(\.id), [note.id])
    XCTAssertEqual(store.notes.first?.mailbox, .trash)
    XCTAssertTrue(store.deletedNoteMarkers().isEmpty)
  }

  func testPermanentlyDeletingNoteCreatesDeletedMarkerForCloudSync() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "영구 삭제할 노트"))

    store.permanentlyDeleteNote(id: note.id)

    XCTAssertEqual(store.deletedNoteMarkers().map(\.id), [note.id])
    XCTAssertTrue(store.notes.isEmpty)
  }

  func testMoveNoteUpdatesMailboxAndUpdatedAt() throws {
    let store = makeStore()
    let note = try XCTUnwrap(store.addNote(content: "보관할 노트"))

    store.moveNote(id: note.id, to: .archive)

    let movedNote = try XCTUnwrap(store.notes.first)
    XCTAssertEqual(movedNote.mailbox, .archive)
    XCTAssertGreaterThanOrEqual(movedNote.updatedAt, note.updatedAt)
    XCTAssertTrue(store.deletedNoteMarkers().isEmpty)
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
        mailbox: .archive,
        characterCount: decomposedContent.count,
        wordCount: 2
      )
    ])

    let syncedNote = try XCTUnwrap(store.notes.first)
    XCTAssertEqual(syncedNote.content, decomposedContent.precomposedStringWithCanonicalMapping)
    XCTAssertEqual(syncedNote.content.unicodeScalars.first, "\u{B3D9}")
    XCTAssertEqual(syncedNote.mailbox, .archive)
    XCTAssertEqual(syncedNote.quickInputX, 120)
    XCTAssertEqual(syncedNote.quickInputY, 240)
  }

  private func makeStore() -> NoteStore {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let databaseURL = directory.appendingPathComponent("shufflenote-test.db")
    return NoteStore(databaseURL: databaseURL)
  }
}
