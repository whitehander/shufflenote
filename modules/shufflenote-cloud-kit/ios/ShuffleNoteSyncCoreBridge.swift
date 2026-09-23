import Foundation

#if canImport(ShuffleNoteSyncCore)
import ShuffleNoteSyncCore

enum ShuffleNoteSyncCoreBridge {
  static func isAvailable() -> Bool {
    true
  }
}
#else
enum ShuffleNoteSyncCoreBridge {
  static func isAvailable() -> Bool {
    false
  }
}
#endif
