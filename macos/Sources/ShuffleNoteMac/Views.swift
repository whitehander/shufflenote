import AppKit
import Carbon.HIToolbox
import SwiftUI

private enum DesktopLayout {
  static let noteListDefaultWidth: CGFloat = 282
  static let noteListMinWidth: CGFloat = 238
  static let noteListMaxWidth: CGFloat = 390
  static let mainHeaderHeight: CGFloat = 54
  static let noteListBottomBarHeight: CGFloat = 48
  static let editorContentHorizontalInset: CGFloat = 22
  static let editorContentVerticalInset: CGFloat = 18
  static let editorPlaceholderHorizontalInset: CGFloat = 26
  static let editorPlaceholderVerticalInset: CGFloat = 20
}

struct MainView: View {
  @ObservedObject var store: NoteStore
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  let quickInputController: QuickInputController

  var body: some View {
    OrganizerView(
      store: store,
      preferences: preferences,
      cloudSyncController: cloudSyncController,
      quickInputController: quickInputController
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .font(.system(size: 13))
    .background(Color(nsColor: .windowBackgroundColor))
  }
}

struct OrganizerView: View {
  @ObservedObject var store: NoteStore
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  let quickInputController: QuickInputController

  @State private var searchText = ""
  @State private var sortKey: NoteSortKey = .recent
  @State private var selectedNoteID: String?
  @State private var draftContent = ""
  @State private var autosaveTask: DispatchWorkItem?
  @State private var settingsVisible = false
  @State private var noteListWidth = DesktopLayout.noteListDefaultWidth
  @State private var noteListFocusNonce = 0
  @State private var editorFocusNonce = 0

  private var filteredNotes: [Note] {
    let searched = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? store.notes
      : store.notes.filter { $0.content.localizedCaseInsensitiveContains(searchText) }

    return searched.sorted { first, second in
      switch sortKey {
      case .recent:
        first.updatedAt > second.updatedAt
      case .oldest:
        first.updatedAt < second.updatedAt
      case .likes:
        first.likeScore > second.likeScore
      case .length:
        first.characterCount > second.characterCount
      }
    }
  }

  private var selectedNote: Note? {
    if let selectedNoteID, let note = store.notes.first(where: { $0.id == selectedNoteID }) {
      return note
    }
    return filteredNotes.first
  }

  private var draftCounts: TextCounts {
    createCounts(for: draftContent)
  }

  private var presentation: ScratchBoardPresentation {
    ScratchBoardPresentation.make(
      visibleNotes: filteredNotes,
      totalNotes: store.notes.count,
      selectedNote: selectedNote,
      draftContent: draftContent,
      searchText: searchText
    )
  }

