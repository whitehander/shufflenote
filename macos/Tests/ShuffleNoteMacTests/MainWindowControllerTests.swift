import AppKit
import XCTest
@testable import ShuffleNoteMac

@MainActor
final class MainWindowControllerTests: XCTestCase {
  func testApplyPreferredAppearanceUpdatesWindowAppearance() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
      styleMask: [.titled, .closable, .resizable],
      backing: .buffered,
      defer: false
    )
    defer {
      window.orderOut(nil)
    }

    let controller = MainWindowController(window: window)

    controller.applyPreferredAppearance(.dark)
    XCTAssertEqual(window.appearance?.name, .darkAqua)

    controller.applyPreferredAppearance(.light)
    XCTAssertEqual(window.appearance?.name, .aqua)

    controller.applyPreferredAppearance(.system)
    XCTAssertNil(window.appearance)
  }

  func testToggleShowsAndHidesMainWindow() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
      styleMask: [.titled, .closable, .resizable],
      backing: .buffered,
      defer: false
    )
    defer {
      window.orderOut(nil)
    }

    let controller = MainWindowController(window: window)

    XCTAssertFalse(window.isVisible)

    controller.toggle()

    XCTAssertTrue(window.isVisible)

    controller.toggle()

    XCTAssertFalse(window.isVisible)
  }

}
