#if canImport(CloudKit)
@preconcurrency import CloudKit
import CoreLocation
import CoreFoundation
import Foundation

/// Stable, typed representation of the values exposed by CKRecord. CloudKit
/// does not expose the original network response bytes, so this is an
/// observation envelope, not a byte-for-byte copy of CloudKit's wire format.
enum ShuffleNoteCloudKitRecordEnvelope {
  static func encode(record: CKRecord, systemFields: Data, assetBytes: Data?) throws -> Data {
    var fields: [String: Any] = [:]
    for key in record.allKeys().sorted() {
      if key == "payloadAsset", let assetBytes {
        fields[key] = ["type": "ckAsset", "encoding": "base64", "value": assetBytes.base64EncodedString()]
      } else if let value = record[key] {
        fields[key] = try encodeValue(value)
      } else {
        fields[key] = ["type": "null"]
      }
    }
    let envelope: [String: Any] = [
      "format": "ShuffleNote.CloudKitRecordObservation.v1",
      "recordName": record.recordID.recordName,
      "recordType": record.recordType,
      "recordZone": record.recordID.zoneID.zoneName,
      "recordOwner": record.recordID.zoneID.ownerName,
      "systemFields": ["type": "cloudKitSystemFieldsArchive", "encoding": "base64", "value": systemFields.base64EncodedString()],
      "fields": fields
    ]
    return try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys, .fragmentsAllowed])
  }

  static func encodeValue(_ value: Any) throws -> [String: Any] {
    if let string = value as? NSString { return ["type": "string", "value": string as String] }
    if let number = value as? NSNumber {
      if CFGetTypeID(number) == CFBooleanGetTypeID() { return ["type": "boolean", "value": number.boolValue] }
      let encoding = String(cString: number.objCType)
      if encoding == "f" || encoding == "d" {
        return ["type": encoding == "f" ? "float32" : "float64", "bitPattern": floatingBits(number, encoding: encoding)]
      }
      return ["type": "number", "encoding": encoding, "decimal": number.stringValue]
    }
    if let date = value as? Date {
      return ["type": "date", "secondsSinceReferenceDateBits": String(date.timeIntervalSinceReferenceDate.bitPattern, radix: 16)]
    }
    if let data = value as? Data {
      return ["type": "data", "encoding": "base64", "value": data.base64EncodedString()]
    }
    if let location = value as? CLLocation {
      return ["type": "location", "latitudeBits": bits(location.coordinate.latitude),
              "longitudeBits": bits(location.coordinate.longitude), "altitudeBits": bits(location.altitude),
              "horizontalAccuracyBits": bits(location.horizontalAccuracy), "verticalAccuracyBits": bits(location.verticalAccuracy),
              "timestamp": try encodeValue(location.timestamp as NSDate)]
    }
    if let asset = value as? CKAsset {
      guard let url = asset.fileURL else { return ["type": "ckAsset", "unavailable": true] }
      let bytes = try Data(contentsOf: url)
      return ["type": "ckAsset", "encoding": "base64", "value": bytes.base64EncodedString()]
    }
    if let reference = value as? CKRecord.Reference {
      return ["type": "ckReference", "recordName": reference.recordID.recordName,
              "zone": reference.recordID.zoneID.zoneName, "owner": reference.recordID.zoneID.ownerName,
              "action": reference.action == .deleteSelf ? "deleteSelf" : "none"]
    }
    if let array = value as? [Any] {
      return ["type": "array", "values": try array.map(encodeValue)]
    }
    // CKRecord permits a limited set of value classes. For any future or
    // otherwise unrecognized secure-codable value, retain its archived bytes;
    // if it cannot be archived, keep a deterministic class-tagged marker.
    if let codable = value as? NSSecureCoding,
       let archived = try? NSKeyedArchiver.archivedData(withRootObject: codable, requiringSecureCoding: true) {
      return ["type": "unknownSecureCodable", "class": String(reflecting: type(of: value)),
              "encoding": "keyedArchiveBase64", "value": archived.base64EncodedString()]
    }
    return ["type": "unknown", "class": String(reflecting: type(of: value)), "value": "unavailable"]
  }

  private static func bits(_ value: Double) -> String { String(value.bitPattern, radix: 16) }

  private static func floatingBits(_ number: NSNumber, encoding: String) -> String {
    if encoding == "f" { return String(Float(number.floatValue).bitPattern, radix: 16) }
    return bits(number.doubleValue)
  }
}