  var body: some View {
    HStack(spacing: 0) {
      NoteListPane(
        notes: filteredNotes,
        selectedNoteID: selectedNoteID,
        focusNonce: noteListFocusNonce,
        presentation: presentation,
        searchText: $searchText,
        sortKey: $sortKey,
        settingsVisible: $settingsVisible,
        preferences: preferences,
        cloudSyncController: cloudSyncController,
        createNote: createBlankNote,
        deleteSelectedNote: deleteSelectedNote,
        deleteNote: deleteNote,
        selectNote: selectNoteFromList,
        openQuickInput: { note in
          quickInputController.show(note: note)
        }
      )
      .frame(width: noteListWidth)

      PaneResizeHandle(
        width: $noteListWidth,
        range: DesktopLayout.noteListMinWidth...DesktopLayout.noteListMaxWidth
      )

      EditorPane(
        note: selectedNote,
        draftContent: $draftContent,
        counts: draftCounts,
        presentation: presentation,
        focusNonce: editorFocusNonce,
        deleteAction: deleteSelectedNote
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .onAppear(perform: selectInitialNote)
    .onChange(of: draftContent) { _ in
      scheduleAutosave()
    }
    .onReceive(NotificationCenter.default.publisher(for: .cloudSyncWillBegin)) { _ in
      saveDraftNow()
    }
    .onReceive(store.$notes) { _ in
      refreshDraftFromStoreIfSafe()
    }
    .onDisappear {
      saveDraftNow()
      autosaveTask?.cancel()
    }
    .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { _ in
      settingsVisible = true
    }
    .onReceive(NotificationCenter.default.publisher(for: .createNewNote)) { _ in
      createBlankNoteAndFocusEditor()
    }
  }

  private func selectInitialNote() {
    guard selectedNoteID == nil else {
      return
    }
    if let first = filteredNotes.first {
      selectNote(first)
    }
  }

  private func selectNote(_ note: Note, savingCurrentDraft: Bool = true) {
    if savingCurrentDraft {
      saveDraftNow()
    }
    selectedNoteID = note.id
    draftContent = note.content
  }

  private func selectNoteFromList(_ note: Note) {
    selectNote(note)
    noteListFocusNonce += 1
  }

  private func createBlankNote() {
    saveDraftNow()
    guard let note = store.createBlankNote() else {
      return
    }
    selectNote(note, savingCurrentDraft: false)
    focusEditor()
  }

  private func createBlankNoteAndFocusEditor() {
    createBlankNote()
  }

  private func deleteSelectedNote() {
    guard let note = selectedNote else {
      return
    }
    deleteNoteAndSelectReplacement(note)
  }

  private func deleteNote(_ note: Note) {
    deleteNoteAndSelectReplacement(note)
  }

  private func deleteNoteAndSelectReplacement(_ note: Note) {
    let deletingSelectedNote = note.id == selectedNote?.id
    let replacement = replacementAfterDeleting(note)
    if deletingSelectedNote {
      autosaveTask?.cancel()
    }

    store.deleteNote(id: note.id)

    guard deletingSelectedNote else {
      return
    }

    autosaveTask?.cancel()
    if let replacement {
      selectNoteAfterDeletion(replacement)
      return
    }

    createBlankNoteFromDeletion()
  }

  private func replacementAfterDeleting(_ note: Note) -> Note? {
    guard let deletedIndex = filteredNotes.firstIndex(where: { $0.id == note.id }) else {
      return nil
    }
    let nextIndex = filteredNotes.index(after: deletedIndex)
    guard nextIndex < filteredNotes.endIndex else {
      return nil
    }
    return filteredNotes[nextIndex]
  }

  private func createBlankNoteFromDeletion() {
    selectedNoteID = nil
    draftContent = ""
    guard let note = store.createBlankNote() else {
      return
    }
    selectNote(note, savingCurrentDraft: false)
    noteListFocusNonce += 1
  }

  private func selectNoteAfterDeletion(_ note: Note) {
    selectNote(note, savingCurrentDraft: false)
    noteListFocusNonce += 1
  }

  private func focusEditor() {
    editorFocusNonce += 1
  }

  private func scheduleAutosave() {
    guard let note = selectedNote, note.content != draftContent else {
      return
    }

    autosaveTask?.cancel()
    let noteID = note.id
    let content = draftContent
    let task = DispatchWorkItem {
      store.updateNote(id: noteID, content: content)
      autosaveTask = nil
    }
    autosaveTask = task
    DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task)
  }

  private func saveDraftNow() {
    autosaveTask?.cancel()
    autosaveTask = nil
    guard let note = selectedNote, note.content != draftContent else {
      return
    }
    store.updateNote(id: note.id, content: draftContent)
  }

  private func refreshDraftFromStoreIfSafe() {
    guard autosaveTask == nil, let note = selectedNote, note.content != draftContent else {
      return
    }
    draftContent = note.content
  }
}

struct NoteListPane: View {
  let notes: [Note]
  let selectedNoteID: String?
  let focusNonce: Int
  let presentation: ScratchBoardPresentation
  @Binding var searchText: String
  @Binding var sortKey: NoteSortKey
  @Binding var settingsVisible: Bool
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  let createNote: () -> Void
  let deleteSelectedNote: () -> Void
  let deleteNote: (Note) -> Void
  let selectNote: (Note) -> Void
  let openQuickInput: (Note) -> Void

