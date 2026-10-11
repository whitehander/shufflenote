import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

@MainActor
final class QuickInputDraft: ObservableObject {
  @Published var content = ""
  @Published var focusNonce = 0
  @Published var documentKey = UUID().uuidString
  @Published var canAdjustScore = false

  func focus() {
    focusNonce += 1
  }
}

@MainActor
final class QuickInputPanel: NSPanel {
  var closeHandler: (() -> Void)?
  var submitHandler: (() -> Void)?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func performClose(_ sender: Any?) {
    closeHandler?()
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard event.isCommandEnter else {
      return super.performKeyEquivalent(with: event)
    }
    submitHandler?()
    return true
  }
}

private extension NSEvent {
  var isCommandEnter: Bool {
    modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command)
      && (keyCode == UInt16(kVK_Return) || keyCode == UInt16(kVK_ANSI_KeypadEnter))
  }
}

private enum QuickInputPositionScope {
  case general
  case note(String)
}

private struct QuickInputSaveResult {
  let didChange: Bool
  let note: Note?
  let didSaveLocally: Bool
}

@MainActor
private final class QuickInputPanelDelegate: NSObject, NSWindowDelegate {
  var didMove: ((NSPanel) -> Void)?

  func windowDidMove(_ notification: Notification) {
    guard let panel = notification.object as? NSPanel else {
      return
    }
    didMove?(panel)
  }
}

@MainActor
final class QuickInputController {
  private let store: NoteStore
  private let preferences: AppPreferences
  private let cloudSyncController: CloudSyncController
  private let draft = QuickInputDraft()
  private let panelDelegate = QuickInputPanelDelegate()
  private var panel: QuickInputPanel?
  private var delayedSaveWorkItem: DispatchWorkItem?
  private var cancellables: Set<AnyCancellable> = []
  private var editingNoteID: String?
  private var editingOriginalContent: String?
  private var createdQuickInputNoteID: String?
  private var positionScope: QuickInputPositionScope = .general
  private var preferredPosition: WindowPosition?
  private var retainEmptyActionNote = false
  private var saveRetryWorkItem: DispatchWorkItem?
  private var saveRetryAttempt = 0
  private var saveSessionToken = UUID()
  private var isPresentingSaveError = false

  init(store: NoteStore, preferences: AppPreferences, cloudSyncController: CloudSyncController) {
    self.store = store
    self.preferences = preferences
    self.cloudSyncController = cloudSyncController

    draft.$content
      .sink { [weak self] content in
        _ = self?.saveDraft(content: content)
      }
      .store(in: &cancellables)

    store.$notes
      .sink { [weak self] notes in
        self?.refreshCleanDraft(from: notes)
      }
      .store(in: &cancellables)
  }

  var isVisible: Bool {
    panel?.isVisible == true
  }

  func toggle() {
    if isVisible {
      closeFromShortcut()
    } else {
      showAndFocus()
    }
  }

  func showAndFocus() {
    if delayedSaveWorkItem != nil {
      cancelDelayedSave()
      presentAndFocus()
      return
    }

    persistPanelPosition()
    let saveResult = saveCurrentDraft()
    guard saveResult.didSaveLocally else { return }
    guard finishEmptyActionNoteIfNeeded() != nil else { return }
    resetSaveRetry(changeSession: true)
    editingNoteID = nil
    editingOriginalContent = nil
    createdQuickInputNoteID = nil
    retainEmptyActionNote = false
    draft.documentKey = UUID().uuidString
    draft.canAdjustScore = false
    draft.content = ""
    positionScope = .general
    preferredPosition = preferences.quickInputWindowPosition()
    presentAndFocus()
  }

  func show(note: Note) {
    cancelDelayedSave()
    persistPanelPosition()
    let saveResult = saveCurrentDraft()
    guard saveResult.didSaveLocally else { return }
    guard finishEmptyActionNoteIfNeeded() != nil else { return }
    prepareToEdit(note)
    presentAndFocus()
  }

  private func presentAndFocus() {
    delayedSaveWorkItem?.cancel()
    delayedSaveWorkItem = nil
    let panel = ensurePanel()
    position(panel)
    panel.orderFrontRegardless()
    panel.makeKeyAndOrderFront(nil)
    panel.makeKey()
    draft.focus()
  }

