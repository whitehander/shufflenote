import Foundation

public struct ShareRequest: Codable, Equatable, Sendable {
  public let requestId: String
  public let schemaVersion: Int
  public let content: String
  public let createdAt: Int64
  public let sourceKind: String
  public let openRequested: Bool
  public let imported: Bool

  public init(requestId: String, schemaVersion: Int, content: String, createdAt: Int64, sourceKind: String, openRequested: Bool, imported: Bool) {
    self.requestId = requestId
    self.schemaVersion = schemaVersion
    self.content = content
    self.createdAt = createdAt
    self.sourceKind = sourceKind
    self.openRequested = openRequested
    self.imported = imported
  }
}

public enum ShareInboxError: Error {
  case sqlite(String)
  case invalidRequest
  case conflictingRetry
}