  var body: some View {
    VStack(spacing: 0) {
      NoteListToolbar(
        searchText: $searchText,
        sortKey: $sortKey
      )

      Divider()

      ScrollView {
        LazyVStack(spacing: 0) {
          if notes.isEmpty {
            EmptyListView(presentation: presentation)
          } else {
            ForEach(notes) { note in
              NoteListRow(
                note: note,
                selected: note.id == selectedNoteID
              )
              .contentShape(Rectangle())
              .onTapGesture {
                selectNote(note)
              }
              .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                  selectNote(note)
                  openQuickInput(note)
                }
              )
              .contextMenu {
                Button(role: .destructive) {
                  deleteNote(note)
                } label: {
                  Label("삭제", systemImage: "trash")
                }
              }
            }
          }
        }
      }

      Divider()

      NoteListBottomBar(
        presentation: presentation,
        settingsVisible: $settingsVisible,
        preferences: preferences,
        cloudSyncController: cloudSyncController,
        createNote: createNote
      )
    }
    .background(.bar)
    .background(
      NoteListKeyboardHandler(
        focusNonce: focusNonce,
        onDelete: deleteSelectedNote
      )
    )
  }
}

struct NoteListToolbar: View {
  @Binding var searchText: String
  @Binding var sortKey: NoteSortKey

  var body: some View {
    HStack(spacing: 8) {
      TextField("검색", text: $searchText)
        .textFieldStyle(.plain)
        .font(.system(size: 12))
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
        )

      SortMenu(sortKey: $sortKey)
    }
    .padding(.horizontal, 10)
    .frame(height: DesktopLayout.mainHeaderHeight)
  }
}

struct NoteListBottomBar: View {
  let presentation: ScratchBoardPresentation
  @Binding var settingsVisible: Bool
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  let createNote: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      Button(action: createNote) {
        Image(systemName: "square.and.pencil")
          .font(.system(size: 13, weight: .semibold))
      }
      .buttonStyle(ToolbarIconButtonStyle())
      .help("새 노트")

      Spacer()

      Text(presentation.visibleCountLabel)
        .font(.caption2.weight(.bold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(.thinMaterial, in: Capsule())

      Button {
        settingsVisible.toggle()
      } label: {
        Image(systemName: "gearshape")
          .font(.system(size: 14, weight: .semibold))
      }
      .buttonStyle(ToolbarIconButtonStyle())
      .sheet(isPresented: $settingsVisible) {
        SettingsModalView(preferences: preferences, cloudSyncController: cloudSyncController)
          .frame(width: 440)
      }
      .help("설정")
    }
    .padding(.horizontal, 10)
    .frame(height: DesktopLayout.noteListBottomBarHeight)
  }
}

struct SortMenu: View {
  @Binding var sortKey: NoteSortKey

  var body: some View {
    Menu {
      ForEach(NoteSortKey.allCases) { option in
        Button {
          sortKey = option
        } label: {
          if option == sortKey {
            Label(option.label, systemImage: "checkmark")
          } else {
            Text(option.label)
          }
        }
      }
    } label: {
      HStack(spacing: 5) {
        Text(sortKey.label)
          .lineLimit(1)
        Image(systemName: "chevron.down")
          .font(.system(size: 10, weight: .bold))
      }
      .font(.system(size: 11, weight: .bold))
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .help("정렬")
  }
}

struct NoteListRow: View {
  let note: Note
  let selected: Bool

  private var title: String {
    let firstLine = textLines.first

    return firstLine?.isEmpty == false ? firstLine! : ""
  }

  private var titleForLayout: String {
    title.isEmpty ? " " : title
  }

  private var preview: String {
    textLines.dropFirst().prefix(2).joined(separator: "\n")
  }

  private var previewForLayout: String {
    preview.isEmpty ? "\n" : preview
  }

  private var metadata: String {
    "\(formatTimestamp(note.updatedAt)) · \(note.characterCount)자"
  }

