import type { Coordinates } from '../../services/location';
import type { Note } from '../../types/note';

export type NoteCounts = {
  readonly characters: number;
  readonly words: number;
};

export type WritingDraft = {
  readonly content: string;
  readonly counts: NoteCounts;
  readonly coords?: Coordinates;
  readonly persistedNoteId: string | null;
  readonly notes: readonly Note[];
  readonly baseNote?: Note | null;
};

export type WritingDraftPersistencePort = {
  readonly addNote: (content: string, counts: NoteCounts, coords?: Coordinates) => string;
  readonly updateNote: (id: string, content: string, counts: NoteCounts, coords?: Coordinates) => void;
};

export type WritingDraftPersistenceResult = {
  readonly persistedNoteId: string | null;
  readonly didPersist: boolean;
};

export const persistWritingDraft = (
  draft: WritingDraft,
  port: WritingDraftPersistencePort,
): WritingDraftPersistenceResult => {
  const persistedNote = draft.persistedNoteId
    ? draft.notes.find((note) => note.id === draft.persistedNoteId)
    : null;

  if (persistedNote) {
    if (isCleanDraftFromBaseNote(draft) && hasNoteChangedSinceBase(persistedNote, draft.baseNote)) {
      return { persistedNoteId: persistedNote.id, didPersist: false };
    }

    const changed = hasDraftChangedFromNote(draft, persistedNote);

    if (changed) {
      port.updateNote(persistedNote.id, draft.content, draft.counts, draft.coords);
      return { persistedNoteId: persistedNote.id, didPersist: true };
    }

    return { persistedNoteId: persistedNote.id, didPersist: false };
  }

  if (!draft.content.trim()) {
    return { persistedNoteId: null, didPersist: false };
  }

  const noteId = port.addNote(draft.content, draft.counts, draft.coords);
  return { persistedNoteId: noteId, didPersist: true };
};

export const hasDraftChangedFromNote = (draft: WritingDraft, note: Note): boolean => {
  const hasSelectedCoords = draft.coords != null;
  return (
    note.content !== draft.content ||
    note.characterCount !== draft.counts.characters ||
    note.wordCount !== draft.counts.words ||
    (hasSelectedCoords && (note.latitude !== draft.coords.latitude || note.longitude !== draft.coords.longitude))
  );
};

export const isCleanDraftFromBaseNote = (draft: WritingDraft): boolean => {
  const base = draft.baseNote;
  if (!base || base.id !== draft.persistedNoteId) {
    return false;
  }
  return !hasDraftChangedFromNote(draft, base);
};

const hasNoteChangedSinceBase = (note: Note, base?: Note | null): boolean => {
  if (!base || base.id !== note.id) {
    return false;
  }
  return (
    note.content !== base.content ||
    note.characterCount !== base.characterCount ||
    note.wordCount !== base.wordCount ||
    note.latitude !== base.latitude ||
    note.longitude !== base.longitude ||
    note.updatedAt !== base.updatedAt
  );
};
