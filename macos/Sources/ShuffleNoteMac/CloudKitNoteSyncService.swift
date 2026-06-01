@preconcurrency import CloudKit
import Foundation
import Security

private let cloudKitContainerIdentifier = "iCloud.com.whitehander.shufflenote"
private let cloudKitZoneName = "ShuffleNoteZone"
private let cloudKitRecordType = "Note"
private let cloudKitSubscriptionID = "ShuffleNoteMacZoneSubscription"
private let cloudKitChangeTokenDefaultsKey = "ShuffleNoteMacCloudKitServerChangeToken"

struct CloudKitSyncReport: Equatable {
  let notes: [CloudNoteSnapshot]
  let uploadedCount: Int
  let downloadedCount: Int
  let deletedNoteIDs: [String]
  let deletedCount: Int
  let clearedDeletedNoteIDs: [String]
  let changed: Bool
}

final class CloudKitNoteSyncService: @unchecked Sendable {
  private let cloudContainer: CKContainer
  private let userDefaults: UserDefaults

  static func makeIfAvailable(
    containerIdentifier: String = CloudKitNoteSyncService.defaultContainerIdentifier(),
    userDefaults: UserDefaults = .standard
  ) -> CloudKitNoteSyncService? {
    guard hasICloudEntitlement(containerIdentifier: containerIdentifier) else {
      return nil
    }

    return CloudKitNoteSyncService(containerIdentifier: containerIdentifier, userDefaults: userDefaults)
  }

  init(
    containerIdentifier: String = CloudKitNoteSyncService.defaultContainerIdentifier(),
    userDefaults: UserDefaults = .standard
  ) {
    cloudContainer = CKContainer(identifier: containerIdentifier)
    self.userDefaults = userDefaults
  }

  func checkAccountStatus() async throws -> CKAccountStatus {
    try await accountStatus()
  }

  func syncNotes(
    localNotes: [CloudNoteSnapshot],
    deletedNotes: [DeletedNoteMarker]
  ) async throws -> CloudKitSyncReport {
    try await ensureCloudKitReady()

    let remoteChanges = try await fetchChangedNoteRecords()
    let remoteRecords = try await fetchAllNoteRecords()
    let remoteNotes = remoteRecords.compactMap(cloudNoteSnapshot)
    let remoteDeletedNoteIDs = remoteChanges.deletedRecordIDs
      .filter { $0.zoneID == zoneID() }
      .map(\.recordName)

    let merge = CloudNoteMerger.merge(
      localNotes: localNotes,
      remoteNotes: remoteNotes,
      localDeletedNoteIDs: deletedNotes.map(\.id),
      remoteDeletedNoteIDs: remoteDeletedNoteIDs
    )

    let remoteRecordByID = Dictionary(uniqueKeysWithValues: remoteRecords.map { ($0.recordID.recordName, $0) })
    let recordsToSave = merge.notesToUpload.compactMap { snapshot in
      noteRecord(from: snapshot, existingRecord: remoteRecordByID[snapshot.id])
    }
    try await saveRecords(recordsToSave)

    let recordIDsToDelete = deletedNotes.compactMap { remoteRecordByID[$0.id]?.recordID }
    try await deleteRecords(recordIDsToDelete)

    return CloudKitSyncReport(
      notes: merge.notes,
      uploadedCount: recordsToSave.count,
      downloadedCount: merge.downloadedCount,
      deletedNoteIDs: merge.deletedNoteIDs,
      deletedCount: merge.deletedNoteIDs.count,
      clearedDeletedNoteIDs: merge.clearedDeletedNoteIDs,
      changed: merge.changed
    )
  }

  private static func defaultContainerIdentifier() -> String {
    if let identifier = Bundle.main.object(forInfoDictionaryKey: "SHUFFLENOTE_CLOUDKIT_CONTAINER_ID") as? String,
       !identifier.isEmpty {
      return identifier
    }
    return cloudKitContainerIdentifier
  }

  private static func hasICloudEntitlement(containerIdentifier: String) -> Bool {
    guard
      let task = SecTaskCreateFromSelf(nil),
      let entitlement = SecTaskCopyValueForEntitlement(
        task,
        "com.apple.developer.icloud-container-identifiers" as CFString,
        nil
      )
    else {
      return false
    }

    guard let containerIdentifiers = entitlement as? [String] else {
      return false
    }

    return containerIdentifiers.contains(containerIdentifier)
  }

