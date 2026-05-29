import SwiftUI

enum MainSection {
  case organizer
  case settings
}

struct MainView: View {
  @ObservedObject var store: NoteStore
  @ObservedObject var preferences: AppPreferences
  let quickInputController: QuickInputController

  @State private var section: MainSection = .organizer

  var body: some View {
    HStack(spacing: 0) {
      SidebarView(
        section: $section,
        showQuickInput: {
          quickInputController.showAndFocus()
        }
      )
      .frame(width: 210)

      Group {
        switch section {
        case .organizer:
          OrganizerView(store: store)
        case .settings:
          SettingsView(preferences: preferences)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color(nsColor: .windowBackgroundColor))
    }
  }
}

struct SidebarView: View {
  @Binding var section: MainSection
  let showQuickInput: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("ShuffleNote")
        .font(.title3.weight(.bold))
        .padding(.horizontal, 16)
        .padding(.top, 22)
        .padding(.bottom, 18)

      SidebarButton(
        title: "노트 정리",
        systemImage: "text.alignleft",
        isSelected: section == .organizer,
        action: { section = .organizer }
      )

      Button(action: showQuickInput) {
        Label("빠른 입력", systemImage: "square.and.pencil")
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .buttonStyle(.plain)
      .padding(.horizontal, 16)
      .padding(.vertical, 10)

      SidebarButton(
        title: "설정",
        systemImage: "gearshape",
        isSelected: section == .settings,
        action: { section = .settings }
      )

      Spacer()

      VStack(alignment: .leading, spacing: 8) {
        Text("⌘⌥M")
          .font(.caption.monospaced().weight(.bold))
        Text("메인윈도우 보이기")
          .font(.caption)
          .foregroundStyle(.secondary)
        Text("⌘⌥N")
          .font(.caption.monospaced().weight(.bold))
          .padding(.top, 8)
        Text("빠른 입력 토글")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      .padding(16)
    }
    .foregroundStyle(Color.white)
    .background(Color(red: 0.05, green: 0.08, blue: 0.14))
  }
}

struct SidebarButton: View {
  let title: String
  let systemImage: String
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label(title, systemImage: systemImage)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(isSelected ? Color.accentColor : Color.clear)
    }
    .buttonStyle(.plain)
  }
}

struct OrganizerView: View {
  @ObservedObject var store: NoteStore

  @State private var searchText = ""
  @State private var sortKey: NoteSortKey = .recent
  @State private var selectedNoteID: String?
  @State private var draftContent = ""

  private var filteredNotes: [Note] {
    let searched = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? store.notes
      : store.notes.filter { $0.content.localizedCaseInsensitiveContains(searchText) }

    return searched.sorted { first, second in
      switch sortKey {
      case .recent:
        first.createdAt > second.createdAt
      case .oldest:
        first.createdAt < second.createdAt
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
    VStack(alignment: .leading, spacing: 18) {
      HeaderView(notes: store.notes)

      HStack(spacing: 16) {
        VStack(spacing: 12) {
          TextField("검색", text: $searchText)
            .textFieldStyle(.roundedBorder)

          Picker("정렬", selection: $sortKey) {
            ForEach(NoteSortKey.allCases) { option in
              Text(option.label).tag(option)
            }
          }
          .pickerStyle(.segmented)

          List(filteredNotes, selection: $selectedNoteID) { note in
            NoteRow(note: note)
              .tag(note.id)
          }
          .listStyle(.plain)
        }
        .frame(width: 360)
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
          RoundedRectangle(cornerRadius: 8)
            .stroke(Color(nsColor: .separatorColor))
        )

        DetailView(
          note: selectedNote,
          draftContent: $draftContent,
          saveAction: saveDraft,
          likeAction: { delta in
            guard let selectedNote else { return }
            store.adjustLikeScore(id: selectedNote.id, delta: delta)
          },
          deleteAction: {
            guard let selectedNote else { return }
            store.deleteNote(id: selectedNote.id)
            selectedNoteID = filteredNotes.first?.id
          }
        )
      }
    }
    .padding(24)
    .onAppear {
      selectedNoteID = selectedNote?.id
      draftContent = selectedNote?.content ?? ""
    }
    .onChange(of: selectedNote?.id) { _ in
      draftContent = selectedNote?.content ?? ""
    }
  }

  private func saveDraft() {
    guard let selectedNote, selectedNote.content != draftContent else {
      return
    }
    store.updateNote(id: selectedNote.id, content: draftContent)
  }
}

struct HeaderView: View {
  let notes: [Note]

  var body: some View {
    HStack(alignment: .top) {
      VStack(alignment: .leading, spacing: 4) {
        Text("노트 정리")
          .font(.largeTitle.weight(.bold))
        Text("저장된 노트 \(notes.count)개")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.secondary)
      }

      Spacer()

      SummaryValue(title: "전체", value: notes.count)
      SummaryValue(title: "좋아요", value: notes.filter { $0.likeScore > 0 }.count)
      SummaryValue(title: "단어", value: notes.reduce(0) { $0 + $1.wordCount })
    }
  }
}