  private var textLines: [String] {
    note.content
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .map(markdownListPreviewLine)
      .filter { !$0.isEmpty }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: CGFloat(NoteListRowLayoutMetrics.metadataTopSpacing)) {
      VStack(alignment: .leading, spacing: CGFloat(NoteListRowLayoutMetrics.titlePreviewSpacing)) {
        HStack(spacing: 6) {
          Text(titleForLayout)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(title.isEmpty ? .clear : .primary)
            .lineLimit(1)

          Spacer()

          if note.likeScore > 0 {
            Label("\(note.likeScore)", systemImage: "heart.fill")
              .labelStyle(.titleAndIcon)
              .font(.caption2.weight(.bold))
              .foregroundStyle(Color.accentColor)
          }
        }
        .frame(height: CGFloat(NoteListRowLayoutMetrics.titleHeight), alignment: .center)

        Text(previewForLayout)
          .font(.system(size: 11))
          .foregroundStyle(preview.isEmpty ? .clear : .secondary)
          .lineLimit(2)
          .frame(height: CGFloat(NoteListRowLayoutMetrics.previewHeight), alignment: .topLeading)
      }
      .frame(height: CGFloat(NoteListRowLayoutMetrics.textBlockHeight), alignment: .topLeading)

      Text(metadata)
        .font(.caption2.weight(.medium))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
        .frame(height: CGFloat(NoteListRowLayoutMetrics.metadataHeight), alignment: .topLeading)
    }
    .frame(height: CGFloat(NoteListRowLayoutMetrics.contentHeight), alignment: .topLeading)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .padding(.horizontal, CGFloat(NoteListRowLayoutMetrics.horizontalPadding))
    .padding(.top, CGFloat(NoteListRowLayoutMetrics.topPadding))
    .padding(.bottom, CGFloat(NoteListRowLayoutMetrics.bottomPadding))
    .background(selected ? Color.accentColor.opacity(0.16) : Color.clear)
    .padding(CGFloat(NoteListRowSelectionMetrics.edgeInset))
    .overlay(alignment: .bottom) {
      Divider()
        .padding(.leading, 14)
    }
  }
}

func markdownListPreviewLine(_ line: String) -> String {
  if line.hasPrefix("- ") || line.hasPrefix("* ") {
    return "• \(line.dropFirst(2))"
  }

  return line
}

struct PaneResizeHandle: View {
  @Binding var width: CGFloat
  let range: ClosedRange<CGFloat>
  @State private var isHovering = false

  var body: some View {
    ZStack {
      Rectangle()
        .fill(Color.clear)
        .frame(width: 9)

      Rectangle()
        .fill(isHovering ? Color.accentColor.opacity(0.55) : Color(nsColor: .separatorColor))
        .frame(width: isHovering ? 3 : 1)
    }
    .overlay(
      PaneResizeHandleInteraction(
        width: $width,
        range: range,
        isHovering: $isHovering
      )
    )
  }
}

struct PaneResizeHandleInteraction: NSViewRepresentable {
  @Binding var width: CGFloat
  let range: ClosedRange<CGFloat>
  @Binding var isHovering: Bool

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> PaneResizeHandleView {
    PaneResizeHandleView()
  }

  func updateNSView(_ view: PaneResizeHandleView, context: Context) {
    let widthBinding = $width
    let hoveringBinding = $isHovering
    let range = range

    view.onHover = { hovering in
      hoveringBinding.wrappedValue = hovering
    }
    view.onDragBegan = {
      context.coordinator.startingWidth = widthBinding.wrappedValue
    }
    view.onDragChanged = { translation in
      let baseWidth = context.coordinator.startingWidth ?? widthBinding.wrappedValue
      let nextWidth = min(max(baseWidth + translation, range.lowerBound), range.upperBound)
      context.coordinator.pendingWidth = nextWidth
      let now = Date.timeIntervalSinceReferenceDate
      guard now - context.coordinator.lastWidthUpdate >= 1.0 / 60.0 else {
        return
      }
      context.coordinator.lastWidthUpdate = now
      widthBinding.wrappedValue = nextWidth
    }
    view.onDragEnded = {
      if let pendingWidth = context.coordinator.pendingWidth {
        widthBinding.wrappedValue = pendingWidth
      }
      context.coordinator.pendingWidth = nil
      context.coordinator.startingWidth = nil
    }
  }

  final class Coordinator {
    var startingWidth: CGFloat?
    var pendingWidth: CGFloat?
    var lastWidthUpdate = 0.0
  }
}

