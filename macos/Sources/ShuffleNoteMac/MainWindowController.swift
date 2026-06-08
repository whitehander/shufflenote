import AppKit

@MainActor
final class MainWindowController {
  private let window: NSWindow
  private let application: NSApplication

  init(window: NSWindow, application: NSApplication = .shared) {
    self.window = window
    self.application = application
  }

  func show() {
    if !window.isVisible {
      window.center()
    }
    application.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  func toggle() {
    if window.isVisible {
      window.orderOut(nil)
    } else {
      show()
    }
  }

  func applyPreferredAppearance(_ preferredAppearance: PreferredAppearance) {
    window.appearance = preferredAppearance.nsAppearance
  }
}
