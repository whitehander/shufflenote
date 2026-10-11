import Automerge
import CSQLite
import Foundation

/// The four-part identity of durable sync state. Local-only records must use
/// `accountScope == "local"`; that scope is never eligible for cloud attempts.
public struct ShuffleNoteSyncScope: Hashable, Sendable {
  public let container: String
  public let environment: String
  public let accountScope: String
  public let zone: String

  public init(container: String, environment: String, accountScope: String, zone: String) {
    self.container = container
    self.environment = environment
    self.accountScope = accountScope
    self.zone = zone
  }

  public static func local(container: String = "local", zone: String = "local") -> Self {
    Self(container: container, environment: "local", accountScope: "local", zone: zone)
  }

  public var isLocalOnly: Bool { accountScope == "local" || environment == "local" }

  fileprivate var key: String {
    [container, environment, accountScope, zone]
      .map { "\($0.utf8.count):\($0)" }
      .joined(separator: "|")
  }
}

public struct ShuffleNoteSyncStoredDocument: Sendable {
  public let scope: ShuffleNoteSyncScope
  public let id: String
  public let automergeBytes: Data
  public let text: String
  public let localGeneration: Int64
  public let sentGeneration: Int64
  public let isTombstone: Bool
  public let serverSystemFields: Data?
  public let seedSourceHash: String?
  public let seedHeads: Data?
}

/// An immutable snapshot selected from the durable outbox. The transport must
/// ACK this exact generation even if a newer edit is committed while sending.
public struct ShuffleNoteSyncOutboxAttempt: Sendable {
  public let scope: ShuffleNoteSyncScope
  public let documentID: String
  public let generation: Int64
  public let automergeBytes: Data
  public let text: String
  public let isTombstone: Bool
  public let serverSystemFields: Data?
  public let seedSourceHash: String?
  public let seedHeads: Data?
}

public struct ShuffleNoteSyncInboxRecord: Sendable {
  public let documentID: String
  public let automergeBytes: Data?
  public let isTombstone: Bool
  public let serverSystemFields: Data?
  public let seedSourceHash: String?
  public let seedHeads: Data?

  public init(documentID: String, automergeBytes: Data?, isTombstone: Bool, serverSystemFields: Data? = nil,
              seedSourceHash: String? = nil, seedHeads: Data? = nil) {
    self.documentID = documentID
    self.automergeBytes = automergeBytes
    self.isTombstone = isTombstone
    self.serverSystemFields = serverSystemFields
    self.seedSourceHash = seedSourceHash
    self.seedHeads = seedHeads
  }
}

/// Invalid remote material is retained without decoding or modifying its bytes.
public struct ShuffleNoteSyncQuarantineRecord: Sendable, Equatable {
  public let documentID: String
  public let reason: String
  public let wireBytes: Data

  public init(documentID: String, reason: String, wireBytes: Data) {
    self.documentID = documentID
    self.reason = reason
    self.wireBytes = wireBytes
  }
}

public struct ShuffleNoteSyncQuarantineItem: Sendable, Equatable {
  public let documentID: String
  public let reason: String
  public let wireBytes: Data
}

public struct ShuffleNoteSyncRecoveryItem: Sendable {
  public let documentID: String
  public let generation: Int64
  public let reason: String
  public let automergeBytes: Data
  public let text: String
}

public enum ShuffleNoteSyncEditJournalOperation: String, Sendable {
  case localWrite
  case seedAdmission
  case seedTombstone
  case scopeMerge
  case remoteApply
}

public struct ShuffleNoteSyncEditJournalItem: Sendable, Equatable {
  public let sequence: Int64
  public let documentID: String
  public let generation: Int64
  public let operation: ShuffleNoteSyncEditJournalOperation
  public let automergeBytes: Data
  public let text: String
  public let isTombstone: Bool
  public let seedSourceHash: String?
  public let seedHeads: Data?
}

public enum ShuffleNoteSyncSeedPendingState: String, Sendable {
  case pending
  case admitted
  case conflict
  case tombstone
  case resolved
}

public struct ShuffleNoteSyncSeedPendingItem: Sendable, Equatable {
  public let documentID: String
  public let sourcePayloadHash: String
  public let seedHeads: Data
  public let state: ShuffleNoteSyncSeedPendingState
  public let isTombstone: Bool
  public let text: String
}

/// Result of admitting a canonical seed. Conflicts intentionally return the
/// existing document unchanged so callers can present a recovery decision.
public enum ShuffleNoteSyncSeedAdmissionOutcome: Sendable, Equatable {
  case created
  case alreadyAdmitted
  case conflict
  case tombstoneDominates
}

public struct ShuffleNoteSyncSeedAdmission: Sendable {
  public let outcome: ShuffleNoteSyncSeedAdmissionOutcome
  public let document: ShuffleNoteSyncStoredDocument

  public init(outcome: ShuffleNoteSyncSeedAdmissionOutcome, document: ShuffleNoteSyncStoredDocument) {
    self.outcome = outcome
    self.document = document
  }
}

public enum ShuffleNoteSyncRepositoryError: Error, Equatable {
  case sqlite(String)
  case missingDocument
  case documentAlreadyExists
  case tombstoneIsPermanent
  case localScopeCannotBeSent
  case staleAccountEpoch
  case invalidOutboxAttempt
  case conflictingInboxPageReplay
  case malformedRemoteDocument(String)
  case migrationFingerprintChanged
  case migrationApprovalRequired
  case migrationInvalidTransition
  case migrationItemMissing
}

/// SQLite-backed local-first SyncCore persistence. Existing application tables
/// are untouched; all package-owned tables use the `sn_sync_` prefix.
public final class ShuffleNoteSyncRepository: @unchecked Sendable {
  private let db: OpaquePointer
  private let lock = NSRecursiveLock()
  private var failNextCommit = false

  public init(databaseURL: URL) throws {
    var handle: OpaquePointer?
    let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
    let result = sqlite3_open_v2(databaseURL.path, &handle, flags, nil)
    guard result == SQLITE_OK, let handle else {
      throw ShuffleNoteSyncRepositoryError.sqlite("open failed (\(result))")
    }
    db = handle
    sqlite3_busy_timeout(handle, 5_000)
    try execute("PRAGMA foreign_keys = ON")
    try execute("PRAGMA journal_mode = WAL")
    try execute("""
      CREATE TABLE IF NOT EXISTS sn_sync_identity (
        context_key TEXT PRIMARY KEY NOT NULL,
        actor_id TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS sn_sync_documents (
        scope_key TEXT NOT NULL, document_id TEXT NOT NULL,
        automerge BLOB NOT NULL, projection TEXT NOT NULL,
        local_generation INTEGER NOT NULL, sent_generation INTEGER NOT NULL DEFAULT 0,
        tombstone INTEGER NOT NULL DEFAULT 0, server_fields BLOB,
        seed_source_hash TEXT, seed_heads BLOB,
        PRIMARY KEY(scope_key, document_id)
      );
      CREATE TABLE IF NOT EXISTS sn_sync_projection (
        scope_key TEXT NOT NULL, document_id TEXT NOT NULL, text TEXT NOT NULL,
        tombstone INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(scope_key, document_id)
      );
      CREATE TABLE IF NOT EXISTS sn_sync_outbox (
        scope_key TEXT NOT NULL, document_id TEXT NOT NULL, generation INTEGER NOT NULL,
        automerge BLOB NOT NULL, projection TEXT NOT NULL, tombstone INTEGER NOT NULL,
        server_fields BLOB, acked INTEGER NOT NULL DEFAULT 0,
        seed_source_hash TEXT, seed_heads BLOB,
        PRIMARY KEY(scope_key, document_id, generation)
      );
      CREATE INDEX IF NOT EXISTS sn_sync_outbox_pending
        ON sn_sync_outbox(scope_key, acked, document_id, generation);
      CREATE TABLE IF NOT EXISTS sn_sync_recovery (
        recovery_id INTEGER PRIMARY KEY AUTOINCREMENT, scope_key TEXT NOT NULL,
        document_id TEXT NOT NULL, generation INTEGER NOT NULL, reason TEXT NOT NULL,
        automerge BLOB NOT NULL, projection TEXT NOT NULL, created_at REAL NOT NULL
      );
      CREATE TABLE IF NOT EXISTS sn_sync_seed_admissions (
        scope_key TEXT NOT NULL, document_id TEXT NOT NULL,
        source_payload_hash TEXT NOT NULL, seed_heads BLOB,
        admitted_at REAL NOT NULL,
        PRIMARY KEY(scope_key, document_id, source_payload_hash)
      );
      CREATE TABLE IF NOT EXISTS sn_sync_seed_pending (
        scope_key TEXT NOT NULL, document_id TEXT NOT NULL,
        source_payload_hash TEXT NOT NULL, seed_heads BLOB NOT NULL,
        automerge BLOB NOT NULL, projection TEXT NOT NULL,
        tombstone INTEGER NOT NULL, state TEXT NOT NULL,
        created_at REAL NOT NULL, updated_at REAL NOT NULL,
        PRIMARY KEY(scope_key, document_id, source_payload_hash)
      );
      CREATE TABLE IF NOT EXISTS sn_sync_edit_journal (
        sequence INTEGER PRIMARY KEY AUTOINCREMENT, scope_key TEXT NOT NULL,
        document_id TEXT NOT NULL, generation INTEGER NOT NULL, operation TEXT NOT NULL,
        automerge BLOB NOT NULL, projection TEXT NOT NULL, tombstone INTEGER NOT NULL,
        seed_source_hash TEXT, seed_heads BLOB, created_at REAL NOT NULL,
        UNIQUE(scope_key, document_id, generation, operation)
      );
      CREATE INDEX IF NOT EXISTS sn_sync_edit_journal_order
        ON sn_sync_edit_journal(scope_key, document_id, sequence);
      CREATE TABLE IF NOT EXISTS sn_sync_zone_state (
        scope_key TEXT PRIMARY KEY NOT NULL, account_epoch INTEGER NOT NULL DEFAULT 0,
        zone_token BLOB
      );
      CREATE TABLE IF NOT EXISTS sn_sync_inbox_pages (
        scope_key TEXT NOT NULL, page_id TEXT NOT NULL, account_epoch INTEGER NOT NULL,
        next_token BLOB, PRIMARY KEY(scope_key, page_id)
      );
      CREATE TABLE IF NOT EXISTS sn_sync_inbox_records (
        scope_key TEXT NOT NULL, page_id TEXT NOT NULL, document_id TEXT NOT NULL,
        automerge BLOB, tombstone INTEGER NOT NULL, server_fields BLOB,
        seed_source_hash TEXT, seed_heads BLOB,
        applied INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(scope_key, page_id, document_id)
      );
      CREATE TABLE IF NOT EXISTS sn_sync_quarantine (
        scope_key TEXT NOT NULL, page_id TEXT NOT NULL, document_id TEXT NOT NULL,
        reason TEXT NOT NULL, wire_bytes BLOB NOT NULL,
        PRIMARY KEY(scope_key, page_id, document_id)
      );
      CREATE TABLE IF NOT EXISTS sn_sync_migration_runs (
        scope_key TEXT NOT NULL, migration_id TEXT NOT NULL,
        source_kind TEXT NOT NULL, source_inventory_fingerprint TEXT NOT NULL,
        state TEXT NOT NULL, attempt_count INTEGER NOT NULL DEFAULT 0,
        failure_message TEXT, approval_marker TEXT,
        created_at REAL NOT NULL, updated_at REAL NOT NULL,
        last_transition_at REAL NOT NULL, retry_after_at REAL,
        PRIMARY KEY(scope_key, migration_id)
      );
      CREATE TABLE IF NOT EXISTS sn_sync_migration_items (
        scope_key TEXT NOT NULL, migration_id TEXT NOT NULL,
        document_id TEXT NOT NULL, source_payload_hash TEXT NOT NULL,
        source_inventory_fingerprint TEXT NOT NULL,
        tombstone INTEGER NOT NULL, state TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0,
        failure_message TEXT, created_at REAL NOT NULL,
        updated_at REAL NOT NULL, last_transition_at REAL NOT NULL,
        retry_after_at REAL,
        PRIMARY KEY(scope_key, migration_id, document_id, source_payload_hash)
      );
      """)
    try addColumnIfMissing(table: "sn_sync_documents", name: "seed_source_hash", definition: "TEXT")
    try addColumnIfMissing(table: "sn_sync_documents", name: "seed_heads", definition: "BLOB")
    try addColumnIfMissing(table: "sn_sync_outbox", name: "seed_source_hash", definition: "TEXT")
    try addColumnIfMissing(table: "sn_sync_outbox", name: "seed_heads", definition: "BLOB")
    try addColumnIfMissing(table: "sn_sync_seed_admissions", name: "seed_heads", definition: "BLOB")
    try addColumnIfMissing(table: "sn_sync_inbox_records", name: "seed_source_hash", definition: "TEXT")
    try addColumnIfMissing(table: "sn_sync_inbox_records", name: "seed_heads", definition: "BLOB")
  }