final class PaneResizeHandleView: NSView {
  var onHover: ((Bool) -> Void)?
  var onDragBegan: (() -> Void)?
  var onDragChanged: ((CGFloat) -> Void)?
  var onDragEnded: (() -> Void)?
  private var dragStartX: CGFloat?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(
      NSTrackingArea(
        rect: bounds,
        options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
        owner: self,
        userInfo: nil
      )
    )
  }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .resizeLeftRight)
  }

  override func mouseEntered(with event: NSEvent) {
    onHover?(true)
    NSCursor.resizeLeftRight.set()
  }

  override func mouseExited(with event: NSEvent) {
    onHover?(false)
  }

  override func cursorUpdate(with event: NSEvent) {
    NSCursor.resizeLeftRight.set()
  }

  override func mouseDown(with event: NSEvent) {
    dragStartX = event.locationInWindow.x
    onDragBegan?()
  }

  override func mouseDragged(with event: NSEvent) {
    guard let dragStartX else {
      return
    }
    onDragChanged?(event.locationInWindow.x - dragStartX)
  }

  override func mouseUp(with event: NSEvent) {
    dragStartX = nil
    onDragEnded?()
  }
}

struct NoteListKeyboardHandler: NSViewRepresentable {
  let focusNonce: Int
  let onDelete: () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> NoteListKeyHandlingView {
    let view = NoteListKeyHandlingView()
    view.onDelete = onDelete
    return view
  }

  func updateNSView(_ view: NoteListKeyHandlingView, context: Context) {
    view.onDelete = onDelete

    guard context.coordinator.lastFocusNonce != focusNonce else {
      return
    }
    context.coordinator.lastFocusNonce = focusNonce

    DispatchQueue.main.async {
      view.window?.makeFirstResponder(view)
    }
  }

  final class Coordinator {
    var lastFocusNonce = 0
  }
}

final class NoteListKeyHandlingView: NSView {
  var onDelete: (() -> Void)?

  override var acceptsFirstResponder: Bool {
    true
  }

  override func keyDown(with event: NSEvent) {
    switch Int(event.keyCode) {
    case kVK_Delete, kVK_ForwardDelete:
      onDelete?()
    default:
      super.keyDown(with: event)
    }
  }
}

struct EmptyListView: View {
  let presentation: ScratchBoardPresentation

  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "tray")
        .font(.system(size: 22, weight: .semibold))
      Text(presentation.emptyListTitle)
        .font(.callout.weight(.semibold))
      Text(presentation.emptyListMessage)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 18)
    .padding(.top, 120)
  }
}

