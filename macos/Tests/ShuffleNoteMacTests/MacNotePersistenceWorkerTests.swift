import Foundation
import XCTest
import ShuffleNoteSyncCore
@testable import ShuffleNoteMac

@MainActor
final class MacNotePersistenceWorkerTests: XCTestCase {
  func testWorkerPersistsDraftAndDrainsPendingEditOffTheFacadePath() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("ShuffleNoteWorker-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }

    let worker = MacNotePersistenceWorker(databaseURL: directory.appendingPathComponent("notes.db"))
    let initial = try await worker.load()
    let created = try await worker.addNote(content: "worker base")
    let note = try XCTUnwrap(created.value)
    XCTAssertGreaterThan(created.snapshot.publicationSequence, initial.publicationSequence)

    let sessionID = UUID()
    let request = DraftSaveRequest(
      sessionID: sessionID,
      sessionEpoch: 1,
      noteID: note.id,
      kind: .existing,
      submittedRevision: 1,
      expectedContent: note.content,
      content: "worker saved draft 😀",
      createdAt: note.createdAt,
      position: nil,
      deleteIfEmpty: false
    )
    let persisted = try await worker.persistDrafts([request])
    guard case .saved(let ack) = persisted.outcomes.first else {
      return XCTFail("Worker must return a local save ACK only after the SQLite transaction commits.")
    }
    XCTAssertEqual(ack.savedContent, "worker saved draft 😀")
    XCTAssertEqual(persisted.snapshot.notes.first(where: { $0.id == note.id })?.content, "worker saved draft 😀")
    XCTAssertGreaterThan(persisted.snapshot.publicationSequence, created.snapshot.publicationSequence)

    let drained = try await worker.drain()
    let coreText = try await worker.withSyncRepositoryForTesting { repository in
      try repository.storedDocument(
        scope: .local(
          container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
          zone: ShuffleNoteSyncCloudKitContract.zoneName
        ),
        id: note.id
      ).text
    }
    XCTAssertEqual(coreText, "worker saved draft 😀")
    XCTAssertEqual(drained.notes.first(where: { $0.id == note.id })?.content, coreText)
    XCTAssertGreaterThan(drained.publicationSequence, persisted.snapshot.publicationSequence)
  }

  func testWorkerQueueSerializesConcurrentMutationsAndPublishesIncreasingSequences() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("ShuffleNoteWorker-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }

    let worker = MacNotePersistenceWorker(databaseURL: directory.appendingPathComponent("notes.db"))
    try await worker.load()
    async let first = worker.addNote(content: "first")
    async let second = worker.addNote(content: "second")
    async let third = worker.addNote(content: "third")
    let results = try await [first, second, third]
    XCTAssertTrue(results.allSatisfy { $0.value != nil })
    XCTAssertEqual(Set(results.map(\.snapshot.publicationSequence)).count, 3)

    let loaded = try await worker.load()
    XCTAssertEqual(Set(loaded.notes.map(\.content)), ["first", "second", "third"])
    XCTAssertGreaterThan(loaded.publicationSequence, results.map(\.snapshot.publicationSequence).max() ?? 0)
  }
}
