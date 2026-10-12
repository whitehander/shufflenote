import Foundation
import ShuffleNoteSyncCore
@testable import ShuffleNoteMac

@MainActor
final class SyncRepositoryTestProxy {
  private weak var store: NoteStore?

  init(store: NoteStore) { self.store = store }
  func attach(to store: NoteStore) { self.store = store }

  func storedDocument(scope: ShuffleNoteSyncScope, id: String) async throws -> ShuffleNoteSyncStoredDocument {
    try await run { try $0.storedDocument(scope: scope, id: id) }
  }

  func createDocument(scope: ShuffleNoteSyncScope, id: String, text: String, context: String) async throws -> ShuffleNoteSyncStoredDocument {
    try await run { try $0.createDocument(scope: scope, id: id, text: text, context: context) }
  }

  func editDocument(scope: ShuffleNoteSyncScope, id: String, text: String, context: String) async throws -> ShuffleNoteSyncStoredDocument {
    try await run { try $0.editDocument(scope: scope, id: id, text: text, context: context) }
  }

  func deleteDocument(scope: ShuffleNoteSyncScope, id: String) async throws -> ShuffleNoteSyncStoredDocument {
    try await run { try $0.deleteDocument(scope: scope, id: id) }
  }

  func mergeDocument(scope: ShuffleNoteSyncScope, id: String, automergeBytes: Data, isTombstone: Bool, context: String) async throws -> ShuffleNoteSyncStoredDocument {
    try await run { try $0.mergeDocument(scope: scope, id: id, automergeBytes: automergeBytes, isTombstone: isTombstone, context: context) }
  }

  func admitSeed(scope: ShuffleNoteSyncScope, id: String, automergeBytes: Data, isTombstone: Bool, sourcePayloadHash: String, context: String) async throws -> ShuffleNoteSyncSeedAdmission {
    try await run { try $0.admitSeed(scope: scope, id: id, automergeBytes: automergeBytes, isTombstone: isTombstone, sourcePayloadHash: sourcePayloadHash, context: context) }
  }

  func recordSyncedBaseline(scope: ShuffleNoteSyncScope, id: String, sourcePayloadHash: String) async throws {
    try await run { try $0.recordSyncedBaseline(scope: scope, id: id, sourcePayloadHash: sourcePayloadHash) }
  }

  func seedPendingItems(scope: ShuffleNoteSyncScope, documentID: String? = nil) async throws -> [ShuffleNoteSyncSeedPendingItem] {
    try await run { try $0.seedPendingItems(scope: scope, documentID: documentID) }
  }

  func recoveryItems(scope: ShuffleNoteSyncScope, documentID: String) async throws -> [ShuffleNoteSyncRecoveryItem] {
    try await run { try $0.recoveryItems(scope: scope, documentID: documentID) }
  }

  func localEditJournal(scope: ShuffleNoteSyncScope, documentID: String? = nil) async throws -> [ShuffleNoteSyncEditJournalItem] {
    try await run { try $0.localEditJournal(scope: scope, documentID: documentID) }
  }

  func pendingOutbox(scope: ShuffleNoteSyncScope) async throws -> [ShuffleNoteSyncOutboxAttempt] {
    try await run { try $0.pendingOutbox(scope: scope) }
  }

  private func run<Value: Sendable>(_ operation: @escaping @Sendable (ShuffleNoteSyncRepository) throws -> Value) async throws -> Value {
    guard let store else { throw NoteStoreSyncBridgeError.repositoryUnavailable("Test store was released") }
    return try await store.withSyncRepositoryForTesting(operation)
  }
}
