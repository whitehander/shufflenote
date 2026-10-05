import { NativeModule, registerWebModule } from 'expo';
import type { CloudKitDeletedNoteRecord, CloudKitNoteRecord } from './ShuffleNoteCloudKit.types';

class ShuffleNoteCloudKitModule extends NativeModule {
  async checkAccountStatus() {
    return 'unavailable';
  }

  async ensureSubscription() {
    return { success: false };
  }

  async registerForRemoteNotifications() {
    return { requested: false };
  }

  async syncNotes(notes: CloudKitNoteRecord[], deletedNotes: CloudKitDeletedNoteRecord[]) {
    return {
      notes,
      uploadedCount: 0,
      downloadedCount: 0,
      deletedNoteIDs: [],
      deletedCount: 0,
      clearedDeletedNoteIDs: deletedNotes.map((note) => note.id),
      changed: false,
    };
  }

  async saveNotes(notes: CloudKitNoteRecord[]) {
    return { success: false, savedCount: notes.length };
  }

  async fetchNotes() {
    return { notes: [] };
  }

  async deleteAllNotes() {
    return { success: false, deletedCount: 0 };
  }

  async listShareRequests() { return []; }
  async markShareRequestImported() { return; }
  async acknowledgeShareOpenRequests() { return; }

  configureSyncCore(databaseName: string) {
    return { success: false, databasePath: databaseName };
  }

  recoverLocalProjection() {
    return { success: false, recoveredCount: 0, tombstonedCount: 0, seededLegacyCount: 0 };
  }

  localSQLiteInventory() {
    return { success: false, completeness: 'error', fingerprint: null, liveCount: null, tombstoneCount: null };
  }

  commitLocalDocument() {
    return { success: false, scope: 'local' };
  }

  deleteLocalDocument() {
    return { success: false, scope: 'local' };
  }
}

export default registerWebModule(ShuffleNoteCloudKitModule, 'ShuffleNoteCloudKit');
