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
      mapOf("success" to false)
    }

    AsyncFunction("syncNotes") { notes: List<Map<String, Any?>> ->
      mapOf(
        "notes" to notes,
        "uploadedCount" to 0,
        "downloadedCount" to 0,
        "deletedNoteIDs" to emptyList<String>(),
        "deletedCount" to 0,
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
  }
}