  deinit { sqlite3_close(db) }

  /// Test-only transaction failure point used to prove rollback behavior.
  func injectFailureBeforeNextCommit() { lock.lock(); defer { lock.unlock() }; failNextCommit = true }

  public func stableActorID(context: String) throws -> ShuffleNoteSyncActor {
    try locked {
      try transaction {
        let query = try statement("SELECT actor_id FROM sn_sync_identity WHERE context_key=?")
        try query.bind(context, at: 1)
        if try query.stepRow() { return ShuffleNoteSyncActor(query.string(at: 0)!) }
        let actor = "sn-\(UUID().uuidString.lowercased())"
        let insert = try statement("INSERT INTO sn_sync_identity(context_key, actor_id) VALUES(?,?)")
        try insert.bind(context, at: 1); try insert.bind(actor, at: 2); try insert.done()
        return ShuffleNoteSyncActor(actor)
      }
    }
  }

  @discardableResult
  public func createDocument(scope: ShuffleNoteSyncScope, id: String, text: String, context: String) throws -> ShuffleNoteSyncStoredDocument {
    let actor = try stableActorID(context: context)
    let document = try ShuffleNoteSyncDocument(actor: actor, text: text)
    return try writeLocal(scope: scope, id: id, document: document, text: text, allowCreate: true)
  }

  @discardableResult
  public func editDocument(
    scope: ShuffleNoteSyncScope,
    id: String,
    text: String,
    context: String,
    minimizingTextChanges: Bool = false
  ) throws -> ShuffleNoteSyncStoredDocument {
    let actor = try stableActorID(context: context)
    return try locked {
      try transaction {
        let current = try fetchDocument(scope: scope, id: id)
        guard let current else { throw ShuffleNoteSyncRepositoryError.missingDocument }
        guard !current.isTombstone else { throw ShuffleNoteSyncRepositoryError.tombstoneIsPermanent }
        var document = try ShuffleNoteSyncDocument(actor: actor, savedBytes: current.automergeBytes)
        if minimizingTextChanges,
           Array(current.text.unicodeScalars) == Array(text.unicodeScalars),
           Array(try document.text.unicodeScalars) == Array(text.unicodeScalars) {
          return current
        }
        if minimizingTextChanges {
          try document.replaceTextMinimally(with: text)
        } else {
          try document.replaceText(with: text)
        }
        return try writeLocalInTransaction(scope: scope, id: id, document: document, text: text, allowCreate: false)
      }
    }
  }

  @discardableResult
  public func deleteDocument(scope: ShuffleNoteSyncScope, id: String) throws -> ShuffleNoteSyncStoredDocument {
    try locked {
      try transaction {
        let old = try fetchDocument(scope: scope, id: id) ?? { throw ShuffleNoteSyncRepositoryError.missingDocument }()
        guard !old.isTombstone else { return old }
        let next = old.localGeneration + 1
        if old.localGeneration > old.sentGeneration {
          try insertRecovery(scope: scope, id: id, generation: old.localGeneration, reason: "local-delete-unsent", bytes: old.automergeBytes, text: old.text)
        }
        try acknowledgeAll(scope: scope, id: id)
        try updateDocument(scope: scope, id: id, bytes: old.automergeBytes, text: old.text, generation: next, sentGeneration: old.sentGeneration, tombstone: true, serverFields: old.serverSystemFields, seedSourceHash: old.seedSourceHash, seedHeads: old.seedHeads)
        try updateProjection(scope: scope, id: id, text: old.text, tombstone: true)
        try insertOutbox(scope: scope, id: id, generation: next, bytes: old.automergeBytes, text: old.text, tombstone: true, fields: old.serverSystemFields, seedSourceHash: old.seedSourceHash, seedHeads: old.seedHeads)
        try insertEditJournal(scope: scope, id: id, generation: next, operation: .localWrite, bytes: old.automergeBytes, text: old.text, tombstone: true, seedSourceHash: old.seedSourceHash, seedHeads: old.seedHeads)
        return try fetchDocument(scope: scope, id: id)!
      }
    }
  }

  public func storedDocument(scope: ShuffleNoteSyncScope, id: String) throws -> ShuffleNoteSyncStoredDocument {
    try locked { guard let value = try fetchDocument(scope: scope, id: id) else { throw ShuffleNoteSyncRepositoryError.missingDocument }; return value }
  }

  /// Admit a first canonical seed without ever CRDT-merging it into an
  /// unrelated existing document. The caller supplies a stable hash of the
  /// source payload (for example, the canonical legacy note text).
  ///
  /// Ordinary post-seed edits continue to use `mergeDocument`.
  @discardableResult
  public func admitSeed(
    scope: ShuffleNoteSyncScope,
    id: String,
    automergeBytes: Data,
    isTombstone: Bool,
    sourcePayloadHash: String,
    context: String
  ) throws -> ShuffleNoteSyncSeedAdmission {
    guard !sourcePayloadHash.isEmpty else {
      throw ShuffleNoteSyncRepositoryError.sqlite("seed source payload hash must not be empty")
    }
    let actor = try stableActorID(context: context)
    let seedText: String
    if isTombstone {
      seedText = ""
    } else {
      seedText = try decodedDocument(actor: actor, bytes: automergeBytes, id: id).text
    }
    let seedHeads = try decodedDocument(actor: actor, bytes: automergeBytes, id: id).headData

    return try locked {
      try transaction {
        try recordSeedPending(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash, seedHeads: seedHeads,
                              bytes: automergeBytes, text: seedText, tombstone: isTombstone, state: .pending)
        if let current = try fetchDocument(scope: scope, id: id) {
          if current.isTombstone {
            try recordSeedPending(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash, seedHeads: seedHeads,
                                  bytes: automergeBytes, text: seedText, tombstone: true, state: .tombstone)
            return .init(outcome: .tombstoneDominates, document: current)
          }

          // A source tombstone is authoritative even when text exists locally.
          if isTombstone {
            if current.localGeneration > current.sentGeneration {
              try insertRecovery(scope: scope, id: id, generation: current.localGeneration, reason: "seed-tombstone-unsent", bytes: current.automergeBytes, text: current.text)
            }
            let next = current.localGeneration + 1
            try acknowledgeAll(scope: scope, id: id)
            try updateDocument(scope: scope, id: id, bytes: current.automergeBytes, text: current.text, generation: next, sentGeneration: current.sentGeneration, tombstone: true, serverFields: current.serverSystemFields, seedSourceHash: sourcePayloadHash, seedHeads: seedHeads)
            try updateProjection(scope: scope, id: id, text: current.text, tombstone: true)
            try insertOutbox(scope: scope, id: id, generation: next, bytes: current.automergeBytes, text: current.text, tombstone: true, fields: current.serverSystemFields, seedSourceHash: sourcePayloadHash, seedHeads: seedHeads)
            try insertEditJournal(scope: scope, id: id, generation: next, operation: .seedTombstone, bytes: current.automergeBytes, text: current.text, tombstone: true, seedSourceHash: sourcePayloadHash, seedHeads: seedHeads)
            try recordSeedAdmission(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash, seedHeads: seedHeads)
            try recordSeedPending(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash, seedHeads: seedHeads,
                                  bytes: current.automergeBytes, text: current.text, tombstone: true, state: .tombstone)
            return .init(outcome: .tombstoneDominates, document: try fetchDocument(scope: scope, id: id)!)
          }

          // A seed from another device can describe the same canonical text
          // with different Automerge bytes or source metadata. The existing
          // document remains authoritative; identical visible content is a
          // safe baseline, not a competing note that needs review.
          if current.text == seedText {
            try recordSeedAdmission(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash, seedHeads: seedHeads)
            try recordSeedPending(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash, seedHeads: seedHeads,
                                  bytes: automergeBytes, text: seedText, tombstone: false, state: .admitted)
            return .init(outcome: .alreadyAdmitted, document: current)
          }

          let admitted = try statement("SELECT 1 FROM sn_sync_seed_admissions WHERE scope_key=? AND document_id=? AND source_payload_hash=?")
          try admitted.bind(scope.key, at: 1); try admitted.bind(id, at: 2); try admitted.bind(sourcePayloadHash, at: 3)
          if try admitted.stepRow() {
            return .init(outcome: .alreadyAdmitted, document: current)
          }

          try insertRecoveryOnce(scope: scope, id: id, generation: 0, reason: "seed-conflict-\(sourcePayloadHash)", bytes: automergeBytes, text: seedText)
          try recordSeedPending(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash, seedHeads: seedHeads,
                                bytes: automergeBytes, text: seedText, tombstone: false, state: .conflict)
          return .init(outcome: .conflict, document: current)
        }

        try updateDocument(scope: scope, id: id, bytes: automergeBytes, text: seedText, generation: 1, sentGeneration: 0, tombstone: isTombstone, serverFields: nil, seedSourceHash: sourcePayloadHash, seedHeads: seedHeads, insertIfMissing: true)
        try updateProjection(scope: scope, id: id, text: seedText, tombstone: isTombstone)
        try insertOutbox(scope: scope, id: id, generation: 1, bytes: automergeBytes, text: seedText, tombstone: isTombstone, fields: nil, seedSourceHash: sourcePayloadHash, seedHeads: seedHeads)
        try insertEditJournal(scope: scope, id: id, generation: 1, operation: .seedAdmission, bytes: automergeBytes, text: seedText, tombstone: isTombstone, seedSourceHash: sourcePayloadHash, seedHeads: seedHeads)
        try recordSeedAdmission(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash, seedHeads: seedHeads)
        try recordSeedPending(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash, seedHeads: seedHeads,
                              bytes: automergeBytes, text: seedText, tombstone: isTombstone, state: isTombstone ? .tombstone : .admitted)
        return .init(outcome: .created, document: try fetchDocument(scope: scope, id: id)!)
      }
    }
  }

