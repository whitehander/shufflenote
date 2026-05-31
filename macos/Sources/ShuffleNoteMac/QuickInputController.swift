import AppKit
import Combine
import SwiftUI

@MainActor
final class QuickInputDraft: ObservableObject {
  @Published var content = ""
  @Published var focusNonce = 0

  func focus() {
    focusNonce += 1
  }
}

@MainActor
final class QuickInputPanel: NSPanel {
  var closeHandler: (() -> Void)?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func performClose(_ sender: Any?) {
    closeHandler?()
  }
}

private enum QuickInputPositionScope {
  case general
  case note(String)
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
  private var reopenWorkItem: DispatchWorkItem?
  private var cancellables: Set<AnyCancellable> = []
  private var editingNoteID: String?
  private var editingOriginalContent: String?
  private var positionScope: QuickInputPositionScope = .general
  private var preferredPosition: WindowPosition?

  init(store: NoteStore, preferences: AppPreferences, cloudSyncController: CloudSyncController) {
    self.store = store
    self.preferences = preferences
    self.cloudSyncController = cloudSyncController

    NotificationCenter.default.publisher(for: .cloudSyncWillBegin)
      .sink { [weak self] _ in
        _ = self?.saveExistingDraftForCloudSync()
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
    guard reopenWorkItem == nil else {
      return
    }
    persistPanelPosition()
    let saved = saveCurrentDraft()
    editingNoteID = nil
    editingOriginalContent = nil
    draft.content = ""
    positionScope = .general
    preferredPosition = preferences.quickInputWindowPosition()
    requestCloudSyncIfNeeded(saved)
    presentAndFocus()
  }

  func show(note: Note) {
    persistPanelPosition()
    let saved = saveCurrentDraft()
    editingNoteID = note.id
    editingOriginalContent = note.content
    draft.content = note.content
    positionScope = .note(note.id)
    preferredPosition = note.quickInputPosition
    requestCloudSyncIfNeeded(saved)
    presentAndFocus()
  }

  private func presentAndFocus() {
    reopenWorkItem?.cancel()
    reopenWorkItem = nil
    let panel = ensurePanel()
    position(panel)
    panel.orderFrontRegardless()
    panel.makeKeyAndOrderFront(nil)
    panel.makeKey()
    draft.focus()
  }

  func hide() {
    reopenWorkItem?.cancel()
    reopenWorkItem = nil
    persistPanelPosition()
    let saved = saveCurrentDraft()
    editingNoteID = nil
    editingOriginalContent = nil
    draft.content = ""
    requestCloudSyncIfNeeded(saved)
    panel?.orderOut(nil)
  }

  func closeUsingPreference() {
    closeFromShortcut()
  }

  func saveAndClear() {
    persistPanelPosition()
    let saved = saveCurrentDraft()
    editingNoteID = nil
    editingOriginalContent = nil
    draft.content = ""
    draft.focus()
    requestCloudSyncIfNeeded(saved)
  }

  private func closeFromShortcut() {
    let shouldSave = editingNoteID != nil || !draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    guard shouldSave else {
      hide()
      return
    }

    saveAndClear()

    switch preferences.quickCloseMode {
    case .immediate:
      panel?.orderOut(nil)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
        self?.showAndFocus()
      }
    case .delayed:
      panel?.orderOut(nil)
      let delay = max(0.5, preferences.quickReopenDelaySeconds)
      let workItem = DispatchWorkItem { [weak self] in
        self?.reopenWorkItem = nil
        self?.showAndFocus()
      }
      reopenWorkItem = workItem
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }
  }

  private func saveCurrentDraft() -> Bool {
    if let editingNoteID {
      guard draft.content != editingOriginalContent else {
        return false
      }
      store.updateNote(id: editingNoteID, content: draft.content)
      editingOriginalContent = draft.content
      return true
    }

    return store.addNote(content: draft.content) != nil
  }

  private func saveExistingDraftForCloudSync() -> Bool {
    guard editingNoteID != nil else {
      return false
    }
    return saveCurrentDraft()
  }

  private func requestCloudSyncIfNeeded(_ saved: Bool) {
    guard saved, preferences.iCloudSyncEnabled else {
      return
    }
    cloudSyncController.syncNow()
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
        preferences: preferences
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
