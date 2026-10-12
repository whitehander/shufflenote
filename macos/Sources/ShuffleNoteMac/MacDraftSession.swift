import Foundation

typealias DraftSessionID = UUID

enum DraftSessionKind: Sendable, Equatable {
  case existing
  case provisional
}

enum DraftConflict: Sendable, Equatable {
  case none
  case changed
  case deleted
}

struct DraftSessionState: Sendable, Equatable {
  let sessionID: DraftSessionID
  var sessionEpoch: UInt64
  var noteID: String
  var kind: DraftSessionKind
  var baseContent: String
  var draftContent: String
  var revision: UInt64
  var persistedRevision: UInt64
  var lastDurableVersion: UInt64
  var conflict: DraftConflict
  var inFlightRevision: UInt64?
  var position: WindowPosition?
  var deleteIfEmpty: Bool

  var isDirty: Bool {
    revision != persistedRevision || !draftContent.utf8.elementsEqual(baseContent.utf8)
  }
}

struct DraftSaveRequest: Sendable, Equatable {
  let sessionID: DraftSessionID
  let sessionEpoch: UInt64
  let noteID: String
  let kind: DraftSessionKind
  let submittedRevision: UInt64
  let expectedContent: String
  let content: String
  let createdAt: Int64
  let position: WindowPosition?
  let deleteIfEmpty: Bool
}

struct DraftSaveAck: Sendable, Equatable {
  let sessionID: DraftSessionID
  let sessionEpoch: UInt64
  let submittedRevision: UInt64
  let savedContent: String
  let durableVersion: UInt64
  let note: Note?
}

enum DraftSaveOutcome: Sendable, Equatable {
  case saved(DraftSaveAck)
  case conflict(noteID: String, latestNote: Note?)
  case failed(message: String)
}

enum DraftAutosaveError: LocalizedError {
  case conflict(String)
  case persistenceFailed(String)

  var errorDescription: String? {
    switch self {
    case .conflict(let message), .persistenceFailed(let message): message
    }
  }
}

struct BackendSnapshot: Sendable, Equatable {
  let publicationSequence: UInt64
  let notes: [Note]
  let deletedMarkers: [DeletedNoteMarker]
  let bridgeError: String?
  let isReady: Bool
}

struct PersistDraftsResult: Sendable, Equatable {
  let outcomes: [DraftSaveOutcome]
  let snapshot: BackendSnapshot
}

struct WorkerOperationResult<Value: Sendable>: Sendable {
  let value: Value
  let snapshot: BackendSnapshot
}

protocol MacDraftPersistence: AnyObject, Sendable {
  @MainActor
  func load() async throws -> BackendSnapshot
  @MainActor
  func persistDrafts(_ requests: [DraftSaveRequest]) async throws -> PersistDraftsResult
  @MainActor
  func drain() async throws -> BackendSnapshot
}
