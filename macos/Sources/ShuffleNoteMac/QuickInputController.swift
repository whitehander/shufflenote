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
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickInputController {
  private let store: NoteStore
  private let preferences: AppPreferences
  private let draft = QuickInputDraft()
  private var panel: QuickInputPanel?
  private var reopenWorkItem: DispatchWorkItem?

  init(store: NoteStore, preferences: AppPreferences) {
    self.store = store
    self.preferences = preferences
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
    reopenWorkItem?.cancel()
    let panel = ensurePanel()
    position(panel)
    panel.orderFrontRegardless()
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKey()
    draft.focus()
  }

  func hide() {
    reopenWorkItem?.cancel()
    panel?.orderOut(nil)
  }

  func saveAndClear() {
    _ = store.addNote(content: draft.content)
    draft.content = ""
    draft.focus()
  }

  private func closeFromShortcut() {
    let hasContent = !draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    guard hasContent else {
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
        self?.showAndFocus()
      }
      reopenWorkItem = workItem
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }
  }

  private func ensurePanel() -> QuickInputPanel {
    if let panel {
      return panel
    }

    let panel = QuickInputPanel(
      contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
      styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.title = "빠른 입력"
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.isMovableByWindowBackground = true
    panel.hidesOnDeactivate = false
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    panel.backgroundColor = NSColor.windowBackgroundColor
    panel.contentView = NSHostingView(
      rootView: QuickInputView(
        draft: draft,
        preferences: preferences,
        saveAction: { [weak self] in
          self?.saveAndClear()
        },
        closeAction: { [weak self] in
          self?.hide()
        }
      )
    )
    self.panel = panel
    return panel
  }

  private func position(_ panel: NSPanel) {
    guard let screen = NSScreen.main else {
      panel.center()
      return
    }

    let frame = screen.visibleFrame
    let size = panel.frame.size
    let origin = NSPoint(
      x: frame.maxX - size.width - 32,
      y: frame.maxY - size.height - 44
    )
    panel.setFrameOrigin(origin)
  }
}
