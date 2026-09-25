@preconcurrency import CloudKit
import CryptoKit
import Foundation
import ShuffleNoteSyncCore

enum LegacyCloudKitInventoryUnavailableReason: Equatable {
  case environmentNotConfigured
  case accountUnavailable
  case permissionDenied
  case invalidAccountScope
  case readFailed
}

enum LegacyCloudKitInventoryClientError: Error {
  case accountUnavailable
  case permissionDenied
  case readFailed
}

struct LegacyCloudKitInventoryBlocker: Equatable {
  enum Reason: Equatable { case duplicateID, malformedRecord }
  let reason: Reason
  /// A one-way identifier fingerprint is sufficient to correlate the blocker without showing a legacy ID.
  let identifierFingerprint: String?
}

struct LegacyCloudKitNoteRecord: Sendable {
  let documentID: String
  let content: String?
  let createdAt: Int64?
  let updatedAt: Int64?
  let likeScore: Int64?
  let characterCount: Int64?
  let wordCount: Int64?
  let isTombstone: Bool
}

struct LegacyCloudKitInventoryPage: Sendable {
  let records: [LegacyCloudKitNoteRecord]
  let nextCursor: String?

  init(records: [LegacyCloudKitNoteRecord], nextCursor: String? = nil) {
    self.records = records
    self.nextCursor = nextCursor
  }
}

protocol LegacyCloudKitInventoryClient: Sendable {
  /// Returns a one-way account fingerprint. Raw CloudKit account identifiers never leave the client.
  func accountFingerprint() async throws -> String
  /// Must only inspect the existing legacy zone. This method must never create it.
  func legacyZoneExists() async throws -> Bool
  /// Returns one query page from the existing legacy zone, including logical tombstones if present.
  func fetchPage(after cursor: String?) async throws -> LegacyCloudKitInventoryPage
}

enum LegacyCloudKitMigrationInventoryOutcome {
  case available(ShuffleNoteSyncMigrationInventory)
  case absent
  case unavailable(LegacyCloudKitInventoryUnavailableReason)
}

struct LegacyCloudKitMigrationInventoryResult {
  let outcome: LegacyCloudKitMigrationInventoryOutcome
  let blockers: [LegacyCloudKitInventoryBlocker]
  let recordCount: Int
  let tombstoneCount: Int

  /// Safe for a manual settings summary: never contains note bodies or legacy document IDs.
  var safeDisplaySummary: String {
    switch outcome {
    case .available: return "Inventory available: \(recordCount) records, \(tombstoneCount) tombstones, \(blockers.count) blockers"
    case .absent: return "Legacy CloudKit zone absent"
    case .unavailable(let reason): return "Legacy CloudKit inventory unavailable: \(reason)"
    }
  }
}

/// Scans only the old private `ShuffleNoteZone/Note` source. It never enables sync,
/// creates CloudKit objects, imports records, or returns note bodies.
struct LegacyCloudKitMigrationInventorySource {
  enum Environment: String {
    case development
    case production
  }

  private let environment: Environment?
  private let client: any LegacyCloudKitInventoryClient

  init(environment: Environment?, client: any LegacyCloudKitInventoryClient) {
    self.environment = environment
    self.client = client
  }

  func scan() async -> LegacyCloudKitMigrationInventoryResult {
    guard let environment else {
      return result(.unavailable(.environmentNotConfigured))
    }

    do {
      let accountFingerprint = try await client.accountFingerprint()
      guard isSHA256(accountFingerprint) else {
        return result(.unavailable(.invalidAccountScope))
      }
      guard try await client.legacyZoneExists() else {
        return result(.absent)
      }

      var cursor: String?
      var seenCursors = Set<String>()
      var records: [LegacyCloudKitNoteRecord] = []
      repeat {
        let page = try await client.fetchPage(after: cursor)
        records.append(contentsOf: page.records)
        cursor = page.nextCursor
        if let cursor, !seenCursors.insert(cursor).inserted {
          return result(.unavailable(.readFailed))
        }
      } while cursor != nil

      return makeInventory(records, environment: environment, accountFingerprint: accountFingerprint)
    } catch let error as LegacyCloudKitInventoryClientError {
      switch error {
      case .accountUnavailable: return result(.unavailable(.accountUnavailable))
      case .permissionDenied: return result(.unavailable(.permissionDenied))
      case .readFailed: return result(.unavailable(.readFailed))
      }
    } catch {
      return result(.unavailable(.readFailed))
    }
  }

