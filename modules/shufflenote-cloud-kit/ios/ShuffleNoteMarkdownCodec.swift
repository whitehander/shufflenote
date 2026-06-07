import Foundation

struct ShuffleNoteMarkdownCodec {
  static func encode(_ note: [String: Any]) -> String? {
    guard let id = note["id"] as? String,
          let content = note["content"] as? String,
          !id.isEmpty else {
      return nil
    }

    var lines = [
      "---",
      "id: \(quoted(id))",
      "createdAt: \(noteCreatedAt(note))",
      "updatedAt: \(noteUpdatedAt(note))",
      "likeScore: \(intValue(note["likeScore"]) ?? 0)",
      "characterCount: \(intValue(note["characterCount"]) ?? content.count)",
      "wordCount: \(intValue(note["wordCount"]) ?? wordCount(content))",
    ]

    if let latitude = doubleValue(note["latitude"]) {
      lines.append("latitude: \(latitude)")
    }
    if let longitude = doubleValue(note["longitude"]) {
      lines.append("longitude: \(longitude)")
    }

    lines.append("---")
    lines.append(content)
    return lines.joined(separator: "\n")
  }

  static func decode(_ markdown: String, fallbackID: String, fallbackTimestamp: Double) -> [String: Any]? {
    let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
    guard normalized.hasPrefix("---\n"),
          let frontmatterEnd = normalized.range(
            of: "\n---\n",
            range: normalized.index(normalized.startIndex, offsetBy: 4)..<normalized.endIndex
          ) else {
      return fallbackNote(content: normalized, fallbackID: fallbackID, fallbackTimestamp: fallbackTimestamp)
    }

    let metadata = String(normalized[normalized.index(normalized.startIndex, offsetBy: 4)..<frontmatterEnd.lowerBound])
    let content = String(normalized[frontmatterEnd.upperBound...])
    let fields = parseFrontmatter(metadata)
    let id = fields["id"] ?? fallbackID
    guard
      !id.isEmpty,
      let createdAt = doubleValue(fields["createdAt"])
    else {
      return nil
    }

    var note: [String: Any] = [
      "id": id,
      "content": content,
      "createdAt": createdAt,
      "updatedAt": doubleValue(fields["updatedAt"]) ?? createdAt,
      "likeScore": intValue(fields["likeScore"]) ?? 0,
      "characterCount": intValue(fields["characterCount"]) ?? content.count,
      "wordCount": intValue(fields["wordCount"]) ?? wordCount(content),
    ]
    note["latitude"] = doubleValue(fields["latitude"]) ?? NSNull()
    note["longitude"] = doubleValue(fields["longitude"]) ?? NSNull()
    return note
  }

  private static func fallbackNote(content: String, fallbackID: String, fallbackTimestamp: Double) -> [String: Any]? {
    guard !fallbackID.isEmpty else {
      return nil
    }
    return [
      "id": fallbackID,
      "content": content,
      "createdAt": fallbackTimestamp,
      "updatedAt": fallbackTimestamp,
      "likeScore": 0,
      "latitude": NSNull(),
      "longitude": NSNull(),
      "characterCount": content.count,
      "wordCount": wordCount(content),
    ]
  }

  private static func parseFrontmatter(_ metadata: String) -> [String: String] {
    var fields: [String: String] = [:]
    for line in metadata.split(separator: "\n", omittingEmptySubsequences: false) {
      guard let delimiter = line.firstIndex(of: ":") else {
        continue
      }
      let key = line[..<delimiter].trimmingCharacters(in: .whitespaces)
      let rawValue = line[line.index(after: delimiter)...].trimmingCharacters(in: .whitespaces)
      fields[key] = unquoted(rawValue)
    }
    return fields
  }

  private static func quoted(_ value: String) -> String {
    let escaped = value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
    return "\"\(escaped)\""
  }

  private static func unquoted(_ value: String) -> String {
    guard value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 else {
      return value
    }
    let start = value.index(after: value.startIndex)
    let end = value.index(before: value.endIndex)
    return String(value[start..<end])
      .replacingOccurrences(of: "\\\"", with: "\"")
      .replacingOccurrences(of: "\\\\", with: "\\")
  }
}