/// CloudKit implementation kept behind the injectable core port. Environment
/// is a required build/configuration input because CloudKit does not expose a
/// trustworthy Development/Production discriminator to an unsigned caller.
public final class ShuffleNoteCloudKitClient: ShuffleNoteSyncCloudClient, @unchecked Sendable {
  public enum Environment: String, Sendable { case development, production }

  private let container: CKContainer
  private let privateDatabase: CKDatabase
  private let environment: Environment
  private let containerIdentifier: String
  private let assetStager: any ShuffleNoteSyncAssetStager

  public init(containerIdentifier: String = ShuffleNoteSyncCloudKitContract.containerIdentifier, environment: Environment,
              assetStager: any ShuffleNoteSyncAssetStager = ShuffleNoteSyncTemporaryAssetStager()) {
    self.containerIdentifier = containerIdentifier
    self.environment = environment
    self.assetStager = assetStager
    container = CKContainer(identifier: containerIdentifier)
    privateDatabase = container.privateCloudDatabase
  }

  public func currentAccount() async throws -> ShuffleNoteSyncCloudAccount {
    guard try await container.accountStatus() == .available else { throw ShuffleNoteSyncTransportError.permanent("iCloud account unavailable") }
    let user = try await container.userRecordID()
    let accountHash = ShuffleNoteSyncCloudKitContract.sha256(Data(user.recordName.utf8))
    return .init(scope: .init(container: containerIdentifier, environment: environment.rawValue,
                              accountScope: "ck-\(accountHash)", zone: ShuffleNoteSyncCloudKitContract.zoneName))
  }

  public func ensureZone(scope: ShuffleNoteSyncScope, allowCreate: Bool) async throws {
    try validate(scope)
    let zoneID = makeZoneID()
    do { _ = try await privateDatabase.recordZone(for: zoneID) }
    catch {
      guard isMissingItem(error) else { throw map(error) }
      guard allowCreate else { throw ShuffleNoteSyncTransportError.zoneUnavailable }
      do { _ = try await privateDatabase.save(CKRecordZone(zoneID: zoneID)) }
      catch {
        // A concurrent first writer may have created the same zone.
        do { _ = try await privateDatabase.recordZone(for: zoneID) }
        catch { throw map(error) }
      }
    }
  }

  public func ensureSubscription(scope: ShuffleNoteSyncScope) async throws {
    try validate(scope)
    let subscriptionID = "ShuffleNoteSyncV2ZoneSubscription"
    do { _ = try await privateDatabase.subscription(for: subscriptionID); return }
    catch { guard isMissingItem(error) else { throw map(error) } }
    let subscription = CKRecordZoneSubscription(zoneID: makeZoneID(), subscriptionID: subscriptionID)
    let info = CKSubscription.NotificationInfo()
    info.shouldSendContentAvailable = true
    info.alertBody = nil
    subscription.notificationInfo = info
    do { _ = try await privateDatabase.save(subscription) }
    catch {
      // A duplicate create means a peer already installed the same hint.
      do { _ = try await privateDatabase.subscription(for: subscriptionID) }
      catch { throw map(error) }
    }
  }

  public func fetchRecord(scope: ShuffleNoteSyncScope, documentID: String) async throws -> ShuffleNoteSyncCloudRecord? {
    try validate(scope)
    do { return try portableRecord(await privateDatabase.record(for: makeRecordID(for: documentID))) }
    catch {
      if isMissingItem(error) { return nil }
      throw map(error)
    }
  }

  public func fetchChanges(scope: ShuffleNoteSyncScope, after tokenData: Data?) async throws -> ShuffleNoteSyncCloudPage {
    try validate(scope)
    let token: CKServerChangeToken?
    if let tokenData {
      do { token = try NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: tokenData) }
      catch { throw ShuffleNoteSyncTransportError.permanent("invalid stored CloudKit token") }
      guard token != nil else { throw ShuffleNoteSyncTransportError.permanent("invalid stored CloudKit token") }
    } else { token = nil }

