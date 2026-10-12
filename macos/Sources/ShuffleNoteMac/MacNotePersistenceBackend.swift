import Foundation
import SQLite3
import ShuffleNoteSyncCore

// SAFETY: This mutable object is created, accessed, and released only on its
// owning serial persistence queue. Every externally callable entry asserts that queue.
final class MacNotePersistenceBackend: @unchecked Sendable {
  private(set) var notes: [Note] = []
  private(set) var syncBridgeError: String?
  private let queueKey: DispatchSpecificKey<Bool>

  private var db: OpaquePointer?
  private let databaseURL: URL
  private var syncRepository: ShuffleNoteSyncRepository?
  private var activeSyncScope: ShuffleNoteSyncScope?
  private var localProjectionRecoveryPending = false
  private var savedDraftAcks: [String: DraftSaveAck] = [:]
  private var storedBaselineRecorderForTesting: (@Sendable (ShuffleNoteSyncScope, String, String) throws -> Void)?
  var baselineRecorderForTesting: (@Sendable (ShuffleNoteSyncScope, String, String) throws -> Void)? {
    get { assertOnWorkerQueue(); return storedBaselineRecorderForTesting }
    set { assertOnWorkerQueue(); storedBaselineRecorderForTesting = newValue }
  }
  private let localSyncScope = ShuffleNoteSyncScope.local(
    container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
    zone: ShuffleNoteSyncCloudKitContract.zoneName
  )
  private let syncActorContext = "macos-app"

  init(databaseURL: URL, queueKey: DispatchSpecificKey<Bool>) {
    self.databaseURL = databaseURL
    self.queueKey = queueKey
    assertOnWorkerQueue()
    openDatabase()
    bootstrapDatabase()
    migrateDatabase()
    do {
      syncRepository = try ShuffleNoteSyncRepository(databaseURL: self.databaseURL)
      try flushPendingSyncEdits()
      try recoverLocalSyncProjection()
    } catch {
      localProjectionRecoveryPending = true
      syncBridgeError = "SyncCore 로컬 복구 실패: \(error.localizedDescription)"
    }
    reload()
  }

  deinit {
    assertOnWorkerQueue()
    if let db { sqlite3_close_v2(db) }
  }

  private func assertOnWorkerQueue(file: StaticString = #fileID, line: UInt = #line) {
    precondition(DispatchQueue.getSpecific(key: queueKey) == true, "Persistence backend accessed outside its serial worker queue", file: file, line: line)
  }

  func reload() {
    assertOnWorkerQueue()
    notes = fetchNotes()
  }

  @discardableResult
  func addNote(content: String) -> Note? {
    assertOnWorkerQueue()
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return nil
    }