  /// Accepts an explicitly chosen canonical snapshot for future seed checks
  /// while retaining the losing source versions in the recovery journal.
  public func resolveSeedConflicts(
    scope: ShuffleNoteSyncScope,
    using document: ShuffleNoteSyncStoredDocument,
    context: String
  ) throws {
    let actor = try stableActorID(context: context)
    let decoded = try decodedDocument(actor: actor, bytes: document.automergeBytes, id: document.id)
    let source = document.isTombstone ? "deleted:\(document.id)" : "live:\(document.text)"
    let sourceHash = ShuffleNoteSyncSeedHash.sha256(source)
    let seedHeads = document.seedHeads ?? decoded.headData
    let state: ShuffleNoteSyncSeedPendingState = document.isTombstone ? .tombstone : .admitted

    try locked {
      try transaction {
        let resolve = try statement("UPDATE sn_sync_seed_pending SET state='resolved',updated_at=? WHERE scope_key=? AND document_id=? AND state='conflict'")
        try resolve.bind(Date().timeIntervalSince1970, at: 1)
        try resolve.bind(scope.key, at: 2)
        try resolve.bind(document.id, at: 3)
        try resolve.done()
        try recordSeedAdmission(scope: scope, id: document.id, sourcePayloadHash: sourceHash, seedHeads: seedHeads)
        try recordSeedPending(
          scope: scope,
          id: document.id,
          sourcePayloadHash: sourceHash,
          seedHeads: seedHeads,
          bytes: document.automergeBytes,
          text: document.text,
          tombstone: document.isTombstone,
          state: state
        )
      }
    }
  }

  /// Records the last snapshot accepted from the account scope without
  /// changing the local document or its pending local generation. Sync
  /// adapters use this baseline to distinguish a local edit from a later
  /// remote update on the next reconciliation.
  public func recordSyncedBaseline(scope: ShuffleNoteSyncScope, id: String, sourcePayloadHash: String) throws {
    guard !sourcePayloadHash.isEmpty else {
      throw ShuffleNoteSyncRepositoryError.sqlite("synced baseline hash must not be empty")
    }
    let actor = try stableActorID(context: "synced-baseline-\(id)")

    try locked {
      try transaction {
        guard let current = try fetchDocument(scope: scope, id: id) else {
          throw ShuffleNoteSyncRepositoryError.missingDocument
        }
        let seedHeads: Data
        if let storedSeedHeads = current.seedHeads {
          seedHeads = storedSeedHeads
        } else {
          seedHeads = try decodedDocument(actor: actor, bytes: current.automergeBytes, id: id).headData
        }
        try updateDocument(
          scope: scope,
          id: id,
          bytes: current.automergeBytes,
          text: current.text,
          generation: current.localGeneration,
          sentGeneration: current.sentGeneration,
          tombstone: current.isTombstone,
          serverFields: current.serverSystemFields,
          seedSourceHash: sourcePayloadHash,
          seedHeads: seedHeads
        )
        try recordSeedAdmission(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash, seedHeads: seedHeads)
        let resolve = try statement("UPDATE sn_sync_seed_pending SET state='resolved',updated_at=? WHERE scope_key=? AND document_id=? AND state='conflict'")
        try resolve.bind(Date().timeIntervalSince1970, at: 1)
        try resolve.bind(scope.key, at: 2)
        try resolve.bind(id, at: 3)
        try resolve.done()
        try recordSeedPending(
          scope: scope,
          id: id,
          sourcePayloadHash: sourcePayloadHash,
          seedHeads: seedHeads,
          bytes: current.automergeBytes,
          text: current.text,
          tombstone: current.isTombstone,
          state: current.isTombstone ? .tombstone : .admitted
        )
      }
    }
  }

  @discardableResult
  public func mergeDocument(scope: ShuffleNoteSyncScope, id: String, automergeBytes: Data, isTombstone: Bool, context: String) throws -> ShuffleNoteSyncStoredDocument {
    let actor = try stableActorID(context: context)
    if !isTombstone {
      _ = try decodedDocument(actor: actor, bytes: automergeBytes, id: id)
    }

    return try locked {
      try transaction {
        if let current = try fetchDocument(scope: scope, id: id) {
          if current.isTombstone {
            return current
          }

          if isTombstone {
            if current.localGeneration > current.sentGeneration {
              try insertRecovery(scope: scope, id: id, generation: current.localGeneration, reason: "scope-merge-tombstone-unsent", bytes: current.automergeBytes, text: current.text)
            }
            let next = current.localGeneration + 1
            try acknowledgeAll(scope: scope, id: id)
            try updateDocument(scope: scope, id: id, bytes: current.automergeBytes, text: current.text, generation: next, sentGeneration: current.sentGeneration, tombstone: true, serverFields: current.serverSystemFields, seedSourceHash: current.seedSourceHash, seedHeads: current.seedHeads)
            try updateProjection(scope: scope, id: id, text: current.text, tombstone: true)
            try insertOutbox(scope: scope, id: id, generation: next, bytes: current.automergeBytes, text: current.text, tombstone: true, fields: current.serverSystemFields, seedSourceHash: current.seedSourceHash, seedHeads: current.seedHeads)
            try insertEditJournal(scope: scope, id: id, generation: next, operation: .scopeMerge, bytes: current.automergeBytes, text: current.text, tombstone: true, seedSourceHash: current.seedSourceHash, seedHeads: current.seedHeads)
            return try fetchDocument(scope: scope, id: id)!
          }

          var merged = try decodedDocument(actor: actor, bytes: current.automergeBytes, id: id)
          let incoming = try decodedDocument(actor: actor, bytes: automergeBytes, id: id)
          try merged.merge(incoming)
          let mergedBytes = merged.save()
          let mergedText = try merged.text
          if mergedBytes == current.automergeBytes && mergedText == current.text {
            return current
          }

          let next = current.localGeneration + 1
          try updateDocument(scope: scope, id: id, bytes: mergedBytes, text: mergedText, generation: next, sentGeneration: current.sentGeneration, tombstone: false, serverFields: current.serverSystemFields, seedSourceHash: current.seedSourceHash, seedHeads: current.seedHeads)
          try updateProjection(scope: scope, id: id, text: mergedText, tombstone: false)
          try insertOutbox(scope: scope, id: id, generation: next, bytes: mergedBytes, text: mergedText, tombstone: false, fields: current.serverSystemFields, seedSourceHash: current.seedSourceHash, seedHeads: current.seedHeads)
          try insertEditJournal(scope: scope, id: id, generation: next, operation: .scopeMerge, bytes: mergedBytes, text: mergedText, tombstone: false, seedSourceHash: current.seedSourceHash, seedHeads: current.seedHeads)
          return try fetchDocument(scope: scope, id: id)!
        }

        let incoming = try decodedDocument(actor: actor, bytes: automergeBytes, id: id)
        let text = isTombstone ? "" : try incoming.text
        try updateDocument(scope: scope, id: id, bytes: automergeBytes, text: text, generation: 1, sentGeneration: 0, tombstone: isTombstone, serverFields: nil, seedSourceHash: nil, seedHeads: nil, insertIfMissing: true)
        try updateProjection(scope: scope, id: id, text: text, tombstone: isTombstone)
        try insertOutbox(scope: scope, id: id, generation: 1, bytes: automergeBytes, text: text, tombstone: isTombstone, fields: nil, seedSourceHash: nil, seedHeads: nil)
        try insertEditJournal(scope: scope, id: id, generation: 1, operation: .scopeMerge, bytes: automergeBytes, text: text, tombstone: isTombstone, seedSourceHash: nil, seedHeads: nil)
        return try fetchDocument(scope: scope, id: id)!
      }
    }
  }

  public func projectedDocuments(scope: ShuffleNoteSyncScope) throws -> [ShuffleNoteSyncStoredDocument] {
    try locked {
      let query = try statement("""
        SELECT document_id,automerge,projection,local_generation,sent_generation,tombstone,server_fields,seed_source_hash,seed_heads
        FROM sn_sync_documents
        WHERE scope_key=?
        ORDER BY document_id ASC
        """)
      try query.bind(scope.key, at: 1)
      var documents: [ShuffleNoteSyncStoredDocument] = []
      while try query.stepRow() {
        documents.append(.init(
          scope: scope,
          id: query.string(at: 0)!,
          automergeBytes: query.data(at: 1)!,
          text: query.string(at: 2)!,
          localGeneration: query.int64(at: 3),
          sentGeneration: query.int64(at: 4),
          isTombstone: query.int64(at: 5) != 0,
          serverSystemFields: query.data(at: 6),
          seedSourceHash: query.string(at: 7),
          seedHeads: query.data(at: 8)
        ))
      }
      return documents
    }
  }

  public func pendingOutbox(scope: ShuffleNoteSyncScope, limit: Int = 100) throws -> [ShuffleNoteSyncOutboxAttempt] {
    try pendingOutbox(scope: scope, limit: limit, excludingDocumentIDs: [])
  }