    do {
      let result = try await privateDatabase.recordZoneChanges(inZoneWith: makeZoneID(), since: token, desiredKeys: nil, resultsLimit: 100)
      var records: [ShuffleNoteSyncCloudRecord] = []
      for (_, modification) in result.modificationResultsByID {
        switch modification {
        case .success(let value): records.append(try portableRecord(value.record))
        case .failure(let error): throw map(error)
        }
      }
      // A physical deletion is preserved as a permanent local tombstone. The
      // V2 writer itself only updates records and never issues a CK delete.
      for deletion in result.deletions where deletion.recordType == ShuffleNoteSyncCloudKitContract.recordType {
        guard deletion.recordID.zoneID == makeZoneID(),
              let id = ShuffleNoteSyncCloudKitContract.documentID(fromRecordName: deletion.recordID.recordName) else { continue }
        records.append(.init(documentID: id, isTombstone: true, payload: nil, payloadHash: nil, systemFields: nil,
                             wireBytes: try JSONSerialization.data(withJSONObject: ["physicalDeletion": deletion.recordID.recordName])))
      }
      let nextToken = try NSKeyedArchiver.archivedData(withRootObject: result.changeToken, requiringSecureCoding: true)
      return .init(records: records, nextToken: nextToken, moreComing: result.moreComing)
    } catch { throw map(error) }
  }

  public func save(_ portable: ShuffleNoteSyncCloudRecord, scope: ShuffleNoteSyncScope, policy: ShuffleNoteSyncSavePolicy) async throws -> ShuffleNoteSyncCloudRecord {
    try validate(scope)
    guard policy == .ifServerRecordUnchanged else { throw ShuffleNoteSyncTransportError.permanent("unsupported save policy") }
    let record: CKRecord
    if let fields = portable.systemFields {
      do {
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: fields)
        unarchiver.requiresSecureCoding = true
        guard let restored = CKRecord(coder: unarchiver) else { throw ShuffleNoteSyncTransportError.permanent("invalid cached system fields") }
        unarchiver.finishDecoding()
        guard restored.recordType == ShuffleNoteSyncCloudKitContract.recordType,
              restored.recordID == makeRecordID(for: portable.documentID) else { throw ShuffleNoteSyncTransportError.scopeMismatch }
        record = restored
      } catch let error as ShuffleNoteSyncTransportError { throw error }
      catch { throw ShuffleNoteSyncTransportError.permanent("invalid cached system fields") }
    } else {
      record = CKRecord(recordType: ShuffleNoteSyncCloudKitContract.recordType, recordID: makeRecordID(for: portable.documentID))
    }

    record["schemaVersion"] = NSNumber(value: portable.schemaVersion)
    record["payloadVersion"] = NSNumber(value: portable.payloadVersion)
    record["isDeleted"] = NSNumber(value: portable.isTombstone ? 1 : 0)
    if record["createdAt"] == nil { record["createdAt"] = Date() }
    record["deletedAt"] = portable.isTombstone ? (record["deletedAt"] ?? Date() as CKRecordValue) : nil
    record["displayUpdatedAt"] = Date()
    record["payloadHash"] = portable.payloadHash as CKRecordValue?
    if let seedSourceHash = portable.seedSourceHash {
      record["seedSourceHash"] = seedSourceHash as CKRecordValue
    }
    if let seedHeads = portable.seedHeads {
      record["seedHeads"] = seedHeads as CKRecordValue
    }
    var stagedAsset: ShuffleNoteSyncStagedAsset?
    if let payload = portable.payload {
      let asset: ShuffleNoteSyncStagedAsset
      do { asset = try assetStager.stage(payload) }
      catch { throw ShuffleNoteSyncTransportError.permanent("could not stage CloudKit asset") }
      stagedAsset = asset
      record["payloadAsset"] = CKAsset(fileURL: asset.fileURL)
    } else {
      record["payloadAsset"] = nil
    }
    defer { stagedAsset?.cleanup() }

    do {
      let response = try await privateDatabase.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
      guard let result = response.saveResults[record.recordID] else { throw ShuffleNoteSyncTransportError.permanent("CloudKit omitted per-record save result") }
      switch result {
      case .success(let saved): return try portableRecord(saved)
      case .failure(let error): throw map(error)
      }
    } catch { throw map(error) }
  }

  private func validate(_ scope: ShuffleNoteSyncScope) throws {
    guard scope.container == containerIdentifier,
          scope.container == ShuffleNoteSyncCloudKitContract.containerIdentifier,
          scope.environment == environment.rawValue,
          scope.zone == ShuffleNoteSyncCloudKitContract.zoneName,
          !scope.isLocalOnly else { throw ShuffleNoteSyncTransportError.scopeMismatch }
  }

  private func makeZoneID() -> CKRecordZone.ID {
    CKRecordZone.ID(zoneName: ShuffleNoteSyncCloudKitContract.zoneName, ownerName: CKCurrentUserDefaultName)
  }

  private func makeRecordID(for id: String) -> CKRecord.ID {
    CKRecord.ID(recordName: ShuffleNoteSyncCloudKitContract.recordName(for: id), zoneID: makeZoneID())
  }

  private func portableRecord(_ record: CKRecord) throws -> ShuffleNoteSyncCloudRecord {
    guard record.recordID.zoneID == makeZoneID() else { throw ShuffleNoteSyncTransportError.invalidRecord("unexpected CloudKit zone") }
    let decodedID = ShuffleNoteSyncCloudKitContract.documentID(fromRecordName: record.recordID.recordName)
    let id = decodedID ?? "quarantine-\(ShuffleNoteSyncCloudKitContract.sha256(Data(record.recordID.recordName.utf8)))"
    let recognizedIdentity = record.recordType == ShuffleNoteSyncCloudKitContract.recordType && decodedID != nil
    let systemFields = try encodeSystemFields(record)
    var assetBytes: Data?
    if let asset = record["payloadAsset"] as? CKAsset, let url = asset.fileURL { assetBytes = try Data(contentsOf: url) }
    let schema = (record["schemaVersion"] as? NSNumber)?.int64Value ?? -1
    let payloadVersion = (record["payloadVersion"] as? NSNumber)?.int64Value ?? -1
    let deletedNumber = record["isDeleted"] as? NSNumber
    let hash = record["payloadHash"] as? String
    let seedSourceHash = record["seedSourceHash"] as? String
    let seedHeads = record["seedHeads"] as? Data
    let deleted = deletedNumber?.intValue == 1
    let wire = try ShuffleNoteCloudKitRecordEnvelope.encode(record: record, systemFields: systemFields, assetBytes: assetBytes)
    guard recognizedIdentity, let deletedNumber, deletedNumber.intValue == 0 || deletedNumber.intValue == 1 else {
      return .init(documentID: id, schemaVersion: -1, payloadVersion: payloadVersion, isTombstone: deleted,
                   payload: assetBytes, payloadHash: hash, systemFields: systemFields,
                   seedSourceHash: seedSourceHash, seedHeads: seedHeads, wireBytes: wire)
    }
    return .init(documentID: id, schemaVersion: schema, payloadVersion: payloadVersion, isTombstone: deleted,
                 payload: assetBytes, payloadHash: hash, systemFields: systemFields,
                 seedSourceHash: seedSourceHash, seedHeads: seedHeads, wireBytes: wire)
  }

  private func encodeSystemFields(_ record: CKRecord) throws -> Data {
    let archiver = NSKeyedArchiver(requiringSecureCoding: true)
    record.encodeSystemFields(with: archiver)
    return archiver.encodedData
  }

  private func isMissingItem(_ error: Error) -> Bool {
    guard let code = (error as? CKError)?.code else { return false }
    return code == .unknownItem || code == .zoneNotFound || code == .userDeletedZone
  }

  private func map(_ error: Error) -> ShuffleNoteSyncTransportError {
    guard let ckError = error as? CKError else {
      if let value = error as? ShuffleNoteSyncTransportError { return value }
      return .permanent(String(describing: error))
    }
    if ckError.code == .serverRecordChanged,
       let server = ckError.userInfo[CKRecordChangedErrorServerRecordKey] as? CKRecord,
       let portable = try? portableRecord(server) { return .serverRecordChanged(portable) }
    if ckError.code == .requestRateLimited || ckError.code == .serviceUnavailable || ckError.code == .networkFailure || ckError.code == .networkUnavailable {
      return .retryable(retryAfter: ckError.retryAfterSeconds)
    }
    if ckError.code == .limitExceeded { return .limitExceeded }
    if ckError.code == .unknownItem { return .unknownItem }
    if ckError.code == .changeTokenExpired { return .changeTokenExpired }
    if ckError.code == .zoneNotFound || ckError.code == .userDeletedZone { return .zoneUnavailable }
    return .permanent(ckError.localizedDescription)
  }
}
#endif
