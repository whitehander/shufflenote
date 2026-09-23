import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { getCurrentPosition, reverseGeocodeShort, UNKNOWN_LOCATION_TOKEN, LOCATION_FAILED_TOKEN } from '@/services/location';
import type { Coordinates } from '@/services/location';
import { useAutoSave } from '@/hooks/useAutoSave';
import { useTranslation } from '@/i18n';
import { useNotesStore } from '@/store/useNotesStore';
import type { Note } from '@/types/note';
import type { EditorTextChange } from '@/features/writing/editorTextChange';
import { shouldApplyCurrentLocationLabel } from '@/features/writing/locationPickerState';
import { persistWritingDraft, type NoteCounts } from '@/features/writing/writingDraftPersistence';
import { createCounts, formatLocationLabel } from '@/features/writing/writingText';

interface UseWritingDraftOptions {
  readonly registerNewNoteHandler: (handler: (() => void) | null) => void;
  readonly registerDeleteNoteHandler: (handler: (() => void) | null) => void;
  readonly editingNoteId: string | null;
  readonly onDeleteAvailabilityChange: (canDelete: boolean) => void;
  readonly onEditingNoteCleared: () => void;
}

interface DraftSnapshot {
  readonly content: string;
  readonly counts: NoteCounts;
  readonly coords?: Coordinates;
  readonly persistedNoteId: string | null;
  readonly notes: readonly Note[];
}

const EMPTY_COUNTS: NoteCounts = { characters: 0, words: 0 };