  private func makeInventory(
    _ records: [LegacyCloudKitNoteRecord],
    environment: Environment,
    accountFingerprint: String
  ) -> LegacyCloudKitMigrationInventoryResult {
    var blockers: [LegacyCloudKitInventoryBlocker] = []
    var seenIDs = Set<String>()
    var items: [ShuffleNoteSyncMigrationSourceItem] = []
    var tombstoneCount = 0

    for record in records {
      guard !record.documentID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        blockers.append(.init(reason: .malformedRecord, identifierFingerprint: nil))
        continue
      }
      guard seenIDs.insert(record.documentID).inserted else {
        blockers.append(.init(reason: .duplicateID, identifierFingerprint: hashIdentifier(record.documentID)))
        continue
      }
      guard record.isTombstone || record.content != nil else {
        blockers.append(.init(reason: .malformedRecord, identifierFingerprint: hashIdentifier(record.documentID)))
        continue
      }

      let payload = LegacyCloudKitCanonicalPayload(
        id: record.documentID,
        content: record.content,
        createdAt: record.createdAt,
        updatedAt: record.updatedAt,
        likeScore: record.likeScore,
        characterCount: record.characterCount,
        wordCount: record.wordCount,
        isDeleted: record.isTombstone
      )
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      guard let data = try? encoder.encode(payload) else {
        blockers.append(.init(reason: .malformedRecord, identifierFingerprint: hashIdentifier(record.documentID)))
        continue
      }
      let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
      items.append(.init(documentID: record.documentID, sourcePayloadHash: hash, isTombstone: record.isTombstone))
      if record.isTombstone { tombstoneCount += 1 }
    }

    guard blockers.isEmpty,
          let inventory = try? ShuffleNoteSyncMigrationInventory(
            sourceKind: sourceKind(environment, accountFingerprint), items: items
          ) else {
      return LegacyCloudKitMigrationInventoryResult(
        outcome: .unavailable(.readFailed), blockers: blockers,
        recordCount: records.count, tombstoneCount: tombstoneCount
      )
    }
    return LegacyCloudKitMigrationInventoryResult(
      outcome: .available(inventory), blockers: [], recordCount: records.count, tombstoneCount: tombstoneCount
    )
  }

  private func sourceKind(_ environment: Environment, _ accountFingerprint: String) -> String {
    "legacyCloudKit|\(environment.rawValue)|\(accountFingerprint.lowercased())"
  }

  private func result(_ outcome: LegacyCloudKitMigrationInventoryOutcome) -> LegacyCloudKitMigrationInventoryResult {
    .init(outcome: outcome, blockers: [], recordCount: 0, tombstoneCount: 0)
  }

  private func isSHA256(_ value: String) -> Bool {
    let bytes = value.utf8
    return bytes.count == 64 && bytes.allSatisfy {
      ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102)
    }
  }

  private func hashIdentifier(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}

private struct LegacyCloudKitCanonicalPayload: Encodable {
  let id: String
  let content: String?
  let createdAt: Int64?
  let updatedAt: Int64?
  let likeScore: Int64?
  let characterCount: Int64?
  let wordCount: Int64?
  let isDeleted: Bool
}

/// CloudKit-backed read-only adapter for the old zone. No zone or subscription
/// creation APIs are used here.
final class CloudKitLegacyInventoryClient: LegacyCloudKitInventoryClient, @unchecked Sendable {
  private static let containerIdentifier = "iCloud.com.whitehander.shufflenote"
  private static let zoneName = "ShuffleNoteZone"
  private static let recordType = "Note"

  private let container: CKContainer
  private let database: CKDatabase
  private let cursorLock = NSLock()
  private var cursors: [String: CKQueryOperation.Cursor] = [:]

