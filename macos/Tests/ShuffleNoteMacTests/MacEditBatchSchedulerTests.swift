import XCTest
@testable import ShuffleNoteMac

@MainActor
final class MacEditBatchSchedulerTests: XCTestCase {
  func testRapidEditsFlushOnceAfterIdleWindow() {
    let clock = VirtualClock()
    var flushCount = 0
    let scheduler = clock.makeScheduler { flushCount += 1 }

    scheduler.markDirty()
    clock.advance(by: 0.1)
    scheduler.markDirty()
    clock.advance(by: 0.1)
    scheduler.markDirty()
    clock.advance(by: 0.749)
    XCTAssertEqual(flushCount, 0)
    clock.advance(by: 0.001)

    XCTAssertEqual(flushCount, 1)
    XCTAssertEqual(scheduler.state, .idle)
  }

  func testContinuousEditsFlushAtMaximumBatchDelay() {
    let clock = VirtualClock()
    var flushCount = 0
    let scheduler = clock.makeScheduler { flushCount += 1 }

    scheduler.markDirty()
    for interval in [0.5, 0.5, 0.5, 0.5, 0.5, 0.4] {
      clock.advance(by: interval)
      scheduler.markDirty()
    }
    clock.advance(by: 0.099)
    XCTAssertEqual(flushCount, 0)
    clock.advance(by: 0.001)

    XCTAssertEqual(flushCount, 1)
    XCTAssertEqual(scheduler.state, .idle)
  }

  func testCancelledTimerCannotFlushNewerBatch() {
    let clock = VirtualClock()
    var flushCount = 0
    let scheduler = clock.makeScheduler { flushCount += 1 }

    scheduler.markDirty()
    clock.advance(by: 0.5)
    scheduler.markDirty()
    clock.advance(by: 0.25)
    XCTAssertEqual(flushCount, 0)
    clock.advance(by: 0.5)
    XCTAssertEqual(flushCount, 1)
  }

  func testFailureUsesBoundedBackoffAndLaterSuccessClearsDirtyState() {
    let clock = VirtualClock()
    var attempts = 0
    let scheduler = clock.makeScheduler {
      attempts += 1
      if attempts == 1 { throw TestFailure.expected }
    }

    scheduler.markDirty()
    clock.advance(by: MacEditBatchScheduler.idleDelay)
    XCTAssertEqual(scheduler.state, .retryPending)
    clock.advance(by: MacEditBatchScheduler.retryDelays[0])

    XCTAssertEqual(attempts, 2)
    XCTAssertEqual(scheduler.state, .idle)
  }
}

private enum TestFailure: Error { case expected }

@MainActor
private final class VirtualClock {
  private struct Entry {
    let deadline: TimeInterval
    let action: @MainActor () -> Void
  }

  private(set) var now: TimeInterval = 0
  private var entries: [UUID: Entry] = [:]

  func makeScheduler(flush: @escaping () throws -> Void) -> MacEditBatchScheduler {
    MacEditBatchScheduler(
      now: { self.now },
      schedule: { delay, action in
        let id = UUID()
        self.entries[id] = Entry(deadline: self.now + delay, action: action)
        return { self.entries[id] = nil }
      },
      flush: flush
    )
  }

  func advance(by interval: TimeInterval) {
    now += interval
    while let (id, entry) = entries
      .filter({ $0.value.deadline <= now })
      .min(by: { $0.value.deadline < $1.value.deadline }) {
      entries[id] = nil
      entry.action()
    }
  }
}