export const useWritingDraft = ({
  registerNewNoteHandler,
  registerDeleteNoteHandler,
  editingNoteId,
  onDeleteAvailabilityChange,
  onEditingNoteCleared,
}: UseWritingDraftOptions) => {
  const notes = useNotesStore((state) => state.notes);
  const addNote = useNotesStore((state) => state.addNote);
  const deleteNote = useNotesStore((state) => state.deleteNote);
  const updateNote = useNotesStore((state) => state.updateNote);
  const preferences = useNotesStore((state) => state.preferences);
  const { t, language } = useTranslation();
  const loadedEditingNoteIdRef = useRef<string | null | undefined>(undefined);
  const latestDraftRef = useRef<DraftSnapshot>({
    content: '',
    counts: EMPTY_COUNTS,
    persistedNoteId: null,
    notes: [],
  });

  const [content, setContent] = useState('');
  const [persistedNoteId, setPersistedNoteId] = useState<string | null>(null);
  const [coords, setCoords] = useState<Coordinates | undefined>();
  const [currentCoords, setCurrentCoords] = useState<Coordinates | undefined>();
  const [locationLabel, setLocationLabel] = useState(t('writing.location.none'));
  const [isLocationPickerVisible, setLocationPickerVisible] = useState(false);

  const counts = useMemo(() => createCounts(content), [content]);
  const canDeleteDraft = Boolean(content.trim()) || persistedNoteId != null || editingNoteId != null;

  const persistDraft = useCallback(
    (draft: DraftSnapshot, shouldTrackNewNote = true) => {
      const result = persistWritingDraft(draft, { addNote, updateNote });
      const latestNotes = useNotesStore.getState().notes;
      latestDraftRef.current = { ...draft, persistedNoteId: result.persistedNoteId, notes: latestNotes };

      if (shouldTrackNewNote && result.persistedNoteId !== draft.persistedNoteId) {
        setPersistedNoteId(result.persistedNoteId);
      }
      return result.persistedNoteId;
    },
    [addNote, updateNote],
  );

  const handlePersist = useCallback(async () => {
    return persistDraft({ content, counts, coords, persistedNoteId, notes });
  }, [content, counts, coords, notes, persistedNoteId, persistDraft]);

  const { restart } = useAutoSave({
    interval: preferences.autoSaveInterval,
    enabled: true,
    onSave: async () => {
      await handlePersist();
    },
  });

  const clearDraft = useCallback(() => {
    loadedEditingNoteIdRef.current = null;
    latestDraftRef.current = {
      content: '',
      counts: EMPTY_COUNTS,
      coords: currentCoords,
      persistedNoteId: null,
      notes: useNotesStore.getState().notes,
    };
    setPersistedNoteId(null);
    setContent('');
    setCoords(currentCoords);
    onEditingNoteCleared();
  }, [currentCoords, onEditingNoteCleared]);

  const handleStartNewNote = useCallback(() => {
    void handlePersist();
    clearDraft();
    restart();
  }, [clearDraft, handlePersist, restart]);

  const handleDeleteDraft = useCallback(() => {
    const noteId = persistedNoteId;
    if (noteId && notes.some((note) => note.id === noteId)) {
      deleteNote(noteId);
    }
    clearDraft();
    restart();
  }, [clearDraft, deleteNote, notes, persistedNoteId, restart]);

  useEffect(() => {
    registerNewNoteHandler(handleStartNewNote);
    return () => registerNewNoteHandler(null);
  }, [handleStartNewNote, registerNewNoteHandler]);

  useEffect(() => {
    registerDeleteNoteHandler(handleDeleteDraft);
    return () => registerDeleteNoteHandler(null);
  }, [handleDeleteDraft, registerDeleteNoteHandler]);

  useEffect(() => {
    if (editingNoteId == null) {
      if (loadedEditingNoteIdRef.current !== null) {
        loadedEditingNoteIdRef.current = null;
        latestDraftRef.current = { content: '', counts: EMPTY_COUNTS, coords, persistedNoteId: null, notes };
        setPersistedNoteId(null);
        setContent('');
      }
      return;
    }

    if (loadedEditingNoteIdRef.current === editingNoteId) {
      return;
    }

    const note = notes.find((candidate) => candidate.id === editingNoteId);
    if (!note) {
      return;
    }

    loadedEditingNoteIdRef.current = editingNoteId;
    const noteCoords = createNoteCoords(note);
    latestDraftRef.current = {
      content: note.content,
      counts: { characters: note.characterCount, words: note.wordCount },
      coords: noteCoords,
      persistedNoteId: note.id,
      notes,
    };
    setPersistedNoteId(note.id);
    setContent(note.content);
    setCoords(noteCoords);
    restart();
  }, [coords, editingNoteId, notes, persistedNoteId, restart]);

  useEffect(() => {
    latestDraftRef.current = { content, counts, coords, persistedNoteId, notes };
  }, [content, counts, coords, notes, persistedNoteId]);

  useEffect(() => {
    onDeleteAvailabilityChange(canDeleteDraft);
  }, [canDeleteDraft, onDeleteAvailabilityChange]);

  useEffect(() => () => onDeleteAvailabilityChange(false), [onDeleteAvailabilityChange]);
  useEffect(
    () => () => {
      persistDraft(latestDraftRef.current, false);
    },
    [persistDraft],
  );

  useEffect(() => {
    if (!preferences.isLocationEnabled) {
      setCoords(undefined);
      setCurrentCoords(undefined);
      setLocationLabel(t('writing.location.none'));
      return;
    }

    void (async () => {
      const position = await getCurrentPosition();
      if (!position) {
        setLocationLabel(t('writing.location.loading'));
        return;
      }

      setCurrentCoords(position);
      if (latestDraftRef.current.coords != null) {
        return;
      }

      latestDraftRef.current = { ...latestDraftRef.current, coords: position };
      setCoords(position);
      const label = await reverseGeocodeShort(position);
      if (!shouldApplyCurrentLocationLabel(latestDraftRef.current.coords, position)) {
        return;
      }

      if (label === UNKNOWN_LOCATION_TOKEN) {
        setLocationLabel(formatLocationLabel(position));
      } else if (label === LOCATION_FAILED_TOKEN) {
        setLocationLabel(t('writing.location.none'));
      } else {
        setLocationLabel(label);
      }
    })();
  }, [preferences.isLocationEnabled, t, language]);

  const handleChangeText = useCallback(
    (text: string, _editChange?: EditorTextChange) => {
      const nextDraft = { ...latestDraftRef.current, content: text, counts: createCounts(text) };
      latestDraftRef.current = { ...nextDraft, notes: useNotesStore.getState().notes };
      setContent(text);
      persistDraft(nextDraft);
      restart();
    },
    [persistDraft, restart],
  );

  const handleLocationConfirm = useCallback(
    (selectedCoords: Coordinates, label: string) => {
      setCoords(selectedCoords);
      setLocationLabel(label);
      setLocationPickerVisible(false);
      const nextDraft = { ...latestDraftRef.current, coords: selectedCoords, notes: useNotesStore.getState().notes };
      latestDraftRef.current = nextDraft;
      persistDraft(nextDraft);
      restart();
    },
    [persistDraft, restart],
  );

  return {
    content,
    counts,
    coords,
    currentCoords,
    handleChangeText,
    handleLocationConfirm,
    isLocationPickerVisible,
    locationLabel,
    setLocationPickerVisible,
  };
};

const createNoteCoords = (note: { readonly latitude?: number | null; readonly longitude?: number | null }) => {
  if (note.latitude == null || note.longitude == null) {
    return undefined;
  }
  return { latitude: note.latitude, longitude: note.longitude };
};
