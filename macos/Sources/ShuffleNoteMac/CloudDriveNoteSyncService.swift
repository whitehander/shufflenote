import Foundation

final class CloudDriveNoteSyncService: CloudNoteSyncService, @unchecked Sendable {
  private let rootURL: URL
  private let fileManager: FileManager

  init(rootURL: URL, fileManager: FileManager = .default) {
    self.rootURL = rootURL
    self.fileManager = fileManager
  }

  static func makeIfAvailable(fileManager: FileManager = .default) -> CloudDriveNoteSyncService? {
    guard let rootURL = fileManager.url(forUbiquityContainerIdentifier: nil) else {
      return nil
    }
    return CloudDriveNoteSyncService(
      rootURL: rootURL.appendingPathComponent("Documents", isDirectory: true),
      fileManager: fileManager
    )
  }

  static func migrationNotesURL(fileManager: FileManager = .default) -> URL? {
    guard let rootURL = fileManager.url(forUbiquityContainerIdentifier: nil) else {
      return nil
    }
    return rootURL
      .appendingPathComponent("Documents", isDirectory: true)
      .appendingPathComponent("Notes", isDirectory: true)
  }

  func syncNotes(
    localNotes: [CloudNoteSnapshot],
    deletedNotes: [DeletedNoteMarker]
  ) async throws -> CloudSyncReport {
    try fileManager.createDirectory(at: notesURL, withIntermediateDirectories: true)

    let removedIDs = try removeDeletedMarkdownFiles(deletedNotes)
    let remoteNotes = try readRemoteNotes()
    let merge = CloudNoteMerger.merge(
      localNotes: localNotes,
      remoteNotes: remoteNotes,
      localDeletedNoteIDs: deletedNotes.map(\.id),
      remoteDeletedNoteIDs: []
    )

    var uploadedCount = 0
    for note in merge.notesToUpload {
      try write(note)
      uploadedCount += 1
    }

    return CloudSyncReport(
      notes: merge.notes,
      uploadedCount: uploadedCount,
      downloadedCount: merge.downloadedCount,
      deletedNoteIDs: merge.deletedNoteIDs,
      deletedCount: removedIDs.count,
      clearedDeletedNoteIDs: merge.clearedDeletedNoteIDs,
      changed: merge.changed || !removedIDs.isEmpty
    )
  }

  private var notesURL: URL {
    rootURL.appendingPathComponent("Notes", isDirectory: true)
  }

  private func noteURL(id: String) -> URL {
    notesURL.appendingPathComponent(id).appendingPathExtension("md")
  }

  private func removeDeletedMarkdownFiles(_ deletedNotes: [DeletedNoteMarker]) throws -> [String] {
    var removedIDs: [String] = []
    for marker in deletedNotes {
      let url = noteURL(id: marker.id)
      if fileManager.fileExists(atPath: url.path) {
        try fileManager.removeItem(at: url)
        removedIDs.append(marker.id)
      }
    }
    return removedIDs
  }

  private func readRemoteNotes() throws -> [CloudNoteSnapshot] {
    guard let urls = try? fileManager.contentsOfDirectory(
      at: notesURL,
      includingPropertiesForKeys: [.contentModificationDateKey],
      options: [.skipsHiddenFiles]
    ) else {
      return []
    }

    return try urls
      .filter { $0.pathExtension == "md" }
      .compactMap { url in
        let markdown = try String(contentsOf: url, encoding: .utf8)
        return CloudDriveMarkdownCodec.decode(
          markdown: markdown,
          fileID: url.deletingPathExtension().lastPathComponent,
          fallbackTimestamp: fallbackTimestamp(for: url)
        )
      }
  }

  private func write(_ note: CloudNoteSnapshot) throws {
    try CloudDriveMarkdownCodec.encode(note)
      .write(to: noteURL(id: note.id), atomically: true, encoding: .utf8)
  }

  private func fallbackTimestamp(for url: URL) -> Int64 {
    guard
      let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
      let date = values.contentModificationDate
    else {
      return Int64(Date().timeIntervalSince1970 * 1_000)
    }
    return Int64(date.timeIntervalSince1970 * 1_000)
  }
}