struct EditorPane: View {
  let note: Note?
  @Binding var draftContent: String
  let counts: TextCounts
  let presentation: ScratchBoardPresentation
  let focusNonce: Int
  let deleteAction: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          Text(presentation.selectedTitle)
            .font(.system(size: 19, weight: .bold, design: .rounded))
            .lineLimit(1)
          Text(presentation.selectedMetadataLabel)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }

        Spacer()

        Button(role: .destructive, action: deleteAction) {
          Image(systemName: "trash")
            .font(.system(size: 14, weight: .semibold))
        }
        .buttonStyle(ToolbarIconButtonStyle())
        .disabled(note == nil)
        .help("노트 삭제")
      }
      .padding(.horizontal, 18)
      .frame(height: DesktopLayout.mainHeaderHeight)

      Divider()

      if note != nil {
        ZStack(alignment: .topLeading) {
          CurrentLineTextEditor(
            text: $draftContent,
            fontSize: 16,
            contentInsets: NSSize(
              width: DesktopLayout.editorContentHorizontalInset,
              height: DesktopLayout.editorContentVerticalInset
            ),
            focusTrigger: focusNonce
          )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

          if !presentation.editorPlaceholder.isEmpty {
            Text(presentation.editorPlaceholder)
              .font(.system(size: 16))
              .foregroundStyle(.tertiary)
              .padding(.horizontal, DesktopLayout.editorPlaceholderHorizontalInset)
              .padding(.vertical, DesktopLayout.editorPlaceholderVerticalInset)
              .allowsHitTesting(false)
          }

          VStack {
            Spacer()
            HStack {
              Spacer()
              Text("\(counts.characters)자 · \(counts.words)단어")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.thinMaterial, in: Capsule())
                .padding(18)
            }
          }
        }
        .background(Color(nsColor: .textBackgroundColor))
      } else {
        VStack(spacing: 12) {
          Image(systemName: "square.and.pencil")
            .font(.system(size: 30, weight: .semibold))
          Text(presentation.editorPlaceholder)
            .font(.callout.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(Color(nsColor: .textBackgroundColor))
  }
}

struct SettingsModalView: View {
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  @Environment(\.dismiss) private var dismiss

  private var syncStatusText: String {
    if cloudSyncController.syncing {
      return "iCloud와 동기화 중..."
    }

    if let lastError = cloudSyncController.lastError {
      return "오류: \(lastError)"
    }

    if let lastSyncedAt = cloudSyncController.lastSyncedAt {
      return "마지막 동기화 \(formatSyncTimestamp(lastSyncedAt))"
    }

    return preferences.iCloudSyncEnabled
      ? "켜짐 - 10초마다 자동 동기화"
      : "꺼짐 - 눌러서 자동 동기화 켜기"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack {
        Text("설정")
          .font(.headline.weight(.bold))

        Spacer()

        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 12, weight: .bold))
        }
        .buttonStyle(ToolbarIconButtonStyle())
        .help("닫기")
      }

      VStack(alignment: .leading, spacing: 10) {
        Text("전역 단축키")
          .font(.subheadline.weight(.semibold))
        HotKeySettingsRow(
          title: "메인 윈도우 보기/가리기",
          hotKey: $preferences.showMainWindowHotKey
        )
        HotKeySettingsRow(
          title: "빠른 입력 창 토글 및 포커스",
          hotKey: $preferences.toggleQuickInputHotKey
        )
      }

      Divider()

      VStack(alignment: .leading, spacing: 12) {
        Text("iCloud 동기화")
          .font(.subheadline.weight(.semibold))

        Toggle("iCloud 동기화", isOn: $preferences.iCloudSyncEnabled)
          .toggleStyle(.switch)

        HStack(spacing: 10) {
          Label(syncStatusText, systemImage: preferences.iCloudSyncEnabled ? "icloud.fill" : "icloud.slash")
            .font(.caption)
            .foregroundStyle(cloudSyncController.lastError == nil ? Color.secondary : Color.red)
            .lineLimit(2)

          Spacer()

          Button {
            cloudSyncController.syncNow()
          } label: {
            Label("지금 동기화", systemImage: "arrow.triangle.2.circlepath")
          }
          .disabled(!preferences.iCloudSyncEnabled || cloudSyncController.syncing)
        }
      }

      Divider()

      VStack(alignment: .leading, spacing: 12) {
        Text("시스템")
          .font(.subheadline.weight(.semibold))

        Toggle("로그인 시 자동 실행", isOn: $preferences.launchAtLoginEnabled)
          .toggleStyle(.switch)

        Toggle("자동 실행 때 메인 윈도우 표시", isOn: $preferences.showMainWindowAtLoginLaunch)
          .toggleStyle(.switch)
          .disabled(!preferences.launchAtLoginEnabled)
      }

      Divider()

      VStack(alignment: .leading, spacing: 12) {
        Text("빠른 입력 닫기 동작")
          .font(.subheadline.weight(.semibold))

        Picker("다시 눌렀을 때", selection: $preferences.quickCloseMode) {
          ForEach(QuickCloseMode.allCases) { mode in
            Text(mode.label).tag(mode)
          }
        }
        .pickerStyle(.radioGroup)

        Text(preferences.quickCloseMode.description)
          .font(.caption)
          .foregroundStyle(.secondary)

        DelayInputRow(preferences: preferences)
      }
    }
    .padding(22)
  }
}

struct HotKeySettingsRow: View {
  let title: String
  @Binding var hotKey: GlobalHotKey

  var body: some View {
    HStack(spacing: 12) {
      Text(title)
        .font(.callout.weight(.semibold))
      Spacer()
      ShortcutRecorder(hotKey: $hotKey)
        .frame(width: 118, height: 28)
    }
  }
}

struct ShortcutRecorder: NSViewRepresentable {
  @Binding var hotKey: GlobalHotKey

  func makeNSView(context: Context) -> HotKeyRecorderButton {
    let button = HotKeyRecorderButton()
    button.hotKey = hotKey
    button.onChange = { hotKey in
      self.hotKey = hotKey
    }
    return button
  }

