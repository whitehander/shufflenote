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

  init(store: NoteStore, preferences: AppPreferences, cloudSyncController: CloudSyncController) {
    self.store = store
    self.preferences = preferences
    self.cloudSyncController = cloudSyncController

    draft.$content
      .sink { [weak self] content in
        _ = self?.saveDraft(content: content)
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
    let removedActionNote = finishEmptyActionNoteIfNeeded()
    editingNoteID = nil
    editingOriginalContent = nil
    createdQuickInputNoteID = nil
    retainEmptyActionNote = false
    draft.documentKey = UUID().uuidString
    draft.canAdjustScore = false
    draft.content = ""
    positionScope = .general
    preferredPosition = preferences.quickInputWindowPosition()
    requestCloudSyncIfNeeded(saveResult.didChange || removedActionNote)
    presentAndFocus()
  }

  func show(note: Note) {
    cancelDelayedSave()
    persistPanelPosition()
    let saveResult = saveCurrentDraft()
    let removedActionNote = finishEmptyActionNoteIfNeeded()
    prepareToEdit(note)
    requestCloudSyncIfNeeded(saveResult.didChange || removedActionNote)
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
    let removedActionNote = finishEmptyActionNoteIfNeeded()
    editingNoteID = nil
    editingOriginalContent = nil
    createdQuickInputNoteID = nil
    draft.content = ""
    requestCloudSyncIfNeeded(saveResult.didChange || removedActionNote)
    panel?.orderOut(nil)
  }

  func closeUsingPreference() {
    closeFromShortcut()
  }

  private func saveAndClear() -> QuickInputSaveResult {
    persistPanelPosition()
    let saveResult = saveCurrentDraft()
    let removedActionNote = finishEmptyActionNoteIfNeeded()
    editingNoteID = nil
    editingOriginalContent = nil
    createdQuickInputNoteID = nil
    draft.content = ""
    requestCloudSyncIfNeeded(saveResult.didChange || removedActionNote)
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
    _ = saveAndClear()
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
        store.deleteNote(id: editingNoteID)
        self.editingNoteID = nil
        editingOriginalContent = nil
        createdQuickInputNoteID = nil
        return QuickInputSaveResult(didChange: true, note: nil)
      }

      guard content != editingOriginalContent else {
        return QuickInputSaveResult(
          didChange: false,
          note: store.notes.first { $0.id == editingNoteID }
        )
      }
      store.updateNote(id: editingNoteID, content: content)
      editingOriginalContent = content
      return QuickInputSaveResult(
        didChange: true,
        note: store.notes.first { $0.id == editingNoteID }
      )
    }

    guard let note = store.addNote(content: content) else {
      return QuickInputSaveResult(didChange: false, note: nil)
    }
    let positionedNote = applyCurrentPanelPosition(to: note)
    editingNoteID = positionedNote.id
    editingOriginalContent = positionedNote.content
    createdQuickInputNoteID = positionedNote.id
    draft.canAdjustScore = true
    return QuickInputSaveResult(didChange: true, note: positionedNote)
  }

  private func prepareToEdit(_ note: Note) {
    editingNoteID = note.id
    editingOriginalContent = note.content
    createdQuickInputNoteID = nil
    retainEmptyActionNote = false
    draft.documentKey = "note:\(note.id)"
    draft.canAdjustScore = true
    if draft.content != note.content {
      draft.content = note.content
    }
    positionScope = .note(note.id)
    preferredPosition = note.quickInputPosition
  }

  private func cancelDelayedSave() {
    delayedSaveWorkItem?.cancel()
    delayedSaveWorkItem = nil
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

  private func requestCloudSyncIfNeeded(_ saved: Bool) {
    guard saved, preferences.iCloudSyncEnabled else {
      return
    }
    cloudSyncController.syncNow()
  }

  private func adjustCurrentDraftLikeScore(delta: Int) {
    guard delta == 1 || delta == -1 else { return }
    let saveResult = saveCurrentDraft()
    guard let id = editingNoteID, saveResult.note != nil else { return }
    store.adjustLikeScore(id: id, delta: delta)
    requestCloudSyncIfNeeded(true)
  }

  private func beginActionClear() {
    retainEmptyActionNote = true
  }

  private func cancelActionClear() {
    retainEmptyActionNote = false
  }

  @discardableResult
  private func finishEmptyActionNoteIfNeeded() -> Bool {
    var removed = false
    if retainEmptyActionNote,
       let id = createdQuickInputNoteID,
       draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      store.deleteNote(id: id)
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