  public func pendingOutbox(scope: ShuffleNoteSyncScope, limit: Int, excludingDocumentIDs: Set<String>) throws -> [ShuffleNoteSyncOutboxAttempt] {
    guard !scope.isLocalOnly else { return [] }
    return try locked {
      let exclusion = excludingDocumentIDs.isEmpty ? "" : " AND o.document_id NOT IN (\(Array(repeating: "?", count: excludingDocumentIDs.count).joined(separator: ",")))"
      let sql = "SELECT o.document_id,o.generation,o.automerge,o.projection,o.tombstone,COALESCE(o.server_fields,d.server_fields),COALESCE(o.seed_source_hash,d.seed_source_hash),COALESCE(o.seed_heads,d.seed_heads) FROM sn_sync_outbox o JOIN sn_sync_documents d USING(scope_key,document_id) WHERE o.scope_key=? AND o.acked=0 AND NOT EXISTS (SELECT 1 FROM sn_sync_quarantine q WHERE q.scope_key=o.scope_key AND q.document_id=o.document_id) AND NOT EXISTS (SELECT 1 FROM sn_sync_seed_pending sp WHERE sp.scope_key=o.scope_key AND sp.document_id=o.document_id AND sp.state='conflict') AND NOT EXISTS (SELECT 1 FROM sn_sync_outbox newer WHERE newer.scope_key=o.scope_key AND newer.document_id=o.document_id AND newer.generation>o.generation AND newer.acked=0)\(exclusion) ORDER BY o.document_id,o.generation LIMIT ?"
      let s = try statement(sql)
      try s.bind(scope.key, at: 1)
      var bindingIndex: Int32 = 2
      for id in excludingDocumentIDs.sorted() { try s.bind(id, at: bindingIndex); bindingIndex += 1 }
      try s.bind(Int64(limit), at: bindingIndex)
      var rows: [ShuffleNoteSyncOutboxAttempt] = []
      while try s.stepRow() {
        rows.append(.init(scope: scope, documentID: s.string(at: 0)!, generation: s.int64(at: 1), automergeBytes: s.data(at: 2)!, text: s.string(at: 3)!, isTombstone: s.int64(at: 4) != 0, serverSystemFields: s.data(at: 5), seedSourceHash: s.string(at: 6), seedHeads: s.data(at: 7)))
      }
      return rows
    }
  }

  public func acknowledge(_ attempt: ShuffleNoteSyncOutboxAttempt, serverSystemFields: Data?) throws {
    try acknowledge(attempt, serverSystemFields: serverSystemFields, expectedAccountEpoch: nil)
  }

  /// Rejects stale CloudKit callbacks while ACKing only the exact attempted generation.
  public func acknowledge(_ attempt: ShuffleNoteSyncOutboxAttempt, serverSystemFields: Data?, expectedAccountEpoch: Int64?) throws {
    guard !attempt.scope.isLocalOnly else { throw ShuffleNoteSyncRepositoryError.localScopeCannotBeSent }
    try locked {
      try transaction {
        if let expectedAccountEpoch {
          let state = try zoneState(scope: attempt.scope)
          guard state.accountEpoch == expectedAccountEpoch else { throw ShuffleNoteSyncRepositoryError.staleAccountEpoch }
        }
        let snapshot = try statement("SELECT automerge,tombstone FROM sn_sync_outbox WHERE scope_key=? AND document_id=? AND generation=?")
        try snapshot.bind(attempt.scope.key, at: 1); try snapshot.bind(attempt.documentID, at: 2); try snapshot.bind(attempt.generation, at: 3)
        guard try snapshot.stepRow(), snapshot.data(at: 0) == attempt.automergeBytes, (snapshot.int64(at: 1) != 0) == attempt.isTombstone else {
          throw ShuffleNoteSyncRepositoryError.invalidOutboxAttempt
        }
        let update = try statement("UPDATE sn_sync_outbox SET acked=1,server_fields=? WHERE scope_key=? AND document_id=? AND generation<=?")
        try update.bind(serverSystemFields, at: 1); try update.bind(attempt.scope.key, at: 2); try update.bind(attempt.documentID, at: 3); try update.bind(attempt.generation, at: 4); try update.done()
        let current = try fetchDocument(scope: attempt.scope, id: attempt.documentID)
        if let current, current.localGeneration >= attempt.generation {
          let sent = max(current.sentGeneration, attempt.generation)
          let fields = attempt.generation >= current.sentGeneration ? (serverSystemFields ?? current.serverSystemFields) : current.serverSystemFields
          try updateDocument(scope: attempt.scope, id: attempt.documentID, bytes: current.automergeBytes, text: current.text, generation: current.localGeneration, sentGeneration: sent, tombstone: current.isTombstone, serverFields: fields, seedSourceHash: current.seedSourceHash ?? attempt.seedSourceHash, seedHeads: current.seedHeads ?? attempt.seedHeads)
        }
      }
    }
  }

  public func setAccountEpoch(_ epoch: Int64, scope: ShuffleNoteSyncScope) throws {
    try locked {
      try transaction {
        let prior = try zoneState(scope: scope)
        guard epoch >= prior.accountEpoch else { throw ShuffleNoteSyncRepositoryError.staleAccountEpoch }
        let s = try statement("INSERT INTO sn_sync_zone_state(scope_key,account_epoch,zone_token) VALUES(?,?,NULL) ON CONFLICT(scope_key) DO UPDATE SET zone_token=CASE WHEN account_epoch<>excluded.account_epoch THEN NULL ELSE zone_token END,account_epoch=excluded.account_epoch")
        try s.bind(scope.key, at: 1); try s.bind(epoch, at: 2); try s.done()
      }
    }
  }

  public func zoneState(scope: ShuffleNoteSyncScope) throws -> (accountEpoch: Int64, token: Data?) {
    try locked {
      let s = try statement("SELECT account_epoch,zone_token FROM sn_sync_zone_state WHERE scope_key=?")
      try s.bind(scope.key, at: 1)
      guard try s.stepRow() else { return (0, nil) }
      return (s.int64(at: 0), s.data(at: 1))
    }
  }

  public func clearZoneToken(scope: ShuffleNoteSyncScope, expectedAccountEpoch: Int64) throws {
    try locked {
      try transaction {
        let state = try zoneState(scope: scope)
        guard state.accountEpoch == expectedAccountEpoch else { throw ShuffleNoteSyncRepositoryError.staleAccountEpoch }
        let update = try statement("UPDATE sn_sync_zone_state SET zone_token=NULL WHERE scope_key=? AND account_epoch=?")
        try update.bind(scope.key, at: 1); try update.bind(expectedAccountEpoch, at: 2); try update.done()
      }
    }
  }

  public func hasAcknowledgedDocuments(scope: ShuffleNoteSyncScope) throws -> Bool {
    try locked {
      let query = try statement("SELECT 1 FROM sn_sync_documents WHERE scope_key=? AND sent_generation>0 LIMIT 1")
      try query.bind(scope.key, at: 1)
      return try query.stepRow()
    }
  }

  @discardableResult
  public func beginMigrationLedger(
    scope: ShuffleNoteSyncScope,
    migrationID: String,
    inventory: ShuffleNoteSyncMigrationInventory
  ) throws -> ShuffleNoteSyncMigrationLedger {
    guard !migrationID.isEmpty else {
      throw ShuffleNoteSyncRepositoryError.sqlite("migration ID must not be empty")
    }
    let sourceKind = inventory.sourceKind
    let sourceInventoryFingerprint = inventory.fingerprint
    let items = inventory.items
    return try locked {
      try transaction {
        if let existing = try fetchMigrationRun(scope: scope, migrationID: migrationID) {
          guard existing.sourceInventoryFingerprint == sourceInventoryFingerprint else {
            throw ShuffleNoteSyncRepositoryError.migrationFingerprintChanged
          }
          guard existing.sourceKind == sourceKind else {
            throw ShuffleNoteSyncRepositoryError.migrationInvalidTransition
          }
        } else {
          let now = Date().timeIntervalSince1970
          let insert = try statement("""
            INSERT INTO sn_sync_migration_runs(scope_key,migration_id,source_kind,source_inventory_fingerprint,state,created_at,updated_at,last_transition_at)
            VALUES(?,?,?,?,?,?,?,?)
            """)
          try insert.bind(scope.key, at: 1); try insert.bind(migrationID, at: 2)
          try insert.bind(sourceKind, at: 3); try insert.bind(sourceInventoryFingerprint, at: 4)
          try insert.bind(ShuffleNoteSyncMigrationRunState.inventoryRecorded.rawValue, at: 5)
          try insert.bind(now, at: 6); try insert.bind(now, at: 7); try insert.bind(now, at: 8)
          try insert.done()
        }
        for item in items {
          if let existing = try fetchMigrationItem(scope: scope, migrationID: migrationID, documentID: item.documentID, sourcePayloadHash: item.sourcePayloadHash) {
            guard existing.sourceInventoryFingerprint == sourceInventoryFingerprint,
                  existing.isTombstone == item.isTombstone else {
              throw ShuffleNoteSyncRepositoryError.migrationFingerprintChanged
            }
          } else {
            let now = Date().timeIntervalSince1970
            let insert = try statement("""
              INSERT INTO sn_sync_migration_items(scope_key,migration_id,document_id,source_payload_hash,source_inventory_fingerprint,tombstone,state,created_at,updated_at,last_transition_at)
              VALUES(?,?,?,?,?,?,?,?,?,?)
              """)
            try insert.bind(scope.key, at: 1); try insert.bind(migrationID, at: 2)
            try insert.bind(item.documentID, at: 3); try insert.bind(item.sourcePayloadHash, at: 4)
            try insert.bind(sourceInventoryFingerprint, at: 5)
            try insert.bind(item.isTombstone ? Int64(1) : 0, at: 6)
            try insert.bind(ShuffleNoteSyncMigrationItemState.inventoried.rawValue, at: 7)
            try insert.bind(now, at: 8); try insert.bind(now, at: 9); try insert.bind(now, at: 10)
            try insert.done()
          }
        }
        return try migrationLedgerInTransaction(scope: scope, migrationID: migrationID)
      }
    }
  }

  public func migrationLedger(scope: ShuffleNoteSyncScope, migrationID: String) throws -> ShuffleNoteSyncMigrationLedger {
    try locked { try migrationLedgerInTransaction(scope: scope, migrationID: migrationID) }
  }

