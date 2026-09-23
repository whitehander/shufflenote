import Automerge
import Foundation

public enum ShuffleNoteSyncCoreError: Error, Equatable {
  case invalidActorID
  case missingTextObject
}

public struct ShuffleNoteSyncActor: Hashable, Sendable {
  public let rawValue: String

  public init(_ rawValue: String) {
    self.rawValue = rawValue
  }

  fileprivate func automergeActorID() throws -> ActorId {
    guard let actorId = ActorId(data: Data(rawValue.utf8)) else {
      throw ShuffleNoteSyncCoreError.invalidActorID
    }
    return actorId
  }
}

public struct ShuffleNoteSyncDocument: Sendable {
  private var document: Document

  public init(actor: ShuffleNoteSyncActor, text: String = "") throws {
    // Automerge Swift does not persist textEncoding in document bytes: loading
    // always uses its Unicode-scalar default. Match that default across reopen.
    let document = Document(textEncoding: .unicodeScalar)
    document.actor = try actor.automergeActorID()
    _ = try document.putObject(obj: ObjId.ROOT, key: "text", ty: .Text)
    self.document = document
    if !text.isEmpty {
      try replaceText(with: text)
    }
  }

  public init(actor: ShuffleNoteSyncActor, savedBytes: Data) throws {
    let document = try Document(savedBytes)
    self.document = document
    document.actor = try actor.automergeActorID()
    guard try textObjectId() != nil else {
      throw ShuffleNoteSyncCoreError.missingTextObject
    }
  }

  public var text: String {
    get throws {
      guard let textObjectId = try textObjectId() else {
        throw ShuffleNoteSyncCoreError.missingTextObject
      }
      return try document.text(obj: textObjectId)
    }
  }

  /// Inserts at a Unicode-scalar offset. UI adapters must convert their range units.
  public mutating func insert(_ text: String, at index: UInt64) throws {
    guard let textObjectId = try textObjectId() else {
      throw ShuffleNoteSyncCoreError.missingTextObject
    }
    try document.spliceText(obj: textObjectId, start: index, delete: 0, value: text)
  }

  /// Deletes a range measured in Unicode scalars.
  public mutating func delete(at index: UInt64, length: Int64) throws {
    guard let textObjectId = try textObjectId() else {
      throw ShuffleNoteSyncCoreError.missingTextObject
    }
    try document.spliceText(obj: textObjectId, start: index, delete: length, value: "")
  }

  public mutating func replaceText(with text: String) throws {
    let currentCount = try UInt64(self.text.unicodeScalars.count)
    guard let textObjectId = try textObjectId() else {
      throw ShuffleNoteSyncCoreError.missingTextObject
    }
    try document.spliceText(obj: textObjectId, start: 0, delete: Int64(currentCount), value: text)
  }

  public mutating func merge(_ other: ShuffleNoteSyncDocument) throws {
    try document.merge(other: other.document)
  }

  public func save() -> Data {
    document.save()
  }

  private func textObjectId() throws -> ObjId? {
    guard let value = try document.get(obj: ObjId.ROOT, key: "text") else {
      return nil
    }
    if case let .Object(objectId, .Text) = value {
      return objectId
    }
    return nil
  }
}