    return createNote(content: content)
  }

  @discardableResult
  func createBlankNote() -> Note? {
    assertOnWorkerQueue()
    if let existingBlankNote = notes.first(where: { $0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
      return existingBlankNote
    }

    return createNote(content: "")
  }

  func preserveDraftAsNewNote(content: String) -> Note? {
    assertOnWorkerQueue()
    guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return createNote(content: content)
  }

  private func createNote(content: String) -> Note? {
    let now = currentTimestamp()
    let counts = createCounts(for: content)
    let note = Note(
      id: UUID().uuidString,
      content: content,
      createdAt: now,
      updatedAt: now,
      likeScore: 0,
      characterCount: counts.characters,
      wordCount: counts.words,
      quickInputX: nil,
      quickInputY: nil
    )

    do {
      _ = try executeChecked(
      """
      INSERT INTO notes
      (id, content, createdAt, updatedAt, likeScore, characterCount, wordCount)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      """,
        bindings: [.text(note.id), .text(note.content), .int64(note.createdAt), .int64(note.updatedAt),
                   .int(note.likeScore), .int(note.characterCount), .int(note.wordCount)]
      )
    } catch {
      syncBridgeError = "로컬 메모 생성 실패: \(error.localizedDescription)"
      return nil
    }
    guard commitSyncDocument(id: note.id, content: note.content, allowCreate: true) else { return nil }
    reload()
    notifyLocalNotesChanged()
    return note
  }

  @discardableResult
  func updateNote(id: String, content: String) -> Bool {
    assertOnWorkerQueue()
    guard let existing = fetchNote(id: id) else { return false }
    return updateNote(id: id, content: content, expectedContent: existing.content)
  }

  @discardableResult
  func updateNote(id: String, content: String, expectedContent: String) -> Bool {
    assertOnWorkerQueue()
    guard let existing = fetchNote(id: id) else {
      syncBridgeError = "다른 편집창에서 원본 메모가 삭제되었습니다. 초안을 새 메모로 보존할 수 있습니다."
      return false
    }
    guard existing.content.utf8.elementsEqual(content.utf8) else {
      guard existing.content.utf8.elementsEqual(expectedContent.utf8) else {
        syncBridgeError = "다른 편집창에서 내용이 변경되었습니다."
        return false
      }
      do {
        let counts = createCounts(for: content)
        let timestamp = currentTimestamp()
        try withCheckedTransaction {
          let changed = try executeChecked(
            "UPDATE notes SET content=?, characterCount=?, wordCount=?, updatedAt=? WHERE id=? AND content=?",
            bindings: [.text(content), .int(counts.characters), .int(counts.words), .int64(timestamp), .text(id), .text(expectedContent)]
          )
          guard changed == 1 else { throw NoteStoreDatabaseError.compareAndSwapFailed }

          _ = try executeChecked(
            """
            INSERT INTO mac_pending_sync_edits(note_id, content, revision, edited_at)
            VALUES (?, ?, 1, ?)
            ON CONFLICT(note_id) DO UPDATE SET
              content=excluded.content,
              revision=mac_pending_sync_edits.revision+1,
              edited_at=excluded.edited_at
            """,
            bindings: [.text(id), .text(content), .int64(timestamp)]
          )
        }
        replaceCachedNote(existing.replacing(content: content, updatedAt: timestamp, counts: counts))
        syncBridgeError = nil
        notifyLocalNotesChanged()
        return true
      } catch {
        syncBridgeError = "로컬 메모 저장 실패: \(error.localizedDescription)"
        return false
      }
    }
    return true
  }

  func fetchNote(id: String) -> Note? {
    assertOnWorkerQueue()
    var statement: OpaquePointer?
    let sql = """
    SELECT id, content, createdAt, updatedAt, likeScore, characterCount, wordCount, quickInputX, quickInputY
    FROM notes WHERE id=? LIMIT 1
    """
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
    defer { sqlite3_finalize(statement) }
    sqlite3_bind_text(statement, 1, id, -1, sqliteTransient)
    guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
    return note(from: statement)
  }

  func persistDraft(_ request: DraftSaveRequest, durableVersion: UInt64) -> DraftSaveOutcome {
    assertOnWorkerQueue()
    let cacheKey = "\(request.sessionID.uuidString)|\(request.sessionEpoch)"
    if let ack = savedDraftAcks[cacheKey], ack.submittedRevision == request.submittedRevision { return .saved(ack) }

    let latest = fetchNote(id: request.noteID)
    if request.kind == .existing {
      guard let latest else { return .conflict(noteID: request.noteID, latestNote: nil) }
      guard latest.content.utf8.elementsEqual(request.expectedContent.utf8) else {
        return .conflict(noteID: request.noteID, latestNote: latest)
      }
      if request.deleteIfEmpty && request.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        guard deleteNote(id: request.noteID) else { return .failed(message: syncBridgeError ?? "빈 입력 메모 삭제에 실패했습니다.") }
      } else if !latest.content.utf8.elementsEqual(request.content.utf8),
         !updateNote(id: request.noteID, content: request.content, expectedContent: request.expectedContent) {
        return .failed(message: syncBridgeError ?? "로컬 메모 저장에 실패했습니다.")
      }
    } else if !request.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      if let latest {
        guard latest.content.utf8.elementsEqual(request.content.utf8) else {
          return .conflict(noteID: request.noteID, latestNote: latest)
        }
      } else {
        let counts = createCounts(for: request.content)
        let timestamp = currentTimestamp()
        do {
          try withCheckedTransaction {
            _ = try executeChecked(
              "INSERT INTO notes (id, content, createdAt, updatedAt, likeScore, characterCount, wordCount, quickInputX, quickInputY) VALUES (?, ?, ?, ?, 0, ?, ?, ?, ?)",
              bindings: [
                .text(request.noteID), .text(request.content), .int64(request.createdAt), .int64(timestamp),
                .int(counts.characters), .int(counts.words),
                request.position.map { .double($0.x) } ?? .null,
                request.position.map { .double($0.y) } ?? .null
              ]
            )
            _ = try executeChecked(
              "INSERT INTO mac_pending_sync_edits(note_id, content, revision, edited_at) VALUES (?, ?, 1, ?)",
              bindings: [.text(request.noteID), .text(request.content), .int64(timestamp)]
            )
          }
        } catch {
          return .failed(message: "로컬 메모 저장 실패: \(error.localizedDescription)")
        }
        reload()
      }
    }

    let savedNote = fetchNote(id: request.noteID)
    let ack = DraftSaveAck(
      sessionID: request.sessionID,
      sessionEpoch: request.sessionEpoch,
      submittedRevision: request.submittedRevision,
      savedContent: request.content,
      durableVersion: durableVersion,
      note: savedNote
    )
    savedDraftAcks[cacheKey] = ack
    return .saved(ack)
  }

  func forgetDraftSession(_ sessionID: DraftSessionID) {
    assertOnWorkerQueue()
    let prefix = "\(sessionID.uuidString)|"
    savedDraftAcks = savedDraftAcks.filter { !$0.key.hasPrefix(prefix) }
  }

#if DEBUG
  func setPerformanceFixtureBody(id: String, content: String) throws {
    assertOnWorkerQueue()
    let counts = createCounts(for: content)
    try withCheckedTransaction {
      _ = try executeChecked(
        "UPDATE notes SET content=?, updatedAt=?, characterCount=?, wordCount=? WHERE id=?",
        bindings: [.text(content), .int64(currentTimestamp()), .int(counts.characters), .int(counts.words), .text(id)]
      )
    }
    reload()
  }
