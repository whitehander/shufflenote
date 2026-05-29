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
    return { success: false };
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
}

export default registerWebModule(ShuffleNoteCloudKitModule, 'ShuffleNoteCloudKit');
