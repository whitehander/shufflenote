import SwiftUI

struct MainView: View {
  @ObservedObject var store: NoteStore
  @ObservedObject var preferences: AppPreferences
  let quickInputController: QuickInputController

  var body: some View {
    OrganizerView(
      store: store,
      preferences: preferences,
      quickInputController: quickInputController
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color(nsColor: .windowBackgroundColor))
  }
}

struct OrganizerView: View {
  @ObservedObject var store: NoteStore
  @ObservedObject var preferences: AppPreferences
  let quickInputController: QuickInputController

  @State private var searchText = ""
  @State private var sortKey: NoteSortKey = .recent
  @State private var selectedNoteID: String?
  @State private var draftContent = ""
  @State private var autosaveTask: DispatchWorkItem?
  @State private var settingsVisible = false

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

  var body: some View {
    HStack(spacing: 0) {
      NoteListPane(
        notes: filteredNotes,
        selectedNoteID: selectedNoteID,
        searchText: $searchText,
        sortKey: $sortKey,
        settingsVisible: $settingsVisible,
        preferences: preferences,
        createNote: createBlankNote,
        selectNote: selectNote,
        openQuickInput: { note in
          quickInputController.show(note: note)
        }
      )
      .frame(width: 390)

      Divider()

      EditorPane(
        note: selectedNote,
        draftContent: $draftContent,
        counts: draftCounts,
        deleteAction: deleteSelectedNote
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .onAppear(perform: selectInitialNote)
    .onChange(of: draftContent) { _ in
      scheduleAutosave()
    }
    .onDisappear {
      saveDraftNow()
      autosaveTask?.cancel()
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

  private func selectNote(_ note: Note) {
    saveDraftNow()
    selectedNoteID = note.id
    draftContent = note.content
  }

  private func createBlankNote() {
    saveDraftNow()
    guard let note = store.createBlankNote() else {
      return
    }
    selectNote(note)
  }

  private func deleteSelectedNote() {
    guard let note = selectedNote else {
      return
    }
    autosaveTask?.cancel()
    store.deleteNote(id: note.id)
    selectedNoteID = nil
    draftContent = ""
    selectInitialNote()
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
    }
    autosaveTask = task
    DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task)
  }

  private func saveDraftNow() {
    autosaveTask?.cancel()
    guard let note = selectedNote, note.content != draftContent else {
      return
    }
    store.updateNote(id: note.id, content: draftContent)
  }
}

struct NoteListPane: View {
  let notes: [Note]
  let selectedNoteID: String?
  @Binding var searchText: String
  @Binding var sortKey: NoteSortKey
  @Binding var settingsVisible: Bool
  @ObservedObject var preferences: AppPreferences
  let createNote: () -> Void
  let selectNote: (Note) -> Void
  let openQuickInput: (Note) -> Void

  var body: some View {
    VStack(spacing: 0) {
      NoteListToolbar(
        searchText: $searchText,
        sortKey: $sortKey,
        settingsVisible: $settingsVisible,
        preferences: preferences,
        createNote: createNote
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
            }
          }
        }
      }
    }
    .background(Color(nsColor: .windowBackgroundColor))
  }
}

struct NoteListToolbar: View {
  @Binding var searchText: String
  @Binding var sortKey: NoteSortKey
  @Binding var settingsVisible: Bool
  @ObservedObject var preferences: AppPreferences
  let createNote: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 10) {
        Button(action: createNote) {
          Image(systemName: "plus")
            .font(.system(size: 19, weight: .semibold))
        }
        .buttonStyle(ToolbarIconButtonStyle())
        .help("새 노트")

        TextField("검색", text: $searchText)
          .textFieldStyle(.plain)
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

        SortMenu(sortKey: $sortKey)

        Button {
          settingsVisible.toggle()
        } label: {
          Image(systemName: "gearshape")
            .font(.system(size: 16, weight: .semibold))
        }
        .buttonStyle(ToolbarIconButtonStyle())
        .sheet(isPresented: $settingsVisible) {
          SettingsModalView(preferences: preferences)
            .frame(width: 440)
        }
        .help("설정")
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 18)
    .padding(.bottom, 12)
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
          .font(.caption.weight(.bold))
      }
      .font(.caption.weight(.bold))
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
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
    let firstLine = note.content
      .split(separator: "\n", omittingEmptySubsequences: true)
      .first
      .map(String.init)

    return firstLine?.isEmpty == false ? firstLine! : "빈 노트"
  }

  private var preview: String {
    let normalized = note.content
      .replacingOccurrences(of: "\n", with: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return normalized.isEmpty ? "내용 없음" : normalized
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(title)
        .font(.system(size: 16, weight: .bold))
        .lineLimit(1)

      Text(preview)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.secondary)
        .lineLimit(2)

      HStack {
        Spacer()
        Text("수정일: \(formatTimestamp(note.updatedAt))")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.tertiary)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 13)
    .background(selected ? Color.accentColor.opacity(0.18) : Color.clear)
    .overlay(alignment: .bottom) {
      Divider()
        .padding(.leading, 16)
    }
  }
}

