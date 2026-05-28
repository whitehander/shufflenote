import { create } from 'zustand';
import { nanoid } from 'nanoid/non-secure';
import {
  insertNote,
  fetchNotes,
  updateLikeScore,
  fetchPreferences,
  updatePreferences as persistPreferences,
} from '@/services/database';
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
} from '@/constants';
import type { Note, UserPreferences } from '@/types/note';

interface NotesState {
  notes: Note[];
  loading: boolean;
  preferences: UserPreferences;
  hydrate: () => void;
  addNote: (content: string, counts: { characters: number; words: number }, coords?: { latitude: number; longitude: number }) => void;
  setLikeScore: (id: string, delta: number) => void;
  updatePreferences: (prefs: Partial<UserPreferences>) => void;
}

export const useNotesStore = create<NotesState>((set, get) => ({
  notes: [],
  loading: false,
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
  },
  hydrate: () => {
    set({ loading: true });
    const notes = fetchNotes();
    const preferences = fetchPreferences();
    set({ notes, preferences, loading: false });
  },
  addNote: (content, counts, coords) => {
    const note: Note = {
      id: nanoid(),
      content,
      createdAt: Date.now(),
      likeScore: 0,
      latitude: coords?.latitude ?? null,
      longitude: coords?.longitude ?? null,
      characterCount: counts.characters,
      wordCount: counts.words,
    };

    insertNote(note);
    set({ notes: [note, ...get().notes] });
  },
  setLikeScore: (id, delta) => {
    updateLikeScore(id, delta);
    set({
      notes: get().notes.map((note) =>
        note.id === id ? { ...note, likeScore: note.likeScore + delta } : note
      ),
    });
  },
  updatePreferences: (patch) => {
    const next = { ...get().preferences, ...patch };
    persistPreferences(next);
    set({ preferences: next });
  },
}));