  func updateNSView(_ button: HotKeyRecorderButton, context: Context) {
    button.hotKey = hotKey
    button.onChange = { hotKey in
      self.hotKey = hotKey
    }
  }
}

final class HotKeyRecorderButton: NSButton {
  var hotKey = GlobalHotKey.defaultToggleQuickInput {
    didSet {
      updateTitle()
    }
  }

  var onChange: ((GlobalHotKey) -> Void)?
  private var isRecording = false

  override var acceptsFirstResponder: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    bezelStyle = .rounded
    setButtonType(.momentaryPushIn)
    font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
    target = self
    action = #selector(beginRecording)
    updateTitle()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  @objc private func beginRecording() {
    isRecording = true
    window?.makeFirstResponder(self)
    updateTitle()
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == UInt16(kVK_Escape) {
      isRecording = false
      updateTitle()
      return
    }

    guard let newHotKey = GlobalHotKey(event: event) else {
      title = "조합키 필요"
      NSSound.beep()
      return
    }

    hotKey = newHotKey
    isRecording = false
    onChange?(newHotKey)
    updateTitle()
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard isRecording else {
      return super.performKeyEquivalent(with: event)
    }

    keyDown(with: event)
    return true
  }

  private func updateTitle() {
    title = isRecording ? "입력 중..." : hotKey.displayString
  }
}

struct DelayInputRow: View {
  @ObservedObject var preferences: AppPreferences

  private var delayMinutes: Binding<Int> {
    Binding(
      get: {
        Int(preferences.quickReopenDelaySeconds) / 60
      },
      set: { newValue in
        updateDelay(minutes: newValue, seconds: delaySecondsValue)
      }
    )
  }

  private var delaySeconds: Binding<Int> {
    Binding(
      get: {
        delaySecondsValue
      },
      set: { newValue in
        updateDelay(minutes: delayMinutesValue, seconds: newValue)
      }
    )
  }

  private var delayMinutesValue: Int {
    Int(preferences.quickReopenDelaySeconds) / 60
  }

  private var delaySecondsValue: Int {
    Int(preferences.quickReopenDelaySeconds) % 60
  }

  var body: some View {
    HStack(spacing: 8) {
      Text("지연")
      DelayNumberField(value: delayMinutes, disabled: preferences.quickCloseMode != .delayed)
      Text("분")
      DelayNumberField(value: delaySeconds, disabled: preferences.quickCloseMode != .delayed)
      Text("초")
    }
  }

  private func updateDelay(minutes: Int, seconds: Int) {
    let clampedMinutes = min(max(minutes, 0), 999)
    let clampedSeconds = min(max(seconds, 0), 59)
    preferences.quickReopenDelaySeconds = Double(max(1, clampedMinutes * 60 + clampedSeconds))
  }
}

struct DelayNumberField: View {
  @Binding var value: Int
  let disabled: Bool

  var body: some View {
    TextField("", value: $value, format: .number)
      .textFieldStyle(.roundedBorder)
      .font(.callout.monospacedDigit())
      .multilineTextAlignment(.trailing)
      .frame(width: 54)
      .disabled(disabled)
  }
}

struct ToolbarIconButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .frame(width: 30, height: 26)
      .foregroundStyle(configuration.isPressed ? Color.accentColor : Color.primary)
      .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
      .opacity(configuration.isPressed ? 0.75 : 1)
  }
}

struct QuickInputView: View {
  @ObservedObject var draft: QuickInputDraft
  @ObservedObject var preferences: AppPreferences
  let onCommandEnter: () -> Void

  private var counts: TextCounts {
    createCounts(for: draft.content)
  }

  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      CurrentLineTextEditor(
        text: $draft.content,
        fontSize: 15,
        contentInsets: NSSize(width: 18, height: 14),
        focusTrigger: draft.focusNonce,
        moveCursorToEndOnFocus: true,
        onCommandEnter: onCommandEnter
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      Text("\(counts.characters)자 \(counts.words)단어")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.thinMaterial, in: Capsule())
        .padding(12)
    }
    .background(Color(nsColor: .textBackgroundColor))
  }
}
