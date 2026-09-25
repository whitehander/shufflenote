import CryptoKit
import Foundation

public enum ShuffleNoteSyncMigrationInventoryError: Error, Sendable, Equatable {
  case emptySourceKind
  case emptyDocumentID
  case duplicateDocumentID(String)
  case invalidSHA256(documentID: String)
}

/// A validated, deterministic snapshot of the complete source inventory for a migration.
public struct ShuffleNoteSyncMigrationInventory: Sendable, Equatable {
  public let sourceKind: String
  public let items: [ShuffleNoteSyncMigrationSourceItem]
  public let canonicalSerialization: Data
  public let fingerprint: String

  public init(sourceKind: String, items: [ShuffleNoteSyncMigrationSourceItem]) throws {
    guard !sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw ShuffleNoteSyncMigrationInventoryError.emptySourceKind
    }

    var seenIDs = Set<String>()
    let normalizedItems = try items.map { item -> ShuffleNoteSyncMigrationSourceItem in
      guard !item.documentID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw ShuffleNoteSyncMigrationInventoryError.emptyDocumentID
      }
      guard seenIDs.insert(item.documentID).inserted else {
        throw ShuffleNoteSyncMigrationInventoryError.duplicateDocumentID(item.documentID)
      }
      let hash = item.sourcePayloadHash.lowercased()
      guard hash.utf8.count == 64, hash.utf8.allSatisfy({
        ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102)
      }) else {
        throw ShuffleNoteSyncMigrationInventoryError.invalidSHA256(documentID: item.documentID)
      }
      return ShuffleNoteSyncMigrationSourceItem(
        documentID: item.documentID,
        sourcePayloadHash: hash,
        isTombstone: item.isTombstone
      )
    }.sorted { $0.documentID < $1.documentID }

    var serialization = Data("ShuffleNoteSyncMigrationInventory\0v1".utf8)
    Self.append(sourceKind, to: &serialization)
    Self.append(UInt64(normalizedItems.count), to: &serialization)
    for item in normalizedItems {
      Self.append(item.documentID, to: &serialization)
      Self.append(item.sourcePayloadHash, to: &serialization)
      serialization.append(item.isTombstone ? 1 : 0)
    }

    self.sourceKind = sourceKind
    self.items = normalizedItems
    self.canonicalSerialization = serialization
    self.fingerprint = SHA256.hash(data: serialization).map { String(format: "%02x", $0) }.joined()
  }

  private static func append(_ value: String, to data: inout Data) {
    let bytes = Data(value.utf8)
    append(UInt64(bytes.count), to: &data)
    data.append(bytes)
  }

  private static func append(_ value: UInt64, to data: inout Data) {
    var bigEndian = value.bigEndian
    withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
  }
}
