import Foundation
import XCTest
@testable import ShuffleNoteMac

final class CloudDriveNoteSyncServiceTests: XCTestCase {
  func testSyncWritesEveryNoteAsReadableMarkdownWithYamlFrontmatter() async throws {
    let rootURL = makeTemporaryDirectory()
    let service = CloudDriveNoteSyncService(rootURL: rootURL)
    let notes = [
      CloudNoteSnapshot(
        id: "note-a",
        content: "첫 문장\n\n- 목록",
        createdAt: 100,
        updatedAt: 200,
        likeScore: 3,
        characterCount: 0,
        wordCount: 0
      ),
      CloudNoteSnapshot(
        id: "note-b",
        content: "Second note",
        createdAt: 300,
        updatedAt: 400,
        likeScore: 1,
        characterCount: 0,
        wordCount: 0
      ),
    ]

    let report = try await service.syncNotes(localNotes: notes, deletedNotes: [])

    let noteAURL = rootURL.appendingPathComponent("Notes/note-a.md")
    let noteBURL = rootURL.appendingPathComponent("Notes/note-b.md")
    let noteA = try String(contentsOf: noteAURL, encoding: .utf8)
    let noteB = try String(contentsOf: noteBURL, encoding: .utf8)

    XCTAssertEqual(report.uploadedCount, 2)
    XCTAssertEqual(Set(report.notes.map(\.id)), ["note-a", "note-b"])
    XCTAssertTrue(FileManager.default.fileExists(atPath: noteBURL.path))
    XCTAssertTrue(noteA.hasPrefix("---\n"))
    XCTAssertTrue(noteA.contains("id: note-a\n"))
    XCTAssertTrue(noteA.contains("createdAt: 100\n"))
    XCTAssertTrue(noteA.contains("updatedAt: 200\n"))
    XCTAssertTrue(noteA.contains("likeScore: 3\n"))
    XCTAssertTrue(noteA.contains("characterCount: 10\n"))
    XCTAssertTrue(noteA.contains("wordCount: 4\n"))
    XCTAssertTrue(noteA.contains("\n---\n\n첫 문장\n\n- 목록"))
    XCTAssertTrue(noteB.contains("\n---\n\nSecond note"))
  }

  func testLocalDeletionRemovesMarkdownAndClearsDeletedMarker() async throws {
    let rootURL = makeTemporaryDirectory()
    let notesURL = rootURL.appendingPathComponent("Notes", isDirectory: true)
    try FileManager.default.createDirectory(at: notesURL, withIntermediateDirectories: true)
    let deletedURL = notesURL.appendingPathComponent("deleted-note.md")
    try "external note".write(to: deletedURL, atomically: true, encoding: .utf8)
    let service = CloudDriveNoteSyncService(rootURL: rootURL)

    let report = try await service.syncNotes(
      localNotes: [],
      deletedNotes: [DeletedNoteMarker(id: "deleted-note", deletedAt: 500)]
    )

    XCTAssertFalse(FileManager.default.fileExists(atPath: deletedURL.path))
    XCTAssertEqual(report.deletedCount, 1)
    XCTAssertEqual(report.clearedDeletedNoteIDs, ["deleted-note"])
  }

  private func makeTemporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    addTeardownBlock {
      try? FileManager.default.removeItem(at: url)
    }
    return url
  }
}
