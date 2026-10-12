import XCTest
@testable import ShuffleNoteMac

@MainActor
final class MacDraftLifecycleTests: XCTestCase {
  func testOverlappingFlushesShareOneActionAndKeepLifecycleInputGate() async {
    let handler = MainEditorFlushHandler()
    let gate = SuspendedLifecycleFlush()
    handler.register { await gate.run() }
    handler.setLifecyclePending(true)

    let first = Task { @MainActor in await handler.flush() }
    await fulfillment(of: [gate.entered], timeout: 1)
    XCTAssertTrue(handler.isFlushing)

    let secondStarted = expectation(description: "second flush caller started")
    let second = Task { @MainActor in
      secondStarted.fulfill()
      return await handler.flush()
    }
    await fulfillment(of: [secondStarted], timeout: 1)
    XCTAssertEqual(gate.callCount, 1, "Overlapping callers must await the same local flush.")
    XCTAssertTrue(handler.isFlushing)

    gate.resume(success: true)
    let firstSucceeded = await first.value
    let secondSucceeded = await second.value
    XCTAssertTrue(firstSucceeded)
    XCTAssertTrue(secondSucceeded)
    XCTAssertTrue(handler.isFlushing, "Lifecycle pending must keep editor input disabled after the flush.")

    handler.setLifecyclePending(false)
    XCTAssertFalse(handler.isFlushing)
  }

  func testActiveFlushKeepsInputGateWhenLifecyclePendingClearsAndFailureReachesAllCallers() async {
    let handler = MainEditorFlushHandler()
    let gate = SuspendedLifecycleFlush()
    handler.register { await gate.run() }
    handler.setLifecyclePending(true)

    let first = Task { @MainActor in await handler.flush() }
    await fulfillment(of: [gate.entered], timeout: 1)
    let secondStarted = expectation(description: "second flush caller started")
    let second = Task { @MainActor in
      secondStarted.fulfill()
      return await handler.flush()
    }
    await fulfillment(of: [secondStarted], timeout: 1)
    XCTAssertEqual(gate.callCount, 1)

    handler.setLifecyclePending(false)
    XCTAssertTrue(handler.isFlushing, "An active local flush must keep input disabled after lifecycle unblocks.")
    gate.resume(success: false)

    let firstSucceeded = await first.value
    let secondSucceeded = await second.value
    XCTAssertFalse(firstSucceeded)
    XCTAssertFalse(secondSucceeded)
    XCTAssertFalse(handler.isFlushing)
  }
}
@MainActor
private final class SuspendedLifecycleFlush {
  let entered = XCTestExpectation(description: "lifecycle flush entered")
  private var continuation: CheckedContinuation<Bool, Never>?
  private(set) var callCount = 0

  func run() async -> Bool {
    callCount += 1
    entered.fulfill()
    return await withCheckedContinuation { continuation = $0 }
  }

  func resume(success: Bool) {
    let continuation = self.continuation
    self.continuation = nil
    continuation?.resume(returning: success)
  }
}
