import Foundation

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

@main
struct MarkdownCodecHarness {
  static func main() {
    let note: [String: Any] = [
      "id": "note-1",
      "content": "첫 줄\nsecond line",
      "createdAt": 1_700_000_000_000.0,
      "updatedAt": 1_700_000_010_000.0,
      "likeScore": 3,
      "characterCount": 12,
      "wordCount": 4,
    ]

    guard let markdown = ShuffleNoteMarkdownCodec.encode(note) else {
      fatalError("encode returned nil")
    }
    precondition(markdown.contains("id: note-1\n"), "id should be unquoted for macOS compatibility")
    precondition(markdown.contains("---\n\n첫 줄"), "body should start after a blank line")

    guard let decoded = ShuffleNoteMarkdownCodec.decode(
      markdown,
      fallbackID: "fallback",
      fallbackTimestamp: 1_700_000_020_000.0
    ) else {
      fatalError("decode returned nil")
    }
    precondition(decoded["id"] as? String == "note-1", "decoded id should match raw id")
    precondition(decoded["content"] as? String == "첫 줄\nsecond line", "decoded content should not keep separator padding")

    let macStyle = """
    ---
    id: mac-note
    createdAt: 1700000000000
    updatedAt: 1700000010000
    likeScore: 1
    characterCount: 4
    wordCount: 1
    ---

    body
    """
    guard let decodedMacStyle = ShuffleNoteMarkdownCodec.decode(
      macStyle,
      fallbackID: "fallback",
      fallbackTimestamp: 1_700_000_020_000.0
    ) else {
      fatalError("mac-style decode returned nil")
    }
    precondition(decodedMacStyle["id"] as? String == "mac-note", "mac style id should decode")
    precondition(decodedMacStyle["content"] as? String == "body", "mac style body should drop one padding newline")

    print("PASS iOS Markdown codec matches macOS frontmatter/body shape")
  }
}
