import Combine
import Foundation
import SQLite3
import ShuffleNoteSyncCore

@MainActor
final class NoteStore: ObservableObject {
  @Published private(set) var notes: [Note] = []
  @Published private(set) var syncBridgeError: String?

  private var db: OpaquePointer?
  private let databaseURL: URL
  private var syncRepository: ShuffleNoteSyncRepository?
  private var activeSyncScope: ShuffleNoteSyncScope?
  var baselineRecorderForTesting: ((ShuffleNoteSyncScope, String, String) throws -> Void)?
  private let localSyncScope = ShuffleNoteSyncScope.local(
    container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
    zone: ShuffleNoteSyncCloudKitContract.zoneName
  )
  private let syncActorContext = "macos-app"

  init(databaseURL: URL? = nil) {
    self.databaseURL = databaseURL ?? Self.defaultDatabaseURL()
    openDatabase()
    bootstrapDatabase()
    migrateDatabase()
    do {
      syncRepository = try ShuffleNoteSyncRepository(databaseURL: self.databaseURL)
      try recoverLocalSyncProjection()
    } catch {
      syncBridgeError = "SyncCore 로컬 복구 실패: \(error.localizedDescription)"
    }
    reload()
  }

  func reload() {
    notes = fetchNotes()
  }

  @discardableResult
  func addNote(content: String) -> Note? {
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return nil
    }

    return createNote(content: content)
  }

  @discardableResult
  func createBlankNote() -> Note? {
    if let existingBlankNote = notes.first(where: { $0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
      return existingBlankNote
    }

    return createNote(content: "")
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

    guard commitSyncDocument(id: note.id, content: note.content, allowCreate: true) else {
      return nil
    }

    execute(
      """
      INSERT OR REPLACE INTO notes
      (id, content, createdAt, updatedAt, likeScore, characterCount, wordCount)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      """,
      bindings: [
        .text(note.id),
        .text(note.content),
        .int64(note.createdAt),
        .int64(note.updatedAt),
        .int(note.likeScore),
        .int(note.characterCount),
        .int(note.wordCount)
      ]
    )
    reload()
    notifyLocalNotesChanged()
    return note
  }

  func updateNote(id: String, content: String) {
    guard let existing = fetchNotes().first(where: { $0.id == id }) else {
      return
    }
    guard existing.content != content else {
      return
    }

    guard commitSyncDocument(id: id, content: content, allowCreate: false) else {
      return
    }

    let counts = createCounts(for: content)
    execute(
      """
      UPDATE notes
      SET content = ?,
          characterCount = ?,
          wordCount = ?,
          updatedAt = ?
      WHERE id = ?
      """,
      bindings: [
        .text(content),
        .int(counts.characters),
        .int(counts.words),
        .int64(currentTimestamp()),
        .text(id)
      ]
    )
    reload()
    notifyLocalNotesChanged()
  }

  func deleteNote(id: String) {
    guard commitSyncDeletion(id: id) else {
      return
    }

    let deletedAt = currentTimestamp()
    execute("DELETE FROM notes WHERE id = ?", bindings: [.text(id)])
    execute(
      """
      INSERT INTO deleted_notes (id, deletedAt)
      VALUES (?, ?)
      ON CONFLICT(id) DO UPDATE SET deletedAt = excluded.deletedAt
      """,
      bindings: [
        .text(id),
        .int64(deletedAt)
      ]
    )
    reload()
    notifyLocalNotesChanged()
  }

  func adjustLikeScore(id: String, delta: Int) {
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
    notes.map(CloudNoteSnapshot.init(note:))
  }

  func deletedNoteMarkers() -> [DeletedNoteMarker] {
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
    guard !ids.isEmpty else {
      return
    }

    for id in ids {
      execute("DELETE FROM notes WHERE id = ?", bindings: [.text(id)])
    }
    reload()
  }

  func clearSyncedDeletedNotes(ids: [String]) {
    guard !ids.isEmpty else {
      return
    }

    for id in ids {
      execute("DELETE FROM deleted_notes WHERE id = ?", bindings: [.text(id)])
    }
  }

  func prepareForSync(scope: ShuffleNoteSyncScope) throws {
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
    guard let syncRepository else {
      throw NoteStoreSyncBridgeError.repositoryUnavailable(syncBridgeError ?? "SyncCore repository unavailable")
    }
    return try syncRepository.zoneState(scope: scope).accountEpoch
  }

  var syncRepositoryForCoordinator: ShuffleNoteSyncRepository? {
    syncRepository
  }

  func captureLocalSyncDocuments() throws -> [String: ShuffleNoteSyncStoredDocument] {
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
        context: syncActorContext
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
      return true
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
        return try syncRepository.editDocument(scope: localSyncScope, id: id, text: content, context: syncActorContext)
      }
    }

    do {
      return try syncRepository.editDocument(scope: localSyncScope, id: id, text: content, context: syncActorContext)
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
          scope: scope, id: document.id, text: document.text, context: context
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
      let id = columnText(statement, 0)
      let content = columnText(statement, 1)
      let createdAt = sqlite3_column_int64(statement, 2)
      let updatedAt = sqlite3_column_int64(statement, 3)
      let likeScore = Int(sqlite3_column_int(statement, 4))
      let characterCount = Int(sqlite3_column_int(statement, 5))
      let wordCount = Int(sqlite3_column_int(statement, 6))
      let quickInputX = columnDouble(statement, 7)
      let quickInputY = columnDouble(statement, 8)

      result.append(
        Note(
          id: id,
          content: content,
          createdAt: createdAt,
          updatedAt: updatedAt,
          likeScore: likeScore,
          characterCount: characterCount,
          wordCount: wordCount,
          quickInputX: quickInputX,
          quickInputY: quickInputY
        )
      )
    }

    return result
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

  private func notifyLocalNotesChanged() {
    NotificationCenter.default.post(name: .noteStoreLocalNotesDidChange, object: self)
  }
}

enum NoteStoreSyncBridgeError: LocalizedError {
  case repositoryUnavailable(String)
  case seedNeedsReview(String)

  var errorDescription: String? {
    switch self {
    case .repositoryUnavailable(let message):
      message
    case .seedNeedsReview(let documentID):
      "메모 \(documentID)의 기존 동기화 내용과 이 기기의 원본이 달라 검토가 필요합니다. 두 원본은 보존했으며 자동으로 합치지 않았습니다."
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
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
