import { persistWritingDraft, type WritingDraft } from '../writingDraftPersistence';
import type { Coordinates } from '../../../services/location';

interface TestCase {
  readonly name: string;
  readonly run: () => void;
}

interface SavedNote {
  readonly id: string;
  readonly content: string;
  readonly characterCount: number;
  readonly wordCount: number;
  readonly coords?: Coordinates;
}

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

const createDraft = (patch: Partial<WritingDraft>): WritingDraft => ({
  content: 'first body',
  counts: { characters: 10, words: 2 },
  coords: { latitude: 37.5, longitude: 127 },
  persistedNoteId: null,
  notes: [],
  ...patch,
});

const tests: readonly TestCase[] = [
  {
    name: 'persists dirty fresh draft on content change before timer',
    run: () => {
      const addedNotes: SavedNote[] = [];
      const updatedNotes: SavedNote[] = [];

      const result = persistWritingDraft(createDraft({ content: 'changed body' }), {
        addNote: (content, counts, coords) => {
          addedNotes.push({ id: 'new-note', content, characterCount: counts.characters, wordCount: counts.words, coords });
          return 'new-note';
        },
        updateNote: (id, content, counts, coords) => {
          updatedNotes.push({ id, content, characterCount: counts.characters, wordCount: counts.words, coords });
        },
      });

      equal(result.persistedNoteId, 'new-note', 'changed fresh draft should be inserted immediately');
      equal(addedNotes.length, 1, 'fresh dirty draft should be added once');
      equal(addedNotes[0]?.content, 'changed body', 'inserted note should contain changed content');
      equal(updatedNotes.length, 0, 'fresh dirty draft should not update an existing note');
    },
  },
  {
    name: 'updates existing dirty draft on transition',
    run: () => {
      const updatedNotes: SavedNote[] = [];

      const result = persistWritingDraft(
        createDraft({
          content: 'edited existing',
          persistedNoteId: 'note-1',
          notes: [
            {
              id: 'note-1',
              content: 'old existing',
              createdAt: 1,
              updatedAt: 1,
              likeScore: 0,
              latitude: 37.1,
              longitude: 126.9,
              characterCount: 12,
              wordCount: 2,
            },
          ],
        }),
        {
          addNote: () => {
            throw new Error('existing note transition save should not add a new note');
          },
          updateNote: (id, content, counts, coords) => {
            updatedNotes.push({ id, content, characterCount: counts.characters, wordCount: counts.words, coords });
          },
        },
      );

      equal(result.persistedNoteId, 'note-1', 'existing draft should keep its note id');
      equal(updatedNotes.length, 1, 'existing dirty draft should update once');
      equal(updatedNotes[0]?.id, 'note-1', 'update should target the existing note');
      equal(updatedNotes[0]?.content, 'edited existing', 'updated note should contain changed content');
    },
  },
  {
    name: 'updates existing note location when selected location changes',
    run: () => {
      const updatedNotes: SavedNote[] = [];
      const selectedCoords = { latitude: 35.1796, longitude: 129.0756 };

      persistWritingDraft(
        createDraft({
          persistedNoteId: 'note-2',
          coords: selectedCoords,
          notes: [
            {
              id: 'note-2',
              content: 'first body',
              createdAt: 1,
              updatedAt: 1,
              likeScore: 0,
              latitude: 37.5665,
              longitude: 126.978,
              characterCount: 10,
              wordCount: 2,
            },
          ],
        }),
        {
          addNote: () => {
            throw new Error('location update should not add a new note');
          },
          updateNote: (id, content, counts, coords) => {
            updatedNotes.push({ id, content, characterCount: counts.characters, wordCount: counts.words, coords });
          },
        },
      );

      equal(updatedNotes.length, 1, 'changed coordinates should trigger an existing note update');
      equal(updatedNotes[0]?.coords?.latitude, selectedCoords.latitude, 'updated note should receive selected latitude');
      equal(updatedNotes[0]?.coords?.longitude, selectedCoords.longitude, 'updated note should receive selected longitude');
    },
  },

  {
    name: 'skips stale clean draft when remote sync already advanced the note',
    run: () => {
      const updatedNotes: SavedNote[] = [];
      const baseNote = {
        id: 'note-remote',
        content: 'old remote base',
        createdAt: 1,
        updatedAt: 10,
        likeScore: 0,
        latitude: null,
        longitude: null,
        characterCount: 15,
        wordCount: 3,
      };
      const remoteNote = {
        ...baseNote,
        content: 'new remote body',
        updatedAt: 20,
        characterCount: 15,
        wordCount: 3,
      };

      const result = persistWritingDraft(
        createDraft({
          content: baseNote.content,
          counts: { characters: baseNote.characterCount, words: baseNote.wordCount },
          coords: undefined,
          persistedNoteId: baseNote.id,
          baseNote,
          notes: [remoteNote],
        }),
        {
          addNote: () => {
            throw new Error('stale clean draft should not add a note');
          },
          updateNote: (id, content, counts, coords) => {
            updatedNotes.push({ id, content, characterCount: counts.characters, wordCount: counts.words, coords });
          },
        },
      );

      equal(result.persistedNoteId, baseNote.id, 'stale clean draft should keep its note id');
      equal(result.didPersist, false, 'stale clean draft should not resave over remote content');
      equal(updatedNotes.length, 0, 'remote content should not be overwritten by a clean stale draft');
    },
  },
  {
    name: 'persists dirty draft after remote sync when user edited locally',
    run: () => {
      const updatedNotes: SavedNote[] = [];
      const baseNote = {
        id: 'note-dirty',
        content: 'old base',
        createdAt: 1,
        updatedAt: 10,
        likeScore: 0,
        latitude: null,
        longitude: null,
        characterCount: 8,
        wordCount: 2,
      };
      const remoteNote = {
        ...baseNote,
        content: 'remote advanced',
        updatedAt: 20,
        characterCount: 15,
        wordCount: 2,
      };

      const result = persistWritingDraft(
        createDraft({
          content: 'local dirty edit',
          counts: { characters: 16, words: 3 },
          coords: undefined,
          persistedNoteId: baseNote.id,
          baseNote,
          notes: [remoteNote],
        }),
        {
          addNote: () => {
            throw new Error('dirty existing draft should not add a note');
          },
          updateNote: (id, content, counts, coords) => {
            updatedNotes.push({ id, content, characterCount: counts.characters, wordCount: counts.words, coords });
          },
        },
      );

      equal(result.didPersist, true, 'dirty draft should still save as a local edit');
      equal(updatedNotes.length, 1, 'dirty local edit should update once');
      equal(updatedNotes[0]?.content, 'local dirty edit', 'dirty local content should be persisted');
    },
  },
  {
    name: 'skips blank fresh draft so empty screen transition does not create a note',
    run: () => {
      const result = persistWritingDraft(createDraft({ content: ' \n\t ', counts: { characters: 4, words: 0 } }), {
        addNote: () => {
          throw new Error('blank fresh draft should not be inserted');
        },
        updateNote: () => {
          throw new Error('blank fresh draft should not update a note');
        },
      });

      assert(result.persistedNoteId === null, 'blank fresh draft should remain unpersisted');
    },
  },
];

for (const test of tests) {
  test.run();
  console.log(`PASS ${test.name}`);
}
