import ExpoModulesCore
import Foundation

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

struct ShuffleNoteCloudDeletedNote: Record {
  @Field var id: String = ""
  @Field var deletedAt: Double = 0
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
  content
    .split { $0.isWhitespace || $0.isNewline }
    .count
}
