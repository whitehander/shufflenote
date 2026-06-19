import type {
  CloudKitAccountStatus as ICloudDriveAccountStatus,
  CloudKitDeletedNoteRecord as ICloudDriveDeletedNoteRecord,
  CloudKitNoteRecord as ICloudDriveNoteRecord,
  CloudKitRemoteChangeEvent as ICloudDriveRemoteChangeEvent,
  CloudKitSyncResult as ICloudDriveSyncResult,
} from '../../modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKitModule';
import type { DeletedNote, Note } from '../types/note';

export type { ICloudDriveAccountStatus, ICloudDriveRemoteChangeEvent, ICloudDriveSyncResult };
export type ICloudDriveNoteSyncResult = Omit<ICloudDriveSyncResult, 'notes'> & { readonly notes: readonly Note[] };

export interface NativeICloudDriveClient {
  readonly checkAccountStatus: () => Promise<ICloudDriveAccountStatus>;
  readonly ensureSubscription: () => Promise<{ readonly success: boolean }>;
  readonly registerForRemoteNotifications: () => Promise<{ readonly success: boolean }>;
  readonly syncNotes: (
    notes: ICloudDriveNoteRecord[],
    deletedNotes: ICloudDriveDeletedNoteRecord[],
  ) => Promise<ICloudDriveSyncResult>;
  readonly saveNotes: (notes: ICloudDriveNoteRecord[]) => Promise<{ readonly success: boolean; readonly savedCount: number }>;
  readonly fetchNotes: () => Promise<{ readonly notes: readonly ICloudDriveNoteRecord[] }>;
  readonly deleteAllNotes: () => Promise<{ readonly success: boolean; readonly deletedCount: number }>;
  readonly addListener: (
    eventName: 'onRemoteChange',
    listener: (event: ICloudDriveRemoteChangeEvent) => void,
  ) => { readonly remove: () => void };
}

interface ICloudDriveServiceOptions {
  readonly platformOS: string;
  readonly nativeClient: NativeICloudDriveClient | null;
}

const unavailableStatus: ICloudDriveAccountStatus = 'unavailable';
const DELETE_TOMBSTONE_RETENTION_MS = 7 * 24 * 60 * 60 * 1_000;

const normalizeContent = (content: string): string => content.normalize('NFC');

const normalizeNote = (note: Note): ICloudDriveNoteRecord => ({
  ...note,
  content: normalizeContent(note.content),
  updatedAt: note.updatedAt ?? note.createdAt,
  latitude: note.latitude ?? null,
  longitude: note.longitude ?? null,
});

const normalizeCloudNote = (note: ICloudDriveNoteRecord): Note => ({
  ...note,
  content: normalizeContent(note.content),
  updatedAt: note.updatedAt ?? note.createdAt,
  latitude: note.latitude ?? null,
  longitude: note.longitude ?? null,
});

const normalizeDeletedNote = (note: DeletedNote): ICloudDriveDeletedNoteRecord => ({
  id: note.id,
  deletedAt: note.deletedAt,
});

const syncableNotes = (notes: readonly Note[]): readonly Note[] =>
  notes.filter((note) => note.content.trim().length > 0);

export const retainedDeletedNoteIDsForSync = (
  deletedNotes: readonly DeletedNote[],
  clearedDeletedNoteIDs: readonly string[],
  now = Date.now(),
): readonly string[] => {
  const clearedIDSet = new Set(clearedDeletedNoteIDs);
  return deletedNotes
    .filter((note) => clearedIDSet.has(note.id))
    .filter((note) => now - note.deletedAt < DELETE_TOMBSTONE_RETENTION_MS)
    .map((note) => note.id);
};

export const syncedNotesExcludingDeletedIDs = (
  notes: readonly Note[],
  deletedNotes: readonly DeletedNote[],
): readonly Note[] => {
  const deletedIDSet = new Set(deletedNotes.map((note) => note.id));
  return notes.filter((note) => !deletedIDSet.has(note.id));
};

