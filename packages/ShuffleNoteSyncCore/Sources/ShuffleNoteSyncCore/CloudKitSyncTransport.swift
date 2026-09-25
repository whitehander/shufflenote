import CryptoKit
import Foundation

public enum ShuffleNoteSyncCloudKitContract {
  public static let containerIdentifier = "iCloud.com.whitehander.shufflenote"
  public static let zoneName = "ShuffleNoteSyncV2"
  public static let recordType = "SyncNoteV2"
  public static let schemaVersion: Int64 = 1
  public static let payloadVersion: Int64 = 1

  /// URL-safe, reversible identity; no random CloudKit IDs are minted.
  public static func recordName(for documentID: String) -> String {
    "n-" + Data(documentID.utf8).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  public static func documentID(fromRecordName recordName: String) -> String? {
    guard recordName.hasPrefix("n-") else { return nil }
    let encoded = String(recordName.dropFirst(2))
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let padded = encoded + String(repeating: "=", count: (4 - encoded.count % 4) % 4)
    guard let bytes = Data(base64Encoded: padded), let value = String(data: bytes, encoding: .utf8),
          Self.recordName(for: value) == recordName else { return nil }
    return value
  }

  public static func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

public struct ShuffleNoteSyncCloudAccount: Sendable, Equatable {
  public let scope: ShuffleNoteSyncScope

  public init(scope: ShuffleNoteSyncScope) { self.scope = scope }
}

/// Portable record values used by both the CloudKit adapter and deterministic mocks.
public struct ShuffleNoteSyncCloudRecord: Sendable, Equatable {
  public let documentID: String
  public let recordName: String
  public let schemaVersion: Int64
  public let payloadVersion: Int64
  public let isTombstone: Bool
  public let payload: Data?
  public let payloadHash: String?
  public let systemFields: Data?
  public let seedSourceHash: String?
  public let seedHeads: Data?
  /// Encoded CloudKit fields and exact downloaded asset bytes, for quarantine.
  public let wireBytes: Data

  public init(documentID: String, recordName: String? = nil, schemaVersion: Int64 = ShuffleNoteSyncCloudKitContract.schemaVersion,
              payloadVersion: Int64 = ShuffleNoteSyncCloudKitContract.payloadVersion, isTombstone: Bool,
              payload: Data?, payloadHash: String?, systemFields: Data?, seedSourceHash: String? = nil,
              seedHeads: Data? = nil, wireBytes: Data? = nil) {
    self.documentID = documentID
    self.recordName = recordName ?? ShuffleNoteSyncCloudKitContract.recordName(for: documentID)
    self.schemaVersion = schemaVersion
    self.payloadVersion = payloadVersion
    self.isTombstone = isTombstone
    self.payload = payload
    self.payloadHash = payloadHash
    self.systemFields = systemFields
    self.seedSourceHash = seedSourceHash
    self.seedHeads = seedHeads
    self.wireBytes = wireBytes ?? payload ?? Data()
  }

  public func validated() throws -> Self {
    guard recordName == ShuffleNoteSyncCloudKitContract.recordName(for: documentID),
          documentID.isEmpty == false,
          schemaVersion == ShuffleNoteSyncCloudKitContract.schemaVersion,
          payloadVersion == ShuffleNoteSyncCloudKitContract.payloadVersion else {
      throw ShuffleNoteSyncTransportError.invalidRecord("identity or unsupported envelope version")
    }
    if isTombstone {
      guard payload == nil || payloadHash == Self.hash(of: payload!) else {
        throw ShuffleNoteSyncTransportError.invalidRecord("tombstone payload hash mismatch")
      }
    } else {
      guard let payload, let payloadHash, payloadHash == Self.hash(of: payload) else {
        throw ShuffleNoteSyncTransportError.invalidRecord("missing payload or hash mismatch")
      }
    }
    if seedSourceHash != nil || seedHeads != nil {
      guard let seedSourceHash, !seedSourceHash.isEmpty,
            let seedHeads, !seedHeads.isEmpty, seedHeads.count.isMultiple(of: 32) else {
        throw ShuffleNoteSyncTransportError.invalidRecord("incomplete or malformed seed metadata")
      }
    }
    return self
  }

  private static func hash(of payload: Data) -> String { ShuffleNoteSyncCloudKitContract.sha256(payload) }
}

public struct ShuffleNoteSyncCloudPage: Sendable {
  public let records: [ShuffleNoteSyncCloudRecord]
  public let nextToken: Data?
  public let moreComing: Bool

  public init(records: [ShuffleNoteSyncCloudRecord], nextToken: Data?, moreComing: Bool) {
    self.records = records
    self.nextToken = nextToken
    self.moreComing = moreComing
  }
}

public enum ShuffleNoteSyncSavePolicy: Sendable, Equatable {
  case ifServerRecordUnchanged
}

public enum ShuffleNoteSyncTransportError: Error, Sendable, Equatable {
  case serverRecordChanged(ShuffleNoteSyncCloudRecord)
  case retryable(retryAfter: TimeInterval?)
  case limitExceeded
  case unknownItem
  case zoneUnavailable
  case changeTokenExpired
  case permanent(String)
  case invalidRecord(String)
  case scopeMismatch
  case syncAlreadyRunning
}

extension ShuffleNoteSyncTransportError: LocalizedError {
  public var errorDescription: String? {
    switch self {
    case .serverRecordChanged:
      return "CloudKit 문서가 다른 기기에서 변경되어 동기화 재시도가 필요합니다."
    case .retryable:
      return "CloudKit 연결이 일시적으로 불안정합니다. 잠시 뒤 다시 동기화합니다."
    case .limitExceeded:
      return "CloudKit 요청 한도를 넘었습니다. 잠시 뒤 다시 동기화합니다."
    case .unknownItem:
      return "CloudKit에서 동기화 문서를 찾을 수 없습니다."
    case .zoneUnavailable:
      return "CloudKit 동기화 영역에 접근할 수 없습니다."
    case .changeTokenExpired:
      return "CloudKit 변경 기록이 만료되어 전체 새로고침이 필요합니다."
    case let .permanent(message):
      return message
    case let .invalidRecord(message):
      return "CloudKit 문서 형식 오류: \(message)"
    case .scopeMismatch:
      return "CloudKit 계정 또는 동기화 환경이 일치하지 않습니다."
    case .syncAlreadyRunning:
      return "이 계정의 동기화가 이미 진행 중입니다."
    }
  }
}

public protocol ShuffleNoteSyncCloudClient: Sendable {
  func currentAccount() async throws -> ShuffleNoteSyncCloudAccount
  func ensureZone(scope: ShuffleNoteSyncScope, allowCreate: Bool) async throws
  func ensureSubscription(scope: ShuffleNoteSyncScope) async throws
  func fetchRecord(scope: ShuffleNoteSyncScope, documentID: String) async throws -> ShuffleNoteSyncCloudRecord?
  func fetchChanges(scope: ShuffleNoteSyncScope, after token: Data?) async throws -> ShuffleNoteSyncCloudPage
  func save(_ record: ShuffleNoteSyncCloudRecord, scope: ShuffleNoteSyncScope, policy: ShuffleNoteSyncSavePolicy) async throws -> ShuffleNoteSyncCloudRecord
}

public protocol ShuffleNoteSyncRetrySleeper: Sendable {
  func sleep(for delay: TimeInterval) async throws
}

public final class ShuffleNoteSyncStagedAsset: @unchecked Sendable {
  public let fileURL: URL
  private let cleanupLock = NSLock()
  private var cleaned = false

  public init(fileURL: URL) { self.fileURL = fileURL }

  public func cleanup() {
    cleanupLock.lock(); defer { cleanupLock.unlock() }
    guard !cleaned else { return }
    cleaned = true
    try? FileManager.default.removeItem(at: fileURL)
  }

  deinit { cleanup() }
}

public protocol ShuffleNoteSyncAssetStager: Sendable {
  func stage(_ bytes: Data) throws -> ShuffleNoteSyncStagedAsset
}

public struct ShuffleNoteSyncTemporaryAssetStager: ShuffleNoteSyncAssetStager {
  private let directory: URL
  public init(directory: URL = FileManager.default.temporaryDirectory) { self.directory = directory }
  public func stage(_ bytes: Data) throws -> ShuffleNoteSyncStagedAsset {
    let url = directory.appendingPathComponent("sn-sync-\(UUID().uuidString).asset")
    do { try bytes.write(to: url, options: .atomic); return .init(fileURL: url) }
    catch { try? FileManager.default.removeItem(at: url); throw error }
  }
}

public struct ShuffleNoteSyncSystemSleeper: ShuffleNoteSyncRetrySleeper {
  public init() {}
  public func sleep(for delay: TimeInterval) async throws {
    let bounded = delay.isFinite ? max(0, delay) : Double(UInt64.max) / 1_000_000_000
    try await Task.sleep(nanoseconds: UInt64(min(bounded * 1_000_000_000, Double(UInt64.max))))
  }
}

public struct ShuffleNoteSyncRunReport: Sendable {
  public let acknowledgedGenerations: [String: Int64]
  public let failedDocumentIDs: [String]
  public let quarantinedDocumentIDs: [String]
  public let pagesFetched: Int
  public let subscriptionReady: Bool

  public init(
    acknowledgedGenerations: [String: Int64],
    failedDocumentIDs: [String],
    quarantinedDocumentIDs: [String],
    pagesFetched: Int,
    subscriptionReady: Bool
  ) {
    self.acknowledgedGenerations = acknowledgedGenerations
    self.failedDocumentIDs = failedDocumentIDs
    self.quarantinedDocumentIDs = quarantinedDocumentIDs
    self.pagesFetched = pagesFetched
    self.subscriptionReady = subscriptionReady
  }
}

/// Serial coordinator. Every invocation fetches from the durable token, so a
/// push is only a hint and a foreground/periodic invocation reconciles omissions.
public actor ShuffleNoteSyncCoordinator {
  private let repository: ShuffleNoteSyncRepository
  private let client: any ShuffleNoteSyncCloudClient
  private let sleeper: any ShuffleNoteSyncRetrySleeper
  private let actorContext: String
  private let batchLimit: Int
  private let conflictLimit: Int
  private let transientLimit: Int
  private var inFlight: (scope: ShuffleNoteSyncScope, epoch: Int64, task: Task<ShuffleNoteSyncRunReport, Error>)?

  public init(repository: ShuffleNoteSyncRepository, client: any ShuffleNoteSyncCloudClient,
              actorContext: String, sleeper: any ShuffleNoteSyncRetrySleeper = ShuffleNoteSyncSystemSleeper(),
              batchLimit: Int = 50, conflictLimit: Int = 3, transientLimit: Int = 3) {
    self.repository = repository
    self.client = client
    self.actorContext = actorContext
    self.sleeper = sleeper
    self.batchLimit = max(1, batchLimit)
    self.conflictLimit = max(1, conflictLimit)
    self.transientLimit = max(0, transientLimit)
  }

  public func synchronize(expectedScope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
    if let inFlight {
      guard inFlight.scope == expectedScope, inFlight.epoch == accountEpoch else { throw ShuffleNoteSyncTransportError.syncAlreadyRunning }
      return try await inFlight.task.value
    }
    let task = Task { try await self.performSynchronization(expectedScope: expectedScope, accountEpoch: accountEpoch) }
    inFlight = (expectedScope, accountEpoch, task)
    do {
      let report = try await task.value
      inFlight = nil
      return report
    } catch {
      inFlight = nil
      throw error
    }
  }

  private func performSynchronization(expectedScope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
    guard !expectedScope.isLocalOnly,
          expectedScope.container == ShuffleNoteSyncCloudKitContract.containerIdentifier,
          expectedScope.zone == ShuffleNoteSyncCloudKitContract.zoneName else { throw ShuffleNoteSyncTransportError.scopeMismatch }
    let account = try await client.currentAccount()
    guard account.scope == expectedScope else { throw ShuffleNoteSyncTransportError.scopeMismatch }
    let previous = try repository.zoneState(scope: expectedScope)
    guard accountEpoch >= previous.accountEpoch else { throw ShuffleNoteSyncRepositoryError.staleAccountEpoch }
    try repository.setAccountEpoch(accountEpoch, scope: expectedScope)
    try ensureEpoch(expectedScope, accountEpoch)
    let hasAcknowledgedDocuments = try repository.hasAcknowledgedDocuments(scope: expectedScope)
    let mayCreateZone = previous.token == nil && !hasAcknowledgedDocuments
    try await client.ensureZone(scope: expectedScope, allowCreate: mayCreateZone)
    try await ensureActiveAccount(expectedScope, accountEpoch)
    var subscriptionReady = true
    do { try await client.ensureSubscription(scope: expectedScope) }
    catch { subscriptionReady = false } // Push delivery is an optimization; token fetch remains authoritative.
    try await ensureActiveAccount(expectedScope, accountEpoch)

    var pages = 0
    var quarantinedIDs: [String] = []
    var didResetExpiredToken = false
    var more = true
    while more {
      try ensureEpoch(expectedScope, accountEpoch)
      let state = try repository.zoneState(scope: expectedScope)
      let page: ShuffleNoteSyncCloudPage
      do { page = try await client.fetchChanges(scope: expectedScope, after: state.token) }
      catch ShuffleNoteSyncTransportError.changeTokenExpired {
        guard state.token != nil, !didResetExpiredToken else { throw ShuffleNoteSyncTransportError.changeTokenExpired }
        try repository.clearZoneToken(scope: expectedScope, expectedAccountEpoch: accountEpoch)
        didResetExpiredToken = true
        continue
      }
      try await ensureActiveAccount(expectedScope, accountEpoch)
      var accepted: [ShuffleNoteSyncInboxRecord] = []
      var rejected: [ShuffleNoteSyncQuarantineRecord] = []
      for record in page.records {
        do {
          accepted.append(try inboxRecord(from: record))
        } catch {
          rejected.append(.init(documentID: record.documentID, reason: String(describing: error), wireBytes: record.wireBytes))
          quarantinedIDs.append(record.documentID)
        }
      }
      try repository.persistInboxPage(scope: expectedScope, pageID: UUID().uuidString, accountEpoch: accountEpoch,
                                      records: accepted, quarantinedRecords: rejected, nextToken: page.nextToken)
      pages += 1
      try repository.applyPendingInbox(scope: expectedScope, context: actorContext)
      more = page.moreComing
      if more { try ensureEpoch(expectedScope, accountEpoch) }
    }

    var acknowledged: [String: Int64] = [:]
    var failedIDs = Set<String>()
    // Keyset-style exclusion drains every independent document even if an early
    // record keeps failing. Three passes pick up conflict merges and edits
    // committed while requests were in flight without spinning indefinitely.
    for _ in 0..<3 {
      var processed = failedIDs
      var madeProgress = false
      while true {
        let attempts = try repository.pendingOutbox(scope: expectedScope, limit: batchLimit, excludingDocumentIDs: processed)
        guard !attempts.isEmpty else { break }
        for attempt in attempts {
          processed.insert(attempt.documentID)
          madeProgress = true
          try ensureEpoch(expectedScope, accountEpoch)
          do {
            let result = try await upload(attempt, scope: expectedScope, epoch: accountEpoch)
            acknowledged[attempt.documentID] = result.generation
          } catch {
            failedIDs.insert(attempt.documentID)
          }
        }
      }
      let remaining = try repository.pendingOutbox(scope: expectedScope, limit: batchLimit, excludingDocumentIDs: failedIDs)
      if remaining.isEmpty || !madeProgress { break }
    }
    var unresolved = failedIDs
    while true {
      let remaining = try repository.pendingOutbox(scope: expectedScope, limit: batchLimit, excludingDocumentIDs: unresolved)
      guard !remaining.isEmpty else { break }
      unresolved.formUnion(remaining.map(\.documentID))
    }
    failedIDs = unresolved
    return .init(acknowledgedGenerations: acknowledged, failedDocumentIDs: Array(failedIDs).sorted(),
                quarantinedDocumentIDs: Array(Set(quarantinedIDs)).sorted(), pagesFetched: pages,
                subscriptionReady: subscriptionReady)
  }

  private func upload(_ original: ShuffleNoteSyncOutboxAttempt, scope: ShuffleNoteSyncScope, epoch: Int64) async throws -> (generation: Int64, record: ShuffleNoteSyncCloudRecord) {
    var attempt = original
    var conflictCount = 0
    var transientCount = 0
    while true {
      try ensureEpoch(scope, epoch)
      let proposed = ShuffleNoteSyncCloudRecord(
        documentID: attempt.documentID,
        isTombstone: attempt.isTombstone,
        payload: attempt.isTombstone ? nil : attempt.automergeBytes,
        payloadHash: attempt.isTombstone ? nil : ShuffleNoteSyncCloudKitContract.sha256(attempt.automergeBytes),
        systemFields: attempt.serverSystemFields,
        seedSourceHash: attempt.seedSourceHash,
        seedHeads: attempt.seedHeads
      )
      do {
        let saved = try await client.save(proposed, scope: scope, policy: .ifServerRecordUnchanged)
        try await ensureActiveAccount(scope, epoch)
        _ = try saved.validated()
        try ensureEpoch(scope, epoch)
        try repository.acknowledge(attempt, serverSystemFields: saved.systemFields, expectedAccountEpoch: epoch)
        return (attempt.generation, saved)
      } catch let error as ShuffleNoteSyncTransportError {
        switch error {
        case .serverRecordChanged(let remote):
          conflictCount += 1
          try persistConflict(remote, scope: scope, epoch: epoch)
          guard conflictCount < conflictLimit else { throw error }
          let next = try repository.pendingOutbox(scope: scope, limit: batchLimit).first(where: { $0.documentID == attempt.documentID })
          guard let next else { throw error }
          attempt = next
        case .retryable(let retryAfter):
          guard transientCount < transientLimit else { throw error }
          transientCount += 1
          let exponential = min(30, pow(2, Double(transientCount - 1)))
          let jitter = Double.random(in: 0...0.25)
          try await sleeper.sleep(for: max(retryAfter ?? 0, exponential + jitter))
        case .unknownItem:
          guard attempt.serverSystemFields != nil,
                let remote = try await client.fetchRecord(scope: scope, documentID: attempt.documentID) else { throw error }
          try await ensureActiveAccount(scope, epoch)
          conflictCount += 1
          try persistConflict(remote, scope: scope, epoch: epoch)
          guard conflictCount < conflictLimit,
                let next = try repository.pendingOutbox(scope: scope, limit: batchLimit).first(where: { $0.documentID == attempt.documentID }) else { throw error }
          attempt = next
        case .limitExceeded, .zoneUnavailable, .changeTokenExpired, .permanent, .invalidRecord, .scopeMismatch, .syncAlreadyRunning:
          throw error
        }
      }
    }
  }

  private func persistConflict(_ remote: ShuffleNoteSyncCloudRecord, scope: ShuffleNoteSyncScope, epoch: Int64) throws {
    let state = try repository.zoneState(scope: scope)
    let pageID = "conflict-\(UUID().uuidString)"
    let inbox: ShuffleNoteSyncInboxRecord
    do {
      inbox = try inboxRecord(from: remote)
    } catch {
      try repository.persistInboxPage(scope: scope, pageID: pageID, accountEpoch: epoch, records: [],
                                      quarantinedRecords: [.init(documentID: remote.documentID, reason: String(describing: error), wireBytes: remote.wireBytes)],
                                      nextToken: state.token)
      throw error
    }
    try repository.persistInboxPage(scope: scope, pageID: pageID, accountEpoch: epoch,
                                    records: [inbox], nextToken: state.token)
    try repository.applyPendingInbox(scope: scope, context: actorContext)
  }

  private func inboxRecord(from record: ShuffleNoteSyncCloudRecord) throws -> ShuffleNoteSyncInboxRecord {
    let valid = try record.validated()
    if !valid.isTombstone {
      guard let bytes = valid.payload else { throw ShuffleNoteSyncTransportError.invalidRecord("live document has no payload") }
      do { _ = try ShuffleNoteSyncDocument(actor: ShuffleNoteSyncActor("sync-envelope-validation"), savedBytes: bytes) }
      catch { throw ShuffleNoteSyncTransportError.invalidRecord("malformed Automerge payload") }
    }
    return .init(documentID: valid.documentID, automergeBytes: valid.payload,
                 isTombstone: valid.isTombstone, serverSystemFields: valid.systemFields,
                 seedSourceHash: valid.seedSourceHash, seedHeads: valid.seedHeads)
  }

  private func ensureEpoch(_ scope: ShuffleNoteSyncScope, _ epoch: Int64) throws {
    guard try repository.zoneState(scope: scope).accountEpoch == epoch else { throw ShuffleNoteSyncRepositoryError.staleAccountEpoch }
  }

  private func ensureActiveAccount(_ scope: ShuffleNoteSyncScope, _ epoch: Int64) async throws {
    try ensureEpoch(scope, epoch)
    guard try await client.currentAccount().scope == scope else { throw ShuffleNoteSyncTransportError.scopeMismatch }
    try ensureEpoch(scope, epoch)
  }
}

/// Push notifications only schedule reconciliation; the coordinator always
/// fetches all available token pages and is safe to call on foreground entry.
public actor ShuffleNoteSyncScheduler {
  private let coordinator: ShuffleNoteSyncCoordinator
  public init(coordinator: ShuffleNoteSyncCoordinator) { self.coordinator = coordinator }

  public func reconcile(scope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
    try await coordinator.synchronize(expectedScope: scope, accountEpoch: accountEpoch)
  }

  public func subscriptionHint(scope: ShuffleNoteSyncScope, accountEpoch: Int64) async throws -> ShuffleNoteSyncRunReport {
    try await coordinator.synchronize(expectedScope: scope, accountEpoch: accountEpoch)
  }
}
