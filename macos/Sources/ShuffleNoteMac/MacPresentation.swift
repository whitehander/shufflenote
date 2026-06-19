import Foundation

enum NoteListChromeControl: Equatable {
  case createNote
  case noteCount
  case search
  case settings
  case sort
}

enum NoteListChromePlacement {
  static let topControls: [NoteListChromeControl] = [.search, .sort]
  static let bottomControls: [NoteListChromeControl] = [.createNote, .noteCount, .settings]
}

enum NoteListRowSelectionMetrics {
  static let edgeInset: Double = 0
  static let cornerRadius: Double = 0
}

enum NoteListRowLayoutMetrics {
  static let contentHeight: Double = 62
  static let textBlockHeight: Double = 46
  static let titleHeight: Double = 17
  static let titlePreviewSpacing: Double = 3
  static let previewHeight: Double = 26
  static let metadataTopSpacing: Double = 4
  static let metadataHeight: Double = 12
  static let horizontalPadding: Double = 12
  static let topPadding: Double = 6
  static let bottomPadding: Double = 10
}

enum NoteDeletionSelection {
  static func replacement(in visibleNotes: [Note], deleting note: Note) -> Note? {
    guard let deletedIndex = visibleNotes.firstIndex(where: { $0.id == note.id }) else {
      return nil
    }

    let nextIndex = visibleNotes.index(after: deletedIndex)
    if nextIndex < visibleNotes.endIndex {
      return visibleNotes[nextIndex]
    }

    return visibleNotes.first { $0.id != note.id }
  }
}

struct ScratchBoardPresentation: Equatable {
  let visibleCountLabel: String
  let selectedTitle: String
  let selectedMetadataLabel: String
  let editorPlaceholder: String
  let emptyListTitle: String
  let emptyListMessage: String

  static func make(
    visibleNotes: [Note],
    totalNotes: Int,
    selectedNote: Note?,
    draftContent: String,
    searchText: String
  ) -> ScratchBoardPresentation {
    let hasSearch = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let visibleCountLabel = hasSearch
      ? "검색 \(visibleNotes.count) / 전체 \(totalNotes)"
      : "노트 \(totalNotes)개"

    guard let selectedNote else {
      return ScratchBoardPresentation(
        visibleCountLabel: visibleCountLabel,
        selectedTitle: "바로 적기",
        selectedMetadataLabel: "새 스크래치를 시작하세요",
        editorPlaceholder: "생각, 할 일, 링크를 바로 적어두세요.",
        emptyListTitle: hasSearch ? "검색 결과 없음" : "아직 노트가 없습니다",
        emptyListMessage: hasSearch
          ? "다른 검색어를 입력하거나 새 노트로 바로 적어두세요."
          : "새 노트를 만들거나 빠른 입력 단축키로 바로 기록하세요."
      )
    }

    return ScratchBoardPresentation(
      visibleCountLabel: visibleCountLabel,
      selectedTitle: title(for: selectedNote),
      selectedMetadataLabel: "수정일 \(formatTimestamp(selectedNote.updatedAt))",
      editorPlaceholder: draftContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ? "생각, 할 일, 링크를 바로 적어두세요."
        : "",
      emptyListTitle: hasSearch ? "검색 결과 없음" : "아직 노트가 없습니다",
      emptyListMessage: hasSearch
        ? "다른 검색어를 입력하거나 새 노트로 바로 적어두세요."
        : "새 노트를 만들거나 빠른 입력 단축키로 바로 기록하세요."
    )
  }

  private static func title(for note: Note) -> String {
    let title = note.content
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .map(markdownListPreviewLine)
      .first { !$0.isEmpty }

    return title ?? "제목없음"
  }
}
