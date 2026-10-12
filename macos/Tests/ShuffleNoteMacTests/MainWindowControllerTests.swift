import AppKit
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class MainWindowControllerTests: XCTestCase {
  func testApplyPreferredAppearanceUpdatesWindowAppearance() {
    let window = makeWindow()
    defer { window.orderOut(nil) }

    let controller = MainWindowController(window: window)

    controller.applyPreferredAppearance(.dark)
    XCTAssertEqual(window.appearance?.name, .darkAqua)

    controller.applyPreferredAppearance(.light)
    XCTAssertEqual(window.appearance?.name, .aqua)

    controller.applyPreferredAppearance(.system)
    XCTAssertNil(window.appearance)
  }

  func testToggleShowsAndHidesMainWindowAfterSuccessfulFlush() async {
    let window = makeWindow()
    defer { window.orderOut(nil) }
    let controller = MainWindowController(window: window)

    XCTAssertFalse(window.isVisible)
    controller.toggle()
    XCTAssertTrue(window.isVisible)

    let gate = SuspendedFlush()
    controller.flushBeforeHide = { await gate.run() }
    controller.toggle()

    await fulfillment(of: [gate.entered], timeout: 1)
    XCTAssertTrue(window.isVisible, "The window must stay visible until local save ACK.")

    gate.resume(success: true)
    let didHide = await eventually { !window.isVisible }
    XCTAssertTrue(didHide, "A successful local save should allow hiding.")
  }

  func testToggleKeepsWindowVisibleWhenLocalFlushFails() async {
    let window = makeVisibleWindow()
    defer { window.orderOut(nil) }
    let controller = MainWindowController(window: window)
    let gate = SuspendedFlush()
    let flushReturned = expectation(description: "failed flush returned")
    controller.flushBeforeHide = {
      let succeeded = await gate.run()
      flushReturned.fulfill()
      return succeeded
    }

    controller.toggle()
    await fulfillment(of: [gate.entered], timeout: 1)
    XCTAssertTrue(window.isVisible)

    gate.resume(success: false)
    await fulfillment(of: [flushReturned], timeout: 1)
    try? await Task.sleep(for: .milliseconds(50))
    XCTAssertTrue(window.isVisible, "A failed local save must cancel hiding.")
  }

  func testCloseWaitsForLocalSaveAckBeforeClosing() async {
    let window = makeVisibleWindow()
    defer { window.orderOut(nil) }
    let controller = MainWindowController(window: window)
    let gate = SuspendedFlush()
    controller.flushBeforeHide = { await gate.run() }
    let willClose = XCTNSNotificationExpectation(name: NSWindow.willCloseNotification, object: window)

    XCTAssertFalse(controller.windowShouldClose(window), "The first close request must be deferred.")
    await fulfillment(of: [gate.entered], timeout: 1)
    XCTAssertTrue(window.isVisible, "The window must stay open until local save ACK.")

    gate.resume(success: true)
    await fulfillment(of: [willClose], timeout: 1)
    XCTAssertFalse(window.isVisible)
  }

  func testCloseFailureKeepsWindowOpen() async {
    let window = makeVisibleWindow()
    defer { window.orderOut(nil) }
    let controller = MainWindowController(window: window)
    let gate = SuspendedFlush()
    let flushReturned = expectation(description: "failed flush returned")
    controller.flushBeforeHide = {
      let succeeded = await gate.run()
      flushReturned.fulfill()
      return succeeded
    }
    let willClose = XCTNSNotificationExpectation(name: NSWindow.willCloseNotification, object: window)
    willClose.isInverted = true

    XCTAssertFalse(controller.windowShouldClose(window))
    await fulfillment(of: [gate.entered], timeout: 1)
    gate.resume(success: false)
    await fulfillment(of: [flushReturned], timeout: 1)
    await fulfillment(of: [willClose], timeout: 0.1)

    XCTAssertTrue(window.isVisible, "A failed local save must cancel closing.")
  }

  func testDuplicateCloseRequestsShareOneFlushAndCloseOnce() async {
    let window = makeVisibleWindow()
    defer { window.orderOut(nil) }
    let controller = MainWindowController(window: window)
    let gate = SuspendedFlush()
    controller.flushBeforeHide = { await gate.run() }
    let willClose = XCTNSNotificationExpectation(name: NSWindow.willCloseNotification, object: window)

    XCTAssertFalse(controller.windowShouldClose(window))
    XCTAssertFalse(controller.windowShouldClose(window))
    await fulfillment(of: [gate.entered], timeout: 1)
    XCTAssertEqual(gate.callCount, 1, "Duplicate close requests must not submit another local save.")
    XCTAssertTrue(window.isVisible)

    gate.resume(success: true)
    await fulfillment(of: [willClose], timeout: 1)
    XCTAssertFalse(window.isVisible)
  }
}

@MainActor
private final class SuspendedFlush {
  let entered = XCTestExpectation(description: "local flush entered")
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

@MainActor
private func makeWindow() -> NSWindow {
  NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
    styleMask: [.titled, .closable, .resizable],
    backing: .buffered,
    defer: false
  )
}

@MainActor
private func makeVisibleWindow() -> NSWindow {
  let window = makeWindow()
  window.orderFrontRegardless()
  return window
}

@MainActor
private func eventually(
  timeout: Duration = .seconds(1),
  _ predicate: @MainActor () -> Bool
) async -> Bool {
  let clock = ContinuousClock()
  let deadline = clock.now.advanced(by: timeout)
  while !predicate() {
    guard clock.now < deadline else { return false }
    try? await Task.sleep(for: .milliseconds(10))
  }
  return true
}
