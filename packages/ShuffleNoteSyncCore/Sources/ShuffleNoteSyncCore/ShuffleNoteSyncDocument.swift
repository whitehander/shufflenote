import Automerge
import CryptoKit
import Foundation

/// Stable SHA-256 identifiers for canonical seed source payloads.
public enum ShuffleNoteSyncSeedHash {
  /// Hashes the exact UTF-8 bytes of a canonical text or tombstone string.
  /// The lowercase hexadecimal result is stable across platforms.
  public static func sha256(_ canonicalString: String) -> String {
    SHA256.hash(data: Data(canonicalString.utf8))
      .map { String(format: "%02x", $0) }
      .joined()
  }
}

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

/// An opaque Automerge cursor anchored to one location in the text object.
///
/// Unlike an integer offset, this remains meaningful when another actor merges
/// an insertion or deletion before it. UI adapters must still translate their
/// UTF-16 selections to this package's Unicode-scalar offsets before creating
/// a cursor.
public struct ShuffleNoteSyncCursor: Hashable, Sendable {
  fileprivate let cursor: Cursor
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

  /// Replaces a Unicode-scalar range with text in one CRDT operation.
  public mutating func splice(at index: UInt64, delete length: Int64, insert text: String) throws {
    guard let textObjectId = try textObjectId() else {
      throw ShuffleNoteSyncCoreError.missingTextObject
    }
    try document.spliceText(obj: textObjectId, start: index, delete: length, value: text)
  }

  /// Creates a CRDT-stable anchor for a Unicode-scalar text offset.
  public func cursor(at index: UInt64) throws -> ShuffleNoteSyncCursor {
    guard let textObjectId = try textObjectId() else {
      throw ShuffleNoteSyncCoreError.missingTextObject
    }
    return ShuffleNoteSyncCursor(cursor: try document.cursor(obj: textObjectId, position: index))
  }

  /// Resolves a previously created CRDT anchor to its current Unicode-scalar offset.
  public func position(of cursor: ShuffleNoteSyncCursor) throws -> UInt64 {
    guard let textObjectId = try textObjectId() else {
      throw ShuffleNoteSyncCoreError.missingTextObject
    }
    return try document.position(obj: textObjectId, cursor: cursor.cursor)
  }

  public mutating func replaceText(with text: String) throws {
    let currentCount = try UInt64(self.text.unicodeScalars.count)
    guard let textObjectId = try textObjectId() else {
      throw ShuffleNoteSyncCoreError.missingTextObject
    }
    try document.spliceText(obj: textObjectId, start: 0, delete: Int64(currentCount), value: text)
  }

  /// Replaces the smallest single range that can transform the current text
  /// into `text`, measuring both boundaries in Unicode scalars.
  ///
  /// Unlike `replaceText(with:)`, this preserves Automerge history outside the
  /// changed middle range so related actors can merge edits at separate
  /// locations. Scalar-identical text is a no-op; canonically equivalent but
  /// scalar-distinct text is still written exactly as supplied.
  public mutating func replaceTextMinimally(with text: String) throws {
    let currentScalars = Array(try self.text.unicodeScalars)
    let targetScalars = Array(text.unicodeScalars)
    guard currentScalars != targetScalars else { return }
    guard let textObjectId = try textObjectId() else {
      throw ShuffleNoteSyncCoreError.missingTextObject
    }

    var prefixCount = 0
    while prefixCount < currentScalars.count,
          prefixCount < targetScalars.count,
          currentScalars[prefixCount] == targetScalars[prefixCount] {
      prefixCount += 1
    }

    var suffixCount = 0
    while suffixCount < currentScalars.count - prefixCount,
          suffixCount < targetScalars.count - prefixCount,
          currentScalars[currentScalars.count - suffixCount - 1] == targetScalars[targetScalars.count - suffixCount - 1] {
      suffixCount += 1
    }

    let targetEnd = targetScalars.count - suffixCount
    let insertedText = String(String.UnicodeScalarView(targetScalars[prefixCount..<targetEnd]))
    let deletedCount = currentScalars.count - prefixCount - suffixCount
    try document.spliceText(
      obj: textObjectId,
      start: UInt64(prefixCount),
      delete: Int64(deletedCount),
      value: insertedText
    )
  }

  public mutating func merge(_ other: ShuffleNoteSyncDocument) throws {
    try document.merge(other: other.document)
  }

  /// A common Automerge change identifies descendants of the same seed.
  /// Object IDs contain document-local actor indexes and cannot be compared
  /// across separately loaded documents to establish ancestry.
  public func sharesTextHistory(with other: ShuffleNoteSyncDocument) -> Bool {
    !Set(document.getHistory()).isDisjoint(with: other.document.getHistory())
  }

  public func save() -> Data {
    document.save()
  }

  /// Returns Automerge's actual current change heads in its stable binary form.
  public var headData: Data {
    document.heads().raw()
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
