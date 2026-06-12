import Foundation

enum CloudDriveMarkdownCodec {
  static func encode(_ snapshot: CloudNoteSnapshot) -> String {
    let note = snapshot.normalizedForStorage()
    return """
    ---
    id: \(note.id)
    createdAt: \(note.createdAt)
    updatedAt: \(note.updatedAt)
    likeScore: \(note.likeScore)
    characterCount: \(note.characterCount)
    wordCount: \(note.wordCount)
    ---

    \(note.content)
    """
  }

  static func decode(markdown: String, fileID: String, fallbackTimestamp: Int64) -> CloudNoteSnapshot? {
    guard markdown.hasPrefix("---\n") else {
      return snapshot(
        id: fileID,
        content: markdown,
        createdAt: fallbackTimestamp,
        updatedAt: fallbackTimestamp,
        likeScore: 0,
        characterCount: markdown.count,
        wordCount: createCounts(for: markdown).words
      )
    }

    let remaining = markdown.dropFirst(4)
    guard let delimiterRange = remaining.range(of: "\n---\n") else {
      return nil
    }

    let frontmatter = String(remaining[..<delimiterRange.lowerBound])
    var body = String(remaining[delimiterRange.upperBound...])
    if body.hasPrefix("\n") {
      body.removeFirst()
    }

    let fields = parseFrontmatter(frontmatter)
    guard
      let id = fields["id"],
      let createdAt = int64Field("createdAt", in: fields),
      let updatedAt = int64Field("updatedAt", in: fields),
      let likeScore = intField("likeScore", in: fields),
      let characterCount = intField("characterCount", in: fields),
      let wordCount = intField("wordCount", in: fields)
    else {
      return nil
    }

    return snapshot(
      id: id.isEmpty ? fileID : id,
      content: body,
      createdAt: createdAt,
      updatedAt: updatedAt,
      likeScore: likeScore,
      characterCount: characterCount,
      wordCount: wordCount
    )
  }

  private static func snapshot(
    id: String,
    content: String,
    createdAt: Int64,
    updatedAt: Int64,
    likeScore: Int,
    characterCount: Int,
    wordCount: Int
  ) -> CloudNoteSnapshot {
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

  private static func parseFrontmatter(_ frontmatter: String) -> [String: String] {
    var fields: [String: String] = [:]
    for line in frontmatter.split(separator: "\n", omittingEmptySubsequences: false) {
      let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
      guard parts.count == 2 else {
        return [:]
      }
      fields[String(parts[0]).trimmingCharacters(in: .whitespaces)] =
        String(parts[1]).trimmingCharacters(in: .whitespaces)
    }
    return fields
  }

  private static func int64Field(_ name: String, in fields: [String: String]) -> Int64? {
    guard let value = fields[name] else {
      return nil
    }
    if let integer = Int64(value) {
      return integer
    }
    guard
      let double = Double(value),
      double.isFinite,
      double >= Double(Int64.min),
      double <= Double(Int64.max)
    else {
      return nil
    }
    return Int64(double)
  }

  private static func intField(_ name: String, in fields: [String: String]) -> Int? {
    fields[name].flatMap(Int.init)
  }
}
