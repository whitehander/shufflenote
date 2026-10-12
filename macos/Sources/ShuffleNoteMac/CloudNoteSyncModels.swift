import Foundation

struct DeletedNoteMarker: Equatable, Identifiable, Sendable {
  let id: String
  let deletedAt: Int64
}

struct CloudNoteSnapshot: Equatable, Identifiable, Sendable {
  let id: String
  let content: String
  let createdAt: Int64
  let updatedAt: Int64
  let likeScore: Int
  let characterCount: Int
  let wordCount: Int

  init(
    id: String,
    content: String,
    createdAt: Int64,
    updatedAt: Int64,
    likeScore: Int,
    characterCount: Int,
    wordCount: Int
  ) {
    let normalizedContent = content.precomposedStringWithCanonicalMapping
    let counts = createCounts(for: normalizedContent)
    self.id = id
    self.content = normalizedContent
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.likeScore = likeScore
    self.characterCount = characterCount > 0 ? characterCount : counts.characters
    self.wordCount = wordCount > 0 ? wordCount : counts.words
  }

  init(note: Note) {
    self.init(
      id: note.id,
      content: note.content,
      createdAt: note.createdAt,
      updatedAt: note.updatedAt,
      likeScore: note.likeScore,
      characterCount: note.characterCount,
      wordCount: note.wordCount
    )
  }

  func normalizedForStorage() -> CloudNoteSnapshot {
    CloudNoteSnapshot(
      id: id,
      content: content,
      createdAt: createdAt,
      updatedAt: updatedAt,
      likeScore: likeScore,
      characterCount: characterCount,
      wordCount: wordCount
    )
  }

  var isBlank: Bool {
    content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}

struct CloudNoteMergeResult: Equatable {
  let notes: [CloudNoteSnapshot]
  let notesToUpload: [CloudNoteSnapshot]
  let deletedNoteIDs: [String]
  let clearedDeletedNoteIDs: [String]
  let downloadedCount: Int

  var changed: Bool {
    !notesToUpload.isEmpty || downloadedCount > 0 || !deletedNoteIDs.isEmpty || !clearedDeletedNoteIDs.isEmpty
  }
}

struct CloudSyncReport: Equatable {
  let notes: [CloudNoteSnapshot]
  let uploadedCount: Int
  let downloadedCount: Int
  let deletedNoteIDs: [String]
  let deletedCount: Int
  let clearedDeletedNoteIDs: [String]
  let changed: Bool
}

enum CloudNoteDeletionProtection {
  static func retainedDeletedNoteIDs(
    from deletedNotes: [DeletedNoteMarker],
    clearedDeletedNoteIDs: [String]
  ) -> [String] {
    let clearedIDSet = Set(clearedDeletedNoteIDs)
    return deletedNotes
      .filter { clearedIDSet.contains($0.id) }
      .map(\.id)
  }

  static func excludingDeletedNotes(
    _ notes: [CloudNoteSnapshot],
    deletedNotes: [DeletedNoteMarker]
  ) -> [CloudNoteSnapshot] {
    let deletedIDSet = Set(deletedNotes.map(\.id))
    return notes.filter { !deletedIDSet.contains($0.id) }
  }
}

typealias CloudKitSyncReport = CloudSyncReport

protocol CloudNoteSyncService: AnyObject, Sendable {
  func syncNotes(
    localNotes: [CloudNoteSnapshot],
    deletedNotes: [DeletedNoteMarker]
  ) async throws -> CloudSyncReport
}

enum CloudNoteMerger {
  static func merge(
    localNotes: [CloudNoteSnapshot],
    remoteNotes: [CloudNoteSnapshot],
    localDeletedNoteIDs: [String],
    remoteDeletedNoteIDs: [String]
  ) -> CloudNoteMergeResult {
    let localDeletedSet = Set(localDeletedNoteIDs)
    let remoteDeletedSet = Set(remoteDeletedNoteIDs)
    let remoteByID = Dictionary(uniqueKeysWithValues: remoteNotes.map { ($0.id, $0.normalizedForStorage()) })

    var mergedByID: [String: CloudNoteSnapshot] = [:]
    var downloadedCount = 0

    for local in localNotes.map({ $0.normalizedForStorage() }) {
      guard !remoteDeletedSet.contains(local.id), !localDeletedSet.contains(local.id) else {
        continue
      }
      mergedByID[local.id] = local
    }

    for remote in remoteNotes.map({ $0.normalizedForStorage() }) {
      guard !localDeletedSet.contains(remote.id) else {
        continue
      }

      if let current = mergedByID[remote.id] {
        if remote.updatedAt > current.updatedAt {
          mergedByID[remote.id] = remote
          downloadedCount += 1
        }
      } else {
        mergedByID[remote.id] = remote
        downloadedCount += 1
      }
    }

    for deletedID in remoteDeletedSet {
      mergedByID.removeValue(forKey: deletedID)
    }
    for deletedID in localDeletedSet {
      mergedByID.removeValue(forKey: deletedID)
    }

    let notesToUpload = mergedByID.values
      .filter { note in
        guard !remoteDeletedSet.contains(note.id), !localDeletedSet.contains(note.id) else {
          return false
        }
        guard let remote = remoteByID[note.id] else {
          return true
        }
        return note.updatedAt > remote.updatedAt
      }
      .sorted { $0.createdAt > $1.createdAt }

    let mergedNotes = mergedByID.values.sorted { $0.createdAt > $1.createdAt }

    return CloudNoteMergeResult(
      notes: mergedNotes,
      notesToUpload: notesToUpload,
      deletedNoteIDs: remoteDeletedNoteIDs,
      clearedDeletedNoteIDs: localDeletedNoteIDs,
      downloadedCount: downloadedCount
    )
  }
}
