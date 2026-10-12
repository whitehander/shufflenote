import Foundation
import ShuffleNoteSyncCore

final class MacNotePersistenceWorker: MacDraftPersistence, @unchecked Sendable {
  private let queue = DispatchQueue(label: "com.whitehander.shufflenote.persistence", qos: .userInitiated)
  private let queueKey = DispatchSpecificKey<Bool>()
  private let databaseURL: URL
  private var backend: MacNotePersistenceBackend?
  private var publicationSequence: UInt64 = 0

  init(databaseURL: URL = MacNotePersistenceBackend.defaultDatabaseURL()) {
    self.databaseURL = databaseURL
    queue.setSpecific(key: queueKey, value: true)
  }

  deinit {
    if let backend {
      queue.async { [backend] in withExtendedLifetime(backend) {} }
    }
  }

  @MainActor
  func load() async throws -> BackendSnapshot {
    try await perform { _ in () }.snapshot
  }

#if DEBUG
  @MainActor
  func makePerformanceFixture(noteCount: Int, historyEdits: Int, scope: ShuffleNoteSyncScope) async throws -> WorkerOperationResult<[Note]> {
    try await perform { backend in
      var fixture: [Note] = []
      fixture.reserveCapacity(noteCount)
      for index in 0..<noteCount {
        guard let note = backend.addNote(content: "fixture-\(index)") else {
          throw NoteStoreSyncBridgeError.repositoryUnavailable("Performance fixture note creation failed")
        }
        fixture.append(note)
      }
      guard historyEdits > 0, let historyNote = fixture.last,
            let repository = backend.syncRepositoryForCoordinator else {
        return fixture
      }
      var text = String(repeating: "h", count: 500)
      for index in 0..<historyEdits {
        let replacement = index.isMultiple(of: 2) ? "X" : "Y"
        let lower = text.index(text.startIndex, offsetBy: 250)
        text.replaceSubrange(lower...lower, with: replacement)
        _ = try repository.editDocument(scope: scope, id: historyNote.id, text: text, context: "macos-worker-performance-fixture")
      }
      try backend.setPerformanceFixtureBody(id: historyNote.id, content: text)
      return fixture.map { backend.fetchNote(id: $0.id) ?? $0 }
    }
  }
#endif

  @MainActor
  func persistDrafts(_ requests: [DraftSaveRequest]) async throws -> PersistDraftsResult {
    try await withCheckedThrowingContinuation { continuation in
      queue.async { [self] in
        do {
          let backend = try getBackend()
          var outcomes: [DraftSaveOutcome] = []
          for request in requests.sorted(by: { $0.sessionID.uuidString < $1.sessionID.uuidString }) {
            let nextVersion = publicationSequence &+ 1
            let outcome = backend.persistDraft(request, durableVersion: nextVersion)
            if case .saved = outcome { publicationSequence = nextVersion }
            outcomes.append(outcome)
          }
          let snapshot = backend.makeSnapshot(publicationSequence: publicationSequence)
          continuation.resume(returning: PersistDraftsResult(outcomes: outcomes, snapshot: snapshot))
        } catch {
          continuation.resume(throwing: error)
        }
      }
    }
  }

  @MainActor
  func drain() async throws -> BackendSnapshot {
    try await perform { backend in try backend.flushPendingSyncEdits() }.snapshot
  }

  @MainActor
  func createBlankNote() async throws -> WorkerOperationResult<Note?> {
    try await perform { $0.createBlankNote() }
  }

  @MainActor
  func preserveDraftAsNewNote(content: String) async throws -> WorkerOperationResult<Note?> {
    try await perform { $0.preserveDraftAsNewNote(content: content) }
  }

  @MainActor
  func addNote(content: String) async throws -> WorkerOperationResult<Note?> {
    try await perform { $0.addNote(content: content) }
  }

  @MainActor
  func deleteNote(id: String) async throws -> WorkerOperationResult<Bool> {
    try await perform { $0.deleteNote(id: id) }
  }

  @MainActor
  func adjustLikeScore(id: String, delta: Int) async throws -> BackendSnapshot {
    try await perform { $0.adjustLikeScore(id: id, delta: delta) }.snapshot
  }

  @MainActor
  func updateQuickInputPosition(id: String, position: WindowPosition) async throws -> BackendSnapshot {
    try await perform { $0.updateQuickInputPosition(id: id, position: position) }.snapshot
  }

