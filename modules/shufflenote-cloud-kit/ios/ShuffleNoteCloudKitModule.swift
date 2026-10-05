import ExpoModulesCore
import Foundation
@preconcurrency import CloudKit
import ShuffleNoteSyncCore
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

    AsyncFunction("checkAccountStatus") { () -> String in
      guard ShuffleNoteSyncMigrationSafety.cloudSyncApproved else {
        return "couldNotDetermine"
      }
      return await cloudKitAccountStatus()
    }

    AsyncFunction("ensureSubscription") { () -> [String: Any] in
      guard ShuffleNoteSyncMigrationSafety.cloudSyncApproved else {
        return ["success": false]
      }
      let repository = try ShuffleNoteSyncCoreBridge.repository(databaseName: "shufflenote.db")
      let client = ShuffleNoteCloudKitClient(environment: .development)
      let account = try await client.currentAccount()
      let epoch = max(try repository.zoneState(scope: account.scope).accountEpoch, 1)
      let report = try await ShuffleNoteSyncScheduler(
        coordinator: ShuffleNoteSyncCoordinator(
          repository: repository,
          client: client,
          actorContext: "ios-cloudkit-v2-subscription"
        )
      ).subscriptionHint(scope: account.scope, accountEpoch: epoch)
      return ["success": report.subscriptionReady]
    }

    AsyncFunction("registerForRemoteNotifications") { () -> [String: Any] in
      guard ShuffleNoteSyncMigrationSafety.cloudSyncApproved else {
        return ["requested": false]
      }
      await MainActor.run {
        UIApplication.shared.registerForRemoteNotifications()
      }
      return ["requested": true]
    }

    AsyncFunction("syncNotes") { (notes: [ShuffleNoteCloudNote], deletedNotes: [ShuffleNoteCloudDeletedNote]) -> [String: Any] in
      try await ShuffleNoteSyncCoreBridge.syncCloudDocuments(
        databaseName: "shufflenote.db",
        notes: notes,
        deletedNotes: deletedNotes
      )
    }

    AsyncFunction("saveNotes") { [store] (notes: [ShuffleNoteCloudNote]) -> [String: Any] in
      try ensureCloudSyncMigrationApproved()
      return ["success": true, "savedCount": try store.saveNotes(notes)]
    }

    AsyncFunction("fetchNotes") { [store] () -> [String: Any] in
      try ensureCloudSyncMigrationApproved()
      return ["notes": try store.fetchNotes()]
    }

    AsyncFunction("listShareRequests") { () -> [[String: Any]] in
      try ShuffleNoteShareInboxBridge.listRequests()
    }
    AsyncFunction("markShareRequestImported") { (requestId: String) in
      try ShuffleNoteShareInboxBridge.markImported(requestId)
    }
    AsyncFunction("acknowledgeShareOpenRequests") { (requestIds: [String]) in
      try ShuffleNoteShareInboxBridge.ackOpen(requestIds)
    }

    AsyncFunction("deleteAllNotes") { [store] () -> [String: Any] in
      try ensureCloudSyncMigrationApproved()
      return ["success": true, "deletedCount": try store.deleteAllNotes()]
    }

    AsyncFunction("runSyncCoreSmokeTest") { () -> [String: Any] in
      try ShuffleNoteSyncCoreBridge.runSmokeTest()
    }

    Function("configureSyncCore") { (databaseName: String) -> [String: Any] in
      let url = try ShuffleNoteSyncCoreBridge.databaseURL(databaseName: databaseName)
      _ = try ShuffleNoteSyncCoreBridge.repository(databaseName: databaseName)
      return ["success": true, "databasePath": url.path]
    }

    Function("recoverLocalProjection") { (databaseName: String) -> [String: Any] in
      try ShuffleNoteSyncCoreBridge.recoverLocalProjection(databaseName: databaseName)
    }

    Function("localSQLiteInventory") { (databaseName: String) -> [String: Any] in
      ShuffleNoteSyncCoreBridge.localSQLiteInventory(databaseName: databaseName)
    }

    Function("commitLocalDocument") { (databaseName: String, note: ShuffleNoteCloudNote) -> [String: Any] in
      try ShuffleNoteSyncCoreBridge.commitLocalDocument(databaseName: databaseName, note: note)
    }

    Function("deleteLocalDocument") { (databaseName: String, id: String) -> [String: Any] in
      try ShuffleNoteSyncCoreBridge.deleteLocalDocument(databaseName: databaseName, id: id)
    }
  }
}

private func ensureCloudSyncMigrationApproved() throws {
  guard ShuffleNoteSyncMigrationSafety.cloudSyncApproved else {
    throw NSError(
      domain: "ShuffleNoteCloudKit",
      code: 7,
      userInfo: [NSLocalizedDescriptionKey: ShuffleNoteSyncMigrationSafety.holdMessage]
    )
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

  public func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    NotificationCenter.default.post(
      name: .shuffleNoteCloudKitRemoteChange,
      object: nil,
      userInfo: ["reason": "remoteNotification"]
    )
    completionHandler(.noData)
  }
}

private func cloudKitAccountStatus() async -> String {
  do {
    switch try await CKContainer(identifier: ShuffleNoteSyncCloudKitContract.containerIdentifier).accountStatus() {
    case .available:
      return "available"
    case .noAccount:
      return "noAccount"
    case .restricted:
      return "restricted"
    case .couldNotDetermine:
      return "couldNotDetermine"
    case .temporarilyUnavailable:
      return "temporarilyUnavailable"
    @unknown default:
      return "unknown"
    }
  } catch {
    return "unknown"
  }
}
