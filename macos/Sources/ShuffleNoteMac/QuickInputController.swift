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
  @Published var isTransitioning = false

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
  private var positionSaveWorkItem: DispatchWorkItem?
  private var cancellables: Set<AnyCancellable> = []
  private var editingNoteID: String?
  private var editingOriginalContent: String?
  private var draftSessionID: DraftSessionID?
  private var createdQuickInputNoteID: String?
  private var positionScope: QuickInputPositionScope = .general
  private var preferredPosition: WindowPosition?
  private var retainEmptyActionNote = false
  private var isPresentingSaveError = false
  private var transitionToken = UUID()
  var lifecycleBlocked: () -> Bool = { false }

  init(store: NoteStore, preferences: AppPreferences, cloudSyncController: CloudSyncController) {
    self.store = store
    self.preferences = preferences
    self.cloudSyncController = cloudSyncController

    draft.$content
      .sink { [weak self] content in
        guard let self else { return }
        if self.draftSessionID == nil { self.draftSessionID = self.store.session(for: nil) }
        if let id = self.draftSessionID {
          self.store.updateDraft(content, sessionID: id)
          self.store.setDraftDeleteIfEmpty(
            self.createdQuickInputNoteID != nil && !self.retainEmptyActionNote
              && content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            sessionID: id
          )
        }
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
    guard !lifecycleBlocked() else { return }
    if isVisible {
      closeFromShortcut()
    } else {
      showAndFocus()
    }
  }

  func showAndFocus() {
    guard !lifecycleBlocked() else { return }
    transitionToken = UUID()
    let token = transitionToken
    Task { @MainActor in
      draft.isTransitioning = true
      defer { if self.transitionToken == token { self.draft.isTransitioning = false } }
      cancelDelayedSave()
      guard await flushCurrentDraft(), await finishEmptyActionNoteIfNeeded() != nil else { return }
      guard self.transitionToken == token, !self.lifecycleBlocked() else { return }
      persistPanelPosition()
      resetDraftSession()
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
  }

  func show(note: Note) {
    guard !lifecycleBlocked() else { return }
    transitionToken = UUID()
    let token = transitionToken
    Task { @MainActor in
      draft.isTransitioning = true
      defer { if self.transitionToken == token { self.draft.isTransitioning = false } }
      cancelDelayedSave()
      guard await flushCurrentDraft(), await finishEmptyActionNoteIfNeeded() != nil else { return }
      guard self.transitionToken == token, !self.lifecycleBlocked() else { return }
      persistPanelPosition()
      resetDraftSession()
      prepareToEdit(note)
      presentAndFocus()
    }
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
    guard !lifecycleBlocked() else { return }
    transitionToken = UUID()
    let token = transitionToken
    Task { @MainActor in
      draft.isTransitioning = true
      defer { if self.transitionToken == token { self.draft.isTransitioning = false } }
      cancelDelayedSave()
      guard await flushCurrentDraft(), await finishEmptyActionNoteIfNeeded() != nil else { return }
      guard self.transitionToken == token, !self.lifecycleBlocked() else { return }
      persistPanelPosition()
      resetDraftSession()
      editingNoteID = nil
      editingOriginalContent = nil
      createdQuickInputNoteID = nil
      draft.content = ""
      panel?.orderOut(nil)
    }
  }

  func closeUsingPreference() {
    closeFromShortcut()
  }

  private func saveAndClear() async -> QuickInputSaveResult {
    persistPanelPosition()
    let saveResult = await saveCurrentDraft()
    guard saveResult.didSaveLocally else { return saveResult }
    guard await finishEmptyActionNoteIfNeeded() != nil else {
      return QuickInputSaveResult(didChange: false, note: saveResult.note, didSaveLocally: false)
    }
    resetDraftSession()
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
    Task { @MainActor in
      cancelDelayedSave()
      let result = await saveAndClear()
      guard result.didSaveLocally else { return }
      panel?.orderOut(nil)
    }
  }

  private func scheduleDelayedSaveAndHide() {
    cancelDelayedSave()
    guard let panel else { saveNowAndHide(); return }
    panel.orderOut(nil)
    let delay = max(0, preferences.quickReopenDelaySeconds)
    let workItem = DispatchWorkItem { [weak self] in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.delayedSaveWorkItem = nil
        let result = await self.saveAndClear()
        guard result.didSaveLocally else { return }
      }
    }
    delayedSaveWorkItem = workItem
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
  }

  private func hideWithoutSaving() {
    cancelDelayedSave()
    resetDraftSession()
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

  private func saveCurrentDraft() async -> QuickInputSaveResult {
    let originalContent = editingOriginalContent ?? ""
    let hadContent = !draft.content.utf8.elementsEqual(originalContent.utf8)
    let didSave = await flushCurrentDraft()
    let note = editingNoteID.flatMap(store.fetchNote(id:))
    return QuickInputSaveResult(didChange: hadContent && didSave, note: note, didSaveLocally: didSave)
  }

  private func flushCurrentDraft() async -> Bool {
    guard let draftSessionID else { return true }
    guard await store.flushDraft(draftSessionID),
          let session = store.autosaveController.sessions[draftSessionID] else {
      presentSaveFailure(store.syncBridgeError ?? "메모 저장에 실패했습니다.")
      return false
    }
    guard session.conflict == .none else {
      presentSaveFailure(session.conflict == .deleted ? "다른 편집창에서 메모가 삭제되었습니다." : "다른 편집창에서 내용이 변경되었습니다.")
      return false
    }
    editingOriginalContent = session.baseContent
    if editingNoteID == nil, let note = store.fetchNote(id: session.noteID) {
      editingNoteID = note.id
      editingOriginalContent = note.content
      createdQuickInputNoteID = note.id
      draft.canAdjustScore = true
    }
    return true
  }

  private func saveDraft(content: String) -> QuickInputSaveResult {
    if draftSessionID == nil { draftSessionID = store.session(for: nil) }
    if let draftSessionID { store.updateDraft(content, sessionID: draftSessionID) }
    return QuickInputSaveResult(didChange: true, note: editingNoteID.flatMap(store.fetchNote(id:)), didSaveLocally: true)
  }

  private func prepareToEdit(_ note: Note) {
    if let draftSessionID { store.unregisterDraft(draftSessionID) }
    editingNoteID = note.id
    editingOriginalContent = note.content
    draftSessionID = store.session(for: note)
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
    // A timer save can promote a provisional session without passing through
    // flushCurrentDraft(). Observe that ACK publication here so later empty
    // input is treated as an empty saved QuickInput note and can be deleted.
    if let draftSessionID,
       editingNoteID == nil,
       let session = store.autosaveController.sessions[draftSessionID],
       session.kind == .existing,
       let saved = notes.first(where: { $0.id == session.noteID }) {
      editingNoteID = saved.id
      editingOriginalContent = saved.content
      createdQuickInputNoteID = saved.id
      draft.canAdjustScore = true
      store.setDraftDeleteIfEmpty(
        !retainEmptyActionNote && draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        sessionID: draftSessionID
      )
    }

    if let createdQuickInputNoteID,
       draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
       !notes.contains(where: { $0.id == createdQuickInputNoteID }) {
      resetDraftSession()
      editingNoteID = nil
      editingOriginalContent = nil
      self.createdQuickInputNoteID = nil
      draft.documentKey = UUID().uuidString
      draft.canAdjustScore = false
      return
    }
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

  private func resetDraftSession() {
    if let draftSessionID { store.unregisterDraft(draftSessionID) }
    draftSessionID = nil
  }

  func flushForLifecycle() async -> Bool {
    transitionToken = UUID()
    let token = transitionToken
    draft.isTransitioning = true
    defer { if transitionToken == token { draft.isTransitioning = lifecycleBlocked() } }
    return await flushCurrentDraft()
  }

  func setLifecyclePending(_ pending: Bool) {
    draft.isTransitioning = pending
    if pending { transitionToken = UUID() }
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
            let originalID = self.editingNoteID else { return }
      Task { @MainActor in
        guard let preserved = await self.store.preserveDraftAsNewNote(content: self.draft.content) else { return }
        let destination = self.store.fetchNote(id: originalID) ?? preserved
        self.resetDraftSession()
        self.editingNoteID = destination.id
        self.editingOriginalContent = destination.content
        self.createdQuickInputNoteID = nil
        self.draft.content = destination.content
        self.draft.documentKey = "note:\(destination.id)"
        self.draftSessionID = self.store.session(for: destination)
      }
    }
  }

  private func adjustCurrentDraftLikeScore(delta: Int) {
    guard delta == 1 || delta == -1 else { return }
    Task { @MainActor in
      let saveResult = await saveCurrentDraft()
      guard saveResult.didSaveLocally, let id = editingNoteID, saveResult.note != nil else { return }
      await store.adjustLikeScore(id: id, delta: delta)
    }
  }

  private func beginActionClear() {
    retainEmptyActionNote = true
  }

  private func cancelActionClear() {
    retainEmptyActionNote = false
  }

  @discardableResult
  private func finishEmptyActionNoteIfNeeded() async -> Bool? {
    var removed = false
    if retainEmptyActionNote,
       let id = createdQuickInputNoteID,
       draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      guard await store.deleteNote(id: id) else { return nil }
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
      self?.schedulePositionSave(for: movedPanel)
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

  private func schedulePositionSave(for panel: NSPanel) {
    positionSaveWorkItem?.cancel()
    let item = DispatchWorkItem { [weak self, weak panel] in
      guard let self, let panel else { return }
      self.positionSaveWorkItem = nil
      self.rememberPosition(for: panel)
    }
    positionSaveWorkItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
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
      Task { await store.updateQuickInputPosition(id: noteID, position: position) }
    }
    if let draftSessionID, editingNoteID == nil { store.updateDraftPosition(position, sessionID: draftSessionID) }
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
