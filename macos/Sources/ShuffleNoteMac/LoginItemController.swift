import Foundation
import ServiceManagement

enum LoginItemController {
  static func apply(enabled: Bool) -> Bool {
    guard Bundle.main.bundleURL.pathExtension == "app" else {
      return true
    }

    do {
      if enabled {
        if SMAppService.mainApp.status != .enabled {
          try SMAppService.mainApp.register()
        }
      } else if SMAppService.mainApp.status == .enabled {
        try SMAppService.mainApp.unregister()
      }
      return true
    } catch {
      NSLog("ShuffleNote login item update failed: \(error.localizedDescription)")
      return false
    }
  }
}