struct SummaryValue: View {
  let title: String
  let value: Int

  var body: some View {
    VStack(alignment: .trailing, spacing: 2) {
      Text("\(value)")
        .font(.title2.weight(.bold))
      Text(title)
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }
    .frame(minWidth: 80, alignment: .trailing)
  }
}

struct NoteRow: View {
  let note: Note

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(note.content.isEmpty ? "빈 노트" : note.content)
        .font(.body.weight(.semibold))
        .lineLimit(2)
      HStack {
        Text(formatTimestamp(note.createdAt))
        Spacer()
        Text("좋아요 \(note.likeScore)")
      }
      .font(.caption.weight(.semibold))
      .foregroundStyle(.secondary)
    }
    .padding(.vertical, 8)
  }
}

struct DetailView: View {
  let note: Note?
  @Binding var draftContent: String
  let saveAction: () -> Void
  let likeAction: (Int) -> Void
  let deleteAction: () -> Void

  private var counts: TextCounts {
    createCounts(for: draftContent)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if let note {
        HStack(alignment: .center) {
          VStack(alignment: .leading, spacing: 4) {
            Text(formatTimestamp(note.createdAt))
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary)
            Text(note.content.split(separator: "\n").first.map(String.init) ?? "빈 노트")
              .font(.title2.weight(.bold))
              .lineLimit(1)
          }

          Spacer()

          Button {
            likeAction(-1)
          } label: {
            Image(systemName: "minus")
          }

          Text("좋아요 \(note.likeScore)")
            .font(.caption.weight(.bold))
            .frame(width: 72)

          Button {
            likeAction(1)
          } label: {
            Image(systemName: "plus")
          }

          Button(role: .destructive, action: deleteAction) {
            Image(systemName: "trash")
          }
        }

        TextEditor(text: $draftContent)
          .font(.system(size: 16))
          .scrollContentBackground(.hidden)
          .padding(12)
          .background(.background, in: RoundedRectangle(cornerRadius: 8))
          .overlay(
            RoundedRectangle(cornerRadius: 8)
              .stroke(Color(nsColor: .separatorColor))
          )
          .onDisappear(perform: saveAction)

        HStack {
          MetadataChip(title: "수정일", value: formatTimestamp(note.updatedAt))
          MetadataChip(title: "글자", value: "\(counts.characters)")
          MetadataChip(title: "단어", value: "\(counts.words)")

          Spacer()

          Button(action: saveAction) {
            Label("저장", systemImage: "checkmark.circle")
          }
          .keyboardShortcut("s", modifiers: [.command])
        }
      } else {
        VStack(spacing: 12) {
          Image(systemName: "doc.text")
            .font(.system(size: 34))
          Text("정리할 노트가 없습니다.")
            .font(.body.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .padding(18)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.background, in: RoundedRectangle(cornerRadius: 8))
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color(nsColor: .separatorColor))
    )
  }
}

struct MetadataChip: View {
  let title: String
  let value: String

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title)
        .font(.caption2.weight(.bold))
        .foregroundStyle(.secondary)
      Text(value)
        .font(.caption.weight(.bold))
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .background(.background, in: RoundedRectangle(cornerRadius: 8))
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color(nsColor: .separatorColor))
    )
  }
}

struct SettingsView: View {
  @ObservedObject var preferences: AppPreferences

  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Mac 설정")
          .font(.largeTitle.weight(.bold))
        Text("전역 단축키와 빠른 입력 창 동작을 조정합니다.")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.secondary)
      }

      SettingsSection(title: "전역 단축키") {
        ShortcutRow(keys: "⌘⌥M", description: "메인 윈도우 전체 보이기")
        ShortcutRow(keys: "⌘⌥N", description: "항상 위 빠른 입력 창 토글 및 포커스")
      }

      SettingsSection(title: "빠른 입력 닫기 동작") {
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
          Text("다시 열기 지연")
          Slider(value: $preferences.quickReopenDelaySeconds, in: 1...60, step: 1)
            .frame(width: 220)
            .disabled(preferences.quickCloseMode != .delayed)
          Text("\(Int(preferences.quickReopenDelaySeconds))초")
            .font(.body.monospacedDigit())
            .foregroundStyle(preferences.quickCloseMode == .delayed ? .primary : .secondary)
        }
      }

      Spacer()
    }
    .padding(28)
  }
}

struct SettingsSection<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(title)
        .font(.headline)
      content
    }
    .padding(18)
    .frame(maxWidth: 620, alignment: .leading)
    .background(.background, in: RoundedRectangle(cornerRadius: 8))
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color(nsColor: .separatorColor))
    )
  }
}

struct ShortcutRow: View {
  let keys: String
  let description: String

  var body: some View {
    HStack(spacing: 14) {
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

        Button(action: saveAction) {
          Label("저장 후 새 입력", systemImage: "checkmark.circle")
        }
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
