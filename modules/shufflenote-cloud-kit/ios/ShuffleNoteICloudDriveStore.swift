import Foundation

final class ShuffleNoteICloudDriveStore {
  private let fileManager: FileManager

  init(fileManager: FileManager = .default) {
    self.fileManager = fileManager
  }

  func accountStatus() -> String {
    ubiquityContainerURL() == nil ? "unavailable" : "available"
  }

  @discardableResult
  func ensureNotesDirectory() throws -> URL {
    guard let containerURL = ubiquityContainerURL() else {
      throw ICloudDriveUnavailableError()
    }
    let notesURL = containerURL
      .appendingPathComponent("Documents", isDirectory: true)
      .appendingPathComponent("Notes", isDirectory: true)
    try fileManager.createDirectory(at: notesURL, withIntermediateDirectories: true)
    return notesURL
  }

  func syncNotes(notes: [ShuffleNoteCloudNote], deletedNotes: [ShuffleNoteCloudDeletedNote]) throws -> [String: Any] {
    let localDeletedNoteIDs = deletedNotes
      .map(\.id)
      .filter { !$0.isEmpty }
    let localDeletedNoteIDSet = Set(localDeletedNoteIDs)
    let remoteNotes = try fetchNotes()
    let remoteByID = Dictionary(uniqueKeysWithValues: remoteNotes.compactMap { note -> (String, [String: Any])? in
      guard let id = note["id"] as? String else {
        return nil
      }
      return (id, note)
    })

    var mergedByID: [String: [String: Any]] = [:]
    var downloadedCount = 0

    for local in notes.map(noteDictionary) {
      guard let id = local["id"] as? String, !localDeletedNoteIDSet.contains(id) else {
        continue
      }
      mergedByID[id] = local
    }

    for remote in remoteNotes {
      guard let id = remote["id"] as? String, !localDeletedNoteIDSet.contains(id) else {
        continue
      }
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

    let deletedCount = try deleteNotes(ids: localDeletedNoteIDSet)
    var uploadedCount = 0
    for note in mergedByID.values {
      guard let id = note["id"] as? String, !localDeletedNoteIDSet.contains(id) else {
        continue
      }
      if let remote = remoteByID[id], noteUpdatedAt(note) <= noteUpdatedAt(remote) {
        continue
      }
      if try writeNote(note) {
        uploadedCount += 1
      }
    }

    let mergedNotes = mergedByID.values.sorted {
      noteCreatedAt($0) > noteCreatedAt($1)
    }

    return [
      "notes": mergedNotes,
      "uploadedCount": uploadedCount,
      "downloadedCount": downloadedCount,
      "deletedNoteIDs": [],
      "deletedCount": deletedCount,
      "clearedDeletedNoteIDs": localDeletedNoteIDs,
      "changed": uploadedCount > 0 || downloadedCount > 0 || deletedCount > 0 || !localDeletedNoteIDs.isEmpty,
    ]
  }

  func saveNotes(_ notes: [ShuffleNoteCloudNote]) throws -> Int {
    try ensureNotesDirectory()
    var savedCount = 0
    for note in notes.map(noteDictionary) {
      if try writeNote(note) {
        savedCount += 1
      }
    }
    return savedCount
  }

  func fetchNotes() throws -> [[String: Any]] {
    let notesURL = try ensureNotesDirectory()
    let fileURLs = try fileManager.contentsOfDirectory(
      at: notesURL,
      includingPropertiesForKeys: [.contentModificationDateKey]
    )

    return try fileURLs
      .filter { $0.pathExtension == "md" }
      .compactMap { fileURL in
        let markdown = try String(contentsOf: fileURL, encoding: .utf8)
        let fallbackID = fileURL.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? ""
        return ShuffleNoteMarkdownCodec.decode(
          markdown,
          fallbackID: fallbackID,
          fallbackTimestamp: fallbackTimestamp(for: fileURL)
        )
      }
      .sorted { noteCreatedAt($0) > noteCreatedAt($1) }
  }

  func deleteAllNotes() throws -> Int {
    let notesURL = try ensureNotesDirectory()
    let fileURLs = try fileManager.contentsOfDirectory(
      at: notesURL,
      includingPropertiesForKeys: nil
    )
    var deletedCount = 0
    for fileURL in fileURLs where fileURL.pathExtension == "md" {
      try fileManager.removeItem(at: fileURL)
      deletedCount += 1
    }
    return deletedCount
  }

  private func writeNote(_ note: [String: Any]) throws -> Bool {
    guard let id = note["id"] as? String,
          let markdown = ShuffleNoteMarkdownCodec.encode(note) else {
      return false
    }
    let notesURL = try ensureNotesDirectory()
    let fileURL = notesURL.appendingPathComponent(fileName(for: id), isDirectory: false)
    try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
    return true
  }

  private func deleteNotes(ids: Set<String>) throws -> Int {
    guard !ids.isEmpty else {
      return 0
    }
    let notesURL = try ensureNotesDirectory()
    var deletedCount = 0
    for id in ids {
      let fileURL = notesURL.appendingPathComponent(fileName(for: id), isDirectory: false)
      guard fileManager.fileExists(atPath: fileURL.path) else {
        continue
      }
      try fileManager.removeItem(at: fileURL)
      deletedCount += 1
    }
    return deletedCount
  }

  private func ubiquityContainerURL() -> URL? {
    fileManager.url(forUbiquityContainerIdentifier: containerIdentifier())
  }

  private func containerIdentifier() -> String? {
    let keys = [
      "SHUFFLENOTE_ICLOUD_CONTAINER_ID",
      "SHUFFLENOTE_CLOUDKIT_CONTAINER_ID",
    ]
    for key in keys {
      if let identifier = Bundle.main.object(forInfoDictionaryKey: key) as? String,
         !identifier.isEmpty {
        return identifier
      }
    }
    return nil
  }

  private func fileName(for id: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
    let encoded = id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
    return "\(encoded).md"
  }

  private func fallbackTimestamp(for url: URL) -> Double {
    let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
    return date.timeIntervalSince1970 * 1_000
  }
}

private struct ICloudDriveUnavailableError: LocalizedError {
  var errorDescription: String? {
    "iCloud Drive is not available"
  }
}
