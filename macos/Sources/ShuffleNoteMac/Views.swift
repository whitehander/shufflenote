import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

private enum DesktopLayout {
  static let noteListDefaultWidth: CGFloat = 224
  static let noteListMinWidth: CGFloat = 180
  static let noteListMaxWidth: CGFloat = 350
  static let mainHeaderHeight: CGFloat = 54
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
  @State private var activeMailbox: NoteMailbox = .inbox
  @State private var selectedNoteID: String?
  @State private var draftContent = ""
  @State private var autosaveTask: DispatchWorkItem?
  @State private var settingsVisible = false
  @State private var noteListWidth = DesktopLayout.noteListDefaultWidth
  @State private var noteListFocusNonce = 0
  @State private var editorFocusNonce = 0

  private var filteredNotes: [Note] {
    let searched = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? store.notes.filter { $0.mailbox == activeMailbox }
      : store.notes.filter { $0.mailbox == activeMailbox && $0.content.localizedCaseInsensitiveContains(searchText) }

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
    OrganizerSelection.noteForDisplay(selectedNoteID: selectedNoteID, filteredNotes: filteredNotes)
  }

  private var selectedDraftNote: Note? {
    OrganizerSelection.noteForDraftPersistence(selectedNoteID: selectedNoteID, notes: store.notes)
  }

  private var draftCounts: TextCounts {
    createCounts(for: draftContent)
  }

