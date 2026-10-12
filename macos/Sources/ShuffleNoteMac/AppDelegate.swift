import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let store = NoteStore()
  private let preferences = AppPreferences.shared
  private let mainEditorFlushHandler = MainEditorFlushHandler()
  private lazy var cloudSyncController = CloudSyncController(store: store, preferences: preferences)
  private var mainWindowController: MainWindowController?
  private var quickInputController: QuickInputController?
  private var hotKeyManager: HotKeyManager?
  private var cancellables: Set<AnyCancellable> = []
  private var terminationPending = false
  private var terminationReplied = false

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    buildMainMenu()

    let quickInputController = QuickInputController(
      store: store,
      preferences: preferences,
      cloudSyncController: cloudSyncController
    )
    self.quickInputController = quickInputController
    quickInputController.lifecycleBlocked = { [weak self] in self?.terminationPending == true }

    createMainWindow(quickInputController: quickInputController)

    hotKeyManager = HotKeyManager { [weak self] action in
      switch action {
      case .showMainWindow:
        guard self?.terminationPending != true else { return }
        self?.toggleMainWindow()
      case .toggleQuickInput:
        guard self?.terminationPending != true else { return }
        self?.quickInputController?.toggle()
      }
    }
    hotKeyManager?.start()
    registerGlobalHotKeys()
    observeGlobalHotKeyChanges()
    observeLoginItemChanges()
    observeAppearanceChanges()
    observeApplicationActivation()
    applyLoginItemPreference()

    if shouldShowMainWindowAtLaunch {
      showMainWindow()
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard !terminationPending else { return .terminateLater }
    terminationPending = true
    terminationReplied = false
    mainEditorFlushHandler.setLifecyclePending(true)
    quickInputController?.setLifecyclePending(true)
    Task { @MainActor [weak self] in
      guard let self else { return }
      let mainSaved = await self.mainEditorFlushHandler.flush()
      let quickSaved = await self.quickInputController?.flushForLifecycle() ?? true
      guard !self.terminationReplied else { return }
      self.terminationReplied = true
      if !mainSaved || !quickSaved {
        self.terminationPending = false
        self.quickInputController?.setLifecyclePending(false)
        self.mainEditorFlushHandler.setLifecyclePending(false)
        self.mainWindowController?.show()
      }
      NSApp.reply(toApplicationShouldTerminate: mainSaved && quickSaved)
    }
    return .terminateLater
  }

  func applicationDidResignActive(_ notification: Notification) {
    Task { @MainActor [weak self] in
      guard let self else { return }
      _ = await self.mainEditorFlushHandler.flush()
      _ = await self.quickInputController?.flushForLifecycle()
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    guard !terminationPending else { return false }
    if !flag {
      showMainWindow()
    }
    return true
  }

  func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
    cloudSyncController.receivedPushHint()
  }

  private func createMainWindow(quickInputController: QuickInputController) {
    let rootView = MainView(
      store: store,
      preferences: preferences,
      cloudSyncController: cloudSyncController,
      quickInputController: quickInputController,
      editorFlushHandler: mainEditorFlushHandler
    )

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 739, height: 593),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.title = "ShuffleNote"
    window.titlebarAppearsTransparent = true
    window.isReleasedWhenClosed = false
    window.contentMinSize = NSSize(width: 720, height: 520)
    window.contentView = NSHostingView(rootView: rootView)
    window.center()
    mainWindowController = MainWindowController(window: window)
    mainWindowController?.flushBeforeHide = { [weak self] in
      await self?.mainEditorFlushHandler.flush() ?? true
    }
    mainWindowController?.applyPreferredAppearance(preferences.preferredAppearance)
  }

  private func showMainWindow() {
    guard !terminationPending else { return }
    mainWindowController?.show()
  }

  private func toggleMainWindow() {
    mainWindowController?.toggle()
  }

  private var shouldShowMainWindowAtLaunch: Bool {
    !preferences.launchAtLoginEnabled || preferences.showMainWindowAtLoginLaunch
  }

  @objc private func openQuickInput() {
    guard !terminationPending else { return }
    quickInputController?.showAndFocus()
  }

  @objc private func createNewNote() {
    guard !terminationPending else { return }
    showMainWindow()
    NotificationCenter.default.post(name: .createNewNote, object: nil)
  }

  @objc private func showSettings() {
    guard !terminationPending else { return }
    showMainWindow()
    NotificationCenter.default.post(name: .openSettings, object: nil)
  }

  private func observeGlobalHotKeyChanges() {
    preferences.$showMainWindowHotKey
      .dropFirst()
      .sink { [weak self] _ in
        self?.registerGlobalHotKeys()
      }
      .store(in: &cancellables)

    preferences.$toggleQuickInputHotKey
      .dropFirst()
      .sink { [weak self] _ in
        self?.registerGlobalHotKeys()
      }
      .store(in: &cancellables)
  }

  private func observeLoginItemChanges() {
    preferences.$launchAtLoginEnabled
      .dropFirst()
      .removeDuplicates()
      .sink { [weak self] _ in
        self?.applyLoginItemPreference()
      }
      .store(in: &cancellables)
  }

  private func observeAppearanceChanges() {
    preferences.$preferredAppearance
      .removeDuplicates()
      .sink { [weak self] preferredAppearance in
        NSApp.appearance = preferredAppearance.nsAppearance
        self?.mainWindowController?.applyPreferredAppearance(preferredAppearance)
      }
      .store(in: &cancellables)
  }

  private func observeApplicationActivation() {
    NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      .sink { [weak self] _ in
        self?.cloudSyncController.applicationDidBecomeActive()
      }
      .store(in: &cancellables)

  }

  private func applyLoginItemPreference() {
    guard LoginItemController.apply(enabled: preferences.launchAtLoginEnabled) else {
      preferences.launchAtLoginEnabled = false
      return
    }
  }

  private func registerGlobalHotKeys() {
    hotKeyManager?.registerHotKeys([
      (.showMainWindow, preferences.showMainWindowHotKey),
      (.toggleQuickInput, preferences.toggleQuickInputHotKey),
    ])
  }

  private func buildMainMenu() {
    let menuBar = NSMenu()
    let appItem = NSMenuItem()
    menuBar.addItem(appItem)

    let appMenu = NSMenu()
    appItem.submenu = appMenu
    appMenu.addItem(
      withTitle: "설정...",
      action: #selector(showSettings),
      keyEquivalent: ","
    )
    appMenu.addItem(NSMenuItem.separator())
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
      withTitle: "새 노트",
      action: #selector(createNewNote),
      keyEquivalent: "n"
    )
    fileMenu.addItem(NSMenuItem.separator())
    fileMenu.addItem(
      withTitle: "윈도우 닫기",
      action: #selector(NSWindow.performClose(_:)),
      keyEquivalent: "w"
    )
    fileMenu.addItem(NSMenuItem.separator())
    fileMenu.addItem(
      withTitle: "빠른 입력",
      action: #selector(openQuickInput),
      keyEquivalent: ""
    )

    let editItem = NSMenuItem()
    menuBar.addItem(editItem)
    let editMenu = NSMenu(title: "Edit")
    editItem.submenu = editMenu
    editMenu.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")

    let redoItem = NSMenuItem(title: "다시 실행", action: Selector(("redo:")), keyEquivalent: "Z")
    redoItem.keyEquivalentModifierMask = [.command, .shift]
    editMenu.addItem(redoItem)
    editMenu.addItem(NSMenuItem.separator())
    editMenu.addItem(withTitle: "잘라내기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    editMenu.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    editMenu.addItem(NSMenuItem.separator())
    editMenu.addItem(withTitle: "전체 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editMenu.addItem(withTitle: "본문에서 찾기", action: Selector(("performFind:")), keyEquivalent: "f")

    NSApp.mainMenu = menuBar
  }
}

extension Notification.Name {
  static let openSettings = Notification.Name("ShuffleNoteOpenSettings")
  static let createNewNote = Notification.Name("ShuffleNoteCreateNewNote")
}
