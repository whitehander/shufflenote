import { AppState, Platform } from 'react-native';
import { create } from 'zustand';
import { nanoid } from 'nanoid/non-secure';
import {
  insertNote,
  deleteNote as removeLocalNote,
  fetchDeletedNotes,
  clearSyncedDeletedNotes,
  fetchNotes,
  updateLikeScore,
  updateNoteContent,
  replaceSyncedNotes,
  removeSyncedNotes,
  fetchPreferences,
  updatePreferences as persistPreferences,
} from '@/services/database';
import {
  ICloudDriveService,
  retainedDeletedNoteIDsForSync,
  syncedNotesExcludingDeletedIDs,
} from '@/services/iCloudDrive';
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
} from '@/constants';
import type { Note, UserPreferences } from '@/types/note';
import { DEFAULT_EDITOR_ACTION_ORDER, normalizeEditorActionOrder } from '@/features/writing/editorActions';
import { preservingLocalEditsDuringSync } from './cloudSyncMerge';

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
  hydrate: (options?: { sync?: boolean }) => void;
  addNote: (content: string, counts: { characters: number; words: number }, coords?: { latitude: number; longitude: number }) => string;
  deleteNote: (id: string) => void;
  updateNote: (
    id: string,
    content: string,
    counts: { characters: number; words: number },
    coords?: { latitude: number; longitude: number },
  ) => void;
  setLikeScore: (id: string, delta: number) => void;
  updatePreferences: (prefs: Partial<UserPreferences>) => void;
  setICloudSyncEnabled: (enabled: boolean) => Promise<CloudSyncResult | null>;
  syncWithCloud: () => Promise<CloudSyncResult | null>;
  mergeImportedNotes: (notes: Note[]) => boolean;
}

let activeCloudSync: Promise<CloudSyncResult | null> | null = null;
let pendingCloudSync = false;
let cloudEditSyncTimer: ReturnType<typeof setTimeout> | undefined;
const canRunCloudSync = () => Platform.OS !== 'ios' || AppState.currentState === 'active';

const requestCloudSyncForEdit = () => {
  if (!canRunCloudSync() || cloudEditSyncTimer !== undefined) return;
  cloudEditSyncTimer = setTimeout(() => {
    cloudEditSyncTimer = undefined;
    void useNotesStore.getState().syncWithCloud();
  }, 2_000);
};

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
    editorActionOrder: [...DEFAULT_EDITOR_ACTION_ORDER],
  },
  hydrate: (options) => {
    set({ loading: true });
    const notes = fetchNotes();
    const preferences = fetchPreferences();
    set({ notes, preferences, loading: false });
    if (options?.sync !== false && preferences.iCloudSyncEnabled) {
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
      latitude: coords?.latitude ?? null,
      longitude: coords?.longitude ?? null,
      characterCount: counts.characters,
      wordCount: counts.words,
    };

    insertNote(note);
    set({ notes: [note, ...get().notes] });
    if (get().preferences.iCloudSyncEnabled) {
      requestCloudSyncForEdit();
    }
    return note.id;
  },
  mergeImportedNotes: (imported) => {
    const current = get().notes;
    const currentIDs = new Set(current.map((note) => note.id));
    const additions = imported.filter((note) => !currentIDs.has(note.id));
    if (additions.length === 0) return false;
    set({ notes: [...additions, ...current].sort((a, b) => b.createdAt - a.createdAt || a.id.localeCompare(b.id)) });
    if (get().preferences.iCloudSyncEnabled) void get().syncWithCloud();
    return true;
  },
  deleteNote: (id) => {
    removeLocalNote(id);
    set({ notes: get().notes.filter((note) => note.id !== id) });
    if (get().preferences.iCloudSyncEnabled) {
      void get().syncWithCloud();
    }
  },
  updateNote: (id, content, counts, coords) => {
    const updatedAt = Date.now();
    updateNoteContent(id, content, counts, coords, updatedAt);
    set({
      notes: get().notes.map((note) =>
        note.id === id
          ? {
              ...note,
              content,
              characterCount: counts.characters,
              wordCount: counts.words,
              latitude: coords?.latitude ?? note.latitude,
              longitude: coords?.longitude ?? note.longitude,
              updatedAt,
            }
          : note
      ),
    });
    if (get().preferences.iCloudSyncEnabled) {
      requestCloudSyncForEdit();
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
    const next = {
      ...get().preferences,
      ...patch,
      editorActionOrder: normalizeEditorActionOrder(patch.editorActionOrder ?? get().preferences.editorActionOrder),
    };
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
    clearTimeout(cloudEditSyncTimer);
    cloudEditSyncTimer = undefined;
    if (!get().preferences.iCloudSyncEnabled || !canRunCloudSync()) {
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
          const notesAtSyncStart = get().notes;
          const result = await ICloudDriveService.syncNotes(notesAtSyncStart, deletedNotes);
          if (!canRunCloudSync()) {
            set((state) => ({ cloudSync: { ...state.cloudSync, syncing: false } }));
            return null;
          }
          const latestDeletedNotes = fetchDeletedNotes();
          const latestLocalNotes = fetchNotes();
          const retainedDeletedNoteIDSet = new Set(
            retainedDeletedNoteIDsForSync(latestDeletedNotes, result.clearedDeletedNoteIDs ?? []),
          );
          const clearedDeletedNoteIDs = (result.clearedDeletedNoteIDs ?? []).filter(
            (id) => !retainedDeletedNoteIDSet.has(id),
          );
          const latestDeletedNoteIDs = latestDeletedNotes.map((note) => note.id);
          removeSyncedNotes([...(result.deletedNoteIDs ?? []), ...latestDeletedNoteIDs]);
          replaceSyncedNotes([
            ...preservingLocalEditsDuringSync(
              syncedNotesExcludingDeletedIDs(result.notes, latestDeletedNotes),
              notesAtSyncStart,
              latestLocalNotes,
            ),
          ]);
          clearSyncedDeletedNotes(clearedDeletedNoteIDs);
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
            clearedDeletedCount: clearedDeletedNoteIDs.length,
            changed: result.changed,
          };
        } catch (error) {
          const message = error instanceof Error ? error.message : String(error);
          console.error('iCloud Drive sync failed:', message);
          set((state) => ({
            cloudSync: {
              ...state.cloudSync,
              syncing: false,
              lastError: message,
            },
          }));
          return null;
        }
      } while (pendingCloudSync && get().preferences.iCloudSyncEnabled && canRunCloudSync());

      return lastResult;
    })().finally(() => {
      activeCloudSync = null;
      pendingCloudSync = false;
    });

    return activeCloudSync;
  },
}));
