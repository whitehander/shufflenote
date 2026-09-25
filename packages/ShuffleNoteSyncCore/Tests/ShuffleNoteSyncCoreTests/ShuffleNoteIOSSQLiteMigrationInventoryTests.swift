import XCTest
@testable import ShuffleNoteSyncCore

final class ShuffleNoteIOSSQLiteMigrationInventoryTests: XCTestCase {
  func testBuildsCompleteInventoryWithOnlyCountsAndFingerprint() throws {
    let summary = try ShuffleNoteIOSSQLiteMigrationInventoryBuilder.build(
      liveRows: [
        .init(
          id: "live-a",
          content: "hello",
          createdAt: 100,
          updatedAt: 200,
          likeScore: 3,
          latitude: 37.5,
          longitude: nil,
          characterCount: 5,
          wordCount: 1
        )
      ],
      tombstoneRows: [
        .init(id: "deleted-a", deletedAt: 300)
      ]
    )

    XCTAssertEqual(summary.inventory.sourceKind, "iosSQLite")
    XCTAssertEqual(summary.liveCount, 1)
    XCTAssertEqual(summary.tombstoneCount, 1)
    XCTAssertEqual(summary.inventory.items.map(\.documentID), ["deleted-a", "live-a"])
    XCTAssertTrue(summary.inventory.items[0].isTombstone)
    XCTAssertFalse(summary.inventory.items[1].isTombstone)
    XCTAssertEqual(summary.fingerprint.count, 64)
  }

  func testFingerprintIsDeterministicAndIndependentOfRowOrder() throws {
    let liveA = ShuffleNoteIOSSQLiteLiveNoteRow(
      id: "live-a",
      content: "alpha",
      createdAt: 1,
      updatedAt: 2,
      likeScore: 3,
      latitude: nil,
      longitude: 126.9,
      characterCount: 5,
      wordCount: 1
    )
    let liveB = ShuffleNoteIOSSQLiteLiveNoteRow(
      id: "live-b",
      content: "beta",
      createdAt: 4,
      updatedAt: 5,
      likeScore: 6,
      latitude: nil,
      longitude: nil,
      characterCount: 4,
      wordCount: 1
    )
    let tombstone = ShuffleNoteIOSSQLiteTombstoneRow(id: "deleted-a", deletedAt: 7)

    let forward = try ShuffleNoteIOSSQLiteMigrationInventoryBuilder.build(liveRows: [liveA, liveB], tombstoneRows: [tombstone])
    let reverse = try ShuffleNoteIOSSQLiteMigrationInventoryBuilder.build(liveRows: [liveB, liveA], tombstoneRows: [tombstone])

    XCTAssertEqual(forward.fingerprint, reverse.fingerprint)
    XCTAssertEqual(forward.inventory.canonicalSerialization, reverse.inventory.canonicalSerialization)
  }