  func hide() {
    cancelDelayedSave()
    persistPanelPosition()
    let saveResult = saveCurrentDraft()
    guard saveResult.didSaveLocally else { return }
    guard finishEmptyActionNoteIfNeeded() != nil else { return }
    resetSaveRetry(changeSession: true)
    editingNoteID = nil
    editingOriginalContent = nil
    createdQuickInputNoteID = nil
    draft.content = ""
    panel?.orderOut(nil)
  }

  func closeUsingPreference() {
    closeFromShortcut()
  }

  private func saveAndClear() -> QuickInputSaveResult {
    persistPanelPosition()
    let saveResult = saveCurrentDraft()
    guard saveResult.didSaveLocally else { return saveResult }
    guard finishEmptyActionNoteIfNeeded() != nil else {
      return QuickInputSaveResult(didChange: false, note: saveResult.note, didSaveLocally: false)
    }
    resetSaveRetry(changeSession: true)
    editingNoteID = nil
    editingOriginalContent = nil
    createdQuickInputNoteID = nil
    draft.content = ""
    return saveResult
  }

  private func closeFromShortcut() {
    guard hasSavableDraft else {
      hideWithoutSaving()
      return
    }

    switch preferences.quickCloseMode {
    case .immediate:
      saveNowAndHide()
    case .delayed:
      scheduleDelayedSaveAndHide()
    }
  }

  private func saveNowAndHide() {
    cancelDelayedSave()
    let result = saveAndClear()
    guard result.didSaveLocally else { return }
    panel?.orderOut(nil)
  }

  private func scheduleDelayedSaveAndHide() {
    persistPanelPosition()
    panel?.orderOut(nil)
    let delay = max(0.5, preferences.quickReopenDelaySeconds)
    let workItem = DispatchWorkItem { [weak self] in
      self?.delayedSaveWorkItem = nil
      _ = self?.saveAndClear()
    }
    delayedSaveWorkItem = workItem
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
  }

  private func hideWithoutSaving() {
    cancelDelayedSave()
    resetSaveRetry(changeSession: true)
    editingNoteID = nil
    editingOriginalContent = nil
    createdQuickInputNoteID = nil
    retainEmptyActionNote = false
    draft.documentKey = UUID().uuidString
    draft.canAdjustScore = false
    draft.content = ""
    panel?.orderOut(nil)
  }