  @discardableResult
  public func transitionMigrationRun(
    scope: ShuffleNoteSyncScope,
    migrationID: String,
    to state: ShuffleNoteSyncMigrationRunState,
    failureMessage: String? = nil,
    retryAfter: Date? = nil,
    authorization: ShuffleNoteSyncMigrationAuthorization? = nil
  ) throws -> ShuffleNoteSyncMigrationRun {
    guard !state.requiresExplicitAuthorization || authorization != nil else {
      throw ShuffleNoteSyncRepositoryError.migrationApprovalRequired
    }
    return try locked {
      try transaction {
        let current = try fetchMigrationRun(scope: scope, migrationID: migrationID) ?? { throw ShuffleNoteSyncRepositoryError.missingDocument }()
        guard migrationRunCanTransition(from: current.state, to: state) else {
          throw ShuffleNoteSyncRepositoryError.migrationInvalidTransition
        }
        let now = Date().timeIntervalSince1970
        let update = try statement("""
          UPDATE sn_sync_migration_runs
          SET state=?, attempt_count=attempt_count+1, failure_message=?, approval_marker=COALESCE(?,approval_marker),
              updated_at=?, last_transition_at=?, retry_after_at=?
          WHERE scope_key=? AND migration_id=?
          """)
        try update.bind(state.rawValue, at: 1); try update.bind(failureMessage, at: 2)
        try update.bind(authorization?.approvedBy, at: 3)
        try update.bind(now, at: 4); try update.bind(now, at: 5); try update.bind(retryAfter?.timeIntervalSince1970, at: 6)
        try update.bind(scope.key, at: 7); try update.bind(migrationID, at: 8)
        try update.done()
        return try fetchMigrationRun(scope: scope, migrationID: migrationID)!
      }
    }
  }

  @discardableResult
  public func transitionMigrationItem(
    scope: ShuffleNoteSyncScope,
    migrationID: String,
    documentID: String,
    sourcePayloadHash: String,
    to state: ShuffleNoteSyncMigrationItemState,
    failureMessage: String? = nil,
    retryAfter: Date? = nil,
    authorization: ShuffleNoteSyncMigrationAuthorization? = nil
  ) throws -> ShuffleNoteSyncMigrationItem {
    guard !state.requiresExplicitAuthorization || authorization != nil else {
      throw ShuffleNoteSyncRepositoryError.migrationApprovalRequired
    }
    return try locked {
      try transaction {
        let current = try fetchMigrationItem(scope: scope, migrationID: migrationID, documentID: documentID, sourcePayloadHash: sourcePayloadHash) ?? { throw ShuffleNoteSyncRepositoryError.migrationItemMissing }()
        guard migrationItemCanTransition(from: current.state, to: state) else {
          throw ShuffleNoteSyncRepositoryError.migrationInvalidTransition
        }
        let now = Date().timeIntervalSince1970
        let update = try statement("""
          UPDATE sn_sync_migration_items
          SET state=?, attempt_count=attempt_count+1, failure_message=?,
              updated_at=?, last_transition_at=?, retry_after_at=?
          WHERE scope_key=? AND migration_id=? AND document_id=? AND source_payload_hash=?
          """)
        try update.bind(state.rawValue, at: 1); try update.bind(failureMessage, at: 2)
        try update.bind(now, at: 3); try update.bind(now, at: 4); try update.bind(retryAfter?.timeIntervalSince1970, at: 5)
        try update.bind(scope.key, at: 6); try update.bind(migrationID, at: 7)
        try update.bind(documentID, at: 8); try update.bind(sourcePayloadHash, at: 9)
        try update.done()
        return try fetchMigrationItem(scope: scope, migrationID: migrationID, documentID: documentID, sourcePayloadHash: sourcePayloadHash)!
      }
    }
  }

  /// Stores the complete page and advances its opaque token in one transaction.
  /// Payloads are decoded before the transaction, so malformed pages cannot move it.
  public func persistInboxPage(scope: ShuffleNoteSyncScope, pageID: String, accountEpoch: Int64, records: [ShuffleNoteSyncInboxRecord], nextToken: Data?) throws {
    try persistInboxPage(scope: scope, pageID: pageID, accountEpoch: accountEpoch, records: records, quarantinedRecords: [], nextToken: nextToken)
  }

  /// Commits validated records, quarantines, and the next token atomically.
  public func persistInboxPage(scope: ShuffleNoteSyncScope, pageID: String, accountEpoch: Int64, records: [ShuffleNoteSyncInboxRecord], quarantinedRecords: [ShuffleNoteSyncQuarantineRecord], nextToken: Data?) throws {
    guard !scope.isLocalOnly else { throw ShuffleNoteSyncRepositoryError.localScopeCannotBeSent }
    let allIDs = records.map(\.documentID) + quarantinedRecords.map(\.documentID)
    guard Set(allIDs).count == allIDs.count else { throw ShuffleNoteSyncRepositoryError.conflictingInboxPageReplay }
    let actor = try stableActorID(context: "inbox-validation")
    for record in records where !record.isTombstone {
      guard let bytes = record.automergeBytes else { throw ShuffleNoteSyncRepositoryError.malformedRemoteDocument(record.documentID) }
      do { _ = try ShuffleNoteSyncDocument(actor: actor, savedBytes: bytes) }
      catch { throw ShuffleNoteSyncRepositoryError.malformedRemoteDocument(record.documentID) }
    }
    try locked {
      try transaction {
        let state = try zoneState(scope: scope)
        guard state.accountEpoch == accountEpoch else { throw ShuffleNoteSyncRepositoryError.staleAccountEpoch }
        let existingPage = try statement("SELECT account_epoch,next_token FROM sn_sync_inbox_pages WHERE scope_key=? AND page_id=?")
        try existingPage.bind(scope.key, at: 1); try existingPage.bind(pageID, at: 2)
        if try existingPage.stepRow() {
          guard existingPage.int64(at: 0) == accountEpoch, existingPage.data(at: 1) == nextToken else {
            throw ShuffleNoteSyncRepositoryError.conflictingInboxPageReplay
          }
          let existingRecords = try statement("SELECT document_id,automerge,tombstone,server_fields,seed_source_hash,seed_heads FROM sn_sync_inbox_records WHERE scope_key=? AND page_id=? ORDER BY document_id")
          try existingRecords.bind(scope.key, at: 1); try existingRecords.bind(pageID, at: 2)
          var saved: [String: (Data?, Bool, Data?, String?, Data?)] = [:]
          while try existingRecords.stepRow() {
            saved[existingRecords.string(at: 0)!] = (existingRecords.data(at: 1), existingRecords.int64(at: 2) != 0, existingRecords.data(at: 3), existingRecords.string(at: 4), existingRecords.data(at: 5))
          }
          guard saved.count == records.count else { throw ShuffleNoteSyncRepositoryError.conflictingInboxPageReplay }
          for record in records {
            guard let prior = saved[record.documentID], prior.0 == record.automergeBytes,
                  prior.1 == record.isTombstone, prior.2 == record.serverSystemFields,
                  prior.3 == record.seedSourceHash, prior.4 == record.seedHeads else {
              throw ShuffleNoteSyncRepositoryError.conflictingInboxPageReplay
            }
          }
          let priorQuarantine = try statement("SELECT document_id,reason,wire_bytes FROM sn_sync_quarantine WHERE scope_key=? AND page_id=? ORDER BY document_id")
          try priorQuarantine.bind(scope.key, at: 1); try priorQuarantine.bind(pageID, at: 2)
          var savedQuarantine: [String: (String, Data)] = [:]
          while try priorQuarantine.stepRow() {
            savedQuarantine[priorQuarantine.string(at: 0)!] = (priorQuarantine.string(at: 1)!, priorQuarantine.data(at: 2)!)
          }
          guard savedQuarantine.count == quarantinedRecords.count else { throw ShuffleNoteSyncRepositoryError.conflictingInboxPageReplay }
          for record in quarantinedRecords {
            guard let prior = savedQuarantine[record.documentID], prior.0 == record.reason, prior.1 == record.wireBytes else {
              throw ShuffleNoteSyncRepositoryError.conflictingInboxPageReplay
            }
          }
          // A repeated page is already durable. In particular, do not rewind a
          // token that may have advanced after this page was first committed.
          return
        }
        let page = try statement("INSERT INTO sn_sync_inbox_pages(scope_key,page_id,account_epoch,next_token) VALUES(?,?,?,?)")
        try page.bind(scope.key, at: 1); try page.bind(pageID, at: 2); try page.bind(accountEpoch, at: 3); try page.bind(nextToken, at: 4); try page.done()
        for record in records {
          let item = try statement("INSERT INTO sn_sync_inbox_records(scope_key,page_id,document_id,automerge,tombstone,server_fields,seed_source_hash,seed_heads,applied) VALUES(?,?,?,?,?,?,?,?,0)")
          try item.bind(scope.key, at: 1); try item.bind(pageID, at: 2); try item.bind(record.documentID, at: 3); try item.bind(record.automergeBytes, at: 4); try item.bind(record.isTombstone ? Int64(1) : 0, at: 5); try item.bind(record.serverSystemFields, at: 6); try item.bind(record.seedSourceHash, at: 7); try item.bind(record.seedHeads, at: 8); try item.done()
        }
        for record in quarantinedRecords {
          let item = try statement("INSERT INTO sn_sync_quarantine(scope_key,page_id,document_id,reason,wire_bytes) VALUES(?,?,?,?,?)")
          try item.bind(scope.key, at: 1); try item.bind(pageID, at: 2); try item.bind(record.documentID, at: 3); try item.bind(record.reason, at: 4); try item.bind(record.wireBytes, at: 5); try item.done()
        }
        let update = try statement("INSERT INTO sn_sync_zone_state(scope_key,account_epoch,zone_token) VALUES(?,?,?) ON CONFLICT(scope_key) DO UPDATE SET zone_token=excluded.zone_token")
        try update.bind(scope.key, at: 1); try update.bind(accountEpoch, at: 2); try update.bind(nextToken, at: 3); try update.done()
      }
    }
  }

  public func quarantineItems(scope: ShuffleNoteSyncScope, documentID: String? = nil) throws -> [ShuffleNoteSyncQuarantineItem] {
    try locked {
      let s = try statement("SELECT document_id,reason,wire_bytes FROM sn_sync_quarantine WHERE scope_key=? AND (? IS NULL OR document_id=?) ORDER BY page_id,document_id")
      try s.bind(scope.key, at: 1); try s.bind(documentID, at: 2); try s.bind(documentID, at: 3)
      var rows: [ShuffleNoteSyncQuarantineItem] = []
      while try s.stepRow() { rows.append(.init(documentID: s.string(at: 0)!, reason: s.string(at: 1)!, wireBytes: s.data(at: 2)!)) }
      return rows
    }
  }

