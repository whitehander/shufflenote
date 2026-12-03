import Foundation
import SQLite3
import ShuffleNoteSyncCore

enum ShuffleNoteSyncCoreBridge {
  private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
  private static var repositories: [String: ShuffleNoteSyncRepository] = [:]
  private static let repositoryLock = NSLock()
  private static let localScope = ShuffleNoteSyncScope.local(
    container: ShuffleNoteSyncCloudKitContract.containerIdentifier,
    zone: ShuffleNoteSyncCloudKitContract.zoneName
  )

  static func databaseURL(databaseName: String) throws -> URL {
    let documents = try FileManager.default.url(
      for: .documentDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )
    let directory = documents.appendingPathComponent("SQLite", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory.appendingPathComponent(databaseName, isDirectory: false)
  }

  private static func existingDatabaseURL(databaseName: String) throws -> URL {
    guard isAllowedDatabaseName(databaseName) else {
      throw NSError(domain: "ShuffleNoteSyncCoreBridge", code: 9, userInfo: [NSLocalizedDescriptionKey: "Invalid database name"])
    }
    let documents = try FileManager.default.url(
      for: .documentDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: false
    )
    return documents
      .appendingPathComponent("SQLite", isDirectory: true)
      .appendingPathComponent(databaseName, isDirectory: false)
  }

  private static func isAllowedDatabaseName(_ databaseName: String) -> Bool {
    guard !databaseName.isEmpty, databaseName != ".", databaseName != ".." else {
      return false
    }
    guard databaseName == URL(fileURLWithPath: databaseName).lastPathComponent else {
      return false
    }
    return databaseName.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:")) == nil
  }

  static func repository(databaseName: String) throws -> ShuffleNoteSyncRepository {
    let url = try databaseURL(databaseName: databaseName)
    repositoryLock.lock()
    defer { repositoryLock.unlock() }
    if let repository = repositories[url.path] {
      return repository
    }
    let repository = try ShuffleNoteSyncRepository(databaseURL: url)
    repositories[url.path] = repository
    return repository
  }


  @discardableResult
  static func recoverLocalProjection(databaseName: String) throws -> [String: Any] {
    let repository = try repository(databaseName: databaseName)
    let url = try databaseURL(databaseName: databaseName)
    var db: OpaquePointer?
    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
      throw NSError(domain: "ShuffleNoteSyncCoreBridge", code: 4, userInfo: [NSLocalizedDescriptionKey: "Could not open app database for local projection recovery"])
    }
    defer { sqlite3_close(db) }
    sqlite3_busy_timeout(db, 500)

    let now = Int64(Date().timeIntervalSince1970 * 1_000)
    let existingRows = try legacyNoteRows(db)
    let deletedRows = try legacyDeletedNoteRows(db)
    let pendingChanges = try legacyPendingSyncChanges(db)
    let initialDocuments = try repository.projectedDocuments(scope: localScope)
    let initialCoreIDs = Set(initialDocuments.map(\.id))
    var recoveredCount = 0
    var tombstonedCount = 0
    var seededLegacyCount = 0

    for change in pendingChanges {
      if change.isDeleted || deletedRows[change.id] != nil {
        do {
          let stored = try repository.storedDocument(scope: localScope, id: change.id)
          if !stored.isTombstone {
            _ = try repository.deleteDocument(scope: localScope, id: change.id)
          }
        } catch ShuffleNoteSyncRepositoryError.missingDocument {
          try mergeSyntheticTombstone(scope: localScope, id: change.id, repository: repository)
        }
      } else if let row = existingRows[change.id] {
        try upsertLocalDocument(repository: repository, id: row.id, text: row.content)
      }
    }

    for id in deletedRows.keys where !initialCoreIDs.contains(id) {
      try mergeSyntheticTombstone(scope: localScope, id: id, repository: repository)
    }
    for document in initialDocuments where deletedRows[document.id] != nil && !document.isTombstone {
      _ = try repository.deleteDocument(scope: localScope, id: document.id)
    }

    let coreDocuments = try repository.projectedDocuments(scope: localScope)
    let coreIDs = Set(coreDocuments.map(\.id))
    for row in existingRows.values where !coreIDs.contains(row.id) && deletedRows[row.id] == nil {
      _ = try repository.createDocument(scope: localScope, id: row.id, text: row.content, context: "ios-legacy-local-seed-\(row.id)")
      seededLegacyCount += 1
    }

    let documents = try repository.projectedDocuments(scope: localScope)
    try execSQL(db, "BEGIN IMMEDIATE")
    do {
      for document in documents {
        if document.isTombstone {
          try deleteLegacyNote(db, id: document.id, deletedAt: deletedRows[document.id] ?? now)
          tombstonedCount += 1
        } else {
          try upsertLegacyNote(db, document: document, existing: existingRows[document.id], now: now)
          recoveredCount += 1
        }
      }
      for change in pendingChanges {
        try runStatement(db, sql: "DELETE FROM sync_pending_notes WHERE id=?") { statement in
          bindText(statement, 1, change.id)
        }
      }

      try execSQL(db, "COMMIT")
    } catch {
      try? execSQL(db, "ROLLBACK")
      throw error
    }

    return [
      "success": true,
      "recoveredCount": recoveredCount,
      "tombstonedCount": tombstonedCount,
      "seededLegacyCount": seededLegacyCount,
    ]
  }