  private var hasSavableDraft: Bool {
    editingNoteID != nil || !draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func submitFromKeyboard() {
    guard hasSavableDraft else {
      hideWithoutSaving()
      return
    }
    saveNowAndHide()
  }

  private func saveCurrentDraft() -> QuickInputSaveResult {
    saveDraft(content: draft.content)
  }

  private func saveDraft(content: String) -> QuickInputSaveResult {
    if let editingNoteID {
      if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
         editingNoteID == createdQuickInputNoteID,
         !retainEmptyActionNote {
        guard store.deleteNote(id: editingNoteID) else {
          presentSaveFailure(store.syncBridgeError ?? "메모 삭제를 완료하지 못했습니다.")
          return QuickInputSaveResult(didChange: false, note: store.notes.first { $0.id == editingNoteID }, didSaveLocally: false)
        }
        self.editingNoteID = nil
        editingOriginalContent = nil
        createdQuickInputNoteID = nil
        return QuickInputSaveResult(didChange: true, note: nil, didSaveLocally: true)
      }

      guard !content.utf8.elementsEqual((editingOriginalContent ?? "").utf8) else {
        return QuickInputSaveResult(
          didChange: false,
          note: store.notes.first { $0.id == editingNoteID },
          didSaveLocally: true
        )
      }
      guard store.updateNote(id: editingNoteID, content: content, expectedContent: editingOriginalContent ?? "") else {
        if store.syncBridgeError?.contains("다른 편집창") == true {
          presentSaveFailure(store.syncBridgeError ?? "다른 편집창에서 내용이 변경되었습니다.")
        } else {
          scheduleSaveRetry()
        }
        return QuickInputSaveResult(didChange: false, note: store.notes.first { $0.id == editingNoteID }, didSaveLocally: false)
      }
      editingOriginalContent = content
      resetSaveRetry()
      return QuickInputSaveResult(
        didChange: true,
        note: store.notes.first { $0.id == editingNoteID },
        didSaveLocally: true
      )
    }

    guard let note = store.addNote(content: content) else {
      let isEmpty = content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      if !isEmpty { scheduleSaveRetry() }
      return QuickInputSaveResult(didChange: false, note: nil, didSaveLocally: isEmpty)
    }
    let positionedNote = applyCurrentPanelPosition(to: note)
    editingNoteID = positionedNote.id
    editingOriginalContent = positionedNote.content
    createdQuickInputNoteID = positionedNote.id
    resetSaveRetry()
    draft.canAdjustScore = true
    return QuickInputSaveResult(didChange: true, note: positionedNote, didSaveLocally: true)
  }

  private func prepareToEdit(_ note: Note) {
    resetSaveRetry(changeSession: true)
    editingNoteID = note.id
    editingOriginalContent = note.content
    createdQuickInputNoteID = nil
    retainEmptyActionNote = false
    draft.documentKey = "note:\(note.id)"
    draft.canAdjustScore = true
    if !draft.content.utf8.elementsEqual(note.content.utf8) {
      draft.content = note.content
    }
    positionScope = .note(note.id)
    preferredPosition = note.quickInputPosition
  }

  private func refreshCleanDraft(from notes: [Note]) {
    guard let editingNoteID,
          let original = editingOriginalContent,
          draft.content.utf8.elementsEqual(original.utf8),
          let latest = notes.first(where: { $0.id == editingNoteID }) else { return }
    guard !latest.content.utf8.elementsEqual(original.utf8) else { return }
    editingOriginalContent = latest.content
    draft.content = latest.content
  }

  private func cancelDelayedSave() {
    delayedSaveWorkItem?.cancel()
    delayedSaveWorkItem = nil
  }

  private func scheduleSaveRetry() {
    guard saveRetryWorkItem == nil else { return }
    let delays: [TimeInterval] = [0.25, 0.5, 1, 2]
    let delay = delays[min(saveRetryAttempt, delays.count - 1)]
    saveRetryAttempt += 1
    let session = saveSessionToken
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.saveSessionToken == session else { return }
      self.saveRetryWorkItem = nil
      _ = self.saveDraft(content: self.draft.content)
    }
    saveRetryWorkItem = work
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
  }

  private func resetSaveRetry(changeSession: Bool = false) {
    saveRetryWorkItem?.cancel()
    saveRetryWorkItem = nil
    saveRetryAttempt = 0
    if changeSession { saveSessionToken = UUID() }
  }

  func flushForLifecycle() -> Bool {
    let result = saveCurrentDraft()
    guard result.didSaveLocally else { return false }
    _ = store.flushPendingEditBatch()
    return true
  }

  private func presentSaveFailure(_ message: String) {
    guard !isPresentingSaveError, let panel else { return }
    isPresentingSaveError = true
    let alert = NSAlert()
    alert.messageText = "편집을 저장하지 못했습니다"
    alert.informativeText = message
    let isConflict = message.contains("다른 편집창")
    if isConflict {
      alert.addButton(withTitle: "새 노트로 보존 후 최신 내용 불러오기")
      alert.addButton(withTitle: "닫기")
    } else {
      alert.addButton(withTitle: "확인")
    }
    alert.beginSheetModal(for: panel) { [weak self] response in
      guard let self else { return }
      self.isPresentingSaveError = false
      guard isConflict, response == .alertFirstButtonReturn,
            let originalID = self.editingNoteID,
            let preserved = self.store.preserveDraftAsNewNote(content: self.draft.content) else { return }
      let destination = self.store.fetchNote(id: originalID) ?? preserved
      self.resetSaveRetry(changeSession: true)
      self.editingNoteID = destination.id
      self.editingOriginalContent = destination.content
      self.createdQuickInputNoteID = nil
      self.draft.content = destination.content
      self.draft.documentKey = "note:\(destination.id)"
    }
  }