  /// Replays each record independently and atomically with its applied marker.
  public func applyPendingInbox(scope: ShuffleNoteSyncScope, context: String) throws {
    let actor = try stableActorID(context: context)
    let items: [(String, String, Data?, Bool, Data?, String?, Data?, Int64)] = try locked {
      let s = try statement("SELECT r.page_id,r.document_id,r.automerge,r.tombstone,r.server_fields,r.seed_source_hash,r.seed_heads,p.account_epoch FROM sn_sync_inbox_records r JOIN sn_sync_inbox_pages p USING(scope_key,page_id) WHERE r.scope_key=? AND r.applied=0 ORDER BY r.page_id,r.document_id")
      try s.bind(scope.key, at: 1)
      var rows: [(String, String, Data?, Bool, Data?, String?, Data?, Int64)] = []
      while try s.stepRow() { rows.append((s.string(at: 0)!, s.string(at: 1)!, s.data(at: 2), s.int64(at: 3) != 0, s.data(at: 4), s.string(at: 5), s.data(at: 6), s.int64(at: 7))) }
      return rows
    }
    for item in items {
      try locked {
        try transaction {
          let state = try zoneState(scope: scope)
          guard state.accountEpoch == item.7 else { throw ShuffleNoteSyncRepositoryError.staleAccountEpoch }
          if let current = try fetchDocument(scope: scope, id: item.1) {
            if item.3 {
              if !current.isTombstone {
              if current.localGeneration > current.sentGeneration {
                try insertRecovery(scope: scope, id: item.1, generation: current.localGeneration, reason: "remote-tombstone-unsent", bytes: current.automergeBytes, text: current.text)
              }
              try acknowledgeAll(scope: scope, id: item.1)
                let generation = current.localGeneration + 1
                try updateDocument(scope: scope, id: item.1, bytes: current.automergeBytes, text: current.text, generation: generation, sentGeneration: generation, tombstone: true, serverFields: item.4, seedSourceHash: current.seedSourceHash ?? item.5, seedHeads: current.seedHeads ?? item.6)
                try updateProjection(scope: scope, id: item.1, text: current.text, tombstone: true)
                try insertEditJournal(scope: scope, id: item.1, generation: generation, operation: .remoteApply, bytes: current.automergeBytes, text: current.text, tombstone: true, seedSourceHash: current.seedSourceHash ?? item.5, seedHeads: current.seedHeads ?? item.6)
              }
            } else if !current.isTombstone, let bytes = item.2 {
              var merged = try decodedDocument(actor: actor, bytes: current.automergeBytes, id: item.1)
              let remote = try decodedDocument(actor: actor, bytes: bytes, id: item.1)
              try merged.merge(remote)
              let mergedBytes = merged.save()
              let mergedText = try merged.text
              if mergedBytes != current.automergeBytes {
                let generation = current.localGeneration + 1
                try updateDocument(scope: scope, id: item.1, bytes: mergedBytes, text: mergedText, generation: generation, sentGeneration: current.sentGeneration, tombstone: false, serverFields: item.4, seedSourceHash: current.seedSourceHash ?? item.5, seedHeads: current.seedHeads ?? item.6)
                try updateProjection(scope: scope, id: item.1, text: mergedText, tombstone: false)
                try insertOutbox(scope: scope, id: item.1, generation: generation, bytes: mergedBytes, text: mergedText, tombstone: false, fields: item.4, seedSourceHash: current.seedSourceHash ?? item.5, seedHeads: current.seedHeads ?? item.6)
                try insertEditJournal(scope: scope, id: item.1, generation: generation, operation: .remoteApply, bytes: mergedBytes, text: mergedText, tombstone: false, seedSourceHash: current.seedSourceHash ?? item.5, seedHeads: current.seedHeads ?? item.6)
              } else {
                let remoteIsExact = item.2 == current.automergeBytes
                let sentGeneration = remoteIsExact ? max(current.sentGeneration, current.localGeneration) : current.sentGeneration
                try updateDocument(scope: scope, id: item.1, bytes: current.automergeBytes, text: current.text, generation: current.localGeneration, sentGeneration: sentGeneration, tombstone: false, serverFields: item.4 ?? current.serverSystemFields, seedSourceHash: current.seedSourceHash ?? item.5, seedHeads: current.seedHeads ?? item.6)
                if remoteIsExact {
                  try acknowledgeOutboxThrough(scope: scope, id: item.1, generation: current.localGeneration, fields: item.4)
                }
              }
            }
          } else {
            if item.3 {
              let seed = try ShuffleNoteSyncDocument(actor: actor, text: "")
              let bytes = seed.save()
              try updateDocument(scope: scope, id: item.1, bytes: bytes, text: "", generation: 1, sentGeneration: 1, tombstone: true, serverFields: item.4, seedSourceHash: item.5, seedHeads: item.6, insertIfMissing: true)
              try updateProjection(scope: scope, id: item.1, text: "", tombstone: true)
              try insertEditJournal(scope: scope, id: item.1, generation: 1, operation: .remoteApply, bytes: bytes, text: "", tombstone: true, seedSourceHash: item.5, seedHeads: item.6)
            } else if let bytes = item.2 {
              let remote = try decodedDocument(actor: actor, bytes: bytes, id: item.1)
              let text = try remote.text
              try updateDocument(scope: scope, id: item.1, bytes: bytes, text: text, generation: 1, sentGeneration: 1, tombstone: false, serverFields: item.4, seedSourceHash: item.5, seedHeads: item.6, insertIfMissing: true)
              try updateProjection(scope: scope, id: item.1, text: text, tombstone: false)
              try insertEditJournal(scope: scope, id: item.1, generation: 1, operation: .remoteApply, bytes: bytes, text: text, tombstone: false, seedSourceHash: item.5, seedHeads: item.6)
            }
          }
          let marker = try statement("UPDATE sn_sync_inbox_records SET applied=1 WHERE scope_key=? AND page_id=? AND document_id=?")
          try marker.bind(scope.key, at: 1); try marker.bind(item.0, at: 2); try marker.bind(item.1, at: 3); try marker.done()
        }
      }
    }
  }

  public func recoveryCount(scope: ShuffleNoteSyncScope, documentID: String) throws -> Int {
    try locked {
      let s = try statement("SELECT COUNT(*) FROM sn_sync_recovery WHERE scope_key=? AND document_id=?")
      try s.bind(scope.key, at: 1); try s.bind(documentID, at: 2); _ = try s.stepRow(); return Int(s.int64(at: 0))
    }
  }

  public func recoveryItems(scope: ShuffleNoteSyncScope, documentID: String) throws -> [ShuffleNoteSyncRecoveryItem] {
    try locked {
      let s = try statement("SELECT generation,reason,automerge,projection FROM sn_sync_recovery WHERE scope_key=? AND document_id=? ORDER BY recovery_id")
      try s.bind(scope.key, at: 1); try s.bind(documentID, at: 2)
      var rows: [ShuffleNoteSyncRecoveryItem] = []
      while try s.stepRow() {
        rows.append(.init(documentID: documentID, generation: s.int64(at: 0), reason: s.string(at: 1)!, automergeBytes: s.data(at: 2)!, text: s.string(at: 3)!))
      }
      return rows
    }
  }

  public func seedPendingItems(scope: ShuffleNoteSyncScope, documentID: String? = nil) throws -> [ShuffleNoteSyncSeedPendingItem] {
    try locked {
      let s = try statement("SELECT document_id,source_payload_hash,seed_heads,state,tombstone,projection FROM sn_sync_seed_pending WHERE scope_key=? AND (? IS NULL OR document_id=?) ORDER BY document_id,source_payload_hash")
      try s.bind(scope.key, at: 1); try s.bind(documentID, at: 2); try s.bind(documentID, at: 3)
      var rows: [ShuffleNoteSyncSeedPendingItem] = []
      while try s.stepRow() {
        guard let state = ShuffleNoteSyncSeedPendingState(rawValue: s.string(at: 3)!) else {
          throw ShuffleNoteSyncRepositoryError.sqlite("unknown seed pending state")
        }
        rows.append(.init(documentID: s.string(at: 0)!, sourcePayloadHash: s.string(at: 1)!, seedHeads: s.data(at: 2)!,
                          state: state, isTombstone: s.int64(at: 4) != 0, text: s.string(at: 5)!))
      }
      return rows
    }
  }

  public func localEditJournal(scope: ShuffleNoteSyncScope, documentID: String? = nil) throws -> [ShuffleNoteSyncEditJournalItem] {
    try locked {
      let s = try statement("SELECT sequence,document_id,generation,operation,automerge,projection,tombstone,seed_source_hash,seed_heads FROM sn_sync_edit_journal WHERE scope_key=? AND (? IS NULL OR document_id=?) ORDER BY sequence")
      try s.bind(scope.key, at: 1); try s.bind(documentID, at: 2); try s.bind(documentID, at: 3)
      var rows: [ShuffleNoteSyncEditJournalItem] = []
      while try s.stepRow() {
        guard let op = ShuffleNoteSyncEditJournalOperation(rawValue: s.string(at: 3)!) else {
          throw ShuffleNoteSyncRepositoryError.sqlite("unknown edit journal operation")
        }
        rows.append(.init(sequence: s.int64(at: 0), documentID: s.string(at: 1)!, generation: s.int64(at: 2),
                          operation: op, automergeBytes: s.data(at: 4)!, text: s.string(at: 5)!,
                          isTombstone: s.int64(at: 6) != 0, seedSourceHash: s.string(at: 7), seedHeads: s.data(at: 8)))
      }
      return rows
    }
  }

  @discardableResult
  public func replayLocalEditJournal(scope: ShuffleNoteSyncScope, documentID: String) throws -> ShuffleNoteSyncStoredDocument {
    try locked {
      try transaction {
        let rows = try localEditJournal(scope: scope, documentID: documentID)
        guard let latest = rows.max(by: { $0.generation < $1.generation }) else {
          throw ShuffleNoteSyncRepositoryError.missingDocument
        }
        let current = try fetchDocument(scope: scope, id: documentID)
        // The journal is a recovery source for missing/older durable snapshots.
        // Never roll back a document that has since advanced through remote apply.
        if let current, current.localGeneration >= latest.generation {
          return current
        }
        try updateDocument(scope: scope, id: documentID, bytes: latest.automergeBytes, text: latest.text,
                           generation: latest.generation, sentGeneration: current?.sentGeneration ?? 0,
                           tombstone: latest.isTombstone, serverFields: current?.serverSystemFields,
                           seedSourceHash: latest.seedSourceHash, seedHeads: latest.seedHeads, insertIfMissing: true)
        try updateProjection(scope: scope, id: documentID, text: latest.text, tombstone: latest.isTombstone)
        if !scope.isLocalOnly {
          try insertOutbox(scope: scope, id: documentID, generation: latest.generation, bytes: latest.automergeBytes,
                           text: latest.text, tombstone: latest.isTombstone, fields: current?.serverSystemFields,
                           seedSourceHash: latest.seedSourceHash, seedHeads: latest.seedHeads)
        }
        return try fetchDocument(scope: scope, id: documentID)!
      }
    }
  }

  private func writeLocal(scope: ShuffleNoteSyncScope, id: String, document: ShuffleNoteSyncDocument, text: String, allowCreate: Bool) throws -> ShuffleNoteSyncStoredDocument {
    try locked {
      try transaction {
        try writeLocalInTransaction(scope: scope, id: id, document: document, text: text, allowCreate: allowCreate)
      }
    }
  }

