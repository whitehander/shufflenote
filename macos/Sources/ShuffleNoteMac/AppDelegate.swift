import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let store = NoteStore()
  private let preferences = AppPreferences.shared
  private var mainWindow: NSWindow?
  private var quickInputController: QuickInputController?
  private var hotKeyManager: HotKeyManager?

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    buildMainMenu()

    let quickInputController = QuickInputController(store: store, preferences: preferences)
    self.quickInputController = quickInputController

    createMainWindow(quickInputController: quickInputController)

    hotKeyManager = HotKeyManager { [weak self] action in
      switch action {
      case .showMainWindow:
        self?.showMainWindow()
      case .toggleQuickInput:
        self?.quickInputController?.toggle()
      }
    }
    hotKeyManager?.registerDefaults()

    showMainWindow()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  private func createMainWindow(quickInputController: QuickInputController) {
    let rootView = MainView(
      store: store,
      preferences: preferences,
      quickInputController: quickInputController
    )

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.title = "ShuffleNote"
    window.titlebarAppearsTransparent = true
    window.isReleasedWhenClosed = false
    window.contentMinSize = NSSize(width: 980, height: 620)
    window.contentView = NSHostingView(rootView: rootView)
    window.center()
    mainWindow = window
  }

  private func showMainWindow() {
    guard let mainWindow else {
      return
    }

    if !mainWindow.isVisible {
      mainWindow.center()
    }
    NSApp.activate(ignoringOtherApps: true)
    mainWindow.makeKeyAndOrderFront(nil)
  }

  @objc private func openQuickInput() {
    quickInputController?.showAndFocus()
  }

  @objc private func showSettings() {
    showMainWindow()
  }

  private func buildMainMenu() {
    let menuBar = NSMenu()
    let appItem = NSMenuItem()
    menuBar.addItem(appItem)

    let appMenu = NSMenu()
    appItem.submenu = appMenu
    appMenu.addItem(
      withTitle: "ShuffleNote 종료",
      action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q"
    )

    let fileItem = NSMenuItem()
    menuBar.addItem(fileItem)
    let fileMenu = NSMenu(title: "File")
    fileItem.submenu = fileMenu
    fileMenu.addItem(
      withTitle: "빠른 입력",
      action: #selector(openQuickInput),
      keyEquivalent: "n"
    )

    NSApp.mainMenu = menuBar
  }
}
