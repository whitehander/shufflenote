import { create } from 'zustand';
import { nanoid } from 'nanoid/non-secure';
import {
  insertNote,
  permanentlyDeleteNote as removeLocalNote,
  fetchDeletedNotes,
  clearSyncedDeletedNotes,
  fetchNotes,
  updateLikeScore,
  updateNoteMailbox,
  updateNoteContent,
  replaceSyncedNotes,
  removeSyncedNotes,
  fetchPreferences,
  updatePreferences as persistPreferences,
} from '@/services/database';
import { CloudKitService } from '@/services/cloudKit';
import {
  DEFAULT_AUTO_NEW_NOTE_DELAY_SECONDS,
  DEFAULT_AUTO_NEW_NOTE_ENABLED,
  DEFAULT_AUTO_SAVE_INTERVAL,
  DEFAULT_LOCATION_RADIUS,
  DEFAULT_WRITING_BACKGROUND_COLOR,
  DEFAULT_WRITING_BACKGROUND_COLOR_DARK,
  DEFAULT_THEME_PREFERENCE,
  DEFAULT_DATE_FORMAT,
  DEFAULT_LANGUAGE,
  DEFAULT_APP_STORE_SCREENSHOT_ROUTE,
  DEFAULT_ICLOUD_SYNC_ENABLED,
  DEFAULT_NOTE_MAILBOX,
} from '@/constants';
import type { Note, NoteMailbox, UserPreferences } from '@/types/note';

interface CloudSyncState {
  syncing: boolean;
  lastSyncedAt: number | null;
  lastError: string | null;
}

interface CloudSyncResult {
  uploadedCount: number;
  downloadedCount: number;
  deletedCount: number;
  clearedDeletedCount: number;
  changed: boolean;
}

interface NotesState {
  notes: Note[];
  loading: boolean;
  cloudSync: CloudSyncState;
  preferences: UserPreferences;
  hydrate: () => void;
  addNote: (content: string, counts: { characters: number; words: number }, coords?: { latitude: number; longitude: number }) => string;
  deleteNote: (id: string) => void;
  permanentlyDeleteNote: (id: string) => void;
  moveNote: (id: string, mailbox: NoteMailbox) => void;
  updateNote: (id: string, content: string, counts: { characters: number; words: number }) => void;
  setLikeScore: (id: string, delta: number) => void;
  updatePreferences: (prefs: Partial<UserPreferences>) => void;
  setICloudSyncEnabled: (enabled: boolean) => Promise<CloudSyncResult | null>;
  syncWithCloud: () => Promise<CloudSyncResult | null>;
}

let activeCloudSync: Promise<CloudSyncResult | null> | null = null;
let pendingCloudSync = false;

