import CloudKit
import ExpoModulesCore
import UIKit

private let cloudKitZoneName = "ShuffleNoteZone"
private let cloudKitRecordType = "Note"
private let cloudKitSubscriptionID = "ShuffleNoteZoneSubscription"
private let cloudKitChangeTokenDefaultsKey = "ShuffleNoteCloudKitServerChangeToken"

extension Notification.Name {
  static let shuffleNoteCloudKitRemoteChange = Notification.Name("ShuffleNoteCloudKitRemoteChange")
}

struct ShuffleNoteCloudNote: Record {
  @Field var id: String = ""
  @Field var content: String = ""
  @Field var createdAt: Double = 0
  @Field var updatedAt: Double?
  @Field var likeScore: Int = 0
  @Field var latitude: Double?
  @Field var longitude: Double?
  @Field var characterCount: Int = 0
  @Field var wordCount: Int = 0

  var normalizedUpdatedAt: Double {
    updatedAt ?? createdAt
  }
}

public class ShuffleNoteCloudKitModule: Module {
  private var observer: NSObjectProtocol?

  public func definition() -> ModuleDefinition {
    Name("ShuffleNoteCloudKit")
    Events("onRemoteChange")

    OnCreate { [weak self] in
      self?.observer = NotificationCenter.default.addObserver(
        forName: .shuffleNoteCloudKitRemoteChange,
        object: nil,
        queue: .main
      ) { notification in
        let reason = notification.userInfo?["reason"] as? String ?? "remoteNotification"
        self?.sendEvent("onRemoteChange", ["reason": reason])
      }
    }

    OnDestroy { [weak self] in
      if let observer = self?.observer {
        NotificationCenter.default.removeObserver(observer)
      }
      self?.observer = nil
    }

    OnAppBecomesActive {
      NotificationCenter.default.post(
        name: .shuffleNoteCloudKitRemoteChange,
        object: nil,
        userInfo: ["reason": "foreground"]
      )
    }

    AsyncFunction("checkAccountStatus") { () -> String in
      let status = try await accountStatus()
      return accountStatusString(status)
    }

    AsyncFunction("ensureSubscription") { () -> [String: Any] in
      try await ensureCloudKitReady()
      return ["success": true]
    }

    AsyncFunction("registerForRemoteNotifications") { () -> [String: Any] in
      await MainActor.run {
        UIApplication.shared.registerForRemoteNotifications()
      }
      return ["success": true]
    }

    AsyncFunction("syncNotes") { (notes: [ShuffleNoteCloudNote]) -> [String: Any] in
      try await ensureCloudKitReady()

      let localNotes = notes.map(normalizeNote)
      let remoteChanges = try await fetchChangedNoteRecords()
      let remoteRecords = try await fetchAllNoteRecords()
      let remoteNotes = remoteRecords.compactMap(noteDictionary)
      let deletedNoteIDs = remoteChanges.deletedRecordIDs
        .filter { $0.zoneID == zoneID() }
        .map(\.recordName)
      let deletedNoteIDSet = Set(deletedNoteIDs)

      var mergedByID: [String: [String: Any]] = [:]
      var remoteByID: [String: [String: Any]] = [:]
      var downloadedCount = 0

      for local in localNotes {
        if let id = local["id"] as? String, !deletedNoteIDSet.contains(id) {
          mergedByID[id] = local
        }
      }

      for remote in remoteNotes {
        guard let id = remote["id"] as? String else {
          continue
        }
        remoteByID[id] = remote
        if let current = mergedByID[id] {
          if noteUpdatedAt(remote) > noteUpdatedAt(current) {
            mergedByID[id] = remote
            downloadedCount += 1
          }
        } else {
          mergedByID[id] = remote
          downloadedCount += 1
        }
      }

      for deletedID in deletedNoteIDs {
        mergedByID.removeValue(forKey: deletedID)
      }

      let remoteRecordByID = Dictionary(uniqueKeysWithValues: remoteRecords.map { ($0.recordID.recordName, $0) })
      let notesToUpload = mergedByID.values.filter { note in
        guard let id = note["id"] as? String else {
          return false
        }
        if deletedNoteIDSet.contains(id) {
          return false
        }
        guard let remote = remoteByID[id] else {
          return true
        }
        return noteUpdatedAt(note) > noteUpdatedAt(remote)
      }

      if !notesToUpload.isEmpty {
        let records = notesToUpload.compactMap { noteRecord(from: $0, existingRecord: remoteRecordByID[$0["id"] as? String ?? ""]) }
        try await saveRecords(records)
      }

      let mergedNotes = mergedByID.values.sorted { lhs, rhs in
        let leftCreatedAt = (lhs["createdAt"] as? NSNumber)?.doubleValue ?? lhs["createdAt"] as? Double ?? 0
        let rightCreatedAt = (rhs["createdAt"] as? NSNumber)?.doubleValue ?? rhs["createdAt"] as? Double ?? 0
        return leftCreatedAt > rightCreatedAt
      }

      return [
        "notes": mergedNotes,
        "uploadedCount": notesToUpload.count,
        "downloadedCount": downloadedCount,
        "deletedNoteIDs": deletedNoteIDs,
        "deletedCount": deletedNoteIDs.count,
        "changed": !notesToUpload.isEmpty || downloadedCount > 0 || !deletedNoteIDs.isEmpty,
      ]
    }

    AsyncFunction("saveNotes") { (notes: [ShuffleNoteCloudNote]) -> [String: Any] in
      try await ensureCloudKitReady()
      let records = notes.compactMap { noteRecord(from: normalizeNote($0), existingRecord: nil) }
      try await saveRecords(records)
      return ["success": true, "savedCount": records.count]
    }

    AsyncFunction("fetchNotes") { () -> [String: Any] in
      try await ensureCloudKitReady()
      let notes = try await fetchAllNoteRecords().compactMap(noteDictionary).sorted { lhs, rhs in
        noteCreatedAt(lhs) > noteCreatedAt(rhs)
      }
      return ["notes": notes]
    }

    AsyncFunction("deleteAllNotes") { () -> [String: Any] in
      try await ensureCloudKitReady()
      let records = try await fetchAllNoteRecords()
      let recordIDs = records.map(\.recordID)
      try await deleteRecords(recordIDs)
      return ["success": true, "deletedCount": recordIDs.count]
    }
  }
}

