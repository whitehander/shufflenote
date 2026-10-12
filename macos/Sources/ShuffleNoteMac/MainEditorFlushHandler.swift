import Foundation
import Combine

@MainActor
final class MainEditorFlushHandler: ObservableObject {
  @Published private(set) var isFlushing = false
  @Published private(set) var lifecyclePending = false
  private var flushDraft: (@MainActor () async -> Bool)?
  private var activeFlushID: UUID?
  private var activeFlush: Task<Bool, Never>?

  func register(_ action: @escaping @MainActor () async -> Bool) {
    flushDraft = action
  }

  func unregister() {
    flushDraft = nil
  }

  @discardableResult
  func flush() async -> Bool {
    if let activeFlush { return await activeFlush.value }
    isFlushing = true
    let id = UUID()
    activeFlushID = id
    let action = flushDraft
    let task = Task { @MainActor in await action?() ?? true }
    activeFlush = task
    let succeeded = await task.value
    if activeFlushID == id {
      activeFlushID = nil
      activeFlush = nil
      isFlushing = lifecyclePending
    }
    return succeeded
  }

  func setLifecyclePending(_ pending: Bool) {
    lifecyclePending = pending
    isFlushing = pending || activeFlush != nil
  }
}
