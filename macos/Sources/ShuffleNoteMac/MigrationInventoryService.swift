import CryptoKit
import Foundation
import ShuffleNoteSyncCore

struct MigrationInventoryBlocker: Equatable {
  let source: String
  let documentID: String?
  let reason: Reason

  enum Reason: Equatable {
    case duplicateID
    case malformedMarkdown
    case filenameFrontmatterIDMismatch
    case unreadableFile
    case notHydrated
    case unreadableDirectory
  }
}

enum MigrationInventoryClassification: Equatable {
  case exactMatch
  case missingFromDrive
  case missingFromLocal
  case conflict
  case localDeletion
  case driveDeletion
}

struct MigrationInventoryComparison: Equatable {
  let documentID: String
  let classification: MigrationInventoryClassification
}

struct MigrationInventoryScanResult {
  let localInventory: ShuffleNoteSyncMigrationInventory?
  let driveInventory: ShuffleNoteSyncMigrationInventory?
  let comparisons: [MigrationInventoryComparison]
  let blockers: [MigrationInventoryBlocker]
}

/// Builds a read-only migration snapshot. It never invokes sync or migration APIs.
struct MigrationInventoryService {
  private let fileManager: FileManager

  init(fileManager: FileManager = .default) {
    self.fileManager = fileManager
  }

  func scan(
    localNotes: [CloudNoteSnapshot],
    deletedNotes: [DeletedNoteMarker],
    driveNotesURL: URL
  ) -> MigrationInventoryScanResult {
    var blockers: [MigrationInventoryBlocker] = []
    let local = makeLocalInventory(localNotes: localNotes, deletedNotes: deletedNotes, blockers: &blockers)
    let drive = makeDriveInventory(at: driveNotesURL, blockers: &blockers)
    let comparisons = compare(localNotes, deletedNotes, drive.records)
    return MigrationInventoryScanResult(
      localInventory: local.inventory,
      driveInventory: drive.inventory,
      comparisons: comparisons,
      blockers: blockers
    )
  }

  private func makeLocalInventory(
    localNotes: [CloudNoteSnapshot],
    deletedNotes: [DeletedNoteMarker],
    blockers: inout [MigrationInventoryBlocker]
  ) -> (inventory: ShuffleNoteSyncMigrationInventory?, records: [String: LocalRecord]) {
    var records: [String: LocalRecord] = [:]
    var items: [ShuffleNoteSyncMigrationSourceItem] = []
    var valid = true

    for note in localNotes {
      guard records[note.id] == nil else {
        blockers.append(.init(source: "localSQLite", documentID: note.id, reason: .duplicateID))
        valid = false
        continue
      }
      let payload = LocalNotePayload(
        id: note.id, content: note.content, createdAt: note.createdAt,
        updatedAt: note.updatedAt, likeScore: note.likeScore,
        characterCount: note.characterCount, wordCount: note.wordCount
      )
      guard let data = canonicalJSON(payload) else {
        valid = false
        continue
      }
      records[note.id] = .note(hash: sha256(data), snapshot: note)
      items.append(.init(documentID: note.id, sourcePayloadHash: sha256(data), isTombstone: false))
    }

    for marker in deletedNotes {
      guard records[marker.id] == nil else {
        blockers.append(.init(source: "localSQLite", documentID: marker.id, reason: .duplicateID))
        valid = false
        continue
      }
      let payload = LocalDeletionPayload(id: marker.id, deletedAt: marker.deletedAt)
      guard let data = canonicalJSON(payload) else {
        valid = false
        continue
      }
      records[marker.id] = .deletion
      items.append(.init(documentID: marker.id, sourcePayloadHash: sha256(data), isTombstone: true))
    }

    guard valid, let inventory = try? ShuffleNoteSyncMigrationInventory(sourceKind: "localSQLite", items: items) else {
      return (nil, records)
    }
    return (inventory, records)
  }