#endif

  func makeSnapshot(publicationSequence: UInt64) -> BackendSnapshot {
    assertOnWorkerQueue()
    return BackendSnapshot(
      publicationSequence: publicationSequence,
      notes: notes,
      deletedMarkers: deletedNoteMarkers(),
      bridgeError: syncBridgeError,
      isReady: true
    )
  }

  func flushPendingSyncEdits() throws {
    assertOnWorkerQueue()
    guard let syncRepository else {
      if try pendingEdits().isEmpty { return }
      throw NoteStoreSyncBridgeError.repositoryUnavailable(syncBridgeError ?? "SyncCore repository unavailable")
    }
    var failures: [String] = []
    for pending in try pendingEdits() {
      do {
        guard let note = fetchNote(id: pending.id), note.content.utf8.elementsEqual(pending.content.utf8) else {
          throw NoteStoreDatabaseError.pendingContentMismatch
        }
        let stored: ShuffleNoteSyncStoredDocument
        do {
          stored = try syncRepository.storedDocument(scope: localSyncScope, id: pending.id)
          guard !stored.isTombstone else { throw ShuffleNoteSyncRepositoryError.tombstoneIsPermanent }
          // Always decode and validate through the repository's minimal-edit path.
          // A crash retry becomes a repository no-op without a new generation.
          _ = try commitLocalSyncDocument(id: pending.id, content: pending.content, allowCreate: false)
        } catch ShuffleNoteSyncRepositoryError.missingDocument {
          _ = try commitLocalSyncDocument(id: pending.id, content: pending.content, allowCreate: true)
        }
        try deletePendingEdit(id: pending.id, revision: pending.revision)
      } catch {
        failures.append(pending.id)
        syncBridgeError = "편집 동기화 반영 실패 (\(pending.id)): \(error.localizedDescription)"
      }
    }
    guard failures.isEmpty else {
      throw NoteStoreSyncBridgeError.pendingEditsFailed(failures)
    }
    if localProjectionRecoveryPending {
      try recoverLocalSyncProjection()
      reload()
      localProjectionRecoveryPending = false
    }
    syncBridgeError = nil
  }

  @discardableResult
  func flushPendingEditBatch() -> Bool {
    assertOnWorkerQueue()
    do {
      try flushPendingSyncEdits()
      return true
    } catch {
      syncBridgeError = "편집 동기화 반영 실패: \(error.localizedDescription)"
      return false
    }
  }

  @discardableResult
  func deleteNote(id: String) -> Bool {
    assertOnWorkerQueue()
    do {
      try flushPendingSyncEdits()
    } catch {
      syncBridgeError = "편집을 동기화 대기열에 반영하지 못해 삭제를 취소했습니다: \(error.localizedDescription)"
      return false
    }
    guard fetchNote(id: id) != nil else { return false }

    let deletedAt = currentTimestamp()
    do {
      try withCheckedTransaction {
        let deletedRows = try executeChecked("DELETE FROM notes WHERE id=?", bindings: [.text(id)])
        guard deletedRows == 1 else { throw NoteStoreDatabaseError.compareAndSwapFailed }
        _ = try executeChecked(
          """
          INSERT INTO deleted_notes (id, deletedAt) VALUES (?, ?)
          ON CONFLICT(id) DO UPDATE SET deletedAt=excluded.deletedAt
          """,
          bindings: [.text(id), .int64(deletedAt)]
        )
        _ = try executeChecked("DELETE FROM mac_pending_sync_edits WHERE note_id=?", bindings: [.text(id)])
      }
    } catch {
      syncBridgeError = "로컬 메모 삭제 실패: \(error.localizedDescription)"
      return false
    }

    // The checked SQLite transaction is the durable deletion intent. A failed
    // CRDT tombstone stays recoverable through deleted_notes on the next drain.
    if !commitSyncDeletion(id: id) {
      localProjectionRecoveryPending = true
    }
    reload()
    notifyLocalNotesChanged()
    return true
  }

  func adjustLikeScore(id: String, delta: Int) {
    assertOnWorkerQueue()
    execute(
      """
      UPDATE notes
      SET likeScore = likeScore + ?,
          updatedAt = ?
      WHERE id = ?
      """,
      bindings: [
        .int(delta),
        .int64(currentTimestamp()),
        .text(id)
      ]
    )
    reload()
    notifyLocalNotesChanged()
  }

  func updateQuickInputPosition(id: String, position: WindowPosition) {
    assertOnWorkerQueue()
    execute(
      """
      UPDATE notes
      SET quickInputX = ?,
          quickInputY = ?
      WHERE id = ?
      """,
      bindings: [
        .double(position.x),
        .double(position.y),
        .text(id)
      ]
    )
    reload()
  }

  func cloudNoteSnapshots() -> [CloudNoteSnapshot] {
    assertOnWorkerQueue()
    return notes.map(CloudNoteSnapshot.init(note:))
  }

  func deletedNoteMarkers() -> [DeletedNoteMarker] {
    assertOnWorkerQueue()
    var statement: OpaquePointer?
    let sql = """
    SELECT id, deletedAt
    FROM deleted_notes
    ORDER BY deletedAt ASC
    """

    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
      return []
    }
    defer { sqlite3_finalize(statement) }

    var result: [DeletedNoteMarker] = []
    while sqlite3_step(statement) == SQLITE_ROW {
      result.append(
        DeletedNoteMarker(
          id: columnText(statement, 0),
          deletedAt: sqlite3_column_int64(statement, 1)
        )
      )
    }
    return result
  }

  func replaceSyncedNotes(_ snapshots: [CloudNoteSnapshot]) {
    assertOnWorkerQueue()
    guard !snapshots.isEmpty else {
      return
    }

    for snapshot in snapshots.map({ $0.normalizedForStorage() }) {
      execute(
        """
        INSERT INTO notes
        (id, content, createdAt, updatedAt, likeScore, characterCount, wordCount)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          content = excluded.content,
          createdAt = excluded.createdAt,
          updatedAt = excluded.updatedAt,
          likeScore = excluded.likeScore,
          characterCount = excluded.characterCount,
          wordCount = excluded.wordCount
        WHERE excluded.updatedAt >= notes.updatedAt
          OR (
            TRIM(notes.content) = ''
            AND TRIM(excluded.content) != ''
          )
        """,
        bindings: [
          .text(snapshot.id),
          .text(snapshot.content),
          .int64(snapshot.createdAt),
          .int64(snapshot.updatedAt),
          .int(snapshot.likeScore),
          .int(snapshot.characterCount),
          .int(snapshot.wordCount)
        ]
      )
    }
    reload()
  }

  func removeSyncedNotes(ids: [String]) {
    assertOnWorkerQueue()
    guard !ids.isEmpty else {
      return
    }

    for id in ids {
      execute("DELETE FROM notes WHERE id = ?", bindings: [.text(id)])
    }
    reload()
  }

  func clearSyncedDeletedNotes(ids: [String]) {
    assertOnWorkerQueue()
    guard !ids.isEmpty else {
      return
    }

    for id in ids {
      execute("DELETE FROM deleted_notes WHERE id = ?", bindings: [.text(id)])
    }
  }

  func prepareForSync(scope: ShuffleNoteSyncScope) throws {
    assertOnWorkerQueue()
    try flushPendingSyncEdits()
    guard !localProjectionRecoveryPending else {
      throw NoteStoreDatabaseError.recoveryPending
    }
    guard let syncRepository else {
      throw NoteStoreSyncBridgeError.repositoryUnavailable(syncBridgeError ?? "SyncCore repository unavailable")
    }

    activeSyncScope = scope
    syncBridgeError = nil
    let localDocumentsAtSyncStart = try captureLocalSyncDocuments()
    var applicableIDs = try mirrorAccountProjectionToLocalScope(
      scope: scope,
      localDocumentsAtSyncStart: localDocumentsAtSyncStart
    )
    try mergeLocalSyncScope(into: scope)
    applicableIDs.formUnion(try mirrorAccountProjectionToLocalScope(
      scope: scope,
      localDocumentsAtSyncStart: localDocumentsAtSyncStart
    ))
    for note in notes {
      if try hasSeedConflict(scope: scope, documentID: note.id, repository: syncRepository) {
        syncBridgeError = "일부 메모가 기존 iCloud 내용과 충돌해 검토 대기 중입니다. 다른 메모는 계속 동기화됩니다."
        continue
      }
      do {
        let stored = try syncRepository.storedDocument(scope: scope, id: note.id)
        guard applicableIDs.contains(note.id) else { continue }
        if stored.isTombstone {
          removeSyncedNotes(ids: [note.id])
        } else if stored.text != note.content {
          upsertProjectedNote(id: stored.id, content: stored.text)
        }
      } catch ShuffleNoteSyncRepositoryError.missingDocument {
        let localStored = try commitLocalSyncDocument(id: note.id, content: note.content, allowCreate: false)
        _ = try admitMigrationSeed(
          scope: scope,
          document: localStored,
          context: syncActorContext,
          repository: syncRepository
        )
      }
    }
    reload()
  }

  func accountEpoch(for scope: ShuffleNoteSyncScope) throws -> Int64 {
    assertOnWorkerQueue()
    guard let syncRepository else {
      throw NoteStoreSyncBridgeError.repositoryUnavailable(syncBridgeError ?? "SyncCore repository unavailable")
    }
    return try syncRepository.zoneState(scope: scope).accountEpoch
  }

  var syncRepositoryForCoordinator: ShuffleNoteSyncRepository? {
    assertOnWorkerQueue()
    return syncRepository
  }

  func captureLocalSyncDocuments() throws -> [String: ShuffleNoteSyncStoredDocument] {
    assertOnWorkerQueue()
    guard let syncRepository else {
      throw NoteStoreSyncBridgeError.repositoryUnavailable(syncBridgeError ?? "SyncCore repository unavailable")
    }
    return Dictionary(uniqueKeysWithValues: try syncRepository.projectedDocuments(scope: localSyncScope).map { ($0.id, $0) })
  }

  @discardableResult
  func mirrorAccountProjectionToLocalScope(
    scope: ShuffleNoteSyncScope,
    localDocumentsAtSyncStart: [String: ShuffleNoteSyncStoredDocument]
  ) throws -> Set<String> {
    assertOnWorkerQueue()
    try flushPendingSyncEdits()
    guard !localProjectionRecoveryPending else { throw NoteStoreDatabaseError.recoveryPending }
    guard let syncRepository else {
      throw NoteStoreSyncBridgeError.repositoryUnavailable(syncBridgeError ?? "SyncCore repository unavailable")
    }

    let currentLocalDocuments = try captureLocalSyncDocuments()
    let accountDocuments = try syncRepository.projectedDocuments(scope: scope)
    var applicableIDs = Set<String>()

    for accountDocument in accountDocuments {
      let snapshot = localDocumentsAtSyncStart[accountDocument.id]
      let current = currentLocalDocuments[accountDocument.id]

      if snapshot == nil, current == nil {
        _ = try admitMigrationSeed(
          scope: localSyncScope,
          document: accountDocument,
          context: syncActorContext,
          repository: syncRepository
        )
        applicableIDs.insert(accountDocument.id)
        continue
      }

      guard let snapshot, let current,
            snapshot.localGeneration == current.localGeneration,
            snapshot.text == current.text,
            snapshot.isTombstone == current.isTombstone else {
        continue
      }

      if !current.isTombstone, !accountDocument.isTombstone,
         current.text == accountDocument.text {
        let hash = ShuffleNoteSyncSeedHash.sha256("live:\(current.text)")
        try recordLocalSyncedBaseline(repository: syncRepository, id: current.id, sourcePayloadHash: hash)
        try syncRepository.resolveSeedConflicts(scope: scope, using: accountDocument, context: syncActorContext)
        applicableIDs.insert(current.id)
        continue
      }

      let accountBaselineHash = ShuffleNoteSyncSeedHash.sha256("live:\(accountDocument.text)")
      let localContentHash = ShuffleNoteSyncSeedHash.sha256("live:\(current.text)")
      if !current.isTombstone, !accountDocument.isTombstone,
         current.text != accountDocument.text,
         current.seedSourceHash == accountBaselineHash,
         current.seedSourceHash != localContentHash {
        // The account still has the accepted baseline. Send the exact local
        // edit before considering a CRDT merge of legacy independent seeds.
        continue
      }
      if !current.isTombstone, !accountDocument.isTombstone,
         try hasAcceptedBaseline(current, in: scope, repository: syncRepository),
         try sharesTextHistory(current, accountDocument) {
        let mergedAccount = try syncRepository.mergeDocument(
          scope: scope, id: current.id, automergeBytes: current.automergeBytes,
          isTombstone: false, context: syncActorContext
        )
        let mergedLocal = try syncRepository.mergeDocument(
          scope: localSyncScope, id: current.id, automergeBytes: mergedAccount.automergeBytes,
          isTombstone: false, context: syncActorContext
        )
        try syncRepository.resolveSeedConflicts(scope: scope, using: mergedAccount, context: syncActorContext)
        try syncRepository.resolveSeedConflicts(scope: localSyncScope, using: mergedLocal, context: syncActorContext)
        try recordLocalSyncedBaseline(
          repository: syncRepository, id: current.id,
          sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(mergedLocal.text)")
        )
        applicableIDs.insert(current.id)
        continue
      }

      if accountDocument.isTombstone {
        if !current.isTombstone {
          _ = try syncRepository.deleteDocument(scope: localSyncScope, id: accountDocument.id)
        }
        try recordLocalSyncedBaseline(
          repository: syncRepository,
          id: accountDocument.id,
          sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("deleted:\(accountDocument.id)")
        )
        applicableIDs.insert(accountDocument.id)
        continue
      }

      guard !current.isTombstone else { continue }
      let accountHash = ShuffleNoteSyncSeedHash.sha256("live:\(accountDocument.text)")
      if current.text == accountDocument.text {
        try recordLocalSyncedBaseline(repository: syncRepository, id: accountDocument.id, sourcePayloadHash: accountHash)
        applicableIDs.insert(accountDocument.id)
        continue
      }

      let currentHash = ShuffleNoteSyncSeedHash.sha256("live:\(current.text)")
      guard current.seedSourceHash == currentHash else {
        continue
      }

      _ = try syncRepository.editDocument(
        scope: localSyncScope,
        id: accountDocument.id,
        text: accountDocument.text,
        context: syncActorContext,
        minimizingTextChanges: true
      )
      try recordLocalSyncedBaseline(repository: syncRepository, id: accountDocument.id, sourcePayloadHash: accountHash)
      try syncRepository.resolveSeedConflicts(scope: localSyncScope, using: accountDocument, context: syncActorContext)
      applicableIDs.insert(accountDocument.id)
    }

    return applicableIDs
  }

  func applySyncProjection(
    scope: ShuffleNoteSyncScope,
    localDocumentsAtSyncStart: [String: ShuffleNoteSyncStoredDocument]
  ) throws {
    assertOnWorkerQueue()
    try flushPendingSyncEdits()
    guard !localProjectionRecoveryPending else {
      throw NoteStoreDatabaseError.recoveryPending
    }
    guard let syncRepository else {
      throw NoteStoreSyncBridgeError.repositoryUnavailable(syncBridgeError ?? "SyncCore repository unavailable")
    }

    let applicableIDs = try mirrorAccountProjectionToLocalScope(
      scope: scope,
      localDocumentsAtSyncStart: localDocumentsAtSyncStart
    )
    let projected = try syncRepository.projectedDocuments(scope: scope)
    let applicable = projected.filter { applicableIDs.contains($0.id) }
    let liveDocuments = applicable.filter { !$0.isTombstone }
    let tombstoneIDs = applicable.filter(\.isTombstone).map(\.id)
    removeSyncedNotes(ids: tombstoneIDs)

    for document in liveDocuments {
      upsertProjectedNote(id: document.id, content: document.text)
    }
    reload()
  }

  private func commitSyncDocument(id: String, content: String, allowCreate: Bool) -> Bool {
    guard let syncRepository else {
      return true
    }

    do {
      let localStored = try commitLocalSyncDocument(id: id, content: content, allowCreate: allowCreate)
      if let activeSyncScope, activeSyncScope != localSyncScope {
        _ = try admitMigrationSeed(
          scope: activeSyncScope,
          document: localStored,
          context: syncActorContext,
          repository: syncRepository
        )
        syncBridgeError = nil
      } else {
        syncBridgeError = nil
      }
      return true
    } catch NoteStoreSyncBridgeError.seedNeedsReview {
      syncBridgeError = "이 메모는 기존 iCloud 내용과 충돌해 동기화 검토 대기 중입니다. 입력한 내용은 이 Mac에 저장했습니다."
      return true
    } catch {
      syncBridgeError = "SyncCore 저장 실패: \(error.localizedDescription)"
      // The Notes SQLite projection is the immediate local save path. A SyncCore
      // failure must not discard text the user just entered.
      return true
    }
  }

  private func commitSyncDeletion(id: String) -> Bool {
    guard let syncRepository else {
      return true
    }

    do {
      let localDeleted = try deleteLocalSyncDocument(id: id)
      if let activeSyncScope, activeSyncScope != localSyncScope {
        _ = try admitMigrationSeed(
          scope: activeSyncScope,
          document: localDeleted,
          context: syncActorContext,
          repository: syncRepository
        )
        syncBridgeError = nil
      } else {
        syncBridgeError = nil
      }
      return true
    } catch NoteStoreSyncBridgeError.seedNeedsReview {
      syncBridgeError = "이 메모는 기존 iCloud 내용과 충돌해 동기화 검토 대기 중입니다. 삭제는 이 Mac에 저장했습니다."
      return true
    } catch {
      syncBridgeError = "SyncCore 삭제 실패: \(error.localizedDescription)"
      return false
    }
  }

  private func commitLocalSyncDocument(id: String, content: String, allowCreate: Bool) throws -> ShuffleNoteSyncStoredDocument {
    guard let syncRepository else {
      throw NoteStoreSyncBridgeError.repositoryUnavailable(syncBridgeError ?? "SyncCore repository unavailable")
    }

    if allowCreate {
      do {
        return try syncRepository.createDocument(scope: localSyncScope, id: id, text: content, context: syncActorContext)
      } catch ShuffleNoteSyncRepositoryError.documentAlreadyExists {
        return try syncRepository.editDocument(scope: localSyncScope, id: id, text: content, context: syncActorContext, minimizingTextChanges: true)
      }
    }

    do {
      return try syncRepository.editDocument(scope: localSyncScope, id: id, text: content, context: syncActorContext, minimizingTextChanges: true)
    } catch ShuffleNoteSyncRepositoryError.missingDocument {
      return try syncRepository.createDocument(scope: localSyncScope, id: id, text: content, context: syncActorContext)
    }
  }

  private func deleteLocalSyncDocument(id: String) throws -> ShuffleNoteSyncStoredDocument {
    guard let syncRepository else {
      throw NoteStoreSyncBridgeError.repositoryUnavailable(syncBridgeError ?? "SyncCore repository unavailable")
    }

    do {
      return try syncRepository.deleteDocument(scope: localSyncScope, id: id)
    } catch ShuffleNoteSyncRepositoryError.missingDocument {
      guard let note = notes.first(where: { $0.id == id }) else {
        throw ShuffleNoteSyncRepositoryError.missingDocument
      }
      _ = try syncRepository.createDocument(scope: localSyncScope, id: note.id, text: note.content, context: syncActorContext)
      return try syncRepository.deleteDocument(scope: localSyncScope, id: id)
    }
  }

  private func mergeLocalSyncScope(into scope: ShuffleNoteSyncScope) throws {
    guard let syncRepository, scope != localSyncScope else {
      return
    }

    for document in try syncRepository.projectedDocuments(scope: localSyncScope) {
      do {
        _ = try admitMigrationSeed(
          scope: scope,
          document: document,
          context: syncActorContext,
          repository: syncRepository
        )
      } catch NoteStoreSyncBridgeError.seedNeedsReview {
        syncBridgeError = "일부 메모가 기존 iCloud 내용과 충돌해 검토 대기 중입니다. 다른 메모는 계속 동기화됩니다."
      }
    }
  }

  private func hasSeedConflict(
    scope: ShuffleNoteSyncScope,
    documentID: String,
    repository: ShuffleNoteSyncRepository
  ) throws -> Bool {
    try repository.seedPendingItems(scope: scope, documentID: documentID).contains { $0.state == .conflict }
  }

  private func admitMigrationSeed(
    scope: ShuffleNoteSyncScope,
    document: ShuffleNoteSyncStoredDocument,
    context: String,
    repository: ShuffleNoteSyncRepository
  ) throws -> ShuffleNoteSyncStoredDocument {
    let current: ShuffleNoteSyncStoredDocument?
    do {
      current = try repository.storedDocument(scope: scope, id: document.id)
    } catch ShuffleNoteSyncRepositoryError.missingDocument {
      current = nil
    }
    if let current, !current.isTombstone, !document.isTombstone {
      let accountHash = ShuffleNoteSyncSeedHash.sha256("live:\(current.text)")
      if document.seedSourceHash == accountHash {
        let updated = current.text == document.text ? current : try repository.editDocument(
          scope: scope, id: document.id, text: document.text, context: context, minimizingTextChanges: true
        )
        try repository.resolveSeedConflicts(scope: scope, using: updated, context: context)
        return updated
      }
      if try hasAcceptedBaseline(document, in: scope, repository: repository),
         try sharesTextHistory(current, document) {
        let merged = try repository.mergeDocument(
          scope: scope, id: document.id, automergeBytes: document.automergeBytes,
          isTombstone: false, context: context
        )
        try repository.resolveSeedConflicts(scope: scope, using: merged, context: context)
        return merged
      }
    }
    let source = document.isTombstone ? "deleted:\(document.id)" : "live:\(document.text)"
    let admission = try repository.admitSeed(
      scope: scope,
      id: document.id,
      automergeBytes: document.automergeBytes,
      isTombstone: document.isTombstone,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256(source),
      context: context
    )
    guard admission.outcome != .conflict else {
      throw NoteStoreSyncBridgeError.seedNeedsReview(document.id)
    }
    if scope != localSyncScope, document.scope == localSyncScope,
       !document.isTombstone, admission.document.text == document.text {
      try recordLocalSyncedBaseline(
        repository: repository, id: document.id,
        sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256(source)
      )
    }
    if admission.document.isTombstone {
      try repository.resolveSeedConflicts(scope: scope, using: admission.document, context: context)
    }
    return admission.document
  }

  private func hasAcceptedBaseline(
    _ document: ShuffleNoteSyncStoredDocument,
    in scope: ShuffleNoteSyncScope,
    repository: ShuffleNoteSyncRepository
  ) throws -> Bool {
    guard let hash = document.seedSourceHash else { return false }
    return try repository.seedPendingItems(scope: scope, documentID: document.id).contains {
      $0.sourcePayloadHash == hash && $0.state == .admitted
    }
  }

  private func sharesTextHistory(
    _ first: ShuffleNoteSyncStoredDocument,
    _ second: ShuffleNoteSyncStoredDocument
  ) throws -> Bool {
    let actor = ShuffleNoteSyncActor(syncActorContext)
    let firstDocument = try ShuffleNoteSyncDocument(actor: actor, savedBytes: first.automergeBytes)
    let secondDocument = try ShuffleNoteSyncDocument(actor: actor, savedBytes: second.automergeBytes)
    return firstDocument.sharesTextHistory(with: secondDocument)
  }

  private func recoverLocalSyncProjection() throws {
    guard let syncRepository else {
      throw NoteStoreSyncBridgeError.repositoryUnavailable(syncBridgeError ?? "SyncCore repository unavailable")
    }

    let initialDocuments = try syncRepository.projectedDocuments(scope: localSyncScope)
    let initialIDs = Set(initialDocuments.map(\.id))
    let deletedIDs = Set(deletedNoteMarkers().map(\.id))
    let existingNotesByID = Dictionary(uniqueKeysWithValues: fetchNotes().map { ($0.id, $0) })

    for marker in deletedNoteMarkers() {
      do {
        let stored = try syncRepository.storedDocument(scope: localSyncScope, id: marker.id)
        if !stored.isTombstone {
          _ = try syncRepository.deleteDocument(scope: localSyncScope, id: marker.id)
        }
      } catch ShuffleNoteSyncRepositoryError.missingDocument {
        let seed = try ShuffleNoteSyncDocument(actor: syncRepository.stableActorID(context: "\(syncActorContext)-delete-seed"), text: "")
        _ = try syncRepository.mergeDocument(
          scope: localSyncScope,
          id: marker.id,
          automergeBytes: seed.save(),
          isTombstone: true,
          context: "\(syncActorContext)-delete-seed"
        )
      }
    }

    for note in existingNotesByID.values where !initialIDs.contains(note.id) && !deletedIDs.contains(note.id) {
      _ = try syncRepository.createDocument(scope: localSyncScope, id: note.id, text: note.content, context: syncActorContext)
    }

    let documents = try syncRepository.projectedDocuments(scope: localSyncScope)
    let tombstoneIDs = documents.filter(\.isTombstone).map(\.id)
    removeSyncedNotes(ids: tombstoneIDs)
    for document in documents where !document.isTombstone {
      if let existing = existingNotesByID[document.id], existing.content != document.text,
         isCleanLocalBaseline(document) {
        continue
      }
      upsertProjectedNote(id: document.id, content: document.text)
    }
    syncBridgeError = nil
  }

  private func isCleanLocalBaseline(_ document: ShuffleNoteSyncStoredDocument) -> Bool {
    guard !document.isTombstone else { return false }
    return document.seedSourceHash == ShuffleNoteSyncSeedHash.sha256("live:\(document.text)")
  }

  private func recordLocalSyncedBaseline(
    repository: ShuffleNoteSyncRepository,
    id: String,
    sourcePayloadHash: String
  ) throws {
    if let baselineRecorderForTesting {
      try baselineRecorderForTesting(localSyncScope, id, sourcePayloadHash)
    } else {
      try repository.recordSyncedBaseline(scope: localSyncScope, id: id, sourcePayloadHash: sourcePayloadHash)
    }
  }

  private func upsertProjectedNote(id: String, content: String) {
    let now = currentTimestamp()
    let counts = createCounts(for: content)
    execute(
      """
      INSERT INTO notes
      (id, content, createdAt, updatedAt, likeScore, characterCount, wordCount)
      VALUES (?, ?, ?, ?, 0, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        content = excluded.content,
        updatedAt = excluded.updatedAt,
        characterCount = excluded.characterCount,
        wordCount = excluded.wordCount
      WHERE notes.content != excluded.content
      """,
      bindings: [
        .text(id),
        .text(content),
        .int64(now),
        .int64(now),
        .int(counts.characters),
        .int(counts.words)
      ]
    )
  }

  private func openDatabase() {
    do {
      try FileManager.default.createDirectory(
        at: databaseURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
    } catch {
      fatalError("Failed to create database directory: \(error)")
    }

    if sqlite3_open(databaseURL.path, &db) != SQLITE_OK {
      fatalError("Failed to open database at \(databaseURL.path)")
    }
  }

  private func bootstrapDatabase() {
    sqlite3_busy_timeout(db, 5)
    exec(
      """
      PRAGMA journal_mode = WAL;
      CREATE TABLE IF NOT EXISTS notes (
        id TEXT PRIMARY KEY NOT NULL,
        content TEXT NOT NULL,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL DEFAULT 0,
        likeScore INTEGER DEFAULT 0,
        latitude REAL,
        longitude REAL,
        characterCount INTEGER DEFAULT 0,
        wordCount INTEGER DEFAULT 0
      );
      CREATE TABLE IF NOT EXISTS deleted_notes (
        id TEXT PRIMARY KEY NOT NULL,
        deletedAt INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS mac_pending_sync_edits (
        note_id TEXT PRIMARY KEY NOT NULL,
        content TEXT NOT NULL,
        revision INTEGER NOT NULL,
        edited_at INTEGER NOT NULL
      );
      """
    )
  }

  private func migrateDatabase() {
    let columns = noteTableColumns()

    if !columns.contains("quickInputX") {
      exec("ALTER TABLE notes ADD COLUMN quickInputX REAL;")
    }

    if !columns.contains("quickInputY") {
      exec("ALTER TABLE notes ADD COLUMN quickInputY REAL;")
    }
  }

  private func noteTableColumns() -> Set<String> {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, "PRAGMA table_info(notes)", -1, &statement, nil) == SQLITE_OK else {
      return []
    }
    defer { sqlite3_finalize(statement) }

    var columns = Set<String>()
    while sqlite3_step(statement) == SQLITE_ROW {
      columns.insert(columnText(statement, 1))
    }
    return columns
  }

  private func fetchNotes() -> [Note] {
    var statement: OpaquePointer?
    let sql = """
    SELECT id, content, createdAt, updatedAt, likeScore, characterCount, wordCount, quickInputX, quickInputY
    FROM notes
    ORDER BY createdAt DESC
    """

    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
      return []
    }
    defer { sqlite3_finalize(statement) }

    var result: [Note] = []
    while sqlite3_step(statement) == SQLITE_ROW {
      result.append(note(from: statement))
    }

    return result
  }

  private func note(from statement: OpaquePointer?) -> Note {
    Note(
      id: columnText(statement, 0), content: columnText(statement, 1),
      createdAt: sqlite3_column_int64(statement, 2), updatedAt: sqlite3_column_int64(statement, 3),
      likeScore: Int(sqlite3_column_int(statement, 4)), characterCount: Int(sqlite3_column_int(statement, 5)),
      wordCount: Int(sqlite3_column_int(statement, 6)), quickInputX: columnDouble(statement, 7),
      quickInputY: columnDouble(statement, 8)
    )
  }

  private func replaceCachedNote(_ note: Note) {
    guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
    notes[index] = note
  }

  private struct PendingEdit {
    let id: String
    let content: String
    let revision: Int64
  }

  private func pendingEdits() throws -> [PendingEdit] {
    var statement: OpaquePointer?
    try prepare("SELECT note_id, content, revision FROM mac_pending_sync_edits ORDER BY edited_at, note_id", into: &statement)
    defer { sqlite3_finalize(statement) }
    var values: [PendingEdit] = []
    while true {
      let result = sqlite3_step(statement)
      if result == SQLITE_DONE { break }
      guard result == SQLITE_ROW else { throw databaseError("read pending edits") }
      values.append(PendingEdit(id: columnText(statement, 0), content: columnText(statement, 1), revision: sqlite3_column_int64(statement, 2)))
    }
    return values
  }

  private func deletePendingEdit(id: String, revision: Int64) throws {
    let changed = try executeChecked(
      "DELETE FROM mac_pending_sync_edits WHERE note_id=? AND revision=?",
      bindings: [.text(id), .int64(revision)]
    )
    guard changed == 1 else { throw NoteStoreDatabaseError.pendingRevisionChanged }
  }

  private func withCheckedTransaction(_ body: () throws -> Void) throws {
    try executeSQLChecked("BEGIN IMMEDIATE")
    do {
      try body()
      try executeSQLChecked("COMMIT")
    } catch {
      try? executeSQLChecked("ROLLBACK")
      throw error
    }
  }

  @discardableResult
  private func executeChecked(_ sql: String, bindings: [SQLiteBinding]) throws -> Int {
    var statement: OpaquePointer?
    try prepare(sql, into: &statement)
    defer { sqlite3_finalize(statement) }
    for (offset, binding) in bindings.enumerated() {
      let index = Int32(offset + 1)
      let result: Int32
      switch binding {
      case .text(let value): result = sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
      case .int(let value): result = sqlite3_bind_int(statement, index, Int32(value))
      case .int64(let value): result = sqlite3_bind_int64(statement, index, value)
      case .double(let value): result = sqlite3_bind_double(statement, index, value)
      case .null: result = sqlite3_bind_null(statement, index)
      }
      guard result == SQLITE_OK else { throw databaseError("bind statement") }
    }
    guard sqlite3_step(statement) == SQLITE_DONE else { throw databaseError("execute statement") }
    return Int(sqlite3_changes(db))
  }

  private func executeSQLChecked(_ sql: String) throws {
    var errorMessage: UnsafeMutablePointer<CChar>?
    guard sqlite3_exec(db, sql, nil, nil, &errorMessage) == SQLITE_OK else {
      let message = errorMessage.map { String(cString: $0) } ?? lastErrorMessage
      sqlite3_free(errorMessage)
      throw NoteStoreDatabaseError.sqlite(message)
    }
  }

  private func prepare(_ sql: String, into statement: inout OpaquePointer?) throws {
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
      throw databaseError("prepare statement")
    }
  }

  private func databaseError(_ operation: String) -> NoteStoreDatabaseError {
    .sqlite("\(operation): \(lastErrorMessage)")
  }

  private func exec(_ sql: String) {
    var errorMessage: UnsafeMutablePointer<CChar>?
    if sqlite3_exec(db, sql, nil, nil, &errorMessage) != SQLITE_OK {
      let message = errorMessage.map { String(cString: $0) } ?? "unknown SQLite error"
      sqlite3_free(errorMessage)
      assertionFailure(message)
    }
  }

  private func execute(_ sql: String, bindings: [SQLiteBinding]) {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
      return
    }
    defer { sqlite3_finalize(statement) }

    for (index, binding) in bindings.enumerated() {
      bind(binding, to: statement, at: Int32(index + 1))
    }

    if sqlite3_step(statement) != SQLITE_DONE {
      assertionFailure(lastErrorMessage)
    }
  }

  private func bind(_ binding: SQLiteBinding, to statement: OpaquePointer?, at index: Int32) {
    switch binding {
    case .text(let value):
      sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
    case .int(let value):
      sqlite3_bind_int(statement, index, Int32(value))
    case .int64(let value):
      sqlite3_bind_int64(statement, index, value)
    case .double(let value):
      sqlite3_bind_double(statement, index, value)
    case .null:
      sqlite3_bind_null(statement, index)
    }
  }

  private func columnText(_ statement: OpaquePointer?, _ index: Int32) -> String {
    guard let value = sqlite3_column_text(statement, index) else {
      return ""
    }
    return String(cString: value)
  }

  private func columnDouble(_ statement: OpaquePointer?, _ index: Int32) -> Double? {
    guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
      return nil
    }
    return sqlite3_column_double(statement, index)
  }

  private var lastErrorMessage: String {
    guard let message = sqlite3_errmsg(db) else {
      return "unknown SQLite error"
    }
    return String(cString: message)
  }

  private func currentTimestamp() -> Int64 {
    Int64(Date().timeIntervalSince1970 * 1000)
  }

  static func defaultDatabaseURL() -> URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return support
      .appendingPathComponent("ShuffleNoteMac", isDirectory: true)
      .appendingPathComponent("shufflenote.db")
  }

  private func notifyLocalNotesChanged() {}
}