  func testFingerprintChangesForAnyLivePayloadField() throws {
    let base = ShuffleNoteIOSSQLiteLiveNoteRow(
      id: "live-a",
      content: "alpha",
      createdAt: 1,
      updatedAt: 2,
      likeScore: 3,
      latitude: 4.5,
      longitude: 6.7,
      characterCount: 5,
      wordCount: 1
    )
    let baseFingerprint = try ShuffleNoteIOSSQLiteMigrationInventoryBuilder
      .build(liveRows: [base], tombstoneRows: [])
      .fingerprint

    let variants = [
      ShuffleNoteIOSSQLiteLiveNoteRow(id: "live-a", content: "changed", createdAt: 1, updatedAt: 2, likeScore: 3, latitude: 4.5, longitude: 6.7, characterCount: 5, wordCount: 1),
      ShuffleNoteIOSSQLiteLiveNoteRow(id: "live-a", content: "alpha", createdAt: 9, updatedAt: 2, likeScore: 3, latitude: 4.5, longitude: 6.7, characterCount: 5, wordCount: 1),
      ShuffleNoteIOSSQLiteLiveNoteRow(id: "live-a", content: "alpha", createdAt: 1, updatedAt: 9, likeScore: 3, latitude: 4.5, longitude: 6.7, characterCount: 5, wordCount: 1),
      ShuffleNoteIOSSQLiteLiveNoteRow(id: "live-a", content: "alpha", createdAt: 1, updatedAt: 2, likeScore: 9, latitude: 4.5, longitude: 6.7, characterCount: 5, wordCount: 1),
      ShuffleNoteIOSSQLiteLiveNoteRow(id: "live-a", content: "alpha", createdAt: 1, updatedAt: 2, likeScore: 3, latitude: nil, longitude: 6.7, characterCount: 5, wordCount: 1),
      ShuffleNoteIOSSQLiteLiveNoteRow(id: "live-a", content: "alpha", createdAt: 1, updatedAt: 2, likeScore: 3, latitude: 4.5, longitude: nil, characterCount: 5, wordCount: 1),
      ShuffleNoteIOSSQLiteLiveNoteRow(id: "live-a", content: "alpha", createdAt: 1, updatedAt: 2, likeScore: 3, latitude: 4.5, longitude: 6.7, characterCount: 9, wordCount: 1),
      ShuffleNoteIOSSQLiteLiveNoteRow(id: "live-a", content: "alpha", createdAt: 1, updatedAt: 2, likeScore: 3, latitude: 4.5, longitude: 6.7, characterCount: 5, wordCount: 9)
    ]

    for variant in variants {
      let fingerprint = try ShuffleNoteIOSSQLiteMigrationInventoryBuilder
        .build(liveRows: [variant], tombstoneRows: [])
        .fingerprint
      XCTAssertNotEqual(baseFingerprint, fingerprint)
    }
  }

  func testFingerprintChangesForTombstoneDeletedAt() throws {
    let base = try ShuffleNoteIOSSQLiteMigrationInventoryBuilder
      .build(liveRows: [], tombstoneRows: [.init(id: "deleted-a", deletedAt: 1)])
      .fingerprint
    let changed = try ShuffleNoteIOSSQLiteMigrationInventoryBuilder
      .build(liveRows: [], tombstoneRows: [.init(id: "deleted-a", deletedAt: 2)])
      .fingerprint

    XCTAssertNotEqual(base, changed)
  }

  func testInvalidSourceRowsThrowBeforeCompleteFingerprintCanBeReported() {
    XCTAssertThrowsError(try ShuffleNoteIOSSQLiteMigrationInventoryBuilder.build(
      liveRows: [.init(id: " ", content: "bad", createdAt: 1, updatedAt: 1, likeScore: 0, latitude: nil, longitude: nil, characterCount: 3, wordCount: 1)],
      tombstoneRows: []
    )) {
      XCTAssertEqual($0 as? ShuffleNoteIOSSQLiteMigrationInventoryError, .emptyLiveNoteID)
    }

    XCTAssertThrowsError(try ShuffleNoteIOSSQLiteMigrationInventoryBuilder.build(
      liveRows: [
        .init(id: "same", content: "a", createdAt: 1, updatedAt: 1, likeScore: 0, latitude: nil, longitude: nil, characterCount: 1, wordCount: 1),
        .init(id: "same", content: "b", createdAt: 1, updatedAt: 1, likeScore: 0, latitude: nil, longitude: nil, characterCount: 1, wordCount: 1)
      ],
      tombstoneRows: []
    )) {
      XCTAssertEqual($0 as? ShuffleNoteIOSSQLiteMigrationInventoryError, .duplicateLiveNoteID)
    }

    XCTAssertThrowsError(try ShuffleNoteIOSSQLiteMigrationInventoryBuilder.build(
      liveRows: [],
      tombstoneRows: [.init(id: "same", deletedAt: 1), .init(id: "same", deletedAt: 2)]
    )) {
      XCTAssertEqual($0 as? ShuffleNoteIOSSQLiteMigrationInventoryError, .duplicateTombstoneID)
    }

    XCTAssertThrowsError(try ShuffleNoteIOSSQLiteMigrationInventoryBuilder.build(
      liveRows: [.init(id: "same", content: "a", createdAt: 1, updatedAt: 1, likeScore: 0, latitude: nil, longitude: nil, characterCount: 1, wordCount: 1)],
      tombstoneRows: [.init(id: "same", deletedAt: 1)]
    )) {
      XCTAssertEqual($0 as? ShuffleNoteIOSSQLiteMigrationInventoryError, .liveTombstoneConflict)
    }
  }
}