public class ShuffleNoteCloudKitAppDelegateSubscriber: ExpoAppDelegateSubscriber {
  public func subscriberDidRegister() {
    UIApplication.shared.registerForRemoteNotifications()
  }

  public func applicationDidBecomeActive(_ application: UIApplication) {
    application.registerForRemoteNotifications()
  }

  public func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    guard userInfo["ck"] != nil else {
      completionHandler(.noData)
      return
    }

    NotificationCenter.default.post(
      name: .shuffleNoteCloudKitRemoteChange,
      object: nil,
      userInfo: ["reason": "remoteNotification"]
    )
    completionHandler(.newData)
  }
}

private func container() -> CKContainer {
  if let identifier = Bundle.main.object(forInfoDictionaryKey: "SHUFFLENOTE_CLOUDKIT_CONTAINER_ID") as? String,
     !identifier.isEmpty {
    return CKContainer(identifier: identifier)
  }
  return CKContainer.default()
}

private func database() -> CKDatabase {
  container().privateCloudDatabase
}

private func zoneID() -> CKRecordZone.ID {
  CKRecordZone.ID(zoneName: cloudKitZoneName, ownerName: CKCurrentUserDefaultName)
}

private func accountStatus() async throws -> CKAccountStatus {
  try await withCheckedThrowingContinuation { continuation in
    container().accountStatus { status, error in
      if let error {
        continuation.resume(throwing: error)
        return
      }
      continuation.resume(returning: status)
    }
  }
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

private func ensureCloudKitReady() async throws {
  let status = try await accountStatus()
  guard status == .available else {
    throw CloudKitUnavailableError(status: accountStatusString(status))
  }
  try await ensureRecordZone()
  try await ensureSubscription()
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

private func ensureRecordZone() async throws {
  if try await recordZoneExists() {
    return
  }
  try await saveRecordZone()
}

private func recordZoneExists() async throws -> Bool {
  try await withCheckedThrowingContinuation { continuation in
    let operation = CKFetchRecordZonesOperation(recordZoneIDs: [zoneID()])
    operation.fetchRecordZonesCompletionBlock = { zones, error in
      if let error {
        if isMissingRecordZoneError(error) {
          continuation.resume(returning: false)
          return
        }
        continuation.resume(throwing: error)
        return
      }
      continuation.resume(returning: zones?[zoneID()] != nil)
    }
    database().add(operation)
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

  let currentZoneID = zoneID()
  for (itemID, itemError) in partialErrors {
    guard let failedZoneID = itemID.base as? CKRecordZone.ID,
          failedZoneID == currentZoneID else {
      continue
    }
    return isMissingRecordZoneError(itemError)
  }

  return false
}

private func saveRecordZone() async throws {
  try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
    let operation = CKModifyRecordZonesOperation(recordZonesToSave: [CKRecordZone(zoneID: zoneID())], recordZoneIDsToDelete: nil)
    operation.modifyRecordZonesCompletionBlock = { _, _, error in
      if let error = error as? CKError, error.code == .serverRecordChanged {
        continuation.resume()
        return
      }
      if let error {
        continuation.resume(throwing: error)
        return
      }
      continuation.resume()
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
    operation.modifySubscriptionsCompletionBlock = { _, _, error in
      if let error {
        continuation.resume(throwing: error)
        return
      }
      continuation.resume()
    }
    database().add(operation)
  }
}

private func fetchAllNoteRecords(cursor: CKQueryOperation.Cursor? = nil) async throws -> [CKRecord] {
  try await withCheckedThrowingContinuation { continuation in
    var fetchedRecords: [CKRecord] = []
    let operation: CKQueryOperation

    if let cursor {
      operation = CKQueryOperation(cursor: cursor)
    } else {
      let query = CKQuery(recordType: cloudKitRecordType, predicate: NSPredicate(value: true))
      query.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
      operation = CKQueryOperation(query: query)
      operation.zoneID = zoneID()
    }

    operation.recordFetchedBlock = { record in
      fetchedRecords.append(record)
    }

    operation.queryCompletionBlock = { nextCursor, error in
      if let error {
        if isMissingRecordTypeError(error) {
          continuation.resume(returning: fetchedRecords)
          return
        }
        continuation.resume(throwing: error)
        return
      }

      guard let nextCursor else {
        continuation.resume(returning: fetchedRecords)
        return
      }

      Task {
        do {
          let nextRecords = try await fetchAllNoteRecords(cursor: nextCursor)
          continuation.resume(returning: fetchedRecords + nextRecords)
        } catch {
          continuation.resume(throwing: error)
        }
      }
    }

    database().add(operation)
  }
}

private func isMissingRecordTypeError(_ error: Error) -> Bool {
  guard let cloudError = error as? CKError else {
    return false
  }

  let descriptions = [
    cloudError.localizedDescription,
    cloudError.userInfo[NSLocalizedDescriptionKey] as? String,
    cloudError.userInfo[NSDebugDescriptionErrorKey] as? String,
  ].compactMap { $0 }

  return descriptions.contains { description in
    description.contains("Did not find record type") && description.contains(cloudKitRecordType)
  }
}

private func saveRecords(_ records: [CKRecord]) async throws {
  guard !records.isEmpty else {
    return
  }

  try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
    let operation = CKModifyRecordsOperation(recordsToSave: records, recordIDsToDelete: nil)
    operation.savePolicy = .allKeys
    operation.modifyRecordsCompletionBlock = { _, _, error in
      if let error {
        continuation.resume(throwing: error)
        return
      }
      continuation.resume()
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
    operation.modifyRecordsCompletionBlock = { _, _, error in
      if let error {
        continuation.resume(throwing: error)
        return
      }
      continuation.resume()
    }
    database().add(operation)
  }
}

private func fetchChangedNoteRecords() async throws -> CloudKitZoneChanges {
  do {
    return try await fetchChangedNoteRecords(from: storedServerChangeToken())
  } catch let error as CKError where error.code == .changeTokenExpired {
    clearStoredServerChangeToken()
    return try await fetchChangedNoteRecords(from: nil)
  }
}

private func fetchChangedNoteRecords(from initialToken: CKServerChangeToken?) async throws -> CloudKitZoneChanges {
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
      storeServerChangeToken(serverChangeToken)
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

    operation.recordChangedBlock = { record in
      guard record.recordType == cloudKitRecordType else {
        return
      }
      lock.lock()
      fetchedRecords.append(record)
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

    operation.recordZoneFetchCompletionBlock = { _, token, _, hasMoreChanges, error in
      lock.lock()
      zoneError = error
      serverChangeToken = token
      moreComing = hasMoreChanges
      lock.unlock()
    }

    operation.fetchRecordZoneChangesCompletionBlock = { error in
      lock.lock()
      let result = CloudKitZoneChangesPage(
        records: fetchedRecords,
        deletedRecordIDs: deletedRecordIDs,
        serverChangeToken: serverChangeToken,
        moreComing: moreComing
      )
      let finalError = error ?? zoneError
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
  guard let data = UserDefaults.standard.data(forKey: cloudKitChangeTokenDefaultsKey) else {
    return nil
  }
  return try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
}

private func storeServerChangeToken(_ token: CKServerChangeToken) {
  guard let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) else {
    return
  }
  UserDefaults.standard.set(data, forKey: cloudKitChangeTokenDefaultsKey)
}

private func clearStoredServerChangeToken() {
  UserDefaults.standard.removeObject(forKey: cloudKitChangeTokenDefaultsKey)
}

private func normalizeNote(_ note: ShuffleNoteCloudNote) -> [String: Any] {
  [
    "id": note.id,
    "content": note.content,
    "createdAt": note.createdAt,
    "updatedAt": note.normalizedUpdatedAt,
    "likeScore": note.likeScore,
    "latitude": note.latitude as Any,
    "longitude": note.longitude as Any,
    "characterCount": note.characterCount,
    "wordCount": note.wordCount,
  ]
}

private func noteDictionary(from record: CKRecord) -> [String: Any]? {
  guard let content = record["content"] as? String else {
    return nil
  }

  let createdAt = doubleValue(record["createdAt"]) ?? 0
  let updatedAt = doubleValue(record["updatedAt"]) ?? createdAt

  return [
    "id": record.recordID.recordName,
    "content": content,
    "createdAt": createdAt,
    "updatedAt": updatedAt,
    "likeScore": intValue(record["likeScore"]) ?? 0,
    "latitude": doubleValue(record["latitude"]) as Any,
    "longitude": doubleValue(record["longitude"]) as Any,
    "characterCount": intValue(record["characterCount"]) ?? content.count,
    "wordCount": intValue(record["wordCount"]) ?? wordCount(content),
  ]
}

private func noteRecord(from note: [String: Any], existingRecord: CKRecord?) -> CKRecord? {
  guard let id = note["id"] as? String,
        let content = note["content"] as? String else {
    return nil
  }

  let record = existingRecord ?? CKRecord(recordType: cloudKitRecordType, recordID: CKRecord.ID(recordName: id, zoneID: zoneID()))
  record["content"] = content as NSString
  record["createdAt"] = NSNumber(value: noteCreatedAt(note))
  record["updatedAt"] = NSNumber(value: noteUpdatedAt(note))
  record["likeScore"] = NSNumber(value: intValue(note["likeScore"]) ?? 0)
  record["latitude"] = cloudKitValue(doubleValue(note["latitude"]))
  record["longitude"] = cloudKitValue(doubleValue(note["longitude"]))
  record["characterCount"] = NSNumber(value: intValue(note["characterCount"]) ?? content.count)
  record["wordCount"] = NSNumber(value: intValue(note["wordCount"]) ?? wordCount(content))
  return record
}

private func noteCreatedAt(_ note: [String: Any]) -> Double {
  doubleValue(note["createdAt"]) ?? 0
}

private func noteUpdatedAt(_ note: [String: Any]) -> Double {
  doubleValue(note["updatedAt"]) ?? noteCreatedAt(note)
}

private func doubleValue(_ value: Any?) -> Double? {
  if let value = value as? Double {
    return value
  }
  if let value = value as? Int {
    return Double(value)
  }
  if let value = value as? NSNumber {
    return value.doubleValue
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

private func cloudKitValue(_ value: Double?) -> CKRecordValue? {
  guard let value else {
    return nil
  }
  return NSNumber(value: value)
}

private func wordCount(_ content: String) -> Int {
  content
    .split { $0.isWhitespace || $0.isNewline }
    .count
}