  init(containerIdentifier: String = "iCloud.com.whitehander.shufflenote") {
    container = CKContainer(identifier: containerIdentifier)
    database = container.privateCloudDatabase
  }

  func accountFingerprint() async throws -> String {
    guard try await container.accountStatus() == .available else {
      throw LegacyCloudKitInventoryClientError.accountUnavailable
    }
    do {
      let account = try await container.userRecordID()
      return ShuffleNoteSyncCloudKitContract.sha256(Data(account.recordName.utf8))
    } catch {
      throw map(error)
    }
  }

  func legacyZoneExists() async throws -> Bool {
    do {
      _ = try await database.recordZone(for: zoneID())
      return true
    } catch {
      if isMissingItem(error) { return false }
      throw map(error)
    }
  }

  func fetchPage(after cursor: String?) async throws -> LegacyCloudKitInventoryPage {
    let operation: CKQueryOperation
    if let cursor {
      guard let storedCursor = takeCursor(cursor) else { throw LegacyCloudKitInventoryClientError.readFailed }
      operation = CKQueryOperation(cursor: storedCursor)
    } else {
      let query = CKQuery(recordType: Self.recordType, predicate: NSPredicate(value: true))
      operation = CKQueryOperation(query: query)
      operation.zoneID = zoneID()
    }
    operation.resultsLimit = 200

    return try await withCheckedThrowingContinuation { continuation in
      let lock = NSLock()
      var records: [LegacyCloudKitNoteRecord] = []
      var recordError: Error?
      operation.recordMatchedBlock = { recordID, result in
        lock.lock()
        defer { lock.unlock() }
        switch result {
        case .success(let record):
          guard record.recordType == Self.recordType, record.recordID.zoneID == self.zoneID() else { return }
          records.append(Self.noteRecord(record, recordID: recordID))
        case .failure(let error): recordError = error
        }
      }
      operation.queryResultBlock = { result in
        lock.lock()
        let values = records
        let finalError = recordError
        lock.unlock()
        if let finalError {
          continuation.resume(throwing: self.map(finalError))
          return
        }
        switch result {
        case .success(let nextCursor):
          continuation.resume(returning: LegacyCloudKitInventoryPage(
            records: values, nextCursor: nextCursor.map(self.storeCursor)
          ))
        case .failure(let error): continuation.resume(throwing: self.map(error))
        }
      }
      database.add(operation)
    }
  }

  private func zoneID() -> CKRecordZone.ID {
    CKRecordZone.ID(zoneName: Self.zoneName, ownerName: CKCurrentUserDefaultName)
  }

  private static func noteRecord(_ record: CKRecord, recordID: CKRecord.ID) -> LegacyCloudKitNoteRecord {
    .init(
      documentID: recordID.recordName,
      content: record["content"] as? String,
      createdAt: int64(record["createdAt"]),
      updatedAt: int64(record["updatedAt"]),
      likeScore: int64(record["likeScore"]),
      characterCount: int64(record["characterCount"]),
      wordCount: int64(record["wordCount"]),
      isTombstone: (record["isDeleted"] as? NSNumber)?.boolValue == true
    )
  }

  private static func int64(_ value: CKRecordValue?) -> Int64? {
    (value as? NSNumber)?.int64Value
  }

  private func storeCursor(_ cursor: CKQueryOperation.Cursor) -> String {
    let key = UUID().uuidString
    cursorLock.lock()
    cursors[key] = cursor
    cursorLock.unlock()
    return key
  }

  private func takeCursor(_ key: String) -> CKQueryOperation.Cursor? {
    cursorLock.lock()
    defer { cursorLock.unlock() }
    return cursors.removeValue(forKey: key)
  }

  private func isMissingItem(_ error: Error) -> Bool {
    guard let code = (error as? CKError)?.code else { return false }
    return code == .unknownItem || code == .zoneNotFound
  }

  private func map(_ error: Error) -> LegacyCloudKitInventoryClientError {
    guard let cloudError = error as? CKError else { return .readFailed }
    switch cloudError.code {
    case .notAuthenticated: return .accountUnavailable
    case .permissionFailure: return .permissionDenied
    default: return .readFailed
    }
  }
}
