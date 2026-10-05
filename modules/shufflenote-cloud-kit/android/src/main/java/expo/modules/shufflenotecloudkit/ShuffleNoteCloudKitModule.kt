package expo.modules.shufflenotecloudkit

import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition

class ShuffleNoteCloudKitModule : Module() {
  override fun definition() = ModuleDefinition {
    Name("ShuffleNoteCloudKit")
    Events("onRemoteChange")

    AsyncFunction("checkAccountStatus") {
      "unavailable"
    }

    AsyncFunction("ensureSubscription") {
      mapOf("success" to false)
    }

    AsyncFunction("registerForRemoteNotifications") {
      mapOf("requested" to false)
    }

    AsyncFunction("syncNotes") { notes: List<Map<String, Any?>>, deletedNotes: List<Map<String, Any?>> ->
      mapOf(
        "notes" to notes,
        "uploadedCount" to 0,
        "downloadedCount" to 0,
        "deletedNoteIDs" to emptyList<String>(),
        "deletedCount" to 0,
        "clearedDeletedNoteIDs" to deletedNotes.mapNotNull { it["id"] as? String },
        "changed" to false
      )
    }

    AsyncFunction("saveNotes") { notes: List<Map<String, Any?>> ->
      mapOf("success" to false, "savedCount" to notes.size)
    }

    AsyncFunction("fetchNotes") {
      mapOf("notes" to emptyList<Map<String, Any?>>())
    }

    AsyncFunction("deleteAllNotes") {
      mapOf("success" to false, "deletedCount" to 0)
    }

    AsyncFunction("listShareRequests") { emptyList<Map<String, Any>>() }
    AsyncFunction("markShareRequestImported") { _: String -> }
    AsyncFunction("acknowledgeShareOpenRequests") { _: List<String> -> }

    Function("configureSyncCore") { databaseName: String ->
      mapOf("success" to false, "databasePath" to databaseName)
    }

    Function("recoverLocalProjection") {
      mapOf("success" to false, "recoveredCount" to 0, "tombstonedCount" to 0, "seededLegacyCount" to 0)
    }

    Function("commitLocalDocument") { _: String, _: Map<String, Any?> ->
      mapOf("success" to false, "scope" to "local")
    }

    Function("deleteLocalDocument") { _: String, _: String ->
      mapOf("success" to false, "scope" to "local")
    }
  }
}
