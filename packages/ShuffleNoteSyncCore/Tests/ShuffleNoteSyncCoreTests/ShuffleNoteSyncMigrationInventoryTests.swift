import XCTest
@testable import ShuffleNoteSyncCore

final class ShuffleNoteSyncMigrationInventoryTests: XCTestCase {
  private let hashA = String(repeating: "a", count: 64)
  private let hashB = String(repeating: "b", count: 64)

  func testInventoryIsIndependentOfInputOrderAndExposesSortedLedgerItems() throws {
    let a = ShuffleNoteSyncMigrationSourceItem(documentID: "a", sourcePayloadHash: hashA, isTombstone: false)
    let b = ShuffleNoteSyncMigrationSourceItem(documentID: "b", sourcePayloadHash: hashB, isTombstone: true)

    let forward = try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: [a, b])
    let reverse = try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: [b, a])

    XCTAssertEqual(forward.fingerprint, reverse.fingerprint)
    XCTAssertEqual(forward.canonicalSerialization, reverse.canonicalSerialization)
    XCTAssertEqual(forward.items.map(\.documentID), ["a", "b"])
    XCTAssertEqual(forward.items, [a, b])
  }

  func testFingerprintChangesWithSourceIdentityItemIdentityHashAndTombstone() throws {
    let base = try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: [
      .init(documentID: "a", sourcePayloadHash: hashA, isTombstone: false)
    ])
    let variants = [
      try ShuffleNoteSyncMigrationInventory(sourceKind: "cloudKit", items: base.items),
      try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: [.init(documentID: "b", sourcePayloadHash: hashA, isTombstone: false)]),
      try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: [.init(documentID: "a", sourcePayloadHash: hashB, isTombstone: false)]),
      try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: [.init(documentID: "a", sourcePayloadHash: hashA, isTombstone: true)])
    ]

    for variant in variants {
      XCTAssertNotEqual(base.fingerprint, variant.fingerprint)
    }
  }

  func testRejectsEmptySourceAndDocumentIdentity() {
    XCTAssertThrowsError(try ShuffleNoteSyncMigrationInventory(sourceKind: "  ", items: [])) {
      XCTAssertEqual($0 as? ShuffleNoteSyncMigrationInventoryError, .emptySourceKind)
    }
    XCTAssertThrowsError(try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: [
      .init(documentID: "\n", sourcePayloadHash: hashA, isTombstone: false)
    ])) {
      XCTAssertEqual($0 as? ShuffleNoteSyncMigrationInventoryError, .emptyDocumentID)
    }
  }

  func testRejectsDuplicateDocumentIDs() {
    let items = [
      ShuffleNoteSyncMigrationSourceItem(documentID: "same", sourcePayloadHash: hashA, isTombstone: false),
      ShuffleNoteSyncMigrationSourceItem(documentID: "same", sourcePayloadHash: hashB, isTombstone: true)
    ]
    XCTAssertThrowsError(try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: items)) {
      XCTAssertEqual($0 as? ShuffleNoteSyncMigrationInventoryError, .duplicateDocumentID("same"))
    }
  }

  func testRejectsMalformedSHA256AndNormalizesUppercaseHex() throws {
    for malformed in ["", String(repeating: "a", count: 63), String(repeating: "g", count: 64)] {
      XCTAssertThrowsError(try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: [
        .init(documentID: "a", sourcePayloadHash: malformed, isTombstone: false)
      ])) {
        XCTAssertEqual($0 as? ShuffleNoteSyncMigrationInventoryError, .invalidSHA256(documentID: "a"))
      }
    }
    let uppercase = try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: [
      .init(documentID: "a", sourcePayloadHash: String(repeating: "A", count: 64), isTombstone: false)
    ])
    XCTAssertEqual(uppercase.items[0].sourcePayloadHash, hashA)
  }

  func testCanonicalSerializationAndFingerprintAreStable() throws {
    let inventory = try ShuffleNoteSyncMigrationInventory(sourceKind: "drive", items: [
      .init(documentID: "a", sourcePayloadHash: String(repeating: "0", count: 64), isTombstone: false)
    ])
    XCTAssertEqual(inventory.canonicalSerialization.map { String(format: "%02x", $0) }.joined(),
                   "53687566666c654e6f746553796e634d6967726174696f6e496e76656e746f727900763100000000000000056472697665000000000000000100000000000000016100000000000000403030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303000")
    XCTAssertEqual(inventory.fingerprint, "0531335bc11828035e5941733ed7bb4b0b423683ab07402d0caef0181cda4be8")
  }
}
