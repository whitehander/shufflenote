import AppKit

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
  private let window: NSWindow
  private let application: NSApplication
  var flushBeforeHide: (() -> Bool)?

  init(window: NSWindow, application: NSApplication = .shared) {
    self.window = window
    self.application = application
    super.init()
    window.delegate = self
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
      guard flushBeforeHide?() ?? true else { return }
      window.orderOut(nil)
    } else {
      show()
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    flushBeforeHide?() ?? true
  }

  func applyPreferredAppearance(_ preferredAppearance: PreferredAppearance) {
    window.appearance = preferredAppearance.nsAppearance
  }
}
