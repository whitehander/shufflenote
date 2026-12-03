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
  @ObservedObject var editorFlushHandler: MainEditorFlushHandler

  var body: some View {
    OrganizerView(
      store: store,
      preferences: preferences,
      cloudSyncController: cloudSyncController,
      quickInputController: quickInputController,
      editorFlushHandler: editorFlushHandler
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
  @ObservedObject var editorFlushHandler: MainEditorFlushHandler

  @State private var searchText = ""
  @State private var sortKey: NoteSortKey = .recent
  @State private var listSelection = NoteListSelection()
  @State private var selectedNoteID: String?
  @State private var draftContent = ""
  @State private var savedDraftContent = ""
  @State private var draftSessionID: DraftSessionID?
  @State private var settingsVisible = false
  @State private var noteListWidth = DesktopLayout.noteListDefaultWidth
  @State private var noteListFocusNonce = 0
  @State private var editorFocusNonce = 0
  @State private var transitionIntentToken = UUID()
  @State private var isTransitioning = false
  @State private var saveErrorMessage: String?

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
    if let selectedNoteID {
      return store.notes.first(where: { $0.id == selectedNoteID })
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
        store: store,
        notes: filteredNotes,
        selectedNoteIDs: listSelection.selectedIDs,
        focusNonce: noteListFocusNonce,
        presentation: presentation,
        searchText: $searchText,
        sortKey: $sortKey,
        settingsVisible: $settingsVisible,
        preferences: preferences,
        cloudSyncController: cloudSyncController,
        createNote: createBlankNote,
        deleteListSelection: deleteListSelection,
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
        deleteAction: deleteSelectedNote,
        preferences: preferences,
        onAdjustScore: { delta in
          Task {
            guard await saveDraftNow(), let id = selectedNote?.id else { return }
            await store.adjustLikeScore(id: id, delta: delta)
          }
        }
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .disabled(editorFlushHandler.isFlushing || isTransitioning)
    .onAppear {
      editorFlushHandler.register { await flushDraftForLifecycle() }
      selectInitialNote()
    }
    .onChange(of: draftContent) { newValue in
      guard let draftSessionID else { return }
      store.updateDraft(newValue, sessionID: draftSessionID)
    }
    .onChange(of: store.notes) { _ in
      refreshSelectionAndDraftFromStoreIfSafe()
    }
    .onChange(of: searchText) { _ in
      reconcileListSelection()
    }
    .onChange(of: sortKey) { _ in
      reconcileListSelection()
    }
    .onDisappear {
      Task { _ = await flushDraftForLifecycle() }
      editorFlushHandler.unregister()
    }
    .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { _ in
      settingsVisible = true
    }
    .onReceive(NotificationCenter.default.publisher(for: .createNewNote)) { _ in
      createBlankNoteAndFocusEditor()
    }
    .alert("편집 저장 충돌", isPresented: Binding(
      get: { saveErrorMessage != nil },
      set: { if !$0 { saveErrorMessage = nil } }
    )) {
      if saveErrorMessage?.contains("다른 편집창") == true {
        Button("새 노트로 보존 후 최신 내용 불러오기") { preserveDraftAfterConflict() }
      }
      Button("닫기", role: .cancel) { saveErrorMessage = nil }
    } message: {
      Text(saveErrorMessage ?? "메모를 저장하지 못했습니다.")
    }
  }

  private func selectInitialNote() {
    guard selectedNoteID == nil else {
      return
    }
    if let first = filteredNotes.first {
      listSelection.selectOnly(first.id)
      selectNote(first)
    }
  }

  private func selectNote(_ note: Note, savingCurrentDraft: Bool = true) {
    if selectedNoteID == note.id {
      return
    }
    let token = beginTransition()
    Task { @MainActor in
      defer { finishTransition(token) }
      if savingCurrentDraft, !(await saveDraftNow()) { return }
      guard token == transitionIntentToken else { return }
      selectNoteNow(note)
    }
  }

  private func selectNoteNow(_ note: Note) {
    if let draftSessionID { store.unregisterDraft(draftSessionID) }
    selectedNoteID = note.id
    savedDraftContent = note.content
    draftContent = note.content
    draftSessionID = store.session(for: note)
  }

  private func selectNoteFromList(_ note: Note, intent: NoteListSelectionIntent) {
    let visibleIDs = filteredNotes.map(\.id)
    guard let noteIDToOpen = listSelection.apply(id: note.id, intent: intent, visibleIDs: visibleIDs) else {
      noteListFocusNonce += 1
      return
    }

    guard noteIDToOpen != selectedNoteID else {
      noteListFocusNonce += 1
      return
    }

    let token = beginTransition()
    Task { @MainActor in
      defer { finishTransition(token) }
      guard await saveDraftNow(), let noteToOpen = store.notes.first(where: { $0.id == noteIDToOpen }) else {
        reconcileListSelection()
        noteListFocusNonce += 1
        return
      }
      guard token == transitionIntentToken else { return }
      selectNoteNow(noteToOpen)
      noteListFocusNonce += 1
    }
  }

  private func createBlankNote() {
    let token = beginTransition()
    Task { @MainActor in
      defer { finishTransition(token) }
      guard await saveDraftNow(), token == transitionIntentToken,
            let note = await store.createBlankNote(), token == transitionIntentToken else { return }
      listSelection.selectOnly(note.id)
      selectNoteNow(note)
      focusEditor()
    }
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

  private func deleteListSelection() {
    Task { @MainActor in await deleteListSelectionAsync() }
  }

  private func deleteListSelectionAsync() async {
    let token = beginTransition()
    defer { finishTransition(token) }
    let selectedIDs = listSelection.selectedIDs
    let notesToDelete = filteredNotes.filter { selectedIDs.contains($0.id) }
    guard !notesToDelete.isEmpty else {
      return
    }

    let requestedDeletedIDs = Set(notesToDelete.map(\.id))
    let deletingSelectedNote = selectedNoteID.map(requestedDeletedIDs.contains) ?? false
    let replacement = replacementAfterDeleting(notesToDelete, from: filteredNotes)
    if deletingSelectedNote {
      guard await saveDraftNow() else { return }
      guard token == transitionIntentToken else { return }
    }

    var deletedNoteIDs = Set<String>()
    for note in notesToDelete {
      if await store.deleteNote(id: note.id) { deletedNoteIDs.insert(note.id) }
      if token != transitionIntentToken { return }
    }
    if deletingSelectedNote, !deletedNoteIDs.contains(selectedNoteID ?? "") { return }

    let actualDeletedIDs = listSelection.reconcileAfterDeletions(
      expectedDeletedIDs: deletedNoteIDs,
      remainingStoreIDs: Set(store.notes.map(\.id)),
      visibleIDs: filteredNotes.map(\.id),
      replacementID: replacement?.id
    )

    guard deletingSelectedNote, actualDeletedIDs.contains(selectedNoteID ?? "") else {
      return
    }

    if let replacementID = replacement?.id,
       let replacement = store.notes.first(where: { $0.id == replacementID }) {
      selectNoteAfterDeletion(replacement)
    } else {
      await createBlankNoteFromDeletion()
    }
  }

  private func deleteNote(_ note: Note) {
    deleteNoteAndSelectReplacement(note)
  }

  private func deleteNoteAndSelectReplacement(_ note: Note) {
    Task { @MainActor in await deleteNoteAndSelectReplacementAsync(note) }
  }

  private func deleteNoteAndSelectReplacementAsync(_ note: Note) async {
    let token = beginTransition()
    defer { finishTransition(token) }
    let deletingSelectedNote = note.id == selectedNote?.id
    let replacement = replacementAfterDeleting(note)
    let replacementID = replacement?.id
    if deletingSelectedNote {
      guard await saveDraftNow() else { return }
      guard token == transitionIntentToken else { return }
    }

    guard await store.deleteNote(id: note.id) else { return }
    guard token == transitionIntentToken else { return }

    let deletionSucceeded = listSelection.reconcileAfterDeletion(
      deletedID: note.id,
      remainingStoreIDs: Set(store.notes.map(\.id)),
      visibleIDs: filteredNotes.map(\.id),
      replacementID: replacementID
    )

    guard deletionSucceeded else {
      return
    }

    guard deletingSelectedNote else {
      return
    }

    if let replacementID,
       let replacement = store.notes.first(where: { $0.id == replacementID }) {
      selectNoteAfterDeletion(replacement)
      return
    }

    await createBlankNoteFromDeletion()
  }

  private func replacementAfterDeleting(_ note: Note) -> Note? {
    NoteDeletionSelection.replacement(in: filteredNotes, deleting: note)
  }

  private func replacementAfterDeleting(_ notes: [Note], from visibleNotes: [Note]) -> Note? {
    let deletedIDs = Set(notes.map(\.id))
    let selectedIndex = selectedNoteID.flatMap { id in
      visibleNotes.firstIndex(where: { $0.id == id })
    }

    if let selectedIndex {
      let followingNotes = visibleNotes.dropFirst(selectedIndex + 1)
      if let followingNote = followingNotes.first(where: { !deletedIDs.contains($0.id) }) {
        return followingNote
      }
    }

    return visibleNotes.first { !deletedIDs.contains($0.id) }
  }

  private func createBlankNoteFromDeletion() async {
    selectedNoteID = nil
    savedDraftContent = ""
    draftContent = ""
    if let draftSessionID { store.unregisterDraft(draftSessionID); self.draftSessionID = nil }
    guard let note = await store.createBlankNote() else { return }
    listSelection.selectOnly(note.id)
    selectNoteNow(note)
    noteListFocusNonce += 1
  }

  private func selectNoteAfterDeletion(_ note: Note) {
    selectNoteNow(note)
    noteListFocusNonce += 1
  }

  private func focusEditor() {
    editorFocusNonce += 1
  }

  @discardableResult
  private func saveDraftNow() async -> Bool {
    guard let draftSessionID else { return selectedNoteID == nil }
    guard await store.flushDraft(draftSessionID) else {
      saveErrorMessage = store.syncBridgeError ?? "메모 초안을 저장하지 못했습니다."
      return false
    }
    if let session = store.autosaveController.sessions[draftSessionID] {
      if session.conflict != .none {
        saveErrorMessage = session.conflict == .deleted
          ? "다른 편집창에서 원본 메모가 삭제되었습니다. 초안을 새 메모로 보존할 수 있습니다."
          : "다른 편집창에서 원본 메모가 변경되었습니다. 초안을 새 메모로 보존할 수 있습니다."
        return false
      }
      savedDraftContent = session.baseContent
    }
    return true
  }

  private func flushDraftForLifecycle() async -> Bool {
    await saveDraftNow()
  }

  private func preserveDraftAfterConflict() {
    let token = beginTransition()
    Task { @MainActor in
      defer { finishTransition(token) }
      guard let originalID = selectedNoteID,
            let preserved = await store.preserveDraftAsNewNote(content: draftContent) else {
        saveErrorMessage = "초안을 새 메모로 저장하지 못했습니다. 초안은 편집창에 남아 있습니다."
        return
      }
      guard token == transitionIntentToken else { return }
      if let latest = store.fetchNote(id: originalID) {
        listSelection.selectOnly(latest.id)
        selectNoteNow(latest)
      } else {
        listSelection.selectOnly(preserved.id)
        selectNoteNow(preserved)
      }
      saveErrorMessage = nil
    }
  }

  private func beginTransition() -> UUID {
    let token = UUID()
    transitionIntentToken = token
    isTransitioning = true
    return token
  }

  private func finishTransition(_ token: UUID) {
    if transitionIntentToken == token { isTransitioning = false }
  }

  private func refreshSelectionAndDraftFromStoreIfSafe() {
    reconcileListSelection()

    if selectedNoteID == nil, let first = filteredNotes.first {
      listSelection.selectOnly(first.id)
      selectNote(first, savingCurrentDraft: false)
      return
    }

    if let selectedNoteID, !store.notes.contains(where: { $0.id == selectedNoteID }) {
      guard draftContent.utf8.elementsEqual(savedDraftContent.utf8) else {
        saveErrorMessage = "다른 편집창에서 내용이 변경되었거나 메모가 삭제되었습니다. 초안을 새 메모로 보존할 수 있습니다."
        return
      }
      if let first = filteredNotes.first {
        if listSelection.selectedIDs.isEmpty {
          listSelection.selectOnly(first.id)
        }
        selectNote(first, savingCurrentDraft: false)
      } else {
        self.selectedNoteID = nil
        savedDraftContent = ""
        draftContent = ""
      }
      return
    }

    if let draftSessionID, let session = store.autosaveController.sessions[draftSessionID] {
      savedDraftContent = session.baseContent
      if session.conflict != .none {
        saveErrorMessage = session.conflict == .deleted
          ? "다른 편집창에서 원본 메모가 삭제되었습니다. 초안을 새 메모로 보존할 수 있습니다."
          : "다른 편집창에서 원본 메모가 변경되었습니다. 초안을 새 메모로 보존할 수 있습니다."
        return
      }
      guard !session.isDirty else { return }
      draftContent = session.draftContent
      saveErrorMessage = nil
      return
    }
    guard draftContent.utf8.elementsEqual(savedDraftContent.utf8), let note = selectedNote,
          !note.content.utf8.elementsEqual(draftContent.utf8) else {
      return
    }
    savedDraftContent = note.content
    draftContent = note.content
  }

  private func reconcileListSelection() {
    listSelection.reconcile(visibleIDs: filteredNotes.map(\.id))
  }
}

struct NoteListPane: View {
  @ObservedObject var store: NoteStore
  let notes: [Note]
  let selectedNoteIDs: Set<String>
  let focusNonce: Int
  let presentation: ScratchBoardPresentation
  @Binding var searchText: String
  @Binding var sortKey: NoteSortKey
  @Binding var settingsVisible: Bool
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  let createNote: () -> Void
  let deleteListSelection: () -> Void
  let deleteNote: (Note) -> Void
  let selectNote: (Note, NoteListSelectionIntent) -> Void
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
                selected: selectedNoteIDs.contains(note.id)
              )
              .contentShape(Rectangle())
              .overlay {
                NoteRowMouseInteraction(
                  noteID: note.id,
                  onClick: { intent in
                    selectNote(note, intent)
                  },
                  onOpenQuickInput: {
                    openQuickInput(note)
                  },
                  onDelete: {
                    if selectedNoteIDs.count > 1, selectedNoteIDs.contains(note.id) {
                      deleteListSelection()
                    } else {
                      deleteNote(note)
                    }
                  }
                )
              }
            }
          }
        }
      }

      Divider()

      NoteListBottomBar(
        store: store,
        presentation: presentation,
        settingsVisible: $settingsVisible,
        preferences: preferences,
        cloudSyncController: cloudSyncController,
        createNote: createNote,
        selectionCount: selectedNoteIDs.count
      )
    }
    .background(.bar)
    .background(
      NoteListKeyboardHandler(
        focusNonce: focusNonce,
        onDelete: deleteListSelection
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
  @ObservedObject var store: NoteStore
  let presentation: ScratchBoardPresentation
  @Binding var settingsVisible: Bool
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  let createNote: () -> Void
  let selectionCount: Int

  private var countLabel: String {
    if selectionCount > 1 {
      return "\(presentation.visibleCountLabel) · \(selectionCount)개 선택"
    }
    return presentation.visibleCountLabel
  }

  var body: some View {
    HStack(spacing: 8) {
      Button(action: createNote) {
        Image(systemName: "square.and.pencil")
          .font(.system(size: 13, weight: .semibold))
      }
      .buttonStyle(ToolbarIconButtonStyle())
      .help("새 노트")

      Spacer()

      Text(countLabel)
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
        SettingsModalView(store: store, preferences: preferences, cloudSyncController: cloudSyncController)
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
    previewLines(note.content, limit: 3)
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
    .accessibilityAddTraits(selected ? .isSelected : [])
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

func previewLines(_ content: String, limit: Int) -> [String] {
  guard limit > 0 else { return [] }
  let source = content as NSString
  var lines: [String] = []
  var location = 0
  while location < source.length, lines.count < limit {
    let lineRange = source.lineRange(for: NSRange(location: location, length: 0))
    let line = source.substring(with: lineRange)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let preview = markdownListPreviewLine(line)
    if !preview.isEmpty { lines.append(preview) }
    location = NSMaxRange(lineRange)
  }
  return lines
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
  @ObservedObject var preferences: AppPreferences
  let onAdjustScore: (Int) -> Void
  @StateObject private var actionController = EditorActionController()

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
        .help("현재 열린 노트 삭제")
      }
      .padding(.horizontal, 18)
      .frame(height: DesktopLayout.mainHeaderHeight)

      Divider()

      if note != nil {
        VStack(spacing: 0) {
          ZStack(alignment: .topLeading) {
          CurrentLineTextEditor(
            text: $draftContent,
            fontSize: 16,
            contentInsets: NSSize(
              width: DesktopLayout.editorContentHorizontalInset,
              height: DesktopLayout.editorContentVerticalInset
            ),
            focusTrigger: focusNonce,
            documentKey: note?.id ?? "empty",
            actionController: actionController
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
          EditorActionBar(controller: actionController, preferences: preferences)
        }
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
    .onAppear {
      actionController.onScore = onAdjustScore
      actionController.canAdjustScore = note != nil
    }
    .onChange(of: note?.id) { newNoteID in
      actionController.onScore = onAdjustScore
      actionController.canAdjustScore = newNoteID != nil
    }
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
  let onScore: (Int) -> Void
  let onBeforeActionClear: () -> Void
  let onActionClearCancelled: () -> Void
  @StateObject private var actionController = EditorActionController()

  private var counts: TextCounts {
    createCounts(for: draft.content)
  }

  var body: some View {
    VStack(spacing: 0) {
      CurrentLineTextEditor(
        text: $draft.content,
        fontSize: 15,
        contentInsets: NSSize(width: 18, height: 14),
        focusTrigger: draft.focusNonce,
        moveCursorToEndOnFocus: true,
        onCommandEnter: onCommandEnter,
        documentKey: draft.documentKey,
        actionController: actionController
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      EditorActionBar(controller: actionController, preferences: preferences)

      Text("\(counts.characters)자 \(counts.words)단어")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.thinMaterial, in: Capsule())
        .padding(12)
    }
    .background(Color(nsColor: .textBackgroundColor))
    .disabled(draft.isTransitioning)
    .onAppear {
      actionController.onScore = onScore
      actionController.onBeforeActionClear = onBeforeActionClear
      actionController.onActionClearCancelled = onActionClearCancelled
      actionController.canAdjustScore = draft.canAdjustScore
    }
    .onChange(of: draft.canAdjustScore) { value in
      actionController.canAdjustScore = value
    }
  }
}
