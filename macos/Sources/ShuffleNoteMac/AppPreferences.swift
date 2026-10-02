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

  @Published var preferredAppearance: PreferredAppearance {
    didSet {
      switch preferredAppearance {
      case .system:
        defaults.removeObject(forKey: Keys.preferredAppearance)
      case .light, .dark:
        defaults.set(preferredAppearance.rawValue, forKey: Keys.preferredAppearance)
      }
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

  @Published var launchAtLoginEnabled: Bool {
    didSet {
      defaults.set(launchAtLoginEnabled, forKey: Keys.launchAtLoginEnabled)
    }
  }

  @Published var showMainWindowAtLoginLaunch: Bool {
    didSet {
      defaults.set(showMainWindowAtLoginLaunch, forKey: Keys.showMainWindowAtLoginLaunch)
    }
  }

  @Published var editorActionOrder: [EditorActionID] {
    didSet {
      defaults.set(editorActionOrder.map(\.rawValue), forKey: Keys.editorActionOrder)
    }
  }

  private let defaults: UserDefaults

  private enum Keys {
    static let quickCloseMode = "quickCloseMode"
    static let quickReopenDelaySeconds = "quickReopenDelaySeconds"
    static let preferredAppearance = "preferredAppearance"
    static let quickInputWindowX = "quickInputWindowX"
    static let quickInputWindowY = "quickInputWindowY"
    static let showMainWindowHotKeyCode = "showMainWindowHotKeyCode"
    static let showMainWindowHotKeyModifiers = "showMainWindowHotKeyModifiers"
    static let toggleQuickInputHotKeyCode = "toggleQuickInputHotKeyCode"
    static let toggleQuickInputHotKeyModifiers = "toggleQuickInputHotKeyModifiers"
    static let iCloudSyncEnabled = "iCloudSyncEnabled"
    static let launchAtLoginEnabled = "launchAtLoginEnabled"
    static let showMainWindowAtLoginLaunch = "showMainWindowAtLoginLaunch"
    static let editorActionOrder = "editorActionOrder"
    static let legacyMacBundleDefaultsMigrated = "legacyMacBundleDefaultsMigrated"

    static let migratableKeys = [
      quickCloseMode,
      quickReopenDelaySeconds,
      preferredAppearance,
      quickInputWindowX,
      quickInputWindowY,
      showMainWindowHotKeyCode,
      showMainWindowHotKeyModifiers,
      toggleQuickInputHotKeyCode,
      toggleQuickInputHotKeyModifiers,
      iCloudSyncEnabled,
      launchAtLoginEnabled,
      showMainWindowAtLoginLaunch,
      editorActionOrder
    ]
  }

  init(defaults: UserDefaults = .standard, legacyDefaults: UserDefaults? = nil) {
    self.defaults = defaults
    Self.migrateLegacyMacBundleDefaults(to: defaults, legacyDefaults: legacyDefaults)

    let storedMode = defaults.string(forKey: Keys.quickCloseMode)
    quickCloseMode = storedMode.flatMap(QuickCloseMode.init(rawValue:)) ?? .immediate

    let storedDelay = defaults.double(forKey: Keys.quickReopenDelaySeconds)
    quickReopenDelaySeconds = storedDelay > 0 ? storedDelay : 5

    let storedAppearance = defaults.string(forKey: Keys.preferredAppearance)
    preferredAppearance = storedAppearance.flatMap(PreferredAppearance.init(rawValue:)) ?? .system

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
    launchAtLoginEnabled = defaults.bool(forKey: Keys.launchAtLoginEnabled)
    showMainWindowAtLoginLaunch = defaults.object(forKey: Keys.showMainWindowAtLoginLaunch) as? Bool ?? true
    editorActionOrder = EditorActionID.normalize(defaults.stringArray(forKey: Keys.editorActionOrder))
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

  private static func migrateLegacyMacBundleDefaults(to defaults: UserDefaults, legacyDefaults: UserDefaults?) {
    guard defaults.object(forKey: Keys.legacyMacBundleDefaultsMigrated) == nil else {
      return
    }

    let legacy: UserDefaults?
    if let legacyDefaults {
      legacy = legacyDefaults
    } else if defaults === UserDefaults.standard {
      legacy = UserDefaults(suiteName: "com.whitehander.shufflenote.mac")
    } else {
      legacy = nil
    }

    guard let legacy else {
      return
    }

    for key in Keys.migratableKeys where defaults.object(forKey: key) == nil {
      if let value = legacy.object(forKey: key) {
        defaults.set(value, forKey: key)
      }
    }
    defaults.set(true, forKey: Keys.legacyMacBundleDefaultsMigrated)
  }
}
