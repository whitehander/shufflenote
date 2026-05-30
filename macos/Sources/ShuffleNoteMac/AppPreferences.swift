import Combine
import Foundation

@MainActor
final class AppPreferences: ObservableObject {
  static let shared = AppPreferences()

  @Published var quickCloseMode: QuickCloseMode {
    didSet {
      defaults.set(quickCloseMode.rawValue, forKey: Keys.quickCloseMode)
    }
  }

  @Published var quickReopenDelaySeconds: Double {
    didSet {
      defaults.set(quickReopenDelaySeconds, forKey: Keys.quickReopenDelaySeconds)
    }
  }

  @Published var showMainWindowHotKey: GlobalHotKey {
    didSet {
      saveHotKey(showMainWindowHotKey, keyCodeKey: Keys.showMainWindowHotKeyCode, modifiersKey: Keys.showMainWindowHotKeyModifiers)
    }
  }

  @Published var toggleQuickInputHotKey: GlobalHotKey {
    didSet {
      saveHotKey(toggleQuickInputHotKey, keyCodeKey: Keys.toggleQuickInputHotKeyCode, modifiersKey: Keys.toggleQuickInputHotKeyModifiers)
    }
  }

  @Published var iCloudSyncEnabled: Bool {
    didSet {
      defaults.set(iCloudSyncEnabled, forKey: Keys.iCloudSyncEnabled)
    }
  }

  private let defaults: UserDefaults

  private enum Keys {
    static let quickCloseMode = "quickCloseMode"
    static let quickReopenDelaySeconds = "quickReopenDelaySeconds"
    static let quickInputWindowX = "quickInputWindowX"
    static let quickInputWindowY = "quickInputWindowY"
    static let showMainWindowHotKeyCode = "showMainWindowHotKeyCode"
    static let showMainWindowHotKeyModifiers = "showMainWindowHotKeyModifiers"
    static let toggleQuickInputHotKeyCode = "toggleQuickInputHotKeyCode"
    static let toggleQuickInputHotKeyModifiers = "toggleQuickInputHotKeyModifiers"
    static let iCloudSyncEnabled = "iCloudSyncEnabled"
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults

    let storedMode = defaults.string(forKey: Keys.quickCloseMode)
    quickCloseMode = storedMode.flatMap(QuickCloseMode.init(rawValue:)) ?? .immediate

    let storedDelay = defaults.double(forKey: Keys.quickReopenDelaySeconds)
    quickReopenDelaySeconds = storedDelay > 0 ? storedDelay : 5

    showMainWindowHotKey = Self.loadHotKey(
      defaults: defaults,
      keyCodeKey: Keys.showMainWindowHotKeyCode,
      modifiersKey: Keys.showMainWindowHotKeyModifiers,
      fallback: .defaultShowMainWindow
    )
    toggleQuickInputHotKey = Self.loadHotKey(
      defaults: defaults,
      keyCodeKey: Keys.toggleQuickInputHotKeyCode,
      modifiersKey: Keys.toggleQuickInputHotKeyModifiers,
      fallback: .defaultToggleQuickInput
    )

    iCloudSyncEnabled = defaults.bool(forKey: Keys.iCloudSyncEnabled)
  }

  func quickInputWindowPosition() -> WindowPosition? {
    guard
      let x = defaults.object(forKey: Keys.quickInputWindowX) as? Double,
      let y = defaults.object(forKey: Keys.quickInputWindowY) as? Double
    else {
      return nil
    }

    return WindowPosition(x: x, y: y)
  }

  func setQuickInputWindowPosition(_ position: WindowPosition) {
    defaults.set(position.x, forKey: Keys.quickInputWindowX)
    defaults.set(position.y, forKey: Keys.quickInputWindowY)
  }

  private func saveHotKey(_ hotKey: GlobalHotKey, keyCodeKey: String, modifiersKey: String) {
    defaults.set(Int(hotKey.keyCode), forKey: keyCodeKey)
    defaults.set(Int(hotKey.modifiers), forKey: modifiersKey)
  }

  private static func loadHotKey(
    defaults: UserDefaults,
    keyCodeKey: String,
    modifiersKey: String,
    fallback: GlobalHotKey
  ) -> GlobalHotKey {
    guard
      let keyCode = defaults.object(forKey: keyCodeKey) as? Int,
      let modifiers = defaults.object(forKey: modifiersKey) as? Int,
      keyCode > 0,
      modifiers > 0
    else {
      return fallback
    }

    return GlobalHotKey(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers))
  }
}
