import AppKit
import SwiftUI
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class MacVisualSnapshotTests: XCTestCase {
  func testRenderScratchBoardSnapshotWhenOutputPathIsProvided() throws {
    guard let outputPath = ProcessInfo.processInfo.environment["SHUFFLENOTE_MAC_UI_SNAPSHOT_PATH"] else {
      throw XCTSkip("Set SHUFFLENOTE_MAC_UI_SNAPSHOT_PATH to render a visual QA artifact.")
    }

    let notes = [
      makeNote(
        id: "qa-1",
        content: "오늘 할 일\n- 맥 스크래치 보드 확인\n- 빠른 입력 유지",
        updatedAt: 1_780_447_000_000,
        likeScore: 2
      ),
      makeNote(
        id: "qa-2",
        content: "나중에 정리할 링크\nDrafts 맥 캡처 참고",
        updatedAt: 1_780_446_000_000
      ),
    ]
    let selectedNote = try XCTUnwrap(notes.first)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: "MacVisualSnapshotTests-\(UUID().uuidString)"))
    let preferences = AppPreferences(defaults: defaults)
    let store = NoteStore(databaseURL: FileManager.default.temporaryDirectory
      .appendingPathComponent("MacVisualSnapshotTests-\(UUID().uuidString)")
      .appendingPathComponent("shufflenote.db"))
    let cloudSyncController = CloudSyncController(store: store, preferences: preferences, clientFactory: { nil })
    let presentation = ScratchBoardPresentation.make(
      visibleNotes: notes,
      totalNotes: notes.count,
      selectedNote: selectedNote,
      draftContent: selectedNote.content,
      searchText: ""
    )

    let image = try render(
      HStack(spacing: 0) {
        NoteListPane(
          store: store,
          notes: notes,
          selectedNoteIDs: [selectedNote.id],
          focusNonce: 0,
          presentation: presentation,
          searchText: .constant(""),
          sortKey: .constant(.recent),
          settingsVisible: .constant(false),
          preferences: preferences,
          cloudSyncController: cloudSyncController,
          createNote: {},
          deleteListSelection: {},
          deleteNote: { _ in },
          selectNote: { _, _ in },
          openQuickInput: { _ in }
        )
        .frame(width: 310)

        EditorPane(
          note: selectedNote,
          draftContent: .constant(selectedNote.content),
          counts: createCounts(for: selectedNote.content),
          presentation: presentation,
          focusNonce: 0,
          deleteAction: {},
          preferences: preferences,
          onAdjustScore: { _ in }
        )
        .frame(width: 760)
      }
      .font(.system(size: 13))
      .frame(width: 1_070, height: 680)
      .background(Color(nsColor: .windowBackgroundColor)),
      size: CGSize(width: 1_070, height: 680)
    )

    let outputURL = URL(fileURLWithPath: outputPath)
    try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try writePNG(image, to: outputURL)

    XCTAssertTrue(FileManager.default.fileExists(atPath: outputPath))
  }

  private func render<Content: View>(_ view: Content, size: CGSize) throws -> NSImage {
    let hostingView = NSHostingView(rootView: view)
    hostingView.frame = CGRect(origin: .zero, size: size)
    hostingView.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    hostingView.layoutSubtreeIfNeeded()

    let bitmap = try XCTUnwrap(hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds))
    bitmap.size = size
    hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)

    let image = NSImage(size: size)
    image.addRepresentation(bitmap)
    return image
  }

  private func writePNG(_ image: NSImage, to url: URL) throws {
    guard let tiffData = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiffData),
          let pngData = bitmap.representation(using: .png, properties: [:])
    else {
      XCTFail("Expected rendered snapshot to encode as PNG")
      return
    }
    try pngData.write(to: url)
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