  private func database() -> CKDatabase {
    cloudContainer.privateCloudDatabase
  }

  private func zoneID() -> CKRecordZone.ID {
    CKRecordZone.ID(zoneName: cloudKitZoneName, ownerName: CKCurrentUserDefaultName)
  }

  private func accountStatus() async throws -> CKAccountStatus {
    try await withCheckedThrowingContinuation { continuation in
      cloudContainer.accountStatus { status, error in
        if let error {
          continuation.resume(throwing: error)
          return
        }
        continuation.resume(returning: status)
      }
    }
  }

  private func ensureCloudKitReady() async throws {
    let status = try await accountStatus()
    guard status == .available else {
      throw CloudKitUnavailableError(status: accountStatusString(status))
    }
    try await ensureRecordZone()
    // Polling drives macOS sync; subscriptions are best-effort because local dev builds may lack APS entitlement.
    try? await ensureSubscription()
  }

  private func ensureRecordZone() async throws {
    if try await recordZoneExists() {
      return
    }
    try await saveRecordZone()
  }

  private func recordZoneExists() async throws -> Bool {
    try await withCheckedThrowingContinuation { continuation in
      let operation = CKFetchRecordZonesOperation(recordZoneIDs: [zoneID()])
      let lock = NSLock()
      var exists = false
      var recordZoneError: Error?

      operation.perRecordZoneResultBlock = { _, result in
        lock.lock()
        switch result {
        case .success:
          exists = true
        case .failure(let error):
          recordZoneError = error
        }
        lock.unlock()
      }

      operation.fetchRecordZonesResultBlock = { result in
        lock.lock()
        let zoneExists = exists
        let zoneError = recordZoneError
        lock.unlock()

        switch result {
        case .success:
          if let zoneError {
            if isMissingRecordZoneError(zoneError) {
              continuation.resume(returning: false)
              return
            }
            continuation.resume(throwing: zoneError)
            return
          }
          continuation.resume(returning: zoneExists)
        case .failure(let error):
          if isMissingRecordZoneError(error) {
            continuation.resume(returning: false)
            return
          }
          continuation.resume(throwing: error)
        }
      }
      database().add(operation)
    }
  }

