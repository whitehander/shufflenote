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
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults

    let storedMode = defaults.string(forKey: Keys.quickCloseMode)
    quickCloseMode = storedMode.flatMap(QuickCloseMode.init(rawValue:)) ?? .immediate

    let storedDelay = defaults.double(forKey: Keys.quickReopenDelaySeconds)
    quickReopenDelaySeconds = storedDelay > 0 ? storedDelay : 5
  }
}