struct EmptyListView: View {
  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "doc.text")
        .font(.system(size: 28))
      Text("노트가 없습니다.")
        .font(.body.weight(.semibold))
      Text("새 노트를 만들거나 빠른 입력 단축키를 사용하세요.")
        .font(.caption)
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
  let deleteAction: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button(role: .destructive, action: deleteAction) {
          Image(systemName: "trash")
            .font(.system(size: 16, weight: .semibold))
        }
        .buttonStyle(ToolbarIconButtonStyle())
        .disabled(note == nil)
        .help("노트 삭제")

        Spacer()
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 14)

      Divider()

      if let note {
        ZStack(alignment: .bottomTrailing) {
          TextEditor(text: $draftContent)
            .font(.system(size: 18))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 54)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

          HStack(spacing: 10) {
            Text("수정일 \(formatTimestamp(note.updatedAt))")
            Text("\(counts.characters)자")
            Text("\(counts.words)단어")
          }
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background(.thinMaterial, in: Capsule())
          .padding(18)
        }
      } else {
        VStack(spacing: 12) {
          Image(systemName: "doc.text")
            .font(.system(size: 34))
          Text("선택된 노트가 없습니다.")
            .font(.body.weight(.semibold))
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
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack {
        Text("설정")
          .font(.title2.weight(.bold))

        Spacer()

        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 13, weight: .bold))
        }
        .buttonStyle(ToolbarIconButtonStyle())
        .help("닫기")
      }

      VStack(alignment: .leading, spacing: 10) {
        Text("전역 단축키")
          .font(.headline)
        ShortcutRow(keys: "⌘⌥M", description: "메인 윈도우 전체 보이기")
        ShortcutRow(keys: "⌘⌥N", description: "빠른 입력 창 토글 및 포커스")
      }

      Divider()

      VStack(alignment: .leading, spacing: 12) {
        Text("빠른 입력 닫기 동작")
          .font(.headline)

        Picker("다시 눌렀을 때", selection: $preferences.quickCloseMode) {
          ForEach(QuickCloseMode.allCases) { mode in
            Text(mode.label).tag(mode)
          }
        }
        .pickerStyle(.radioGroup)

        Text(preferences.quickCloseMode.description)
          .font(.callout)
          .foregroundStyle(.secondary)

        HStack {
          Text("지연")
          Slider(value: $preferences.quickReopenDelaySeconds, in: 1...60, step: 1)
            .disabled(preferences.quickCloseMode != .delayed)
          Text("\(Int(preferences.quickReopenDelaySeconds))초")
            .font(.body.monospacedDigit())
            .frame(width: 44, alignment: .trailing)
        }
      }
    }
    .padding(22)
  }
}

struct ShortcutRow: View {
  let keys: String
  let description: String

  var body: some View {
    HStack(spacing: 12) {
      Text(keys)
        .font(.system(.body, design: .monospaced).weight(.bold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
      Text(description)
        .font(.body.weight(.semibold))
    }
  }
}

struct ToolbarIconButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .frame(width: 34, height: 30)
      .foregroundStyle(configuration.isPressed ? Color.accentColor : Color.primary)
      .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
      .opacity(configuration.isPressed ? 0.75 : 1)
  }
}

struct QuickInputView: View {
  @ObservedObject var draft: QuickInputDraft
  @ObservedObject var preferences: AppPreferences
  let saveAction: () -> Void
  let closeAction: () -> Void

  @FocusState private var editorFocused: Bool

  private var counts: TextCounts {
    createCounts(for: draft.content)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("빠른 입력")
            .font(.title2.weight(.bold))
          Text("⌘⌥N으로 열고 닫습니다.")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button(action: closeAction) {
          Image(systemName: "xmark")
        }
        .buttonStyle(.plain)
      }

      TextEditor(text: $draft.content)
        .font(.system(size: 18))
        .focused($editorFocused)
        .scrollContentBackground(.hidden)
        .padding(12)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
          RoundedRectangle(cornerRadius: 8)
            .stroke(Color(nsColor: .separatorColor))
        )

      HStack {
        Text("\(counts.characters)자 · \(counts.words)단어")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)

        Spacer()

        Text(preferences.quickCloseMode == .immediate ? "다시 누르면 저장 후 새 입력" : "다시 누르면 저장 후 \(Int(preferences.quickReopenDelaySeconds))초 뒤 열림")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
    }
    .padding(20)
    .onAppear {
      editorFocused = true
    }
    .onChange(of: draft.focusNonce) { _ in
      editorFocused = true
    }
  }
}