  @MainActor
  func setBaselineRecorderForTesting(
    _ recorder: (@Sendable (ShuffleNoteSyncScope, String, String) throws -> Void)?
  ) async throws {
    _ = try await perform { backend in backend.baselineRecorderForTesting = recorder }
  }

  @MainActor
  func forgetDraftSession(_ sessionID: DraftSessionID) async {
    _ = try? await perform { backend in backend.forgetDraftSession(sessionID) }
  }

#if DEBUG
  @MainActor
  func performForTesting<Value: Sendable>(
    _ operation: @escaping @Sendable (MacNotePersistenceBackend) throws -> Value
  ) async throws -> WorkerOperationResult<Value> {
    try await perform(operation)
  }

  @MainActor
  func withSyncRepositoryForTesting<Value: Sendable>(
    _ operation: @escaping @Sendable (ShuffleNoteSyncRepository) throws -> Value
  ) async throws -> Value {
    try await perform { backend in
      guard let repository = backend.syncRepositoryForCoordinator else {
        throw NoteStoreSyncBridgeError.repositoryUnavailable(backend.syncBridgeError ?? "SyncCore repository unavailable")
      }
      return try operation(repository)
    }.value
  }
#endif

  @MainActor
  func prepareForSync(scope: ShuffleNoteSyncScope) async throws -> WorkerOperationResult<SyncPreparation> {
    try await perform { backend in
      try backend.prepareForSync(scope: scope)
      return SyncPreparation(
        scope: scope,
        localDocuments: try backend.captureLocalSyncDocuments(),
        accountEpoch: try backend.accountEpoch(for: scope),
        preparationError: backend.syncBridgeError
      )
    }
  }

  @MainActor
  func prepareSync(
    scope: ShuffleNoteSyncScope,
    client: any ShuffleNoteSyncCloudClient,
    coordinatorFactory: @escaping @Sendable (ShuffleNoteSyncRepository, any ShuffleNoteSyncCloudClient) -> any MacSyncCoordinating
  ) async throws -> WorkerOperationResult<SyncLease> {
    try await perform { backend in
      try backend.prepareForSync(scope: scope)
      guard let repository = backend.syncRepositoryForCoordinator else {
        throw NoteStoreSyncBridgeError.repositoryUnavailable(backend.syncBridgeError ?? "SyncCore repository unavailable")
      }
      let preparation = SyncPreparation(
        scope: scope,
        localDocuments: try backend.captureLocalSyncDocuments(),
        accountEpoch: try backend.accountEpoch(for: scope),
        preparationError: backend.syncBridgeError
      )
      let coordinator = coordinatorFactory(repository, client)
      return SyncLease(preparation: preparation, coordinator: coordinator)
    }
  }

  @MainActor
  func applySyncProjection(
    scope: ShuffleNoteSyncScope,
    expectedAccountEpoch: Int64,
    localDocumentsAtSyncStart: [String: ShuffleNoteSyncStoredDocument]
  ) async throws -> BackendSnapshot {
    try await perform { backend in
      guard try backend.accountEpoch(for: scope) == expectedAccountEpoch else { return }
      try backend.flushPendingSyncEdits()
      try backend.applySyncProjection(scope: scope, localDocumentsAtSyncStart: localDocumentsAtSyncStart)
    }.snapshot
  }

  private func perform<Value: Sendable>(
    _ operation: @escaping @Sendable (MacNotePersistenceBackend) throws -> Value
  ) async throws -> WorkerOperationResult<Value> {
    try await withCheckedThrowingContinuation { continuation in
      queue.async { [self] in
        do {
          let backend = try getBackend()
          let value = try operation(backend)
          publicationSequence &+= 1
          continuation.resume(returning: WorkerOperationResult(
            value: value,
            snapshot: backend.makeSnapshot(publicationSequence: publicationSequence)
          ))
        } catch {
          continuation.resume(throwing: error)
        }
      }
    }
  }

  private func getBackend() throws -> MacNotePersistenceBackend {
    precondition(DispatchQueue.getSpecific(key: queueKey) == true)
    if let backend { return backend }
    let created = MacNotePersistenceBackend(databaseURL: databaseURL, queueKey: queueKey)
    backend = created
    return created
  }
}

struct SyncPreparation: Sendable {
  let scope: ShuffleNoteSyncScope
  let localDocuments: [String: ShuffleNoteSyncStoredDocument]
  let accountEpoch: Int64
  let preparationError: String?
}
