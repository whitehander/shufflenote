import Combine
import Foundation
import ShuffleNoteSyncCore

@MainActor
final class NoteStore: ObservableObject {
  @Published private(set) var notes: [Note] = []
  @Published private(set) var syncBridgeError: String?
  @Published private(set) var isReady = false

  private(set) lazy var autosaveController: MacDraftAutosaveController = {
    MacDraftAutosaveController(persistence: worker) { [weak self] snapshot in
      self?.apply(snapshot)
    }
  }()
  private let worker: MacNotePersistenceWorker
  private var deletedMarkers: [DeletedNoteMarker] = []
  private var publicationSequence: UInt64 = 0
  private var hasAppliedSnapshot = false
  private var readyTask: Task<BackendSnapshot, Error>?

  init(databaseURL: URL? = nil) {
    worker = MacNotePersistenceWorker(databaseURL: databaseURL ?? MacNotePersistenceBackend.defaultDatabaseURL())
    readyTask = Task { try await worker.load() }
    Task { [weak self] in
      guard let self else { return }
      do {
        let snapshot = try await self.readyTask?.value
        if let snapshot { self.apply(snapshot); self.isReady = snapshot.isReady; self.autosaveController.startClock() }
      } catch {
        self.syncBridgeError = "로컬 메모 복구 실패: \(error.localizedDescription)"
      }
    }
  }

  func ensureReady() async throws {
    if isReady { return }
    guard let readyTask else { throw NoteStoreSyncBridgeError.repositoryUnavailable("로컬 메모 저장소가 준비되지 않았습니다.") }
    apply(try await readyTask.value)
    isReady = true
    autosaveController.startClock()
  }

  private func apply(_ snapshot: BackendSnapshot) {
    guard !hasAppliedSnapshot || snapshot.publicationSequence > publicationSequence else { return }
    hasAppliedSnapshot = true
    publicationSequence = snapshot.publicationSequence
    let notesChanged = notes != snapshot.notes
    let localNotesChanged = notesChanged || deletedMarkers != snapshot.deletedMarkers
    if notesChanged { notes = snapshot.notes }
    deletedMarkers = snapshot.deletedMarkers
    if syncBridgeError != snapshot.bridgeError { syncBridgeError = snapshot.bridgeError }
    if isReady != snapshot.isReady { isReady = snapshot.isReady }
    autosaveController.observeExternalSnapshot(snapshot)
    if localNotesChanged {
      NotificationCenter.default.post(name: .noteStoreLocalNotesDidChange, object: self)
    }
  }

  func publish(_ snapshot: BackendSnapshot) { apply(snapshot) }

  func setBaselineRecorderForTesting(
    _ recorder: (@Sendable (ShuffleNoteSyncScope, String, String) throws -> Void)?
  ) async throws {
    try await worker.setBaselineRecorderForTesting(recorder)
  }

#if DEBUG
  func withSyncRepositoryForTesting<Value: Sendable>(
    _ operation: @escaping @Sendable (ShuffleNoteSyncRepository) throws -> Value
  ) async throws -> Value {
    try await worker.withSyncRepositoryForTesting(operation)
  }

  func replaceSyncedNotesForTesting(_ snapshots: [CloudNoteSnapshot]) async throws {
    let result = try await worker.performForTesting { backend in backend.replaceSyncedNotes(snapshots) }
    apply(result.snapshot)
  }

  func removeSyncedNotesForTesting(ids: [String]) async throws {
    let result = try await worker.performForTesting { backend in backend.removeSyncedNotes(ids: ids) }
    apply(result.snapshot)
  }

  func captureLocalSyncDocumentsForTesting() async throws -> [String: ShuffleNoteSyncStoredDocument] {
    try await worker.performForTesting { try $0.captureLocalSyncDocuments() }.value
  }

  func mirrorAccountProjectionToLocalScopeForTesting(
    scope: ShuffleNoteSyncScope,
    localDocumentsAtSyncStart: [String: ShuffleNoteSyncStoredDocument]
  ) async throws -> Set<String> {
    let result = try await worker.performForTesting { try $0.mirrorAccountProjectionToLocalScope(scope: scope, localDocumentsAtSyncStart: localDocumentsAtSyncStart) }
    apply(result.snapshot)
    return result.value
  }

  func makePerformanceFixtureForTesting(noteCount: Int, historyEdits: Int, scope: ShuffleNoteSyncScope) async throws -> [Note] {
    try await ensureReady()
    let result = try await worker.makePerformanceFixture(noteCount: noteCount, historyEdits: historyEdits, scope: scope)
    apply(result.snapshot)
    return result.value
  }

  func makePerformanceAutosaveControllerForTesting(
    now: @escaping () -> TimeInterval,
    schedule: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void
  ) -> MacDraftAutosaveController {
    MacDraftAutosaveController(
      persistence: worker,
      onSnapshot: { [weak self] in self?.apply($0) },
      now: now,
      schedule: schedule
    )
  }
#endif

  func session(for note: Note?) -> DraftSessionID { autosaveController.register(note: note) }
  func updateDraft(_ content: String, sessionID: DraftSessionID) { autosaveController.update(content, sessionID: sessionID) }
  func updateDraftPosition(_ position: WindowPosition, sessionID: DraftSessionID) {
    autosaveController.updatePosition(position, sessionID: sessionID)
  }
  func setDraftDeleteIfEmpty(_ shouldDelete: Bool, sessionID: DraftSessionID) {
    autosaveController.setDeleteIfEmpty(shouldDelete, sessionID: sessionID)
  }
  func unregisterDraft(_ sessionID: DraftSessionID) {
    autosaveController.unregister(sessionID)
    Task { await worker.forgetDraftSession(sessionID) }
  }