  var body: some View {
    HStack(spacing: 0) {
      NoteListPane(
        notes: filteredNotes,
        selectedNoteID: selectedNoteID,
        activeMailbox: $activeMailbox,
        focusNonce: noteListFocusNonce,
        searchText: $searchText,
        sortKey: $sortKey,
        settingsVisible: $settingsVisible,
        preferences: preferences,
        cloudSyncController: cloudSyncController,
        timestampMode: preferences.noteListTimestampMode,
        createNote: createBlankNote,
        deleteSelectedNote: deleteSelectedNote,
        deleteNote: deleteNote,
        moveNote: moveNote,
        permanentlyDeleteNote: permanentlyDeleteNote,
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
        focusNonce: editorFocusNonce,
        archiveAction: archiveSelectedNote,
        restoreAction: restoreSelectedNote,
        deleteAction: deleteSelectedNote,
        permanentlyDeleteAction: permanentlyDeleteSelectedNote
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .onAppear(perform: selectInitialNote)
    .onChange(of: draftContent) { _ in
      scheduleAutosave()
    }
    .onChange(of: activeMailbox) { _ in
      saveDraftNow()
      selectFirstVisibleNote()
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
    activeMailbox = .inbox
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
    deleteNote(note)
  }

  private func deleteNote(_ note: Note) {
    if note.mailbox == .trash {
      permanentlyDeleteNote(note)
      return
    }
    moveNote(note, to: .trash)
  }

  private func archiveSelectedNote() {
    guard let note = selectedNote else {
      return
    }
    moveNote(note, to: .archive)
  }

  private func restoreSelectedNote() {
    guard let note = selectedNote else {
      return
    }
    moveNote(note, to: .inbox)
  }

  private func permanentlyDeleteSelectedNote() {
    guard let note = selectedNote else {
      return
    }
    permanentlyDeleteNote(note)
  }

  private func moveNote(_ note: Note, to mailbox: NoteMailbox) {
    guard note.mailbox != mailbox else {
      return
    }
    let movingSelectedNote = note.id == selectedNote?.id
    let replacement = replacementAfterDeleting(note)
    if movingSelectedNote {
      autosaveTask?.cancel()
      saveDraftNow()
    }

    store.moveNote(id: note.id, to: mailbox)

    guard movingSelectedNote else {
      return
    }

    selectReplacementAfterCurrentMailboxChange(replacement)
  }

  private func permanentlyDeleteNote(_ note: Note) {
    let deletingSelectedNote = note.id == selectedNote?.id
    let replacement = replacementAfterDeleting(note)
    if deletingSelectedNote {
      autosaveTask?.cancel()
    }

    store.permanentlyDeleteNote(id: note.id)

    guard deletingSelectedNote else {
      return
    }

    selectReplacementAfterCurrentMailboxChange(replacement)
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

  private func selectReplacementAfterCurrentMailboxChange(_ replacement: Note?) {
    selectedNoteID = nil
    draftContent = ""
    if let replacement {
      selectNoteAfterDeletion(replacement)
    } else if activeMailbox == .inbox, let note = store.createBlankNote() {
      selectNote(note, savingCurrentDraft: false)
      noteListFocusNonce += 1
    }
  }

  private func selectNoteAfterDeletion(_ note: Note) {
    selectNote(note, savingCurrentDraft: false)
    noteListFocusNonce += 1
  }

  private func focusEditor() {
    editorFocusNonce += 1
  }

  private func scheduleAutosave() {
    guard let note = selectedDraftNote, note.content != draftContent else {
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
    guard let note = selectedDraftNote, note.content != draftContent else {
      return
    }
    store.updateNote(id: note.id, content: draftContent)
  }

  private func refreshDraftFromStoreIfSafe() {
    if selectedDraftNote == nil {
      selectFirstVisibleNote()
      return
    }
    guard autosaveTask == nil, let note = selectedDraftNote, note.content != draftContent else {
      return
    }
    draftContent = note.content
  }

  private func selectFirstVisibleNote() {
    if let first = filteredNotes.first {
      selectNote(first, savingCurrentDraft: false)
      noteListFocusNonce += 1
      return
    }
    selectedNoteID = nil
    draftContent = ""
  }
}

struct NoteListPane: View {
  let notes: [Note]
  let selectedNoteID: String?
  @Binding var activeMailbox: NoteMailbox
  let focusNonce: Int
  @Binding var searchText: String
  @Binding var sortKey: NoteSortKey
  @Binding var settingsVisible: Bool
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  let timestampMode: NoteListTimestampMode
  let createNote: () -> Void
  let deleteSelectedNote: () -> Void
  let deleteNote: (Note) -> Void
  let moveNote: (Note, NoteMailbox) -> Void
  let permanentlyDeleteNote: (Note) -> Void
  let selectNote: (Note) -> Void
  let openQuickInput: (Note) -> Void

  var body: some View {
    VStack(spacing: 0) {
      NoteListToolbar(
        searchText: $searchText,
        settingsVisible: $settingsVisible,
        preferences: preferences,
        cloudSyncController: cloudSyncController,
        createNote: createNote
      )

      Divider()

      NoteListHeader(
        activeMailbox: $activeMailbox,
        visibleNoteCount: notes.count,
        sortKey: $sortKey,
        moveNoteID: moveNoteID
      )

      Divider()

      ScrollView {
        LazyVStack(spacing: 0) {
          if notes.isEmpty {
            EmptyListView()
          } else {
            ForEach(notes) { note in
              NoteListRow(
                note: note,
                selected: note.id == selectedNoteID,
                timestampMode: timestampMode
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
              .onDrag {
                NSItemProvider(object: note.id as NSString)
              }
              .contextMenu {
                if note.mailbox == .inbox {
                  Button {
                    moveNote(note, .archive)
                  } label: {
                    Label("보관", systemImage: NoteMailbox.archive.systemImage)
                  }
                }

                if note.mailbox != .inbox {
                  Button {
                    moveNote(note, .inbox)
                  } label: {
                    Label("Inbox로 복원", systemImage: NoteMailbox.inbox.systemImage)
                  }
                }

                if note.mailbox != .trash {
                  Button(role: .destructive) {
                    deleteNote(note)
                  } label: {
                    Label("휴지통으로 이동", systemImage: NoteMailbox.trash.systemImage)
                  }
                } else {
                  Button(role: .destructive) {
                    permanentlyDeleteNote(note)
                  } label: {
                    Label("영구 삭제", systemImage: "trash.slash")
                  }
                }
              }
            }
          }
        }
      }
    }
    .background(Color(nsColor: .windowBackgroundColor))
    .background(
      NoteListKeyboardHandler(
        focusNonce: focusNonce,
        onDelete: deleteSelectedNote
      )
    )
  }

  private func moveNoteID(_ id: String, to mailbox: NoteMailbox) {
    guard let note = notes.first(where: { $0.id == id }) else {
      return
    }
    moveNote(note, mailbox)
  }
}

struct NoteListHeader: View {
  @Binding var activeMailbox: NoteMailbox
  let visibleNoteCount: Int
  @Binding var sortKey: NoteSortKey
  let moveNoteID: (String, NoteMailbox) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(activeMailbox.label)
        .font(.system(size: 28, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)

      MailboxBar(
        activeMailbox: $activeMailbox,
        moveNoteID: moveNoteID
      )

      HStack(alignment: .center) {
        Text(NoteListPresentation.noteCountText(visibleNoteCount))
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(.secondary)
          .lineLimit(1)

        Spacer(minLength: 8)

        SortMenu(sortKey: $sortKey)
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 16)
    .padding(.bottom, 10)
  }
}

struct MailboxBar: View {
  @Binding var activeMailbox: NoteMailbox
  let moveNoteID: (String, NoteMailbox) -> Void

  var body: some View {
    HStack(spacing: 0) {
      ForEach(Array(NoteMailbox.allCases.enumerated()), id: \.element.id) { index, mailbox in
        MailboxButton(
          mailbox: mailbox,
          active: activeMailbox == mailbox,
          select: {
            activeMailbox = mailbox
          },
          moveNoteID: moveNoteID
        )

        if index < NoteMailbox.allCases.count - 1 {
          Divider()
            .frame(height: 18)
        }
      }
    }
    .padding(4)
    .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
  }
}

struct MailboxButton: View {
  let mailbox: NoteMailbox
  let active: Bool
  let select: () -> Void
  let moveNoteID: (String, NoteMailbox) -> Void
  @State private var isDropTargeted = false

  var body: some View {
    Button(action: select) {
      Image(systemName: mailbox.systemImage)
        .font(.system(size: 15, weight: .semibold))
      .frame(maxWidth: .infinity)
      .frame(height: 28)
      .foregroundStyle(active ? Color.primary : Color.secondary)
      .background(
        Capsule()
          .fill(active ? Color.primary.opacity(0.12) : Color.clear)
      )
      .overlay(
        Capsule()
          .stroke(isDropTargeted ? Color.accentColor : Color.clear, lineWidth: 2)
      )
    }
    .buttonStyle(.plain)
    .help(mailbox.label)
    .onDrop(of: [UTType.plainText], isTargeted: $isDropTargeted) { providers in
      guard let provider = providers.first else {
        return false
      }
      provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
        let id: String?
        if let data = item as? Data {
          id = String(data: data, encoding: .utf8)
        } else {
          id = item as? String
        }
        guard let id else {
          return
        }
        DispatchQueue.main.async {
          moveNoteID(id, mailbox)
        }
      }
      return true
    }
  }
}

struct NoteListToolbar: View {
  @Binding var searchText: String
  @Binding var settingsVisible: Bool
  @ObservedObject var preferences: AppPreferences
  @ObservedObject var cloudSyncController: CloudSyncController
  let createNote: () -> Void

  var body: some View {
    HStack(spacing: 6) {
      Button(action: createNote) {
        Image(systemName: "plus")
          .font(.system(size: 13, weight: .semibold))
      }
      .buttonStyle(ToolbarIconButtonStyle())
      .help("새 노트")

      TextField("검색", text: $searchText)
        .textFieldStyle(.plain)
        .font(.system(size: 11))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
          RoundedRectangle(cornerRadius: 8)
            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        )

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
    .frame(height: DesktopLayout.mainHeaderHeight)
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
        Text(NoteListPresentation.sortSummaryText(sortKey))
          .lineLimit(1)
        Image(systemName: "chevron.down")
          .font(.system(size: 10, weight: .bold))
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(.secondary)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .help("정렬")
  }
}

struct NoteListRow: View {
  let note: Note
  let selected: Bool
  let timestampMode: NoteListTimestampMode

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

  private var textLines: [String] {
    note.content
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private var timestampText: String {
    formatTimestamp(timestampMode.timestamp(for: note))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(titleForLayout)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(title.isEmpty ? .clear : .primary)
        .lineLimit(1)

      Text(previewForLayout)
        .font(.system(size: 10))
        .foregroundStyle(preview.isEmpty ? .clear : .secondary)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)

      Spacer(minLength: 0)

      HStack {
        Spacer()
        Text(timestampText)
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(.tertiary)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
          .monospacedDigit()
      }
    }
    .frame(height: 54, alignment: .topLeading)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(selected ? Color.accentColor.opacity(0.18) : Color.clear)
    .overlay(alignment: .bottom) {
      Divider()
        .padding(.leading, 10)
    }
  }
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
  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "doc.text")
        .font(.system(size: 24))
      Text("노트가 없습니다.")
        .font(.callout.weight(.semibold))
      Text("새 노트를 만들거나 빠른 입력 단축키를 사용하세요.")
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity)
    .padding(.top, 120)
  }
}

struct EditorPane: View {
  let note: Note?
  @Binding var draftContent: String
  let counts: TextCounts
  let focusNonce: Int
  let archiveAction: () -> Void
  let restoreAction: () -> Void
  let deleteAction: () -> Void
  let permanentlyDeleteAction: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Spacer()

