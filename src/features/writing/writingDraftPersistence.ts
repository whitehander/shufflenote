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
    const hasSelectedCoords = draft.coords != null;
    const changed =
      persistedNote.content !== draft.content ||
      persistedNote.characterCount !== draft.counts.characters ||
      persistedNote.wordCount !== draft.counts.words ||
      (hasSelectedCoords &&
        (persistedNote.latitude !== draft.coords.latitude || persistedNote.longitude !== draft.coords.longitude));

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
