import Foundation

enum NoteMailbox: String, CaseIterable, Identifiable {
  case inbox
  case archive
  case trash

  var id: String { rawValue }

  var label: String {
    switch self {
    case .inbox:
      "Inbox"
    case .archive:
      "Archive"
    case .trash:
      "Trash"
    }
  }

  var systemImage: String {
    switch self {
    case .inbox:
      "tray.and.arrow.down"
    case .archive:
      "archivebox"
    case .trash:
      "trash"
    }
  }

  static func normalized(_ rawValue: String?) -> NoteMailbox {
    guard let rawValue, let mailbox = NoteMailbox(rawValue: rawValue) else {
      return .inbox
    }
    return mailbox
  }
}

struct Note: Identifiable, Equatable {
  let id: String
  var content: String
  var createdAt: Int64
  var updatedAt: Int64
  var likeScore: Int
  var mailbox: NoteMailbox
  var characterCount: Int
  var wordCount: Int
  var quickInputX: Double?
  var quickInputY: Double?
}

struct WindowPosition: Equatable {
  let x: Double
  let y: Double
}

struct TextCounts: Equatable {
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

enum NoteListTimestampMode: String, CaseIterable, Identifiable {
  case updatedAt
  case createdAt

  var id: String { rawValue }

  var label: String {
    switch self {
    case .updatedAt:
      "수정 시간"
    case .createdAt:
      "생성 시간"
    }
  }

  func timestamp(for note: Note) -> Int64 {
    switch self {
    case .updatedAt:
      note.updatedAt
    case .createdAt:
      note.createdAt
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
      "저장 후 바로 새 입력"
    case .delayed:
      "저장 후 일정 시간 뒤 새 입력"
    }
  }

  var description: String {
    switch self {
    case .immediate:
      "빠른 입력 단축키를 다시 누르면 내용을 저장하고 빈 입력창에 바로 포커스를 둡니다."
    case .delayed:
      "빠른 입력 단축키를 다시 누르면 내용을 저장하고 창을 숨긴 뒤 설정한 시간 후 다시 엽니다."
    }
  }
}

func createCounts(for content: String) -> TextCounts {
  let words = content
    .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
    .count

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
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "ko_KR")
  formatter.dateFormat = "yyyy. M. d. HH:mm"
  return formatter.string(from: date)
}
