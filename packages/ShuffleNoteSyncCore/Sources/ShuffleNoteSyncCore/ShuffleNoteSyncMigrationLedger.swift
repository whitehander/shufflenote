import Foundation

public enum ShuffleNoteSyncMigrationRunState: String, Sendable, Equatable {
  case inventoryRecorded
  case awaitingApproval
  case importing
  case completed
  case failed

  var requiresExplicitAuthorization: Bool {
    self == .importing || self == .completed
  }
}

public enum ShuffleNoteSyncMigrationItemState: String, Sendable, Equatable {
  case inventoried
  case ready
  case importing
  case completed
  case skipped
  case failed

  var requiresExplicitAuthorization: Bool {
    self == .importing || self == .completed
  }
}

public struct ShuffleNoteSyncMigrationAuthorization: Sendable, Equatable {
  public let approvedBy: String
  public let approvedAt: Date

  public init(explicitlyApprovedBy approvedBy: String, approvedAt: Date = Date()) throws {
    let trimmed = approvedBy.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw ShuffleNoteSyncRepositoryError.migrationApprovalRequired
    }
    self.approvedBy = trimmed
    self.approvedAt = approvedAt
  }
}

public struct ShuffleNoteSyncMigrationSourceItem: Sendable, Equatable {
  public let documentID: String
  public let sourcePayloadHash: String
  public let isTombstone: Bool

  public init(documentID: String, sourcePayloadHash: String, isTombstone: Bool) {
    self.documentID = documentID
    self.sourcePayloadHash = sourcePayloadHash
    self.isTombstone = isTombstone
  }
}

public struct ShuffleNoteSyncMigrationRun: Sendable, Equatable {
  public let scope: ShuffleNoteSyncScope
  public let migrationID: String
  public let sourceKind: String
  public let sourceInventoryFingerprint: String
  public let state: ShuffleNoteSyncMigrationRunState
  public let attemptCount: Int64
  public let failureMessage: String?
  public let createdAt: Date
  public let updatedAt: Date
  public let lastTransitionAt: Date
  public let retryAfter: Date?
  public let approvalMarker: String?
}

public struct ShuffleNoteSyncMigrationItem: Sendable, Equatable {
  public let migrationID: String
  public let documentID: String
  public let sourcePayloadHash: String
  public let sourceInventoryFingerprint: String
  public let isTombstone: Bool
  public let state: ShuffleNoteSyncMigrationItemState
  public let attemptCount: Int64
  public let failureMessage: String?
  public let createdAt: Date
  public let updatedAt: Date
  public let lastTransitionAt: Date
  public let retryAfter: Date?
}

public struct ShuffleNoteSyncMigrationLedger: Sendable, Equatable {
  public let run: ShuffleNoteSyncMigrationRun
  public let items: [ShuffleNoteSyncMigrationItem]
}
