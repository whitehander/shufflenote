import Foundation

struct Note: Identifiable, Equatable, Sendable {
  let id: String
  var content: String
  var createdAt: Int64
  var updatedAt: Int64
  var likeScore: Int
  var characterCount: Int
  var wordCount: Int
  var quickInputX: Double?
  var quickInputY: Double?

  func replacing(content: String, updatedAt: Int64, counts: TextCounts) -> Note {
    var copy = self
    copy.content = content
    copy.updatedAt = updatedAt
    copy.characterCount = counts.characters
    copy.wordCount = counts.words
    return copy
  }
}

struct WindowPosition: Equatable, Sendable {
  let x: Double
  let y: Double
}

struct TextCounts: Equatable, Sendable {
  let characters: Int
  let words: Int
}

enum NoteSortKey: String, CaseIterable, Identifiable {
  case recent
  case oldest
  case likes
  case length

  var id: String { rawValue }

  var label: String {
    switch self {
    case .recent:
      "최신순"
    case .oldest:
      "오래된순"
    case .likes:
      "좋아요순"
    case .length:
      "길이순"
    }
  }
}

enum QuickCloseMode: String, CaseIterable, Identifiable {
  case immediate
  case delayed

  var id: String { rawValue }

  var label: String {
    switch self {
    case .immediate:
      "바로 저장 후 닫기"
    case .delayed:
      "일정 시간 뒤 저장"
    }
  }

  var description: String {
    switch self {
    case .immediate:
      "빠른 입력 창을 닫으면 내용을 바로 저장하고, 다음에 열 때 빈 입력창으로 시작합니다."
    case .delayed:
      "빠른 입력 창을 닫으면 창만 숨긴 뒤 설정한 시간이 지나면 저장하고, 다음에 열 때 빈 입력창으로 시작합니다."
    }
  }
}

func createCounts(for content: String) -> TextCounts {
  var words = 0
  var isInsideWord = false
  for character in content {
    let isWhitespace = character.isWhitespace || character.isNewline
    if !isWhitespace && !isInsideWord { words += 1 }
    isInsideWord = !isWhitespace
  }

  return TextCounts(
    characters: content.count,
    words: words
  )
}

func formatTimestamp(_ timestamp: Int64) -> String {
  let date = Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000)
  return formatDateTime(date)
}

func formatSyncTimestamp(_ date: Date) -> String {
  formatDateTime(date)
}

private func formatDateTime(_ date: Date) -> String {
  DateTimeFormatter.shared.string(from: date)
}

private enum DateTimeFormatter {
  static let shared: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ko_KR")
    formatter.dateFormat = "yyyy. M. d. HH:mm"
    return formatter
  }()
}