  private func makeDriveInventory(
    at directoryURL: URL,
    blockers: inout [MigrationInventoryBlocker]
  ) -> (inventory: ShuffleNoteSyncMigrationInventory?, records: [String: DriveRecord]) {
    var records: [String: DriveRecord] = [:]
    var items: [ShuffleNoteSyncMigrationSourceItem] = []
    var valid = true
    var seenLogicalIDs = Set<String>()
    let urls: [URL]
    do {
      urls = try fileManager.contentsOfDirectory(
        at: directoryURL,
        includingPropertiesForKeys: [.isRegularFileKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey],
        options: [.skipsHiddenFiles]
      ).filter { $0.pathExtension.lowercased() == "md" }
    } catch {
      blockers.append(.init(source: "iCloudDriveMarkdown", documentID: nil, reason: .unreadableDirectory))
      return (nil, records)
    }

    for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      let filenameID = url.deletingPathExtension().lastPathComponent
      do {
        let values = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        if values.isUbiquitousItem == true,
           values.ubiquitousItemDownloadingStatus != .current {
          blockers.append(.init(source: "iCloudDriveMarkdown", documentID: filenameID, reason: .notHydrated))
          valid = false
          continue
        }
        let data = try coordinatedRead(url)
        guard let markdown = String(data: data, encoding: .utf8),
              let note = CloudDriveMarkdownCodec.decode(markdown: markdown, fileID: filenameID, fallbackTimestamp: 0)
        else {
          blockers.append(.init(source: "iCloudDriveMarkdown", documentID: filenameID, reason: .malformedMarkdown))
          valid = false
          continue
        }
        let isDuplicate = !seenLogicalIDs.insert(note.id).inserted
        if isDuplicate {
          blockers.append(.init(source: "iCloudDriveMarkdown", documentID: note.id, reason: .duplicateID))
          valid = false
        }
        let hasFilenameMismatch = note.id != filenameID
        if hasFilenameMismatch {
          blockers.append(.init(source: "iCloudDriveMarkdown", documentID: filenameID, reason: .filenameFrontmatterIDMismatch))
          valid = false
        }
        guard !isDuplicate, !hasFilenameMismatch else {
          continue
        }
        guard records[note.id] == nil else {
          blockers.append(.init(source: "iCloudDriveMarkdown", documentID: note.id, reason: .duplicateID))
          valid = false
          continue
        }
        let hash = sha256(data)
        records[note.id] = .note(hash: hash, snapshot: note)
        items.append(.init(documentID: note.id, sourcePayloadHash: hash, isTombstone: false))
      } catch {
        blockers.append(.init(source: "iCloudDriveMarkdown", documentID: filenameID, reason: .unreadableFile))
        valid = false
      }
    }

    guard valid, let inventory = try? ShuffleNoteSyncMigrationInventory(sourceKind: "iCloudDriveMarkdown", items: items) else {
      return (nil, records)
    }
    return (inventory, records)
  }

  private func compare(
    _ localNotes: [CloudNoteSnapshot],
    _ deletedNotes: [DeletedNoteMarker],
    _ driveRecords: [String: DriveRecord]
  ) -> [MigrationInventoryComparison] {
    var localRecords: [String: LocalRecord] = [:]
    for note in localNotes {
      let payload = LocalNotePayload(
        id: note.id, content: note.content, createdAt: note.createdAt,
        updatedAt: note.updatedAt, likeScore: note.likeScore,
        characterCount: note.characterCount, wordCount: note.wordCount
      )
      if let data = canonicalJSON(payload) {
        localRecords[note.id] = .note(hash: sha256(data), snapshot: note)
      }
    }
    for marker in deletedNotes { localRecords[marker.id] = .deletion }

    return Set(localRecords.keys).union(driveRecords.keys).sorted().compactMap { id in
      let local = localRecords[id]
      let drive = driveRecords[id]
      let classification: MigrationInventoryClassification
      switch (local, drive) {
      case (.some(.deletion), .some(.note)): classification = .localDeletion
      case (.some(.deletion), .some(.deletion)): classification = .localDeletion
      case (.some(.note), .some(.deletion)): classification = .driveDeletion
      case (.some(.deletion), .none): classification = .localDeletion
      case (.none, .some(.deletion)): classification = .driveDeletion
      case (.none, .some(.note)): classification = .missingFromLocal
      case (.some(.note), .none): classification = .missingFromDrive
      case let (.some(.note(_, localSnapshot)), .some(.note(_, driveSnapshot))):
        classification = localSnapshot == driveSnapshot ? .exactMatch : .conflict
      case (.none, .none): return nil
      }
      return .init(documentID: id, classification: classification)
    }
  }

  private func coordinatedRead(_ url: URL) throws -> Data {
    var coordinationError: NSError?
    var readError: Error?
    var result: Data?
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readableURL in
      do { result = try Data(contentsOf: readableURL) } catch { readError = error }
    }
    if let coordinationError { throw coordinationError }
    if let readError { throw readError }
    guard let result else { throw CocoaError(.fileReadUnknown) }
    return result
  }

  private func canonicalJSON<T: Encodable>(_ value: T) -> Data? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try? encoder.encode(value)
  }

  private func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

private enum LocalRecord {
  case note(hash: String, snapshot: CloudNoteSnapshot)
  case deletion
}

private enum DriveRecord {
  case note(hash: String, snapshot: CloudNoteSnapshot)
  case deletion
}

private struct LocalNotePayload: Encodable {
  let id: String
  let content: String
  let createdAt: Int64
  let updatedAt: Int64
  let likeScore: Int
  let characterCount: Int
  let wordCount: Int
}

private struct LocalDeletionPayload: Encodable {
  let id: String
  let deletedAt: Int64
}