  private func saveRecordZone() async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      let operation = CKModifyRecordZonesOperation(
        recordZonesToSave: [CKRecordZone(zoneID: zoneID())],
        recordZoneIDsToDelete: nil
      )
      operation.modifyRecordZonesResultBlock = { result in
        switch result {
        case .success:
          continuation.resume()
        case .failure(let error as CKError) where error.code == .serverRecordChanged:
          continuation.resume()
        case .failure(let error):
          continuation.resume(throwing: error)
        }
      }
      database().add(operation)
    }
  }

  private func ensureSubscription() async throws {
    if try await subscriptionExists() {
      return
    }
    try await saveSubscription()
  }

  private func subscriptionExists() async throws -> Bool {
    try await withCheckedThrowingContinuation { continuation in
      database().fetch(withSubscriptionID: cloudKitSubscriptionID) { _, error in
        if let error = error as? CKError, error.code == .unknownItem {
          continuation.resume(returning: false)
          return
        }
        if let error {
          continuation.resume(throwing: error)
          return
        }
        continuation.resume(returning: true)
      }
    }
  }

  private func saveSubscription() async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      let subscription = CKRecordZoneSubscription(zoneID: zoneID(), subscriptionID: cloudKitSubscriptionID)
      let info = CKSubscription.NotificationInfo()
      info.shouldSendContentAvailable = true
      subscription.notificationInfo = info

      let operation = CKModifySubscriptionsOperation(subscriptionsToSave: [subscription], subscriptionIDsToDelete: nil)
      operation.modifySubscriptionsResultBlock = { result in
        switch result {
        case .success:
          continuation.resume()
        case .failure(let error):
          continuation.resume(throwing: error)
        }
      }
      database().add(operation)
    }
  }

  private func fetchAllNoteRecords() async throws -> [CKRecord] {
    let changes = try await fetchChangedNoteRecords(from: nil, shouldStoreServerChangeToken: false)
    return changes.records
  }

  private func saveRecords(_ records: [CKRecord]) async throws {
    guard !records.isEmpty else {
      return
    }

    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      let operation = CKModifyRecordsOperation(recordsToSave: records, recordIDsToDelete: nil)
      operation.savePolicy = .allKeys
      operation.modifyRecordsResultBlock = { result in
        switch result {
        case .success:
          continuation.resume()
        case .failure(let error):
          continuation.resume(throwing: error)
        }
      }
      database().add(operation)
    }
  }

  private func deleteRecords(_ recordIDs: [CKRecord.ID]) async throws {
    guard !recordIDs.isEmpty else {
      return
    }

    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      let operation = CKModifyRecordsOperation(recordsToSave: nil, recordIDsToDelete: recordIDs)
      operation.modifyRecordsResultBlock = { result in
        switch result {
        case .success:
          continuation.resume()
        case .failure(let error):
          continuation.resume(throwing: error)
        }
      }
      database().add(operation)
    }
  }

  private func fetchChangedNoteRecords() async throws -> CloudKitZoneChanges {
    do {
      return try await fetchChangedNoteRecords(from: storedServerChangeToken(), shouldStoreServerChangeToken: true)
    } catch let error as CKError where error.code == .changeTokenExpired {
      clearStoredServerChangeToken()
      return try await fetchChangedNoteRecords(from: nil, shouldStoreServerChangeToken: true)
    }
  }

  private func fetchChangedNoteRecords(
    from initialToken: CKServerChangeToken?,
    shouldStoreServerChangeToken: Bool
  ) async throws -> CloudKitZoneChanges {
    var accumulatedRecords: [CKRecord] = []
    var accumulatedDeletedIDs: [CKRecord.ID] = []
    var token = initialToken
    var moreComing = false

    repeat {
      let page = try await fetchChangedNoteRecordsPage(previousServerChangeToken: token)
      accumulatedRecords.append(contentsOf: page.records)
      accumulatedDeletedIDs.append(contentsOf: page.deletedRecordIDs)
      if let serverChangeToken = page.serverChangeToken {
        token = serverChangeToken
        if shouldStoreServerChangeToken {
          storeServerChangeToken(serverChangeToken)
        }
      }
      moreComing = page.moreComing
    } while moreComing

    return CloudKitZoneChanges(records: accumulatedRecords, deletedRecordIDs: accumulatedDeletedIDs)
  }

  private func fetchChangedNoteRecordsPage(previousServerChangeToken: CKServerChangeToken?) async throws -> CloudKitZoneChangesPage {
    try await withCheckedThrowingContinuation { continuation in
      let configuration = CKFetchRecordZoneChangesOperation.ZoneConfiguration()
      configuration.previousServerChangeToken = previousServerChangeToken
      configuration.resultsLimit = 200

      let currentZoneID = zoneID()
      let operation = CKFetchRecordZoneChangesOperation(
        recordZoneIDs: [currentZoneID],
        configurationsByRecordZoneID: [currentZoneID: configuration]
      )

      let lock = NSLock()
      var fetchedRecords: [CKRecord] = []
      var deletedRecordIDs: [CKRecord.ID] = []
      var serverChangeToken: CKServerChangeToken?
      var moreComing = false
      var zoneError: Error?

      operation.recordWasChangedBlock = { _, recordResult in
        lock.lock()
        switch recordResult {
        case .success(let record):
          if record.recordType == cloudKitRecordType {
            fetchedRecords.append(record)
          }
        case .failure(let error):
          zoneError = error
        }
        lock.unlock()
      }

      operation.recordWithIDWasDeletedBlock = { recordID, recordType in
        guard recordType == cloudKitRecordType else {
          return
        }
        lock.lock()
        deletedRecordIDs.append(recordID)
        lock.unlock()
      }

      operation.recordZoneFetchResultBlock = { _, result in
        lock.lock()
        switch result {
        case .success(let changes):
          serverChangeToken = changes.serverChangeToken
          moreComing = changes.moreComing
        case .failure(let error):
          zoneError = error
        }
        lock.unlock()
      }

      operation.fetchRecordZoneChangesResultBlock = { operationResult in
        lock.lock()
        let result = CloudKitZoneChangesPage(
          records: fetchedRecords,
          deletedRecordIDs: deletedRecordIDs,
          serverChangeToken: serverChangeToken,
          moreComing: moreComing
        )
        let finalError: Error? = {
          if case .failure(let error) = operationResult {
            return error
          }
          return zoneError
        }()
        lock.unlock()

        if let finalError {
          continuation.resume(throwing: finalError)
          return
        }
        continuation.resume(returning: result)
      }

      database().add(operation)
    }
  }

  private func storedServerChangeToken() -> CKServerChangeToken? {
    guard let data = userDefaults.data(forKey: cloudKitChangeTokenDefaultsKey) else {
      return nil
    }
    return try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
  }

  private func storeServerChangeToken(_ token: CKServerChangeToken) {
    guard let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) else {
      return
    }
    userDefaults.set(data, forKey: cloudKitChangeTokenDefaultsKey)
  }

  private func clearStoredServerChangeToken() {
    userDefaults.removeObject(forKey: cloudKitChangeTokenDefaultsKey)
  }

  private func cloudNoteSnapshot(from record: CKRecord) -> CloudNoteSnapshot? {
    guard let content = record["content"] as? String else {
      return nil
    }

    let createdAt = int64Value(record["createdAt"]) ?? 0
    let updatedAt = int64Value(record["updatedAt"]) ?? createdAt

    return CloudNoteSnapshot(
      id: record.recordID.recordName,
      content: content,
      createdAt: createdAt,
      updatedAt: updatedAt,
      likeScore: intValue(record["likeScore"]) ?? 0,
      mailbox: NoteMailbox.normalized(record["mailbox"] as? String),
      characterCount: intValue(record["characterCount"]) ?? content.count,
      wordCount: intValue(record["wordCount"]) ?? createCounts(for: content).words
    )
  }

  private func noteRecord(from snapshot: CloudNoteSnapshot, existingRecord: CKRecord?) -> CKRecord? {
    let normalizedSnapshot = snapshot.normalizedForStorage()
    let record = existingRecord ?? CKRecord(
      recordType: cloudKitRecordType,
      recordID: CKRecord.ID(recordName: normalizedSnapshot.id, zoneID: zoneID())
    )
    record["content"] = normalizedSnapshot.content as NSString
    record["createdAt"] = NSNumber(value: normalizedSnapshot.createdAt)
    record["updatedAt"] = NSNumber(value: normalizedSnapshot.updatedAt)
    record["likeScore"] = NSNumber(value: normalizedSnapshot.likeScore)
    record["mailbox"] = normalizedSnapshot.mailbox.rawValue as NSString
    record["characterCount"] = NSNumber(value: normalizedSnapshot.characterCount)
    record["wordCount"] = NSNumber(value: normalizedSnapshot.wordCount)
    return record
  }
}

