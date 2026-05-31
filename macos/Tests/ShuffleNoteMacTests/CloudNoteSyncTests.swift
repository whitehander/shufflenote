import XCTest
@testable import ShuffleNoteMac

final class CloudNoteSyncTests: XCTestCase {
  func testCloudPayloadNormalizesKoreanContentToPrecomposedForm() {
    let decomposedContent = "\u{1100}\u{1161}\u{11A8}\u{1102}\u{1161}\u{11AB} 메모"
    let note = Note(
      id: "note-1",
      content: decomposedContent,
      createdAt: 1,
      updatedAt: 2,
      likeScore: 0,
      mailbox: .archive,
      characterCount: decomposedContent.count,
      wordCount: 2,
      quickInputX: nil,
      quickInputY: nil
    )

    let snapshot = CloudNoteSnapshot(note: note)

    XCTAssertEqual(snapshot.content, decomposedContent.precomposedStringWithCanonicalMapping)
    XCTAssertEqual(snapshot.content.unicodeScalars.first, "\u{AC01}")
    XCTAssertEqual(snapshot.mailbox, .archive)
  }

  func testMergeUsesNewestNoteAndPreservesPrecomposedKoreanContent() {
    let decomposedRemoteContent = "\u{1102}\u{1169}\u{1110}\u{1173} 동기화"
    let local = CloudNoteSnapshot(
      id: "shared-note",
      content: "오래된 노트",
      createdAt: 1,
      updatedAt: 10,
      likeScore: 0,
      mailbox: .inbox,
      characterCount: 6,
      wordCount: 2
    )
    let remote = CloudNoteSnapshot(
      id: "shared-note",
      content: decomposedRemoteContent,
      createdAt: 1,
      updatedAt: 20,
      likeScore: 3,
      mailbox: .archive,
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
    XCTAssertEqual(merged.notes.first?.mailbox, .archive)
  }

  func testSnapshotDefaultsMissingMailboxToInbox() {
    let snapshot = CloudNoteSnapshot(
      id: "legacy-note",
      content: "기존 노트",
      createdAt: 1,
      updatedAt: 2,
      likeScore: 0,
      characterCount: 5,
      wordCount: 2
    )

    XCTAssertEqual(snapshot.mailbox, .inbox)
  }
}
