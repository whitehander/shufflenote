import XCTest
@testable import ShuffleNoteMac

final class CloudNoteSyncTests: XCTestCase {
  func testDeletionProtectionRetainsRecentlyClearedTombstone() {
    let recentlyDeleted = DeletedNoteMarker(id: "recent-note", deletedAt: 1_700_000_040_000)

    let retainedIDs = CloudNoteDeletionProtection.retainedDeletedNoteIDs(
      from: [recentlyDeleted],
      clearedDeletedNoteIDs: [recentlyDeleted.id]
    )

    XCTAssertEqual(retainedIDs, [recentlyDeleted.id])
  }

  func testDeletionProtectionRetainsAgedTombstone() {
    let agedDeletion = DeletedNoteMarker(id: "aged-note", deletedAt: 1)

    let retainedIDs = CloudNoteDeletionProtection.retainedDeletedNoteIDs(
      from: [agedDeletion],
      clearedDeletedNoteIDs: [agedDeletion.id]
    )

    XCTAssertEqual(retainedIDs, [agedDeletion.id])
  }

  func testDeletionProtectionFiltersStaleRemoteNoteWithLocalTombstone() {
    let staleRemoteNote = CloudNoteSnapshot(
      id: "recent-note",
      content: "삭제되기 전 노트",
      createdAt: 1,
      updatedAt: 2,
      likeScore: 0,
      characterCount: 8,
      wordCount: 2
    )
    let tombstone = DeletedNoteMarker(id: staleRemoteNote.id, deletedAt: 3)

    let filteredNotes = CloudNoteDeletionProtection.excludingDeletedNotes(
      [staleRemoteNote],
      deletedNotes: [tombstone]
    )

    XCTAssertTrue(filteredNotes.isEmpty)
  }

  func testCloudPayloadNormalizesKoreanContentToPrecomposedForm() {
    let decomposedContent = "\u{1100}\u{1161}\u{11A8}\u{1102}\u{1161}\u{11AB} 메모"
    let note = Note(
      id: "note-1",
      content: decomposedContent,
      createdAt: 1,
      updatedAt: 2,
      likeScore: 0,
      characterCount: decomposedContent.count,
      wordCount: 2,
      quickInputX: nil,
      quickInputY: nil
    )

    let snapshot = CloudNoteSnapshot(note: note)

    XCTAssertEqual(snapshot.content, decomposedContent.precomposedStringWithCanonicalMapping)
    XCTAssertEqual(snapshot.content.unicodeScalars.first, "\u{AC01}")
  }

  func testMergeUsesNewestNoteAndPreservesPrecomposedKoreanContent() {
    let decomposedRemoteContent = "\u{1102}\u{1169}\u{1110}\u{1173} 동기화"
    let local = CloudNoteSnapshot(
      id: "shared-note",
      content: "오래된 노트",
      createdAt: 1,
      updatedAt: 10,
      likeScore: 0,
      characterCount: 6,
      wordCount: 2
    )
    let remote = CloudNoteSnapshot(
      id: "shared-note",
      content: decomposedRemoteContent,
      createdAt: 1,
      updatedAt: 20,
      likeScore: 3,
      characterCount: decomposedRemoteContent.count,
      wordCount: 2
    )

    let merged = CloudNoteMerger.merge(
      localNotes: [local],
      remoteNotes: [remote],
      localDeletedNoteIDs: [],
      remoteDeletedNoteIDs: []
    )

    XCTAssertEqual(merged.notes, [remote.normalizedForStorage()])
    XCTAssertEqual(merged.notes.first?.content.unicodeScalars.first, "\u{B178}")
  }
}