  private func applyCurrentPanelPosition(to note: Note) -> Note {
    let position: WindowPosition
    if let panel, panel.isVisible {
      position = WindowPosition(
        x: Double(panel.frame.origin.x),
        y: Double(panel.frame.origin.y)
      )
    } else if let preferredPosition {
      position = preferredPosition
    } else {
      return note
    }

    store.updateQuickInputPosition(id: note.id, position: position)
    return store.notes.first { $0.id == note.id } ?? note
  }

  private func adjustCurrentDraftLikeScore(delta: Int) {
    guard delta == 1 || delta == -1 else { return }
    let saveResult = saveCurrentDraft()
    guard saveResult.didSaveLocally else { return }
    guard let id = editingNoteID, saveResult.note != nil else { return }
    store.adjustLikeScore(id: id, delta: delta)
  }

  private func beginActionClear() {
    retainEmptyActionNote = true
  }

  private func cancelActionClear() {
    retainEmptyActionNote = false
  }

  @discardableResult
  private func finishEmptyActionNoteIfNeeded() -> Bool? {
    var removed = false
    if retainEmptyActionNote,
       let id = createdQuickInputNoteID,
       draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      guard store.deleteNote(id: id) else { return nil }
      removed = true
    }
    retainEmptyActionNote = false
    draft.documentKey = UUID().uuidString
    draft.canAdjustScore = false
    return removed
  }

  private func ensurePanel() -> QuickInputPanel {
    if let panel {
      return panel
    }

    let panel = QuickInputPanel(
      contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.title = ""
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.isMovableByWindowBackground = true
    panel.hidesOnDeactivate = false
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    panel.backgroundColor = NSColor.windowBackgroundColor
    panel.closeHandler = { [weak self] in
      self?.closeUsingPreference()
    }
    panel.submitHandler = { [weak self] in
      self?.submitFromKeyboard()
    }
    panel.delegate = panelDelegate
    panelDelegate.didMove = { [weak self, weak panel] movedPanel in
      guard panel === movedPanel else {
        return
      }
      self?.rememberPosition(for: movedPanel)
    }
    panel.contentView = NSHostingView(
      rootView: QuickInputView(
        draft: draft,
        preferences: preferences,
        onCommandEnter: { [weak self] in
          self?.submitFromKeyboard()
        },
        onScore: { [weak self] delta in self?.adjustCurrentDraftLikeScore(delta: delta) },
        onBeforeActionClear: { [weak self] in self?.beginActionClear() },
        onActionClearCancelled: { [weak self] in self?.cancelActionClear() }
      )
    )
    self.panel = panel
    return panel
  }

  private func position(_ panel: NSPanel) {
    if let preferredPosition, let origin = validOrigin(for: preferredPosition, panel: panel) {
      panel.setFrameOrigin(origin)
      return
    }

    panel.center()
  }

  private func persistPanelPosition() {
    guard let panel, panel.isVisible else {
      return
    }
    rememberPosition(for: panel)
  }

  private func rememberPosition(for panel: NSPanel) {
    let position = WindowPosition(
      x: Double(panel.frame.origin.x),
      y: Double(panel.frame.origin.y)
    )
    preferredPosition = position

    switch positionScope {
    case .general:
      preferences.setQuickInputWindowPosition(position)
    case .note(let noteID):
      store.updateQuickInputPosition(id: noteID, position: position)
    }
  }

  private func validOrigin(for position: WindowPosition, panel: NSPanel) -> NSPoint? {
    guard let screen = screen(containing: position) ?? NSScreen.main else {
      return nil
    }

    let frame = screen.visibleFrame
    let size = panel.frame.size
    let x = min(max(position.x, frame.minX), frame.maxX - size.width)
    let y = min(max(position.y, frame.minY), frame.maxY - size.height)
    return NSPoint(x: x, y: y)
  }

  private func screen(containing position: WindowPosition) -> NSScreen? {
    let point = NSPoint(x: position.x, y: position.y)
    return NSScreen.screens.first { screen in
      screen.visibleFrame.contains(point)
    }
  }
}

private extension Note {
  var quickInputPosition: WindowPosition? {
    guard let quickInputX, let quickInputY else {
      return nil
    }
    return WindowPosition(x: quickInputX, y: quickInputY)
  }
}
