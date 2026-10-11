import Foundation

@MainActor
final class MacEditBatchScheduler {
  enum State: Equatable {
    case idle
    case scheduled(firstDirtyAt: TimeInterval, lastEditAt: TimeInterval, token: UInt64)
    case flushing
    case retryPending
  }

  static let idleDelay: TimeInterval = 0.75
  static let maximumBatchDelay: TimeInterval = 3
  static let retryDelays: [TimeInterval] = [1, 2, 5, 15, 30]

  private let now: () -> TimeInterval
  private let schedule: (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void
  private let flush: () throws -> Void
  private var cancellation: (() -> Void)?
  private var token: UInt64 = 0
  private var firstDirtyAt: TimeInterval?
  private var lastEditAt: TimeInterval?
  private var retryAttempt = 0
  private(set) var state: State = .idle

  init(
    now: @escaping () -> TimeInterval = { Date.timeIntervalSinceReferenceDate },
    schedule: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = { delay, action in
      let work = DispatchWorkItem { Task { @MainActor in action() } }
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
      return { work.cancel() }
    },
    flush: @escaping () throws -> Void
  ) {
    self.now = now
    self.schedule = schedule
    self.flush = flush
  }

  func markDirty() {
    let time = now()
    if firstDirtyAt == nil { firstDirtyAt = time }
    lastEditAt = time
    if case .retryPending = state { return }
    scheduleForIdleOrMaximum()
  }

  @discardableResult
  func flushNow() -> Bool {
    guard firstDirtyAt != nil else { return true }
    cancellation?()
    cancellation = nil
    token &+= 1
    return performFlush()
  }

  func cancelAndReset() {
    cancellation?()
    cancellation = nil
    token &+= 1
    firstDirtyAt = nil
    lastEditAt = nil
    retryAttempt = 0
    state = .idle
  }

  private func scheduleForIdleOrMaximum() {
    cancellation?()
    token &+= 1
    let currentToken = token
    guard let firstDirtyAt, let lastEditAt else { return }
    let deadline = min(lastEditAt + Self.idleDelay, firstDirtyAt + Self.maximumBatchDelay)
    state = .scheduled(firstDirtyAt: firstDirtyAt, lastEditAt: lastEditAt, token: currentToken)
    cancellation = schedule(max(0, deadline - now())) { [weak self] in
      guard let self, self.token == currentToken else { return }
      self.cancellation = nil
      _ = self.performFlush()
    }
  }

  @discardableResult
  private func performFlush() -> Bool {
    state = .flushing
    do {
      try flush()
      firstDirtyAt = nil
      lastEditAt = nil
      retryAttempt = 0
      state = .idle
      return true
    } catch {
      state = .retryPending
      scheduleRetry()
      return false
    }
  }

  private func scheduleRetry() {
    cancellation?()
    token &+= 1
    let currentToken = token
    let delay = Self.retryDelays[min(retryAttempt, Self.retryDelays.count - 1)]
    retryAttempt += 1
    cancellation = schedule(delay) { [weak self] in
      guard let self, self.token == currentToken else { return }
      self.cancellation = nil
      _ = self.performFlush()
    }
  }
}
