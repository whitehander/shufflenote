import CryptoKit
import Foundation

public enum ShuffleNoteIOSSQLiteMigrationInventoryError: Error, Sendable, Equatable {
  case emptyLiveNoteID
  case emptyTombstoneID
  case duplicateLiveNoteID
  case duplicateTombstoneID
  case liveTombstoneConflict
}

public struct ShuffleNoteIOSSQLiteLiveNoteRow: Sendable, Equatable {
  public let id: String
  public let content: String
  public let createdAt: Int64
  public let updatedAt: Int64
  public let likeScore: Int64
  public let latitude: Double?
  public let longitude: Double?
  public let characterCount: Int64
  public let wordCount: Int64

  public init(
    id: String,
    content: String,
    createdAt: Int64,
    updatedAt: Int64,
    likeScore: Int64,
    latitude: Double?,
    longitude: Double?,
    characterCount: Int64,
    wordCount: Int64
  ) {
    self.id = id
    self.content = content
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.likeScore = likeScore
    self.latitude = latitude
    self.longitude = longitude
    self.characterCount = characterCount
    self.wordCount = wordCount
  }
}

public struct ShuffleNoteIOSSQLiteTombstoneRow: Sendable, Equatable {
  public let id: String
  public let deletedAt: Int64

  public init(id: String, deletedAt: Int64) {
    self.id = id
    self.deletedAt = deletedAt
  }
}

public struct ShuffleNoteIOSSQLiteMigrationInventorySummary: Sendable, Equatable {
  public static let sourceKind = "iosSQLite"

  public let inventory: ShuffleNoteSyncMigrationInventory
  public let liveCount: Int
  public let tombstoneCount: Int

  public var fingerprint: String { inventory.fingerprint }
}

public enum ShuffleNoteIOSSQLiteMigrationInventoryBuilder {
  public static func build(
    liveRows: [ShuffleNoteIOSSQLiteLiveNoteRow],
    tombstoneRows: [ShuffleNoteIOSSQLiteTombstoneRow]
  ) throws -> ShuffleNoteIOSSQLiteMigrationInventorySummary {
    var liveIDs = Set<String>()
    var tombstoneIDs = Set<String>()
    var items: [ShuffleNoteSyncMigrationSourceItem] = []

    for row in liveRows {
      let id = row.id.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !id.isEmpty else { throw ShuffleNoteIOSSQLiteMigrationInventoryError.emptyLiveNoteID }
      guard liveIDs.insert(row.id).inserted else { throw ShuffleNoteIOSSQLiteMigrationInventoryError.duplicateLiveNoteID }
      items.append(.init(documentID: row.id, sourcePayloadHash: hashLiveRow(row), isTombstone: false))
    }

    for row in tombstoneRows {
      let id = row.id.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !id.isEmpty else { throw ShuffleNoteIOSSQLiteMigrationInventoryError.emptyTombstoneID }
      guard tombstoneIDs.insert(row.id).inserted else { throw ShuffleNoteIOSSQLiteMigrationInventoryError.duplicateTombstoneID }
      guard !liveIDs.contains(row.id) else { throw ShuffleNoteIOSSQLiteMigrationInventoryError.liveTombstoneConflict }
      items.append(.init(documentID: row.id, sourcePayloadHash: hashTombstoneRow(row), isTombstone: true))
    }

    return try .init(
      inventory: ShuffleNoteSyncMigrationInventory(sourceKind: ShuffleNoteIOSSQLiteMigrationInventorySummary.sourceKind, items: items),
      liveCount: liveRows.count,
      tombstoneCount: tombstoneRows.count
    )
  }

  private static func hashLiveRow(_ row: ShuffleNoteIOSSQLiteLiveNoteRow) -> String {
    var data = Data("ShuffleNoteIOSSQLiteLiveNoteRow\0v1".utf8)
    append(row.id, to: &data)
    append(row.content, to: &data)
    append(row.createdAt, to: &data)
    append(row.updatedAt, to: &data)
    append(row.likeScore, to: &data)
    append(row.latitude, to: &data)
    append(row.longitude, to: &data)
    append(row.characterCount, to: &data)
    append(row.wordCount, to: &data)
    return sha256(data)
  }

  private static func hashTombstoneRow(_ row: ShuffleNoteIOSSQLiteTombstoneRow) -> String {
    var data = Data("ShuffleNoteIOSSQLiteTombstoneRow\0v1".utf8)
    append(row.id, to: &data)
    append(row.deletedAt, to: &data)
    return sha256(data)
  }

  private static func append(_ value: String, to data: inout Data) {
    let bytes = Data(value.utf8)
    append(UInt64(bytes.count), to: &data)
    data.append(bytes)
  }

  private static func append(_ value: Int64, to data: inout Data) {
    var bigEndian = value.bigEndian
    withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
  }

  private static func append(_ value: UInt64, to data: inout Data) {
    var bigEndian = value.bigEndian
    withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
  }

  private static func append(_ value: Double?, to data: inout Data) {
    guard let value else {
      data.append(0)
      return
    }
    data.append(1)
    append(value.bitPattern, to: &data)
  }

  private static func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}
