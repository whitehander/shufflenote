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

  private let defaults: UserDefaults

  private enum Keys {
    static let quickCloseMode = "quickCloseMode"
    static let quickReopenDelaySeconds = "quickReopenDelaySeconds"
    static let quickInputWindowX = "quickInputWindowX"
    static let quickInputWindowY = "quickInputWindowY"
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults

    let storedMode = defaults.string(forKey: Keys.quickCloseMode)
    quickCloseMode = storedMode.flatMap(QuickCloseMode.init(rawValue:)) ?? .immediate

    let storedDelay = defaults.double(forKey: Keys.quickReopenDelaySeconds)
    quickReopenDelaySeconds = storedDelay > 0 ? storedDelay : 5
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
}
