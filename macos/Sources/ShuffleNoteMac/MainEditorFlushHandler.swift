import Foundation

@MainActor
final class MainEditorFlushHandler {
  private var flushDraft: (() -> Bool)?

  func register(_ action: @escaping () -> Bool) {
    flushDraft = action
  }

  func unregister() {
    flushDraft = nil
  }

  @discardableResult
  func flush() -> Bool {
    flushDraft?() ?? true
  }
}
