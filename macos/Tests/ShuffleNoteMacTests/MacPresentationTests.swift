import XCTest
@testable import ShuffleNoteMac

final class MacPresentationTests: XCTestCase {
  func testNoteListChromePlacesSearchAndSortInTopBarOnly() {
    XCTAssertEqual(NoteListChromePlacement.topControls, [.search, .sort])
    XCTAssertEqual(NoteListChromePlacement.bottomControls, [.createNote, .noteCount, .settings])
  }

  func testNoteListRowSelectionUsesEqualInsetsOnEveryEdge() {
    XCTAssertEqual(NoteListRowSelectionMetrics.edgeInset, 0)
    XCTAssertEqual(NoteListRowSelectionMetrics.cornerRadius, 0)
  }

  func testNoteListRowLayoutKeepsMetadataInFixedVerticalSlot() {
    XCTAssertEqual(
      NoteListRowLayoutMetrics.textBlockHeight + NoteListRowLayoutMetrics.metadataTopSpacing + NoteListRowLayoutMetrics.metadataHeight,
      NoteListRowLayoutMetrics.contentHeight
    )
    XCTAssertEqual(
      NoteListRowLayoutMetrics.titleHeight + NoteListRowLayoutMetrics.titlePreviewSpacing + NoteListRowLayoutMetrics.previewHeight,
      NoteListRowLayoutMetrics.textBlockHeight
    )
    XCTAssertGreaterThan(NoteListRowLayoutMetrics.bottomPadding, NoteListRowLayoutMetrics.topPadding)
  }

  func testScratchBoardSummaryUsesSelectedNoteAndVisibleNotes() {
    let selectedNote = makeNote(
      id: "selected",
      content: "오늘 회의\n- 결정 정리\n다음 행동",
      updatedAt: 1_700_000_000_000,
      likeScore: 2
    )
    let otherNote = makeNote(
      id: "other",
      content: "장보기\n우유",
      updatedAt: 1_700_000_060_000
    )
    let presentation = ScratchBoardPresentation.make(
      visibleNotes: [selectedNote, otherNote],
      totalNotes: 3,
      selectedNote: selectedNote,
      draftContent: selectedNote.content,
      searchText: "회의"
    )

    XCTAssertEqual(presentation.visibleCountLabel, "검색 2 / 전체 3")
    XCTAssertEqual(presentation.selectedTitle, "오늘 회의")
    XCTAssertEqual(presentation.selectedMetadataLabel, "수정일 \(formatTimestamp(selectedNote.updatedAt))")
    XCTAssertEqual(presentation.editorPlaceholder, "")
    XCTAssertEqual(presentation.emptyListTitle, "검색 결과 없음")
  }

  func testScratchBoardSummaryUsesUntitledFallbackForBlankSelectedNote() {
    let selectedNote = makeNote(
      id: "blank",
      content: " \n ",
      updatedAt: 1_700_000_000_000
    )

    let presentation = ScratchBoardPresentation.make(
      visibleNotes: [selectedNote],
      totalNotes: 1,
      selectedNote: selectedNote,
      draftContent: selectedNote.content,
      searchText: ""
    )

    XCTAssertEqual(presentation.selectedTitle, "제목없음")
    XCTAssertEqual(presentation.selectedMetadataLabel, "수정일 \(formatTimestamp(selectedNote.updatedAt))")
  }

  func testScratchBoardSummaryHandlesEmptyVisibleNotes() {
    let presentation = ScratchBoardPresentation.make(
      visibleNotes: [],
      totalNotes: 0,
      selectedNote: nil,
      draftContent: "",
      searchText: ""
    )

    XCTAssertEqual(presentation.visibleCountLabel, "노트 0개")
    XCTAssertEqual(presentation.selectedTitle, "바로 적기")
    XCTAssertEqual(presentation.selectedMetadataLabel, "새 스크래치를 시작하세요")
    XCTAssertEqual(presentation.editorPlaceholder, "생각, 할 일, 링크를 바로 적어두세요.")
    XCTAssertEqual(presentation.emptyListTitle, "아직 노트가 없습니다")
    XCTAssertEqual(presentation.emptyListMessage, "새 노트를 만들거나 빠른 입력 단축키로 바로 기록하세요.")
  }

  func testDeleteSelectionFallsBackToFirstNoteWhenDeletingLastVisibleNote() throws {
    let firstNote = makeNote(id: "first", content: "첫 노트", updatedAt: 1)
    let lastNote = makeNote(id: "last", content: "마지막 노트", updatedAt: 2)

    let replacement = try XCTUnwrap(NoteDeletionSelection.replacement(
      in: [firstNote, lastNote],
      deleting: lastNote
    ))

    XCTAssertEqual(replacement.id, firstNote.id)
  }

  private func makeNote(
    id: String,
    content: String,
    updatedAt: Int64,
    likeScore: Int = 0
  ) -> Note {
    let counts = createCounts(for: content)
    return Note(
      id: id,
      content: content,
      createdAt: updatedAt,
      updatedAt: updatedAt,
      likeScore: likeScore,
      characterCount: counts.characters,
      wordCount: counts.words,
      quickInputX: nil,
      quickInputY: nil
    )
  }
}
