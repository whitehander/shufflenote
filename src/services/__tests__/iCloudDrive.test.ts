import { createICloudDriveService, type NativeICloudDriveClient } from '../iCloudDriveCore';
import appConfig from '../../../app.json';
import storeConfig from '../../../store.config.json';
import type { DeletedNote, Note } from '../../types/note';

interface TestCase {
  readonly name: string;
  readonly run: () => Promise<void> | void;
}

const sampleNote: Note = {
  id: 'note-1',
  content: '한글 note body',
  createdAt: 1_700_000_000_000,
  updatedAt: 1_700_000_010_000,
  likeScore: 2,
  latitude: null,
  longitude: null,
  characterCount: 12,
  wordCount: 3,
};

const deletedNote: DeletedNote = {
  id: 'old-note',
  deletedAt: 1_700_000_020_000,
};

const blankNote: Note = {
  ...sampleNote,
  id: 'blank-note',
  content: ' \n\t ',
  characterCount: 0,
  wordCount: 0,
};

const assert = (condition: boolean, message: string): void => {
  if (!condition) {
    throw new Error(message);
  }
};

const equal = <T>(actual: T, expected: T, message: string): void => {
  if (actual !== expected) {
    throw new Error(`${message}: expected ${String(expected)}, got ${String(actual)}`);
  }
};

const tests: readonly TestCase[] = [
  {
    name: 'syncNotes writes readable iCloud Drive markdown records through native client',
    run: async () => {
      const calls: Array<{ readonly notes: readonly Note[]; readonly deletedNotes: readonly DeletedNote[] }> = [];
      const client: NativeICloudDriveClient = {
        checkAccountStatus: async () => 'available',
        registerForRemoteNotifications: async () => ({ success: true }),
        ensureSubscription: async () => ({ success: true }),
        syncNotes: async (notes, deletedNotes) => {
          calls.push({ notes, deletedNotes });
          return {
            notes,
            uploadedCount: notes.length,
            downloadedCount: 0,
            deletedNoteIDs: [],
            deletedCount: deletedNotes.length,
            clearedDeletedNoteIDs: deletedNotes.map((note) => note.id),
            changed: true,
          };
        },
        saveNotes: async (notes) => ({ success: true, savedCount: notes.length }),
        fetchNotes: async () => ({ notes: [] }),
        deleteAllNotes: async () => ({ success: true, deletedCount: 0 }),
        addListener: () => ({ remove: () => undefined }),
      };

      const service = createICloudDriveService({ platformOS: 'ios', nativeClient: client });
      const result = await service.syncNotes([sampleNote], [deletedNote]);

      equal(calls.length, 1, 'native iCloud Drive sync should be called once');
      equal(calls[0]?.notes[0]?.content, sampleNote.content.normalize('NFC'), 'content should be normalized before writing');
      equal(result.uploadedCount, 1, 'uploaded count should come from iCloud Drive client');
      equal(result.deletedCount, 1, 'deleted count should come from iCloud Drive client');
      equal(result.clearedDeletedNoteIDs[0], deletedNote.id, 'local deleted marker should clear after iCloud Drive deletion');
    },
  },
  {
    name: 'syncNotes excludes blank notes before native iCloud Drive upload',
    run: async () => {
      const uploadedIDs: string[] = [];
      const client: NativeICloudDriveClient = {
        checkAccountStatus: async () => 'available',
        registerForRemoteNotifications: async () => ({ success: true }),
        ensureSubscription: async () => ({ success: true }),
        syncNotes: async (notes) => {
          uploadedIDs.push(...notes.map((note) => note.id));
          return {
            notes,
            uploadedCount: notes.length,
            downloadedCount: 0,
            deletedNoteIDs: [],
            deletedCount: 0,
            clearedDeletedNoteIDs: [],
            changed: true,
          };
        },
        saveNotes: async (notes) => ({ success: true, savedCount: notes.length }),
        fetchNotes: async () => ({ notes: [] }),
        deleteAllNotes: async () => ({ success: true, deletedCount: 0 }),
        addListener: () => ({ remove: () => undefined }),
      };

      const service = createICloudDriveService({ platformOS: 'ios', nativeClient: client });
      await service.syncNotes([blankNote, sampleNote]);

      equal(uploadedIDs.length, 1, 'only non-blank notes should be uploaded');
      equal(uploadedIDs[0], sampleNote.id, 'blank note should be excluded from native iCloud Drive sync');
    },
  },
  {
    name: 'syncNotes returns local notes when iCloud Drive is unavailable',
    run: async () => {
      const service = createICloudDriveService({ platformOS: 'android', nativeClient: null });
      const result = await service.syncNotes([sampleNote], [deletedNote]);

      equal(result.notes[0]?.id, sampleNote.id, 'local note should remain when iCloud Drive is unavailable');
      equal(result.uploadedCount, 0, 'unavailable iCloud Drive should not upload');
      equal(result.downloadedCount, 0, 'unavailable iCloud Drive should not download');
      equal(result.clearedDeletedNoteIDs[0], deletedNote.id, 'unavailable platform should clear local deleted marker');
    },
  },
  {
    name: 'app config declares CloudDocuments for iOS',
    run: () => {
      const services = appConfig.expo.ios.entitlements['com.apple.developer.icloud-services'];
      const containers = appConfig.expo.ios.infoPlist.NSUbiquitousContainers;

      equal(appConfig.expo.ios.usesIcloudStorage, true, 'iOS config should enable iCloud storage');
      assert(services.includes('CloudDocuments'), 'iOS entitlements should include CloudDocuments');
      assert(
        Object.prototype.hasOwnProperty.call(containers, 'iCloud.com.whitehander.shufflenote'),
        'iOS Info.plist should declare the public iCloud Drive container',
      );
    },
  },
  {
    name: 'store config release notes mention iCloud Drive Markdown',
    run: () => {
      const koreanNotes = storeConfig.apple.info.ko.releaseNotes;
      const englishNotes = storeConfig.apple.info['en-US'].releaseNotes;

      assert(koreanNotes.includes('iCloud Drive'), 'Korean release notes should mention iCloud Drive');
      assert(englishNotes.includes('Markdown'), 'English release notes should mention Markdown');
      equal(storeConfig.apple.release.automaticRelease, false, 'App Store release should remain manual');
    },
  },
];

const main = async (): Promise<void> => {
  for (const test of tests) {
    await test.run();
    console.log(`PASS ${test.name}`);
  }
};

void main();