  private func writeLocalInTransaction(scope: ShuffleNoteSyncScope, id: String, document: ShuffleNoteSyncDocument, text: String, allowCreate: Bool) throws -> ShuffleNoteSyncStoredDocument {
    let old = try fetchDocument(scope: scope, id: id)
    if allowCreate, old != nil { throw ShuffleNoteSyncRepositoryError.documentAlreadyExists }
    if old == nil && !allowCreate { throw ShuffleNoteSyncRepositoryError.missingDocument }
    if old?.isTombstone == true { throw ShuffleNoteSyncRepositoryError.tombstoneIsPermanent }
    let generation = (old?.localGeneration ?? 0) + 1
    let bytes = document.save()
    try updateDocument(scope: scope, id: id, bytes: bytes, text: text, generation: generation, sentGeneration: old?.sentGeneration ?? 0, tombstone: false, serverFields: old?.serverSystemFields, seedSourceHash: old?.seedSourceHash, seedHeads: old?.seedHeads, insertIfMissing: true)
    try updateProjection(scope: scope, id: id, text: text, tombstone: false)
    try insertOutbox(scope: scope, id: id, generation: generation, bytes: bytes, text: text, tombstone: false, fields: old?.serverSystemFields, seedSourceHash: old?.seedSourceHash, seedHeads: old?.seedHeads)
    try insertEditJournal(scope: scope, id: id, generation: generation, operation: .localWrite, bytes: bytes, text: text, tombstone: false, seedSourceHash: old?.seedSourceHash, seedHeads: old?.seedHeads)
    return try fetchDocument(scope: scope, id: id)!
  }

  private func decodedDocument(actor: ShuffleNoteSyncActor, bytes: Data, id: String) throws -> ShuffleNoteSyncDocument {
    do { return try ShuffleNoteSyncDocument(actor: actor, savedBytes: bytes) }
    catch { throw ShuffleNoteSyncRepositoryError.malformedRemoteDocument(id) }
  }

  private func fetchDocument(scope: ShuffleNoteSyncScope, id: String) throws -> ShuffleNoteSyncStoredDocument? {
    let s = try statement("SELECT automerge,projection,local_generation,sent_generation,tombstone,server_fields,seed_source_hash,seed_heads FROM sn_sync_documents WHERE scope_key=? AND document_id=?")
    try s.bind(scope.key, at: 1); try s.bind(id, at: 2)
    guard try s.stepRow() else { return nil }
    return .init(scope: scope, id: id, automergeBytes: s.data(at: 0)!, text: s.string(at: 1)!, localGeneration: s.int64(at: 2), sentGeneration: s.int64(at: 3), isTombstone: s.int64(at: 4) != 0, serverSystemFields: s.data(at: 5), seedSourceHash: s.string(at: 6), seedHeads: s.data(at: 7))
  }

  private func migrationLedgerInTransaction(scope: ShuffleNoteSyncScope, migrationID: String) throws -> ShuffleNoteSyncMigrationLedger {
    guard let run = try fetchMigrationRun(scope: scope, migrationID: migrationID) else {
      throw ShuffleNoteSyncRepositoryError.missingDocument
    }
    let query = try statement("""
      SELECT document_id,source_payload_hash,source_inventory_fingerprint,tombstone,state,attempt_count,
             failure_message,created_at,updated_at,last_transition_at,retry_after_at
      FROM sn_sync_migration_items
      WHERE scope_key=? AND migration_id=?
      ORDER BY document_id,source_payload_hash
      """)
    try query.bind(scope.key, at: 1); try query.bind(migrationID, at: 2)
    var items: [ShuffleNoteSyncMigrationItem] = []
    while try query.stepRow() {
      guard let state = ShuffleNoteSyncMigrationItemState(rawValue: query.string(at: 4)!) else {
        throw ShuffleNoteSyncRepositoryError.sqlite("unknown migration item state")
      }
      items.append(.init(
        migrationID: migrationID,
        documentID: query.string(at: 0)!,
        sourcePayloadHash: query.string(at: 1)!,
        sourceInventoryFingerprint: query.string(at: 2)!,
        isTombstone: query.int64(at: 3) != 0,
        state: state,
        attemptCount: query.int64(at: 5),
        failureMessage: query.string(at: 6),
        createdAt: Date(timeIntervalSince1970: query.double(at: 7)),
        updatedAt: Date(timeIntervalSince1970: query.double(at: 8)),
        lastTransitionAt: Date(timeIntervalSince1970: query.double(at: 9)),
        retryAfter: query.optionalDouble(at: 10).map { Date(timeIntervalSince1970: $0) }
      ))
    }
    return .init(run: run, items: items)
  }

  private func fetchMigrationRun(scope: ShuffleNoteSyncScope, migrationID: String) throws -> ShuffleNoteSyncMigrationRun? {
    let query = try statement("""
      SELECT source_kind,source_inventory_fingerprint,state,attempt_count,failure_message,
             approval_marker,created_at,updated_at,last_transition_at,retry_after_at
      FROM sn_sync_migration_runs
      WHERE scope_key=? AND migration_id=?
      """)
    try query.bind(scope.key, at: 1); try query.bind(migrationID, at: 2)
    guard try query.stepRow() else { return nil }
    guard let state = ShuffleNoteSyncMigrationRunState(rawValue: query.string(at: 2)!) else {
      throw ShuffleNoteSyncRepositoryError.sqlite("unknown migration run state")
    }
    return .init(
      scope: scope,
      migrationID: migrationID,
      sourceKind: query.string(at: 0)!,
      sourceInventoryFingerprint: query.string(at: 1)!,
      state: state,
      attemptCount: query.int64(at: 3),
      failureMessage: query.string(at: 4),
      createdAt: Date(timeIntervalSince1970: query.double(at: 6)),
      updatedAt: Date(timeIntervalSince1970: query.double(at: 7)),
      lastTransitionAt: Date(timeIntervalSince1970: query.double(at: 8)),
      retryAfter: query.optionalDouble(at: 9).map { Date(timeIntervalSince1970: $0) },
      approvalMarker: query.string(at: 5)
    )
  }

  private func fetchMigrationItem(scope: ShuffleNoteSyncScope, migrationID: String, documentID: String, sourcePayloadHash: String) throws -> ShuffleNoteSyncMigrationItem? {
    let query = try statement("""
      SELECT source_inventory_fingerprint,tombstone,state,attempt_count,failure_message,
             created_at,updated_at,last_transition_at,retry_after_at
      FROM sn_sync_migration_items
      WHERE scope_key=? AND migration_id=? AND document_id=? AND source_payload_hash=?
      """)
    try query.bind(scope.key, at: 1); try query.bind(migrationID, at: 2)
    try query.bind(documentID, at: 3); try query.bind(sourcePayloadHash, at: 4)
    guard try query.stepRow() else { return nil }
    guard let state = ShuffleNoteSyncMigrationItemState(rawValue: query.string(at: 2)!) else {
      throw ShuffleNoteSyncRepositoryError.sqlite("unknown migration item state")
    }
    return .init(
      migrationID: migrationID,
      documentID: documentID,
      sourcePayloadHash: sourcePayloadHash,
      sourceInventoryFingerprint: query.string(at: 0)!,
      isTombstone: query.int64(at: 1) != 0,
      state: state,
      attemptCount: query.int64(at: 3),
      failureMessage: query.string(at: 4),
      createdAt: Date(timeIntervalSince1970: query.double(at: 5)),
      updatedAt: Date(timeIntervalSince1970: query.double(at: 6)),
      lastTransitionAt: Date(timeIntervalSince1970: query.double(at: 7)),
      retryAfter: query.optionalDouble(at: 8).map { Date(timeIntervalSince1970: $0) }
    )
  }

  private func migrationRunCanTransition(from current: ShuffleNoteSyncMigrationRunState, to next: ShuffleNoteSyncMigrationRunState) -> Bool {
    if current == next { return true }
    switch (current, next) {
    case (.inventoryRecorded, .awaitingApproval),
         (.awaitingApproval, .importing),
         (.importing, .completed),
         (.inventoryRecorded, .failed),
         (.awaitingApproval, .failed),
         (.importing, .failed),
         (.failed, .awaitingApproval):
      return true
    default:
      return false
    }
  }

  private func migrationItemCanTransition(from current: ShuffleNoteSyncMigrationItemState, to next: ShuffleNoteSyncMigrationItemState) -> Bool {
    if current == next { return true }
    switch (current, next) {
    case (.inventoried, .ready),
         (.ready, .importing),
         (.importing, .completed),
         (.inventoried, .skipped),
         (.ready, .skipped),
         (.inventoried, .failed),
         (.ready, .failed),
         (.importing, .failed),
         (.failed, .ready):
      return true
    default:
      return false
    }
  }

  private func updateDocument(scope: ShuffleNoteSyncScope, id: String, bytes: Data, text: String, generation: Int64, sentGeneration: Int64, tombstone: Bool, serverFields: Data?, seedSourceHash: String?, seedHeads: Data?, insertIfMissing: Bool = false) throws {
    let sql = insertIfMissing
      ? "INSERT INTO sn_sync_documents(scope_key,document_id,automerge,projection,local_generation,sent_generation,tombstone,server_fields,seed_source_hash,seed_heads) VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(scope_key,document_id) DO UPDATE SET automerge=excluded.automerge,projection=excluded.projection,local_generation=excluded.local_generation,sent_generation=excluded.sent_generation,tombstone=excluded.tombstone,server_fields=excluded.server_fields,seed_source_hash=excluded.seed_source_hash,seed_heads=excluded.seed_heads"
      : "UPDATE sn_sync_documents SET automerge=?,projection=?,local_generation=?,sent_generation=?,tombstone=?,server_fields=?,seed_source_hash=?,seed_heads=? WHERE scope_key=? AND document_id=?"
    let s = try statement(sql)
    if insertIfMissing {
      try s.bind(scope.key, at: 1); try s.bind(id, at: 2); try s.bind(bytes, at: 3); try s.bind(text, at: 4); try s.bind(generation, at: 5); try s.bind(sentGeneration, at: 6); try s.bind(tombstone ? Int64(1) : 0, at: 7); try s.bind(serverFields, at: 8); try s.bind(seedSourceHash, at: 9); try s.bind(seedHeads, at: 10)
    } else {
      try s.bind(bytes, at: 1); try s.bind(text, at: 2); try s.bind(generation, at: 3); try s.bind(sentGeneration, at: 4); try s.bind(tombstone ? Int64(1) : 0, at: 5); try s.bind(serverFields, at: 6); try s.bind(seedSourceHash, at: 7); try s.bind(seedHeads, at: 8); try s.bind(scope.key, at: 9); try s.bind(id, at: 10)
    }
    try s.done()
  }

