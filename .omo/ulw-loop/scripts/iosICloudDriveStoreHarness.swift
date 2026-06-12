import Foundation

struct ShuffleNoteCloudNote {
  var id: String = ""
  var content: String = ""
  var createdAt: Double = 0
  var updatedAt: Double?
  var likeScore: Int = 0
  var latitude: Double?
  var longitude: Double?
  var characterCount: Int = 0
  var wordCount: Int = 0

  var normalizedUpdatedAt: Double {
    updatedAt ?? createdAt
  }
}

struct ShuffleNoteCloudDeletedNote {
  var id: String = ""
  var deletedAt: Double = 0
}

func noteDictionary(from note: ShuffleNoteCloudNote) -> [String: Any] {
  var dictionary: [String: Any] = [
    "id": note.id,
    "content": note.content,
    "createdAt": note.createdAt,
    "updatedAt": note.normalizedUpdatedAt,
    "likeScore": note.likeScore,
    "characterCount": note.characterCount,
    "wordCount": note.wordCount,
  ]
  dictionary["latitude"] = note.latitude ?? NSNull()
  dictionary["longitude"] = note.longitude ?? NSNull()
  return dictionary
}

func noteCreatedAt(_ note: [String: Any]) -> Double {
  doubleValue(note["createdAt"]) ?? 0
}

func noteUpdatedAt(_ note: [String: Any]) -> Double {
  doubleValue(note["updatedAt"]) ?? noteCreatedAt(note)
}

func doubleValue(_ value: Any?) -> Double? {
  if let value = value as? Double {
    return value
  }
  if let value = value as? Int {
    return Double(value)
  }
  if let value = value as? NSNumber {
    return value.doubleValue
  }
  if let value = value as? String {
    return Double(value)
  }
  return nil
}

func intValue(_ value: Any?) -> Int? {
  if let value = value as? Int {
    return value
  }
  if let value = value as? NSNumber {
    return value.intValue
  }
  if let value = value as? Double {
    return Int(value)
  }
  if let value = value as? String {
    return Int(value)
  }
  return nil
}

func wordCount(_ content: String) -> Int {
  content.split { $0.isWhitespace || $0.isNewline }.count
}

final class FakeICloudFileManager: FileManager, @unchecked Sendable {
  let containerURL: URL

  init(containerURL: URL) {
    self.containerURL = containerURL
    super.init()
  }

  override func url(forUbiquityContainerIdentifier containerIdentifier: String?) -> URL? {
    containerURL
  }
}

@main
struct ICloudDriveStoreHarness {
  static func main() throws {
    let rootURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("shufflenote-icloud-store-harness-\(UUID().uuidString)", isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: rootURL)
    }

    let store = ShuffleNoteICloudDriveStore(fileManager: FakeICloudFileManager(containerURL: rootURL))
    let note = ShuffleNoteCloudNote(
      id: "note-1",
      content: "사용자가 읽을 수 있는 본문",
      createdAt: 1_700_000_000_000,
      updatedAt: 1_700_000_010_000,
      likeScore: 2,
      characterCount: 13,
      wordCount: 3
    )

    let result = try store.syncNotes(notes: [note], deletedNotes: [])
    precondition(result["uploadedCount"] as? Int == 1, "sync should write one Markdown file")

    let noteURL = rootURL
      .appendingPathComponent("Documents", isDirectory: true)
      .appendingPathComponent("Notes", isDirectory: true)
      .appendingPathComponent("note-1.md", isDirectory: false)
    let markdown = try String(contentsOf: noteURL, encoding: .utf8)
    precondition(markdown.contains("id: note-1\n"), "Markdown should keep raw id frontmatter")
    precondition(markdown.contains("---\n\n사용자가 읽을 수 있는 본문"), "Markdown body should be readable after frontmatter")

    let fetched = try store.fetchNotes()
    precondition(fetched.count == 1, "store should read the Markdown file back")
    precondition(fetched.first?["content"] as? String == "사용자가 읽을 수 있는 본문", "read content should match written body")

    print("PASS iOS iCloud Drive store writes and reads Documents/Notes Markdown")
  }
}
