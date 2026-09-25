import Foundation
import XCTest
@testable import ShuffleNoteMac

final class MigrationInventoryServiceTests: XCTestCase {
  func testBuildsInventoriesAndBodyFreeClassificationsWithoutChangingDriveFiles() throws {
    let root = makeTemporaryDirectory()
    let drive = root.appendingPathComponent("Notes", isDirectory: true)
    try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
    let local = note(id: "shared", content: "same body", updatedAt: 200)
    let exactURL = drive.appendingPathComponent("shared.md")
    try CloudDriveMarkdownCodec.encode(local).write(to: exactURL, atomically: true, encoding: .utf8)
    try CloudDriveMarkdownCodec.encode(note(id: "remote-only", content: "remote", updatedAt: 10))
      .write(to: drive.appendingPathComponent("remote-only.md"), atomically: true, encoding: .utf8)
    let before = try Data(contentsOf: exactURL)

    let result = MigrationInventoryService().scan(
      localNotes: [local, note(id: "local-only", content: "local", updatedAt: 20)],
      deletedNotes: [DeletedNoteMarker(id: "deleted", deletedAt: 300)],
      driveNotesURL: drive
    )

    XCTAssertNotNil(result.localInventory)
    XCTAssertNotNil(result.driveInventory)
    XCTAssertTrue(result.blockers.isEmpty)
    XCTAssertEqual(result.comparisons, [
      .init(documentID: "deleted", classification: .localDeletion),
      .init(documentID: "local-only", classification: .missingFromDrive),
      .init(documentID: "remote-only", classification: .missingFromLocal),
      .init(documentID: "shared", classification: .exactMatch),
    ])
    XCTAssertEqual(try Data(contentsOf: exactURL), before)
    XCTAssertFalse(String(decoding: result.localInventory!.canonicalSerialization, as: UTF8.self).contains("same body"))
  }

  func testConflictingSameIDIsReportedWithoutChoosingTimestampWinner() throws {
    let drive = makeTemporaryDirectory()
    let remote = note(id: "shared", content: "Drive copy", updatedAt: 999_999)
    try CloudDriveMarkdownCodec.encode(remote).write(
      to: drive.appendingPathComponent("shared.md"), atomically: true, encoding: .utf8
    )

    let result = MigrationInventoryService().scan(
      localNotes: [note(id: "shared", content: "Local copy", updatedAt: 1)],
      deletedNotes: [],
      driveNotesURL: drive
    )

    XCTAssertEqual(result.comparisons, [.init(documentID: "shared", classification: .conflict)])
    XCTAssertTrue(result.blockers.isEmpty)
  }

  func testMalformedFileMakesDriveInventoryIncomplete() throws {
    let drive = makeTemporaryDirectory()
    try "---\nid: broken\ncreatedAt: nope\n---\nbody".write(
      to: drive.appendingPathComponent("broken.md"), atomically: true, encoding: .utf8
    )

    let result = MigrationInventoryService().scan(localNotes: [], deletedNotes: [], driveNotesURL: drive)

    XCTAssertNil(result.driveInventory)
    XCTAssertEqual(result.blockers, [.init(source: "iCloudDriveMarkdown", documentID: "broken", reason: .malformedMarkdown)])
  }

  func testFilenameFrontmatterMismatchBlocksDriveInventory() throws {
    let drive = makeTemporaryDirectory()
    try CloudDriveMarkdownCodec.encode(note(id: "frontmatter-id", content: "body", updatedAt: 1)).write(
      to: drive.appendingPathComponent("filename-id.md"), atomically: true, encoding: .utf8
    )

    let result = MigrationInventoryService().scan(localNotes: [], deletedNotes: [], driveNotesURL: drive)

    XCTAssertNil(result.driveInventory)
    XCTAssertEqual(result.blockers, [.init(
      source: "iCloudDriveMarkdown", documentID: "filename-id", reason: .filenameFrontmatterIDMismatch
    )])
  }

  func testDuplicateLocalLogicalIDBlocksLocalInventory() throws {
    let drive = makeTemporaryDirectory()

    let result = MigrationInventoryService().scan(
      localNotes: [note(id: "duplicate", content: "one", updatedAt: 1), note(id: "duplicate", content: "two", updatedAt: 2)],
      deletedNotes: [],
      driveNotesURL: drive
    )

    XCTAssertNil(result.localInventory)
    XCTAssertEqual(result.blockers, [.init(source: "localSQLite", documentID: "duplicate", reason: .duplicateID)])
  }

  func testDuplicateDriveLogicalIDBlocksDriveInventory() throws {
    let drive = makeTemporaryDirectory()
    let duplicate = CloudDriveMarkdownCodec.encode(note(id: "duplicate", content: "body", updatedAt: 1))
    try duplicate.write(to: drive.appendingPathComponent("duplicate.md"), atomically: true, encoding: .utf8)
    try duplicate.write(to: drive.appendingPathComponent("other-name.md"), atomically: true, encoding: .utf8)

    let result = MigrationInventoryService().scan(localNotes: [], deletedNotes: [], driveNotesURL: drive)

    XCTAssertNil(result.driveInventory)
    XCTAssertEqual(result.blockers, [
      .init(source: "iCloudDriveMarkdown", documentID: "duplicate", reason: .duplicateID),
      .init(source: "iCloudDriveMarkdown", documentID: "other-name", reason: .filenameFrontmatterIDMismatch),
    ])
  }

  private func note(id: String, content: String, updatedAt: Int64) -> CloudNoteSnapshot {
    CloudNoteSnapshot(
      id: id, content: content, createdAt: 100, updatedAt: updatedAt,
      likeScore: 0, characterCount: 0, wordCount: 0
    )
  }

  private func makeTemporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
  }
}