enum NoteStoreSyncBridgeError: LocalizedError {
  case repositoryUnavailable(String)
  case seedNeedsReview(String)
  case pendingEditsFailed([String])

  var errorDescription: String? {
    switch self {
    case .repositoryUnavailable(let message):
      message
    case .seedNeedsReview(let documentID):
      "메모 \(documentID)의 기존 동기화 내용과 이 기기의 원본이 달라 검토가 필요합니다. 두 원본은 보존했으며 자동으로 합치지 않았습니다."
    case .pendingEditsFailed(let ids):
      "일부 메모 편집을 동기화 반영하지 못했습니다: \(ids.joined(separator: ", "))"
    }
  }
}

enum NoteStoreDatabaseError: LocalizedError {
  case sqlite(String)
  case compareAndSwapFailed
  case pendingContentMismatch
  case pendingRevisionChanged
  case recoveryPending

  var errorDescription: String? {
    switch self {
    case .sqlite(let message): message
    case .compareAndSwapFailed: "메모가 다른 편집창에서 변경되었습니다."
    case .pendingContentMismatch: "저장된 본문과 미반영 편집 내용이 다릅니다."
    case .pendingRevisionChanged: "편집 대기열이 저장 중 변경되었습니다."
    case .recoveryPending: "로컬 편집 복구가 완료되기 전에는 동기화를 적용할 수 없습니다."
    }
  }
}

extension Notification.Name {
  static let noteStoreLocalNotesDidChange = Notification.Name("ShuffleNoteNoteStoreLocalNotesDidChange")
}

private enum SQLiteBinding {
  case text(String)
  case int(Int)
  case int64(Int64)
  case double(Double)
  case null
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
