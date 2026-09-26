import type { Note } from '../types/note';

export const preservingLocalEditsDuringSync = (
  syncedNotes: readonly Note[],
  notesAtSyncStart: readonly Note[],
  latestLocalNotes: readonly Note[],
): Note[] => {
  const startById = new Map(notesAtSyncStart.map((note) => [note.id, note]));
  const mergedById = new Map(syncedNotes.map((note) => [note.id, note]));

  for (const note of latestLocalNotes) {
    const original = startById.get(note.id);
    if (!original || !sameNoteContent(original, note)) {
      mergedById.set(note.id, note);
    }
  }

  return [...mergedById.values()];
};

const sameNoteContent = (left: Note, right: Note): boolean =>
  left.content === right.content &&
  left.createdAt === right.createdAt &&
  left.updatedAt === right.updatedAt &&
  left.likeScore === right.likeScore &&
  left.latitude === right.latitude &&
  left.longitude === right.longitude &&
  left.characterCount === right.characterCount &&
  left.wordCount === right.wordCount;