private struct CloudKitUnavailableError: LocalizedError {
  let status: String

  var errorDescription: String? {
    "iCloud account not available: \(status)"
  }
}

private struct CloudKitZoneChanges {
  let records: [CKRecord]
  let deletedRecordIDs: [CKRecord.ID]
}

private struct CloudKitZoneChangesPage {
  let records: [CKRecord]
  let deletedRecordIDs: [CKRecord.ID]
  let serverChangeToken: CKServerChangeToken?
  let moreComing: Bool
}

private func accountStatusString(_ status: CKAccountStatus) -> String {
  switch status {
  case .available:
    return "available"
  case .noAccount:
    return "noAccount"
  case .restricted:
    return "restricted"
  case .couldNotDetermine:
    return "couldNotDetermine"
  case .temporarilyUnavailable:
    return "temporarilyUnavailable"
  @unknown default:
    return "unknown"
  }
}

private func isMissingRecordZoneError(_ error: Error) -> Bool {
  guard let cloudError = error as? CKError else {
    return false
  }

  if cloudError.code == .zoneNotFound || cloudError.code == .unknownItem {
    return true
  }

  guard cloudError.code == .partialFailure,
        let partialErrors = cloudError.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error] else {
    return false
  }

  for itemError in partialErrors.values {
    if isMissingRecordZoneError(itemError) {
      return true
    }
  }

  return false
}

private func int64Value(_ value: Any?) -> Int64? {
  if let value = value as? Int64 {
    return value
  }
  if let value = value as? Int {
    return Int64(value)
  }
  if let value = value as? NSNumber {
    return value.int64Value
  }
  if let value = value as? Double {
    return Int64(value)
  }
  return nil
}

private func intValue(_ value: Any?) -> Int? {
  if let value = value as? Int {
    return value
  }
  if let value = value as? NSNumber {
    return value.intValue
  }
  if let value = value as? Double {
    return Int(value)
  }
  return nil
}
