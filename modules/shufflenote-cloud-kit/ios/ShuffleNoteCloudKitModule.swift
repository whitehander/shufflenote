import ExpoModulesCore
import Foundation
import UIKit

extension Notification.Name {
  static let shuffleNoteCloudKitRemoteChange = Notification.Name("ShuffleNoteCloudKitRemoteChange")
}

public class ShuffleNoteCloudKitModule: Module {
  private let store = ShuffleNoteICloudDriveStore()
  private var observer: NSObjectProtocol?

  public func definition() -> ModuleDefinition {
    Name("ShuffleNoteCloudKit")
    Events("onRemoteChange")

    OnCreate { [weak self] in
      self?.observer = NotificationCenter.default.addObserver(
        forName: .shuffleNoteCloudKitRemoteChange,
        object: nil,
        queue: .main
      ) { notification in
        let reason = notification.userInfo?["reason"] as? String ?? "foreground"
        self?.sendEvent("onRemoteChange", ["reason": reason])
      }
    }

    OnDestroy { [weak self] in
      if let observer = self?.observer {
        NotificationCenter.default.removeObserver(observer)
      }
      self?.observer = nil
    }

    OnAppBecomesActive {
      NotificationCenter.default.post(
        name: .shuffleNoteCloudKitRemoteChange,
        object: nil,
        userInfo: ["reason": "foreground"]
      )
    }

    AsyncFunction("checkAccountStatus") { [store] () -> String in
      store.accountStatus()
    }

    AsyncFunction("ensureSubscription") { [store] () -> [String: Any] in
      try store.ensureNotesDirectory()
      return ["success": true]
    }

    AsyncFunction("registerForRemoteNotifications") { () -> [String: Any] in
      ["success": true]
    }

    AsyncFunction("syncNotes") { [store] (notes: [ShuffleNoteCloudNote], deletedNotes: [ShuffleNoteCloudDeletedNote]) -> [String: Any] in
      try store.syncNotes(notes: notes, deletedNotes: deletedNotes)
    }

    AsyncFunction("saveNotes") { [store] (notes: [ShuffleNoteCloudNote]) -> [String: Any] in
      ["success": true, "savedCount": try store.saveNotes(notes)]
    }

    AsyncFunction("fetchNotes") { [store] () -> [String: Any] in
      ["notes": try store.fetchNotes()]
    }

    AsyncFunction("deleteAllNotes") { [store] () -> [String: Any] in
      ["success": true, "deletedCount": try store.deleteAllNotes()]
    }

    AsyncFunction("runSyncCoreSmokeTest") { () -> [String: Any] in
      try ShuffleNoteSyncCoreBridge.runSmokeTest()
    }
  }
}

public class ShuffleNoteCloudKitAppDelegateSubscriber: ExpoAppDelegateSubscriber {
  public func applicationDidBecomeActive(_ application: UIApplication) {
    NotificationCenter.default.post(
      name: .shuffleNoteCloudKitRemoteChange,
      object: nil,
      userInfo: ["reason": "foreground"]
    )
  }
}