  private func updateProjection(scope: ShuffleNoteSyncScope, id: String, text: String, tombstone: Bool) throws {
    let s = try statement("INSERT INTO sn_sync_projection(scope_key,document_id,text,tombstone) VALUES(?,?,?,?) ON CONFLICT(scope_key,document_id) DO UPDATE SET text=excluded.text,tombstone=excluded.tombstone")
    try s.bind(scope.key, at: 1); try s.bind(id, at: 2); try s.bind(text, at: 3); try s.bind(tombstone ? Int64(1) : 0, at: 4); try s.done()
  }

  private func insertOutbox(scope: ShuffleNoteSyncScope, id: String, generation: Int64, bytes: Data, text: String, tombstone: Bool, fields: Data?, seedSourceHash: String?, seedHeads: Data?) throws {
    let s = try statement("INSERT OR REPLACE INTO sn_sync_outbox(scope_key,document_id,generation,automerge,projection,tombstone,server_fields,acked,seed_source_hash,seed_heads) VALUES(?,?,?,?,?,?,?,0,?,?)")
    try s.bind(scope.key, at: 1); try s.bind(id, at: 2); try s.bind(generation, at: 3); try s.bind(bytes, at: 4); try s.bind(text, at: 5); try s.bind(tombstone ? Int64(1) : 0, at: 6); try s.bind(fields, at: 7); try s.bind(seedSourceHash, at: 8); try s.bind(seedHeads, at: 9); try s.done()
  }

  private func insertRecovery(scope: ShuffleNoteSyncScope, id: String, generation: Int64, reason: String, bytes: Data, text: String) throws {
    let s = try statement("INSERT INTO sn_sync_recovery(scope_key,document_id,generation,reason,automerge,projection,created_at) VALUES(?,?,?,?,?,?,?)")
    try s.bind(scope.key, at: 1); try s.bind(id, at: 2); try s.bind(generation, at: 3); try s.bind(reason, at: 4); try s.bind(bytes, at: 5); try s.bind(text, at: 6); try s.bind(Date().timeIntervalSince1970, at: 7); try s.done()
  }

  private func insertRecoveryOnce(scope: ShuffleNoteSyncScope, id: String, generation: Int64, reason: String, bytes: Data, text: String) throws {
    let existing = try statement("SELECT 1 FROM sn_sync_recovery WHERE scope_key=? AND document_id=? AND reason=? AND automerge=? LIMIT 1")
    try existing.bind(scope.key, at: 1); try existing.bind(id, at: 2); try existing.bind(reason, at: 3); try existing.bind(bytes, at: 4)
    guard try !existing.stepRow() else { return }
    try insertRecovery(scope: scope, id: id, generation: generation, reason: reason, bytes: bytes, text: text)
  }

  private func recordSeedAdmission(scope: ShuffleNoteSyncScope, id: String, sourcePayloadHash: String, seedHeads: Data) throws {
    let s = try statement("INSERT OR IGNORE INTO sn_sync_seed_admissions(scope_key,document_id,source_payload_hash,seed_heads,admitted_at) VALUES(?,?,?,?,?)")
    try s.bind(scope.key, at: 1); try s.bind(id, at: 2); try s.bind(sourcePayloadHash, at: 3); try s.bind(seedHeads, at: 4); try s.bind(Date().timeIntervalSince1970, at: 5); try s.done()
  }

  private func recordSeedPending(scope: ShuffleNoteSyncScope, id: String, sourcePayloadHash: String, seedHeads: Data, bytes: Data, text: String, tombstone: Bool, state: ShuffleNoteSyncSeedPendingState) throws {
    let now = Date().timeIntervalSince1970
    let s = try statement("""
      INSERT INTO sn_sync_seed_pending(scope_key,document_id,source_payload_hash,seed_heads,automerge,projection,tombstone,state,created_at,updated_at)
      VALUES(?,?,?,?,?,?,?,?,?,?)
      ON CONFLICT(scope_key,document_id,source_payload_hash) DO UPDATE SET
        seed_heads=excluded.seed_heads,automerge=excluded.automerge,projection=excluded.projection,
        tombstone=excluded.tombstone,
        state=CASE
          WHEN excluded.state='pending' AND sn_sync_seed_pending.state IN ('admitted','conflict','tombstone','resolved') THEN sn_sync_seed_pending.state
          ELSE excluded.state
        END,
        updated_at=excluded.updated_at
      """)
    try s.bind(scope.key, at: 1); try s.bind(id, at: 2); try s.bind(sourcePayloadHash, at: 3); try s.bind(seedHeads, at: 4)
    try s.bind(bytes, at: 5); try s.bind(text, at: 6); try s.bind(tombstone ? Int64(1) : 0, at: 7); try s.bind(state.rawValue, at: 8)
    try s.bind(now, at: 9); try s.bind(now, at: 10); try s.done()
  }

  private func insertEditJournal(scope: ShuffleNoteSyncScope, id: String, generation: Int64, operation: ShuffleNoteSyncEditJournalOperation, bytes: Data, text: String, tombstone: Bool, seedSourceHash: String?, seedHeads: Data?) throws {
    let s = try statement("""
      INSERT OR IGNORE INTO sn_sync_edit_journal(scope_key,document_id,generation,operation,automerge,projection,tombstone,seed_source_hash,seed_heads,created_at)
      VALUES(?,?,?,?,?,?,?,?,?,?)
      """)
    try s.bind(scope.key, at: 1); try s.bind(id, at: 2); try s.bind(generation, at: 3); try s.bind(operation.rawValue, at: 4)
    try s.bind(bytes, at: 5); try s.bind(text, at: 6); try s.bind(tombstone ? Int64(1) : 0, at: 7)
    try s.bind(seedSourceHash, at: 8); try s.bind(seedHeads, at: 9); try s.bind(Date().timeIntervalSince1970, at: 10); try s.done()
  }

  private func acknowledgeAll(scope: ShuffleNoteSyncScope, id: String) throws {
    let s = try statement("UPDATE sn_sync_outbox SET acked=1 WHERE scope_key=? AND document_id=?")
    try s.bind(scope.key, at: 1); try s.bind(id, at: 2); try s.done()
  }

  private func acknowledgeOutboxThrough(scope: ShuffleNoteSyncScope, id: String, generation: Int64, fields: Data?) throws {
    let s = try statement("UPDATE sn_sync_outbox SET acked=1,server_fields=COALESCE(?,server_fields) WHERE scope_key=? AND document_id=? AND generation<=?")
    try s.bind(fields, at: 1); try s.bind(scope.key, at: 2); try s.bind(id, at: 3); try s.bind(generation, at: 4); try s.done()
  }

  private func transaction<T>(_ body: () throws -> T) throws -> T {
    try execute("BEGIN IMMEDIATE")
    do {
      let result = try body()
      if failNextCommit { failNextCommit = false; throw ShuffleNoteSyncRepositoryError.sqlite("injected pre-commit failure") }
      try execute("COMMIT")
      return result
    } catch {
      try? execute("ROLLBACK")
      throw error
    }
  }

  private func locked<T>(_ body: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try body() }

  private func execute(_ sql: String) throws {
    var message: UnsafeMutablePointer<CChar>?
    let result = sqlite3_exec(db, sql, nil, nil, &message)
    guard result == SQLITE_OK else {
      let text = message.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
      sqlite3_free(message)
      throw ShuffleNoteSyncRepositoryError.sqlite(text)
    }
  }

  private func addColumnIfMissing(table: String, name: String, definition: String) throws {
    let query = try statement("PRAGMA table_info(\(table))")
    while try query.stepRow() {
      if query.string(at: 1) == name { return }
    }
    try execute("ALTER TABLE \(table) ADD COLUMN \(name) \(definition)")
  }

  private func statement(_ sql: String) throws -> SQLiteStatement {
    var stmt: OpaquePointer?
    let result = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
    guard result == SQLITE_OK, let stmt else { throw ShuffleNoteSyncRepositoryError.sqlite(String(cString: sqlite3_errmsg(db))) }
    return SQLiteStatement(db: db, handle: stmt)
  }
}

private final class SQLiteStatement {
  private let db: OpaquePointer
  private let handle: OpaquePointer
  init(db: OpaquePointer, handle: OpaquePointer) { self.db = db; self.handle = handle }
  deinit { sqlite3_finalize(handle) }
  func bind(_ value: String, at index: Int32) throws { try check(sqlite3_bind_text(handle, index, value, -1, sqliteTransient)) }
  func bind(_ value: String?, at index: Int32) throws {
    guard let value else { try check(sqlite3_bind_null(handle, index)); return }
    try bind(value, at: index)
  }
  func bind(_ value: Int64, at index: Int32) throws { try check(sqlite3_bind_int64(handle, index, value)) }
  func bind(_ value: Double, at index: Int32) throws { try check(sqlite3_bind_double(handle, index, value)) }
  func bind(_ value: Double?, at index: Int32) throws {
    guard let value else { try check(sqlite3_bind_null(handle, index)); return }
    try bind(value, at: index)
  }
  func bind(_ value: Data?, at index: Int32) throws {
    guard let value else { try check(sqlite3_bind_null(handle, index)); return }
    if value.isEmpty { try check(sqlite3_bind_zeroblob(handle, index, 0)); return }
    try value.withUnsafeBytes { raw in
      try check(sqlite3_bind_blob(handle, index, raw.baseAddress, Int32(value.count), sqliteTransient))
    }
  }
  func stepRow() throws -> Bool {
    let result = sqlite3_step(handle)
    if result == SQLITE_ROW { return true }
    if result == SQLITE_DONE { return false }
    throw ShuffleNoteSyncRepositoryError.sqlite(String(cString: sqlite3_errmsg(db)))
  }
  func done() throws { guard try !stepRow() else { throw ShuffleNoteSyncRepositoryError.sqlite("unexpected row") } }
  func string(at index: Int32) -> String? { guard let value = sqlite3_column_text(handle,index) else { return nil }; return String(cString:value) }
  func int64(at index: Int32) -> Int64 { sqlite3_column_int64(handle,index) }
  func double(at index: Int32) -> Double { sqlite3_column_double(handle,index) }
  func optionalDouble(at index: Int32) -> Double? {
    guard sqlite3_column_type(handle,index) != SQLITE_NULL else { return nil }
    return sqlite3_column_double(handle,index)
  }
  func data(at index: Int32) -> Data? {
    guard sqlite3_column_type(handle,index) != SQLITE_NULL else { return nil }
    let count = Int(sqlite3_column_bytes(handle,index))
    guard let bytes = sqlite3_column_blob(handle,index) else { return Data() }
    return Data(bytes: bytes, count: count)
  }
  private func check(_ result: Int32) throws {
    guard result == SQLITE_OK else { throw ShuffleNoteSyncRepositoryError.sqlite(String(cString: sqlite3_errmsg(db))) }
  }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