  static func localSQLiteInventory(databaseName: String) -> [String: Any] {
    do {
      let url = try existingDatabaseURL(databaseName: databaseName)
      var db: OpaquePointer?
      guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
        if let db {
          sqlite3_close(db)
        }
        return localSQLiteInventoryFailure(completeness: "error")
      }
      defer { sqlite3_close(db) }

      try execSQL(db, "BEGIN")
      let summary: ShuffleNoteIOSSQLiteMigrationInventorySummary
      do {
        summary = try ShuffleNoteIOSSQLiteMigrationInventoryBuilder.build(
          liveRows: inventoryLiveNoteRows(db),
          tombstoneRows: inventoryTombstoneRows(db)
        )
        try execSQL(db, "COMMIT")
      } catch {
        try? execSQL(db, "ROLLBACK")
        throw error
      }

      return [
        "success": true,
        "completeness": "complete",
        "fingerprint": summary.fingerprint,
        "liveCount": summary.liveCount,
        "tombstoneCount": summary.tombstoneCount,
      ]
    } catch is ShuffleNoteIOSSQLiteMigrationInventoryError {
      return localSQLiteInventoryFailure(completeness: "incomplete")
    } catch is ShuffleNoteSyncMigrationInventoryError {
      return localSQLiteInventoryFailure(completeness: "incomplete")
    } catch {
      return localSQLiteInventoryFailure(completeness: "error")
    }
  }

  private static func localSQLiteInventoryFailure(completeness: String) -> [String: Any] {
    [
      "success": false,
      "completeness": completeness,
      "fingerprint": NSNull(),
      "liveCount": NSNull(),
      "tombstoneCount": NSNull(),
    ]
  }

  @discardableResult
  static func commitLocalDocument(databaseName: String, note: ShuffleNoteCloudNote) throws -> [String: Any] {
    let repository = try repository(databaseName: databaseName)
    let context = "ios-local-\(note.id)"
    if (try? repository.storedDocument(scope: localScope, id: note.id)) != nil {
      _ = try repository.editDocument(scope: localScope, id: note.id, text: note.content, context: context, minimizingTextChanges: true)
    } else {
      _ = try repository.createDocument(scope: localScope, id: note.id, text: note.content, context: context)
    }
    return ["success": true, "scope": "local"]
  }

  @discardableResult
  static func deleteLocalDocument(databaseName: String, id: String) throws -> [String: Any] {
    let repository = try repository(databaseName: databaseName)
    do {
      _ = try repository.deleteDocument(scope: localScope, id: id)
    } catch ShuffleNoteSyncRepositoryError.missingDocument {
      try mergeSyntheticTombstone(scope: localScope, id: id, repository: repository)
    }
    return ["success": true, "scope": "local"]
  }

  static func syncCloudDocuments(databaseName: String, notes: [ShuffleNoteCloudNote], deletedNotes: [ShuffleNoteCloudDeletedNote]) async throws -> [String: Any] {
    guard ShuffleNoteSyncMigrationSafety.cloudSyncApproved else {
      throw NSError(
        domain: "ShuffleNoteCloudKit",
        code: 7,
        userInfo: [NSLocalizedDescriptionKey: ShuffleNoteSyncMigrationSafety.holdMessage]
      )
    }
    _ = try recoverLocalProjection(databaseName: databaseName)
    let repository = try repository(databaseName: databaseName)
    let localDocumentsAtSyncStart = Dictionary(
      uniqueKeysWithValues: try repository.projectedDocuments(scope: localScope).map { ($0.id, $0) }
    )
    let client = ShuffleNoteCloudKitClient(environment: .development)
    let account = try await client.currentAccount()
    let scope = account.scope
    let epoch = max(try repository.zoneState(scope: scope).accountEpoch, 1)

    let seededCount = try seedAccountScope(repository: repository, accountScope: scope, notes: notes, deletedNotes: deletedNotes)

    let coordinator = ShuffleNoteSyncCoordinator(
      repository: repository,
      client: client,
      actorContext: "ios-cloudkit-v2"
    )
    let report = try await ShuffleNoteSyncScheduler(coordinator: coordinator)
      .reconcile(scope: scope, accountEpoch: epoch)
    let projectedDocuments = try repository.projectedDocuments(scope: scope)
    try mirrorAccountProjectionToLocalScope(
      repository: repository,
      accountDocuments: projectedDocuments,
      localDocumentsAtSyncStart: localDocumentsAtSyncStart
    )
    let liveNotes = mergeProjectionDocuments(projectedDocuments, withExisting: notes)
    let deletedIDs = projectedDocuments.filter(\.isTombstone).map(\.id)

    return [
      "notes": liveNotes,
      "uploadedCount": report.acknowledgedGenerations.count,
      "downloadedCount": max(0, projectedDocuments.count - seededCount),
      "deletedNoteIDs": deletedIDs,
      "deletedCount": deletedNoteIDsForResult(deletedNotes: deletedNotes, deletedIDs: deletedIDs).count,
      "clearedDeletedNoteIDs": deletedNotes.map(\.id),
      "changed": report.pagesFetched > 0 || report.acknowledgedGenerations.isEmpty == false || deletedIDs.isEmpty == false,
      "subscriptionReady": report.subscriptionReady,
      "failedDocumentIDs": report.failedDocumentIDs,
      "quarantinedDocumentIDs": report.quarantinedDocumentIDs,
    ]
  }

  private static func seedAccountScope(
    repository: ShuffleNoteSyncRepository,
    accountScope: ShuffleNoteSyncScope,
    notes: [ShuffleNoteCloudNote],
    deletedNotes: [ShuffleNoteCloudDeletedNote]
  ) throws -> Int {
    let localDocuments = try repository.projectedDocuments(scope: localScope)
    let localIDs = Set(localDocuments.map(\.id))
    var seededCount = 0

    for document in localDocuments {
      guard let accountDocument = try? repository.storedDocument(scope: accountScope, id: document.id) else {
        let admission = try admitSeedDocument(document, into: accountScope, repository: repository)
        if admission.outcome == .created {
          seededCount += 1
        }
        continue
      }

      guard !accountDocument.isTombstone else { continue }
      if document.isTombstone {
        _ = try repository.deleteDocument(scope: accountScope, id: document.id)
        continue
      }

      let localSourceHash = ShuffleNoteSyncSeedHash.sha256("live:\(document.text)")
      let hasUnpublishedLocalEdit = document.seedSourceHash == nil || document.seedSourceHash != localSourceHash
      let hasSeedConflict = try repository.seedPendingItems(scope: accountScope, documentID: document.id)
        .contains { $0.state == .conflict }
      if (hasUnpublishedLocalEdit && accountDocument.text != document.text) || hasSeedConflict {
        if hasSeedConflict {
          // The phone is the chosen source for its local edit. Clear the old
          // seed hold before enqueueing the ordinary account-scope edit.
          try repository.resolveSeedConflicts(
            scope: accountScope,
            using: document,
            context: "ios-account-edit-\(document.id)"
          )
        }
        if accountDocument.text != document.text {
          _ = try repository.editDocument(
            scope: accountScope,
            id: document.id,
            text: document.text,
            context: "ios-account-edit-\(document.id)",
            minimizingTextChanges: true
          )
        }
      }
    }

    for note in notes where !note.id.isEmpty && !localIDs.contains(note.id) {
      if try mergeTextDocument(scope: accountScope, id: note.id, text: note.content, repository: repository) == .created {
        seededCount += 1
      }
    }

    for deletedNote in deletedNotes where !deletedNote.id.isEmpty && !localIDs.contains(deletedNote.id) {
      if try mergeSyntheticTombstone(scope: accountScope, id: deletedNote.id, repository: repository) == .created {
        seededCount += 1
      }
    }

    return seededCount
  }

  @discardableResult
  private static func admitSeedDocument(_ document: ShuffleNoteSyncStoredDocument, into scope: ShuffleNoteSyncScope, repository: ShuffleNoteSyncRepository) throws -> ShuffleNoteSyncSeedAdmission {
    try admitSeed(
      scope: scope,
      id: document.id,
      automergeBytes: document.automergeBytes,
      isTombstone: document.isTombstone,
      sourcePayloadHash: document.isTombstone
        ? ShuffleNoteSyncSeedHash.sha256("deleted:\(document.id)")
        : ShuffleNoteSyncSeedHash.sha256("live:\(document.text)"),
      context: "ios-scope-seed-\(document.id)",
      repository: repository
    )
  }

  private static func mergeTextDocument(scope: ShuffleNoteSyncScope, id: String, text: String, repository: ShuffleNoteSyncRepository) throws -> ShuffleNoteSyncSeedAdmissionOutcome {
    let document = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("ios-legacy-seed-\(id)"), text: text)
    return try admitSeed(
      scope: scope,
      id: id,
      automergeBytes: document.save(),
      isTombstone: false,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(text)"),
      context: "ios-legacy-scope-seed-\(id)",
      repository: repository
    ).outcome
  }

  private static func mergeSyntheticTombstone(scope: ShuffleNoteSyncScope, id: String, repository: ShuffleNoteSyncRepository) throws -> ShuffleNoteSyncSeedAdmissionOutcome {
    let document = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("ios-delete-seed-\(id)"), text: "")
    return try admitSeed(
      scope: scope,
      id: id,
      automergeBytes: document.save(),
      isTombstone: true,
      sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("deleted:\(id)"),
      context: "ios-delete-scope-seed-\(id)",
      repository: repository
    ).outcome
  }

  private static func admitSeed(
    scope: ShuffleNoteSyncScope,
    id: String,
    automergeBytes: Data,
    isTombstone: Bool,
    sourcePayloadHash: String,
    context: String,
    repository: ShuffleNoteSyncRepository
  ) throws -> ShuffleNoteSyncSeedAdmission {
    return try repository.admitSeed(
      scope: scope,
      id: id,
      automergeBytes: automergeBytes,
      isTombstone: isTombstone,
      sourcePayloadHash: sourcePayloadHash,
      context: context
    )
  }

  private static func mirrorAccountProjectionToLocalScope(
    repository: ShuffleNoteSyncRepository,
    accountDocuments: [ShuffleNoteSyncStoredDocument],
    localDocumentsAtSyncStart: [String: ShuffleNoteSyncStoredDocument]
  ) throws {
    for document in accountDocuments {
      let current = try? repository.storedDocument(scope: localScope, id: document.id)
      guard let syncStartDocument = localDocumentsAtSyncStart[document.id] else {
        // A document downloaded from the account for the first time has no
        // local edit to protect. A document created locally during this sync
        // does, so leave an existing row for the pending pass to publish.
        if current == nil {
          _ = try admitSeedDocument(document, into: localScope, repository: repository)
        }
        continue
      }
      guard let current,
            current.localGeneration == syncStartDocument.localGeneration,
            current.text == syncStartDocument.text,
            current.isTombstone == syncStartDocument.isTombstone else {
        // A local edit arrived while CloudKit was in flight. Leave it visible
        // and let the pending sync pass publish it on the next reconciliation.
        continue
      }

      if document.isTombstone {
        if !current.isTombstone {
          _ = try repository.deleteDocument(scope: localScope, id: document.id)
        }
        try repository.recordSyncedBaseline(
          scope: localScope,
          id: document.id,
          sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("deleted:\(document.id)")
        )
        continue
      }

      guard !current.isTombstone else { continue }
      let currentSourceHash = ShuffleNoteSyncSeedHash.sha256("live:\(current.text)")
      let hasUnpublishedLocalEdit = current.seedSourceHash == nil || current.seedSourceHash != currentSourceHash
      if hasUnpublishedLocalEdit && current.text != document.text {
        continue
      }
      if current.text != document.text {
        _ = try repository.editDocument(
          scope: localScope,
          id: document.id,
          text: document.text,
          context: "ios-account-mirror-\(document.id)",
          minimizingTextChanges: true
        )
      }
      try repository.recordSyncedBaseline(
        scope: localScope,
        id: document.id,
        sourcePayloadHash: ShuffleNoteSyncSeedHash.sha256("live:\(document.text)")
      )
    }
  }

  private static func mergeProjectionDocuments(_ documents: [ShuffleNoteSyncStoredDocument], withExisting notes: [ShuffleNoteCloudNote]) -> [[String: Any]] {
    let existing = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
    let now = Date().timeIntervalSince1970 * 1_000
    return documents.compactMap { document in
      guard !document.isTombstone else { return nil }
      if let note = existing[document.id] {
        var dictionary = noteDictionary(from: note)
        dictionary["content"] = document.text
        dictionary["updatedAt"] = max(note.normalizedUpdatedAt, now)
        dictionary["characterCount"] = document.text.count
        dictionary["wordCount"] = wordCount(document.text)
        return dictionary
      }
      return [
        "id": document.id,
        "content": document.text,
        "createdAt": now,
        "updatedAt": now,
        "likeScore": 0,
        "latitude": NSNull(),
        "longitude": NSNull(),
        "characterCount": document.text.count,
        "wordCount": wordCount(document.text),
      ]
    }
  }


  private struct LegacyNoteRow {
    let id: String
    let content: String
    let createdAt: Int64
    let updatedAt: Int64
    let likeScore: Int64
    let latitude: Double?
    let longitude: Double?
  }

  private static func legacyNoteRows(_ db: OpaquePointer) throws -> [String: LegacyNoteRow] {
    let sql = "SELECT id,content,createdAt,updatedAt,likeScore,latitude,longitude FROM notes"
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      throw sqliteError(db, "Could not prepare legacy notes query")
    }
    defer { sqlite3_finalize(statement) }

    var rows: [String: LegacyNoteRow] = [:]
    while sqlite3_step(statement) == SQLITE_ROW {
      let id = try nonNullText(statement, 0)
      let content = try nonNullText(statement, 1)
      let latitude = sqlite3_column_type(statement, 5) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 5)
      let longitude = sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 6)
      rows[id] = .init(
        id: id,
        content: content,
        createdAt: sqlite3_column_int64(statement, 2),
        updatedAt: sqlite3_column_int64(statement, 3),
        likeScore: sqlite3_column_int64(statement, 4),
        latitude: latitude,
        longitude: longitude
      )
    }
    return rows
  }

  private static func inventoryLiveNoteRows(_ db: OpaquePointer) throws -> [ShuffleNoteIOSSQLiteLiveNoteRow] {
    let sql = "SELECT id,content,createdAt,updatedAt,likeScore,latitude,longitude,characterCount,wordCount FROM notes"
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      throw sqliteError(db, "Could not prepare legacy notes inventory query")
    }
    defer { sqlite3_finalize(statement) }

    var rows: [ShuffleNoteIOSSQLiteLiveNoteRow] = []
    while true {
      let result = sqlite3_step(statement)
      if result == SQLITE_DONE {
        break
      }
      guard result == SQLITE_ROW else {
        throw sqliteError(db, "Could not read legacy notes inventory")
      }
      rows.append(.init(
        id: try nonNullText(statement, 0),
        content: try nonNullText(statement, 1),
        createdAt: sqlite3_column_int64(statement, 2),
        updatedAt: sqlite3_column_int64(statement, 3),
        likeScore: sqlite3_column_int64(statement, 4),
        latitude: sqlite3_column_type(statement, 5) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 5),
        longitude: sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 6),
        characterCount: sqlite3_column_int64(statement, 7),
        wordCount: sqlite3_column_int64(statement, 8)
      ))
    }
    return rows
  }

  private static func legacyDeletedNoteRows(_ db: OpaquePointer) throws -> [String: Int64] {
    let sql = "SELECT id,deletedAt FROM deleted_notes"
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      throw sqliteError(db, "Could not prepare legacy deleted-notes query")
    }
    defer { sqlite3_finalize(statement) }

    var rows: [String: Int64] = [:]
    while sqlite3_step(statement) == SQLITE_ROW {
      rows[try nonNullText(statement, 0)] = sqlite3_column_int64(statement, 1)
    }
    return rows
  }

  private static func inventoryTombstoneRows(_ db: OpaquePointer) throws -> [ShuffleNoteIOSSQLiteTombstoneRow] {
    let sql = "SELECT id,deletedAt FROM deleted_notes"
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      throw sqliteError(db, "Could not prepare legacy deleted-notes inventory query")
    }
    defer { sqlite3_finalize(statement) }

    var rows: [ShuffleNoteIOSSQLiteTombstoneRow] = []
    while true {
      let result = sqlite3_step(statement)
      if result == SQLITE_DONE {
        break
      }
      guard result == SQLITE_ROW else {
        throw sqliteError(db, "Could not read legacy deleted-notes inventory")
      }
      rows.append(.init(
        id: try nonNullText(statement, 0),
        deletedAt: sqlite3_column_int64(statement, 1)
      ))
    }
    return rows
  }

  private struct LegacyPendingSyncChange {
    let id: String
    let isDeleted: Bool
  }

  private static func legacyPendingSyncChanges(_ db: OpaquePointer) throws -> [LegacyPendingSyncChange] {
    let sql = "SELECT id,isDeleted FROM sync_pending_notes ORDER BY id"
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      throw sqliteError(db, "Could not prepare pending SyncCore change query")
    }
    defer { sqlite3_finalize(statement) }

    var changes: [LegacyPendingSyncChange] = []
    while sqlite3_step(statement) == SQLITE_ROW {
      changes.append(.init(
        id: try nonNullText(statement, 0),
        isDeleted: sqlite3_column_int64(statement, 1) != 0
      ))
    }
    return changes
  }

  private static func upsertLocalDocument(repository: ShuffleNoteSyncRepository, id: String, text: String) throws {
    do {
      _ = try repository.editDocument(scope: localScope, id: id, text: text, context: "ios-pending-local-\(id)", minimizingTextChanges: true)
    } catch ShuffleNoteSyncRepositoryError.missingDocument {
      _ = try repository.createDocument(scope: localScope, id: id, text: text, context: "ios-pending-local-\(id)")
    }
  }

  private static func upsertLegacyNote(_ db: OpaquePointer, document: ShuffleNoteSyncStoredDocument, existing: LegacyNoteRow?, now: Int64) throws {
    let sql = """
      INSERT INTO notes (id,content,createdAt,updatedAt,likeScore,latitude,longitude,characterCount,wordCount)
      VALUES (?,?,?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET
        content=excluded.content,
        updatedAt=excluded.updatedAt,
        characterCount=excluded.characterCount,
        wordCount=excluded.wordCount
      """
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      throw sqliteError(db, "Could not prepare legacy note upsert")
    }
    defer { sqlite3_finalize(statement) }

    bindText(statement, 1, document.id)
    bindText(statement, 2, document.text)
    sqlite3_bind_int64(statement, 3, existing?.createdAt ?? now)
    sqlite3_bind_int64(statement, 4, max(existing?.updatedAt ?? 0, now))
    sqlite3_bind_int64(statement, 5, existing?.likeScore ?? 0)
    bindOptionalDouble(statement, 6, existing?.latitude)
    bindOptionalDouble(statement, 7, existing?.longitude)
    sqlite3_bind_int64(statement, 8, Int64(document.text.count))
    sqlite3_bind_int64(statement, 9, Int64(wordCount(document.text)))
    guard sqlite3_step(statement) == SQLITE_DONE else { throw sqliteError(db, "Could not upsert recovered legacy note") }
  }

  private static func deleteLegacyNote(_ db: OpaquePointer, id: String, deletedAt: Int64) throws {
    try runStatement(db, sql: "DELETE FROM notes WHERE id=?") { statement in
      bindText(statement, 1, id)
    }
    try runStatement(db, sql: "INSERT INTO deleted_notes (id,deletedAt) VALUES (?,?) ON CONFLICT(id) DO UPDATE SET deletedAt=excluded.deletedAt") { statement in
      bindText(statement, 1, id)
      sqlite3_bind_int64(statement, 2, deletedAt)
    }
  }

  private static func runStatement(_ db: OpaquePointer, sql: String, bind: (OpaquePointer) -> Void) throws {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
      throw sqliteError(db, "Could not prepare statement")
    }
    defer { sqlite3_finalize(statement) }
    bind(statement)
    guard sqlite3_step(statement) == SQLITE_DONE else { throw sqliteError(db, "Could not execute statement") }
  }

  private static func bindText(_ statement: OpaquePointer, _ index: Int32, _ value: String) {
    sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
  }

  private static func bindOptionalDouble(_ statement: OpaquePointer, _ index: Int32, _ value: Double?) {
    if let value {
      sqlite3_bind_double(statement, index, value)
    } else {
      sqlite3_bind_null(statement, index)
    }
  }

  private static func nonNullText(_ statement: OpaquePointer, _ index: Int32) throws -> String {
    guard sqlite3_column_type(statement, index) != SQLITE_NULL, let text = sqlite3_column_text(statement, index) else {
      throw NSError(domain: "ShuffleNoteSyncCoreBridge", code: 8, userInfo: [NSLocalizedDescriptionKey: "Unexpected null text in legacy SQLite row"])
    }
    return String(cString: text)
  }

  private static func sqliteError(_ db: OpaquePointer, _ fallback: String) -> NSError {
    let message = sqlite3_errmsg(db).map { String(cString: $0) } ?? fallback
    return NSError(domain: "ShuffleNoteSyncCoreBridge", code: 5, userInfo: [NSLocalizedDescriptionKey: message])
  }

  private static func execSQL(_ db: OpaquePointer, _ sql: String) throws {
    var message: UnsafeMutablePointer<CChar>?
    guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
      let detail = message.map { String(cString: $0) } ?? "Unknown SQLite error"
      sqlite3_free(message)
      throw NSError(domain: "ShuffleNoteSyncCoreBridge", code: 6, userInfo: [NSLocalizedDescriptionKey: detail])
    }
    if let message { sqlite3_free(message) }
  }

  private static func deletedNoteIDsForResult(deletedNotes: [ShuffleNoteCloudDeletedNote], deletedIDs: [String]) -> [String] {
    let requested = Set(deletedNotes.map(\.id))
    return deletedIDs.filter { requested.contains($0) }
  }

  static func runSmokeTest() throws -> [String: Any] {
    let seedText = "iPhone 초안 🌙"
    let insertionIndex = UInt64(seedText.unicodeScalars.count)
    let seed = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-seed"),
      text: seedText
    )
    let seedBytes = seed.save()

    var phone = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-phone"),
      savedBytes: seedBytes
    )
    var mac = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-mac"),
      savedBytes: seedBytes
    )

    try phone.insert(" +phone", at: insertionIndex)
    try mac.insert(" +mac", at: insertionIndex)

    var reloadedPhone = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-phone"),
      savedBytes: phone.save()
    )
    var reloadedMac = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-mac"),
      savedBytes: mac.save()
    )

    try reloadedPhone.merge(reloadedMac)
    try reloadedMac.merge(reloadedPhone)
    let mergedText = try reloadedPhone.text
    let reloadedMerged = try ShuffleNoteSyncDocument(
      actor: ShuffleNoteSyncActor("ios-smoke-reader"),
      savedBytes: reloadedPhone.save()
    )
    let didConverge = try mergedText == reloadedMac.text && mergedText == reloadedMerged.text
    let containsSeed = mergedText.contains(seedText)
    let containsPhoneEdit = mergedText.contains("+phone")
    let containsMacEdit = mergedText.contains("+mac")

    guard didConverge && containsSeed && containsPhoneEdit && containsMacEdit else {
      throw NSError(
        domain: "ShuffleNoteSyncCoreBridge",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Automerge save/reload/symmetric-merge smoke test did not converge"]
      )
    }

    return [
      "success": true,
      "text": try reloadedMerged.text,
      "didConverge": didConverge,
      "containsSeed": containsSeed,
      "containsPhoneEdit": containsPhoneEdit,
      "containsMacEdit": containsMacEdit,
    ]
  }
}
