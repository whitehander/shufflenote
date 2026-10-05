import Foundation
import ShuffleNoteShareCore

enum ShuffleNoteShareInboxBridge {
  private static let groupIdentifier = "group.com.whitehander.shufflenote"

  private static func repository() throws -> ShareInboxRepository {
    guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier) else {
      throw NSError(domain: "ShuffleNoteShareInbox", code: 1, userInfo: [NSLocalizedDescriptionKey: "App Group storage is unavailable"])
    }
    return try ShareInboxRepository(databaseURL: container.appendingPathComponent("ShareInbox/share-inbox.sqlite"))
  }

  static func listRequests() throws -> [[String: Any]] {
    try repository().listRequests().map { request in
      ["requestId": request.requestId, "schemaVersion": request.schemaVersion, "content": request.content,
       "createdAt": request.createdAt, "sourceKind": request.sourceKind,
       "openRequested": request.openRequested, "imported": request.imported]
    }
  }
  static func markImported(_ requestId: String) throws { try repository().markImported(requestId) }
  static func ackOpen(_ requestIds: [String]) throws { try repository().ackOpen(requestIds) }
}