  func flushDraft(_ sessionID: DraftSessionID? = nil) async -> Bool {
    do {
      try await ensureReady()
      try await autosaveController.flush(sessionID: sessionID)
      if let sessionID, let session = autosaveController.sessions[sessionID], session.isDirty { return false }
      return true
    } catch {
      syncBridgeError = "로컬 초안 저장 실패: \(error.localizedDescription)"
      return false
    }
  }

  func reload() async {
    do { apply(try await worker.load()) }
    catch { syncBridgeError = error.localizedDescription }
  }

  @discardableResult
  func addNote(content: String) async -> Note? {
    guard await readyForMutation() else { return nil }
    do {
      let result = try await worker.addNote(content: content)
      apply(result.snapshot)
      return result.value
    } catch { syncBridgeError = error.localizedDescription; return nil }
  }

  @discardableResult
  func createBlankNote() async -> Note? {
    guard await readyForMutation() else { return nil }
    do {
      let result = try await worker.createBlankNote()
      apply(result.snapshot)
      return result.value
    } catch { syncBridgeError = error.localizedDescription; return nil }
  }

  func preserveDraftAsNewNote(content: String) async -> Note? {
    guard await readyForMutation() else { return nil }
    do {
      let result = try await worker.preserveDraftAsNewNote(content: content)
      apply(result.snapshot)
      return result.value
    } catch { syncBridgeError = error.localizedDescription; return nil }
  }

  @discardableResult
  func updateNote(id: String, content: String, expectedContent: String? = nil) async -> Bool {
    guard await readyForMutation() else { return false }
    guard let current = fetchNote(id: id) else {
      syncBridgeError = "다른 편집창에서 원본 메모가 삭제되었습니다. 초안을 새 메모로 보존할 수 있습니다."
      return false
    }
    let sessionID = UUID()
    let request = DraftSaveRequest(
      sessionID: sessionID,
      sessionEpoch: 1,
      noteID: id,
      kind: .existing,
      submittedRevision: 1,
      expectedContent: expectedContent ?? current.content,
      content: content,
      createdAt: current.createdAt,
      position: nil,
      deleteIfEmpty: false
    )
    do {
      let result = try await worker.persistDrafts([request])
      apply(result.snapshot)
      if case .saved = result.outcomes.first { return true }
      if case .conflict = result.outcomes.first { syncBridgeError = "다른 편집창에서 내용이 변경되었거나 메모가 삭제되었습니다." }
      if case .failed(let message) = result.outcomes.first { syncBridgeError = message }
      return false
    } catch { syncBridgeError = error.localizedDescription; return false }
  }

  func fetchNote(id: String) -> Note? { notes.first { $0.id == id } }

  func flushPendingSyncEdits() async throws { apply(try await worker.drain()) }
  func flushPendingEditBatch() async -> Bool {
    do { try await flushPendingSyncEdits(); return true }
    catch { syncBridgeError = error.localizedDescription; return false }
  }

  @discardableResult
  func deleteNote(id: String) async -> Bool {
    guard await readyForMutation() else { return false }
    do {
      let result = try await worker.deleteNote(id: id)
      apply(result.snapshot)
      return result.value
    } catch { syncBridgeError = error.localizedDescription; return false }
  }

  func adjustLikeScore(id: String, delta: Int) async {
    guard await readyForMutation() else { return }
    do { apply(try await worker.adjustLikeScore(id: id, delta: delta)) }
    catch { syncBridgeError = error.localizedDescription }
  }

  func updateQuickInputPosition(id: String, position: WindowPosition) async {
    guard await readyForMutation() else { return }
    do { apply(try await worker.updateQuickInputPosition(id: id, position: position)) }
    catch { syncBridgeError = error.localizedDescription }
  }

  func cloudNoteSnapshots() -> [CloudNoteSnapshot] { notes.map(CloudNoteSnapshot.init(note:)) }
  func deletedNoteMarkers() -> [DeletedNoteMarker] { deletedMarkers }

  func prepareForSync(scope: ShuffleNoteSyncScope) async throws -> WorkerOperationResult<SyncPreparation> {
    try await ensureReady()
    let result = try await worker.prepareForSync(scope: scope)
    apply(result.snapshot)
    return result
  }

  func prepareSync(
    scope: ShuffleNoteSyncScope,
    client: any ShuffleNoteSyncCloudClient,
    coordinatorFactory: @escaping @Sendable (ShuffleNoteSyncRepository, any ShuffleNoteSyncCloudClient) -> any MacSyncCoordinating
  ) async throws -> WorkerOperationResult<SyncLease> {
    try await ensureReady()
    return try await worker.prepareSync(scope: scope, client: client, coordinatorFactory: coordinatorFactory)
  }

  func applySyncProjection(scope: ShuffleNoteSyncScope, expectedAccountEpoch: Int64, localDocumentsAtSyncStart: [String: ShuffleNoteSyncStoredDocument]) async throws {
    apply(try await worker.applySyncProjection(scope: scope, expectedAccountEpoch: expectedAccountEpoch, localDocumentsAtSyncStart: localDocumentsAtSyncStart))
  }

  private func readyForMutation() async -> Bool {
    do { try await ensureReady(); return true }
    catch { syncBridgeError = error.localizedDescription; return false }
  }
}
