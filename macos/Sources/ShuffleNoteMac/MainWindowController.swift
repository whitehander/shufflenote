import AppKit

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
  private let window: NSWindow
  private let application: NSApplication
  private var closeApproved = false
  private var closePending = false
  private var transitionToken: UInt64 = 0
  var flushBeforeHide: (@MainActor () async -> Bool)?

  init(window: NSWindow, application: NSApplication = .shared) {
    self.window = window
    self.application = application
    super.init()
    window.delegate = self
  }

  func show() {
    transitionToken &+= 1
    closePending = false
    if !window.isVisible {
      window.center()
    }
    application.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  func toggle() {
    if window.isVisible {
      transitionToken &+= 1
      let token = transitionToken
      Task { @MainActor [weak self] in
        guard let self else { return }
        let didFlush = await self.flushBeforeHide?() ?? true
        guard didFlush, self.transitionToken == token else { return }
        self.window.orderOut(nil)
      }
    } else {
      show()
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if closeApproved { closeApproved = false; return true }
    guard !closePending else { return false }
    closePending = true
    transitionToken &+= 1
    let token = transitionToken
    Task { @MainActor [weak self] in
      guard let self else { return }
      let didFlush = await self.flushBeforeHide?() ?? true
      self.closePending = false
      guard didFlush, self.transitionToken == token else { return }
      self.closeApproved = true
      self.window.performClose(nil)
    }
    return false
  }

  func applyPreferredAppearance(_ preferredAppearance: PreferredAppearance) {
    window.appearance = preferredAppearance.nsAppearance
  }
}