export class ICloudDriveUnavailableError extends Error {
  constructor(status: ICloudDriveAccountStatus) {
    super(`iCloud Drive not available: ${status}`);
    this.name = 'ICloudDriveUnavailableError';
  }
}

export const createICloudDriveService = ({ platformOS, nativeClient }: ICloudDriveServiceOptions) => {
  const availableClient = (): NativeICloudDriveClient | null => {
    if (platformOS !== 'ios') {
      return null;
    }
    return nativeClient;
  };

  return {
    async checkAccountStatus(): Promise<ICloudDriveAccountStatus> {
      const client = availableClient();
      if (client === null) {
        return unavailableStatus;
      }

      return client.checkAccountStatus();
    },

    async ensureSubscription(): Promise<boolean> {
      const client = availableClient();
      if (client === null) {
        return false;
      }

      const accountStatus = await this.checkAccountStatus();
      if (accountStatus !== 'available') {
        return false;
      }

      await client.registerForRemoteNotifications();
      const result = await client.ensureSubscription();
      return result.success;
    },

    async syncNotes(
      notes: readonly Note[],
      deletedNotes: readonly DeletedNote[] = [],
    ): Promise<ICloudDriveNoteSyncResult> {
      const client = availableClient();
      if (client === null) {
        return {
          notes: notes.map((note) => note),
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
        throw new ICloudDriveUnavailableError(accountStatus);
      }

      const notesToSync = syncableNotes(notes);
      await client.registerForRemoteNotifications();
      const result = await client.syncNotes(
        notesToSync.map(normalizeNote),
        deletedNotes.map(normalizeDeletedNote),
      );
      return {
        ...result,
        notes: syncedNotesExcludingDeletedIDs(result.notes.map(normalizeCloudNote), deletedNotes),
        deletedNoteIDs: result.deletedNoteIDs ?? [],
        deletedCount: result.deletedCount ?? 0,
        clearedDeletedNoteIDs: result.clearedDeletedNoteIDs ?? [],
      };
    },

    async syncNotesToCloud(notes: readonly Note[]): Promise<{ readonly success: boolean; readonly savedCount: number }> {
      const client = availableClient();
      if (client === null) {
        throw new ICloudDriveUnavailableError(unavailableStatus);
      }

      const accountStatus = await this.checkAccountStatus();
      if (accountStatus !== 'available') {
        throw new ICloudDriveUnavailableError(accountStatus);
      }

      return client.saveNotes(syncableNotes(notes).map(normalizeNote));
    },

    async fetchNotesFromCloud(): Promise<readonly Note[]> {
      const client = availableClient();
      if (client === null) {
        throw new ICloudDriveUnavailableError(unavailableStatus);
      }

      const accountStatus = await this.checkAccountStatus();
      if (accountStatus !== 'available') {
        throw new ICloudDriveUnavailableError(accountStatus);
      }

      const result = await client.fetchNotes();
      return result.notes.map(normalizeCloudNote);
    },

    async deleteAllNotesFromCloud(): Promise<{ readonly success: boolean; readonly deletedCount: number }> {
      const client = availableClient();
      if (client === null) {
        throw new ICloudDriveUnavailableError(unavailableStatus);
      }

      const accountStatus = await this.checkAccountStatus();
      if (accountStatus !== 'available') {
        throw new ICloudDriveUnavailableError(accountStatus);
      }

      return client.deleteAllNotes();
    },

    async isICloudDriveAvailable(): Promise<boolean> {
      return (await this.checkAccountStatus()) === 'available';
    },

    subscribeToRemoteChanges(listener: (event: ICloudDriveRemoteChangeEvent) => void) {
      const client = availableClient();
      if (client === null) {
        return { remove: () => undefined };
      }

      return client.addListener('onRemoteChange', listener);
    },
  };
};
