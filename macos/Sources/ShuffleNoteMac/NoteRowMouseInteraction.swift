import AppKit
import SwiftUI

struct NoteRowMouseInteraction: NSViewRepresentable {
  let noteID: String
  let onClick: (NoteListSelectionIntent) -> Void
  let onOpenQuickInput: () -> Void
  let onDelete: () -> Void

  func makeNSView(context: Context) -> NoteRowMouseHandlingView {
    NoteRowMouseHandlingView()
  }

  func updateNSView(_ view: NoteRowMouseHandlingView, context: Context) {
    view.configure(
      noteID: noteID,
      onClick: onClick,
      onOpenQuickInput: onOpenQuickInput,
      onDelete: onDelete
    )
  }
}

class NoteRowMouseHandlingView: NSView {
  private struct FirstClick {
    let noteID: String
    let timestamp: TimeInterval
    let hasSelectionModifier: Bool
  }

  private var noteID = ""
  private var onClick: ((NoteListSelectionIntent) -> Void)?
  private var onOpenQuickInput: (() -> Void)?
  private var onDelete: (() -> Void)?
  private var firstClick: FirstClick?

  override var acceptsFirstResponder: Bool {
    false
  }

  func configure(
    noteID: String,
    onClick: @escaping (NoteListSelectionIntent) -> Void,
    onOpenQuickInput: @escaping () -> Void,
    onDelete: @escaping () -> Void
  ) {
    if self.noteID != noteID {
      firstClick = nil
    }

    self.noteID = noteID
    self.onClick = onClick
    self.onOpenQuickInput = onOpenQuickInput
    self.onDelete = onDelete
  }

  override func mouseDown(with event: NSEvent) {
    let flags = event.modifierFlags

    if flags.contains(.control) {
      firstClick = nil
      if let menu = menu(for: event) {
        presentContextMenu(menu, event: event)
      }
      return
    }

    let hasSelectionModifier = flags.contains(.command) || flags.contains(.shift)

    switch event.clickCount {
    case 1:
      firstClick = FirstClick(
        noteID: noteID,
        timestamp: event.timestamp,
        hasSelectionModifier: hasSelectionModifier
      )
      onClick?(intent(for: flags))

    case 2:
      guard let firstClick,
            firstClick.noteID == noteID,
            !firstClick.hasSelectionModifier,
            !hasSelectionModifier,
            event.timestamp >= firstClick.timestamp,
            event.timestamp - firstClick.timestamp <= NSEvent.doubleClickInterval
      else {
        self.firstClick = nil
        return
      }

      self.firstClick = nil
      onOpenQuickInput?()

    default:
      firstClick = nil
    }
  }

  override func rightMouseDown(with event: NSEvent) {
    firstClick = nil
    if let menu = menu(for: event) {
      presentContextMenu(menu, event: event)
    }
  }

  override func scrollWheel(with event: NSEvent) {
    super.scrollWheel(with: event)
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    let menu = NSMenu()
    let item = NSMenuItem(title: "삭제", action: #selector(deleteClickedNote(_:)), keyEquivalent: "")
    item.target = self
    menu.addItem(item)
    return menu
  }

  func presentContextMenu(_ menu: NSMenu, event: NSEvent) {
    NSMenu.popUpContextMenu(menu, with: event, for: self)
  }

  @objc private func deleteClickedNote(_ sender: NSMenuItem) {
    onDelete?()
  }

  private func intent(for flags: NSEvent.ModifierFlags) -> NoteListSelectionIntent {
    let command = flags.contains(.command)
    let shift = flags.contains(.shift)

    switch (command, shift) {
    case (true, true):
      return .addRange
    case (true, false):
      return .toggle
    case (false, true):
      return .range
    case (false, false):
      return .replace
    }
  }
}
