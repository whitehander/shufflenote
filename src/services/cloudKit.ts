import { Platform } from 'react-native';
import ShuffleNoteCloudKitModule from '../../modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKitModule';
import type {
  CloudKitAccountStatus,
  CloudKitDeletedNoteRecord,
  CloudKitNoteRecord,
  CloudKitRemoteChangeEvent,
  CloudKitSyncResult,
} from '../../modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKitModule';
import type { DeletedNote, Note } from '@/types/note';
import { DEFAULT_NOTE_MAILBOX, NOTE_MAILBOXES } from '@/constants';

const unavailableStatus: CloudKitAccountStatus = 'unavailable';

const normalizeNote = (note: Note): CloudKitNoteRecord => ({
  ...note,
  updatedAt: note.updatedAt ?? note.createdAt,
  mailbox: normalizeMailbox(note.mailbox),
  latitude: note.latitude ?? null,
  longitude: note.longitude ?? null,
});

const normalizeCloudNote = (note: CloudKitNoteRecord): Note => ({
  ...note,
  updatedAt: note.updatedAt ?? note.createdAt,
  mailbox: normalizeMailbox(note.mailbox),
  latitude: note.latitude ?? null,
  longitude: note.longitude ?? null,
});

const normalizeDeletedNote = (note: DeletedNote): CloudKitDeletedNoteRecord => ({
  id: note.id,
  deletedAt: note.deletedAt,
});

const normalizeMailbox = (mailbox: CloudKitNoteRecord['mailbox'] | null | undefined): Note['mailbox'] => (
  NOTE_MAILBOXES.includes(mailbox as Note['mailbox']) ? mailbox as Note['mailbox'] : DEFAULT_NOTE_MAILBOX
);

export class CloudKitService {
  private static isAvailable(): boolean {
    return Platform.OS === 'ios' && Boolean(ShuffleNoteCloudKitModule);
  }

  static async checkAccountStatus(): Promise<CloudKitAccountStatus> {
    if (!this.isAvailable()) {
      return unavailableStatus;
    }

    return ShuffleNoteCloudKitModule.checkAccountStatus();
  }

  static async ensureSubscription(): Promise<boolean> {
    if (!this.isAvailable()) {
      return false;
    }

    const accountStatus = await this.checkAccountStatus();
    if (accountStatus !== 'available') {
      return false;
    }

    await ShuffleNoteCloudKitModule.registerForRemoteNotifications();
    const result = await ShuffleNoteCloudKitModule.ensureSubscription();
    return result.success;
  }

  static async syncNotes(
    notes: Note[],
    deletedNotes: DeletedNote[] = [],
  ): Promise<CloudKitSyncResult & { notes: Note[] }> {
    if (!this.isAvailable()) {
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

    const accountStatus = await this.checkAccountStatus();
    if (accountStatus !== 'available') {
      throw new Error(`iCloud account not available: ${accountStatus}`);
    }

    await ShuffleNoteCloudKitModule.registerForRemoteNotifications();
    const result = await ShuffleNoteCloudKitModule.syncNotes(
      notes.map(normalizeNote),
      deletedNotes.map(normalizeDeletedNote),
    );
    return {
      ...result,
      notes: result.notes.map(normalizeCloudNote),
      deletedNoteIDs: result.deletedNoteIDs ?? [],
      deletedCount: result.deletedCount ?? 0,
      clearedDeletedNoteIDs: result.clearedDeletedNoteIDs ?? [],
    };
  }

  static async syncNotesToCloud(notes: Note[]): Promise<{ success: boolean; savedCount: number }> {
    if (!this.isAvailable()) {
      throw new Error('CloudKit is not available on this platform');
    }

    const accountStatus = await this.checkAccountStatus();
    if (accountStatus !== 'available') {
      throw new Error(`iCloud account not available: ${accountStatus}`);
    }

    return ShuffleNoteCloudKitModule.saveNotes(notes.map(normalizeNote));
  }

  static async fetchNotesFromCloud(): Promise<Note[]> {
    if (!this.isAvailable()) {
      throw new Error('CloudKit is not available on this platform');
    }

    const accountStatus = await this.checkAccountStatus();
    if (accountStatus !== 'available') {
      throw new Error(`iCloud account not available: ${accountStatus}`);
    }

    const result = await ShuffleNoteCloudKitModule.fetchNotes();
    return result.notes.map(normalizeCloudNote);
  }

  static async deleteAllNotesFromCloud(): Promise<{ success: boolean; deletedCount: number }> {
    if (!this.isAvailable()) {
      throw new Error('CloudKit is not available on this platform');
    }

    const accountStatus = await this.checkAccountStatus();
    if (accountStatus !== 'available') {
      throw new Error(`iCloud account not available: ${accountStatus}`);
    }

    return ShuffleNoteCloudKitModule.deleteAllNotes();
  }

  static async isCloudKitAvailable(): Promise<boolean> {
    return (await this.checkAccountStatus()) === 'available';
  }

  static subscribeToRemoteChanges(listener: (event: CloudKitRemoteChangeEvent) => void) {
    if (!this.isAvailable()) {
      return { remove: () => undefined };
    }

    return ShuffleNoteCloudKitModule.addListener('onRemoteChange', listener);
  }
}

export default CloudKitService;