        if let note {
          if note.mailbox == .inbox {
            Button(action: archiveAction) {
              Image(systemName: NoteMailbox.archive.systemImage)
                .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(ToolbarIconButtonStyle())
            .help("보관")
          } else {
            Button(action: restoreAction) {
              Image(systemName: NoteMailbox.inbox.systemImage)
                .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(ToolbarIconButtonStyle())
            .help("Inbox로 복원")
          }

          if note.mailbox == .trash {
            Button(role: .destructive, action: permanentlyDeleteAction) {
              Image(systemName: "trash.slash")
                .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(ToolbarIconButtonStyle())
            .help("영구 삭제")
          } else {
            Button(role: .destructive, action: deleteAction) {
              Image(systemName: NoteMailbox.trash.systemImage)
                .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(ToolbarIconButtonStyle())
            .help("휴지통으로 이동")
          }
        }
      }
      .padding(.horizontal, 18)
      .frame(height: DesktopLayout.mainHeaderHeight)

      Divider()

      if let note {
        ZStack(alignment: .bottomTrailing) {
          CurrentLineTextEditor(
            text: $draftContent,
            fontSize: 15,
            contentInsets: NSSize(width: 22, height: 18),
            focusTrigger: focusNonce
          )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

          HStack(spacing: 10) {
            Text("수정일 \(formatTimestamp(note.updatedAt))")
            Text("\(counts.characters)자")
            Text("\(counts.words)단어")
          }
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background(.thinMaterial, in: Capsule())
          .padding(18)
        }
      } else {
        VStack(spacing: 12) {
          Image(systemName: "doc.text")
            .font(.system(size: 28))
          Text("선택된 노트가 없습니다.")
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
          title: "메인 윈도우 전체 보이기",
          hotKey: $preferences.showMainWindowHotKey
        )
        HotKeySettingsRow(
          title: "빠른 입력 창 토글 및 포커스",
          hotKey: $preferences.toggleQuickInputHotKey
        )
      }

      Divider()

      VStack(alignment: .leading, spacing: 12) {
        Text("노트 목록")
          .font(.subheadline.weight(.semibold))

        HStack(spacing: 12) {
          Text("시간 표시")
            .font(.callout.weight(.semibold))

          Spacer()

          Picker("", selection: $preferences.noteListTimestampMode) {
            ForEach(NoteListTimestampMode.allCases) { mode in
              Text(mode.label).tag(mode)
            }
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .frame(width: 180)
        }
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
        moveCursorToEndOnFocus: true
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