export const useNotesStore = create<NotesState>((set, get) => ({
  notes: [],
  loading: false,
  cloudSync: {
    syncing: false,
    lastSyncedAt: null,
    lastError: null,
  },
  preferences: {
    autoSaveInterval: DEFAULT_AUTO_SAVE_INTERVAL,
    isLocationEnabled: true,
    locationFilterRadius: DEFAULT_LOCATION_RADIUS,
    autoNewNoteEnabled: DEFAULT_AUTO_NEW_NOTE_ENABLED,
    autoNewNoteDelaySeconds: DEFAULT_AUTO_NEW_NOTE_DELAY_SECONDS,
    writingBackgroundColor: DEFAULT_WRITING_BACKGROUND_COLOR,
    writingBackgroundColorDark: DEFAULT_WRITING_BACKGROUND_COLOR_DARK,
    themePreference: DEFAULT_THEME_PREFERENCE,
    dateFormat: DEFAULT_DATE_FORMAT,
    language: DEFAULT_LANGUAGE,
    appStoreScreenshotRoute: DEFAULT_APP_STORE_SCREENSHOT_ROUTE,
    iCloudSyncEnabled: DEFAULT_ICLOUD_SYNC_ENABLED,
  },
  hydrate: () => {
    set({ loading: true });
    const notes = fetchNotes();
    const preferences = fetchPreferences();
    set({ notes, preferences, loading: false });
    if (preferences.iCloudSyncEnabled) {
      void get().syncWithCloud();
    }
  },
  addNote: (content, counts, coords) => {
    const now = Date.now();
    const note: Note = {
      id: nanoid(),
      content,
      createdAt: now,
      updatedAt: now,
      likeScore: 0,
      mailbox: DEFAULT_NOTE_MAILBOX,
      latitude: coords?.latitude ?? null,
      longitude: coords?.longitude ?? null,
      characterCount: counts.characters,
      wordCount: counts.words,
    };

    insertNote(note);
    set({ notes: [note, ...get().notes] });
    if (get().preferences.iCloudSyncEnabled) {
      void get().syncWithCloud();
    }
    return note.id;
  },
  deleteNote: (id) => {
    get().moveNote(id, 'trash');
  },
  permanentlyDeleteNote: (id) => {
    removeLocalNote(id);
    set({ notes: get().notes.filter((note) => note.id !== id) });
    if (get().preferences.iCloudSyncEnabled) {
      void get().syncWithCloud();
    }
  },
  moveNote: (id, mailbox) => {
    const updatedAt = Date.now();
    updateNoteMailbox(id, mailbox, updatedAt);
    set({
      notes: get().notes.map((note) =>
        note.id === id ? { ...note, mailbox, updatedAt } : note
      ),
    });
    if (get().preferences.iCloudSyncEnabled) {
      void get().syncWithCloud();
    }
  },
  updateNote: (id, content, counts) => {
    const updatedAt = Date.now();
    updateNoteContent(id, content, counts, updatedAt);
    set({
      notes: get().notes.map((note) =>
        note.id === id ? { ...note, content, characterCount: counts.characters, wordCount: counts.words, updatedAt } : note
      ),
    });
    if (get().preferences.iCloudSyncEnabled) {
      void get().syncWithCloud();
    }
  },
  setLikeScore: (id, delta) => {
    const updatedAt = Date.now();
    updateLikeScore(id, delta, updatedAt);
    set({
      notes: get().notes.map((note) =>
        note.id === id ? { ...note, likeScore: note.likeScore + delta, updatedAt } : note
      ),
    });
    if (get().preferences.iCloudSyncEnabled) {
      void get().syncWithCloud();
    }
  },
  updatePreferences: (patch) => {
    const next = { ...get().preferences, ...patch };
    persistPreferences(next);
    set({ preferences: next });
  },
  setICloudSyncEnabled: async (enabled) => {
    const next = { ...get().preferences, iCloudSyncEnabled: enabled };
    persistPreferences(next);
    set({ preferences: next });

    if (!enabled) {
      pendingCloudSync = false;
      return null;
    }

    return get().syncWithCloud();
  },
  syncWithCloud: async () => {
    if (!get().preferences.iCloudSyncEnabled) {
      pendingCloudSync = false;
      return null;
    }

    if (activeCloudSync) {
      pendingCloudSync = true;
      return activeCloudSync;
    }

    activeCloudSync = (async () => {
      let lastResult: CloudSyncResult | null = null;

      do {
        pendingCloudSync = false;
        set((state) => ({
          cloudSync: {
            ...state.cloudSync,
            syncing: true,
            lastError: null,
          },
        }));

        try {
          const deletedNotes = fetchDeletedNotes();
          const result = await CloudKitService.syncNotes(get().notes, deletedNotes);
          removeSyncedNotes(result.deletedNoteIDs ?? []);
          replaceSyncedNotes(result.notes);
          clearSyncedDeletedNotes(result.clearedDeletedNoteIDs ?? []);
          const notes = fetchNotes();
          set({
            notes,
            cloudSync: {
              syncing: false,
              lastSyncedAt: Date.now(),
              lastError: null,
            },
          });
          lastResult = {
            uploadedCount: result.uploadedCount,
            downloadedCount: result.downloadedCount,
            deletedCount: result.deletedCount,
            clearedDeletedCount: result.clearedDeletedNoteIDs?.length ?? 0,
            changed: result.changed,
          };
        } catch (error) {
          const message = error instanceof Error ? error.message : String(error);
          console.error('CloudKit sync failed:', message);
          set((state) => ({
            cloudSync: {
              ...state.cloudSync,
              syncing: false,
              lastError: message,
            },
          }));
          return null;
        }
      } while (pendingCloudSync && get().preferences.iCloudSyncEnabled);

      return lastResult;
    })().finally(() => {
      activeCloudSync = null;
      pendingCloudSync = false;
    });

    return activeCloudSync;
  },
}));
