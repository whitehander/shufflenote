import { useCallback, useEffect, useRef, useState } from 'react';
import { getCurrentPosition, reverseGeocodeShort, UNKNOWN_LOCATION_TOKEN, LOCATION_FAILED_TOKEN } from '@/services/location';
import type { Coordinates } from '@/services/location';
import { useAutoSave } from '@/hooks/useAutoSave';
import { useTranslation } from '@/i18n';
import { useNotesStore } from '@/store/useNotesStore';
import type { Note } from '@/types/note';
import type { EditorTextChange } from '@/features/writing/editorTextChange';
import { shouldApplyCurrentLocationLabel } from '@/features/writing/locationPickerState';
import { hasDraftChangedFromNote, persistWritingDraft, type NoteCounts } from '@/features/writing/writingDraftPersistence';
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
  readonly baseNote?: Note | null;
}

interface ScoreRequest {
  readonly delta: 1 | -1;
  readonly text: string;
  readonly requestID: number;
  readonly documentReset: { readonly documentKey: string; readonly resetVersion: number; readonly sequence: number };
}

const EDIT_SAVE_DELAY_MS = 750;
const EMPTY_COUNTS: NoteCounts = { characters: 0, words: 0 };
let draftSessionSequence = 0;
const createDraftSessionKey = () => `draft:${Date.now()}:${++draftSessionSequence}`;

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
  const draftSessionKeyRef = useRef(createDraftSessionKey());
  const pendingEditSave = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const latestDraftRef = useRef<DraftSnapshot>({
    content: '',
    counts: EMPTY_COUNTS,
    persistedNoteId: null,
    notes: [],
  });

  const [{ content, counts }, setDraftText] = useState({ content: '', counts: EMPTY_COUNTS });
  const [resetText, setResetText] = useState('');
  const [persistedNoteId, setPersistedNoteId] = useState<string | null>(null);
  const [coords, setCoords] = useState<Coordinates | undefined>();
  const [currentCoords, setCurrentCoords] = useState<Coordinates | undefined>();
  const [locationLabel, setLocationLabel] = useState(t('writing.location.none'));
  const [isLocationPickerVisible, setLocationPickerVisible] = useState(false);
  const resetVersionRef = useRef(0);
  const [hasUncommittedInput, setHasUncommittedInput] = useState(false);

  const canDeleteDraft = Boolean(content.trim()) || persistedNoteId != null || editingNoteId != null;

  const persistDraft = useCallback(
    (draft: DraftSnapshot, shouldTrackNewNote = true) => {
      clearTimeout(pendingEditSave.current);
      pendingEditSave.current = undefined;
      const result = persistWritingDraft(draft, { addNote, updateNote });
      const latestNotes = useNotesStore.getState().notes;
      const baseNote = result.persistedNoteId
        ? result.didPersist
          ? latestNotes.find((note) => note.id === result.persistedNoteId) ?? null
          : draft.baseNote ?? null
        : null;
      latestDraftRef.current = { ...draft, persistedNoteId: result.persistedNoteId, notes: latestNotes, baseNote };

      if (shouldTrackNewNote && result.persistedNoteId !== draft.persistedNoteId) {
        setPersistedNoteId(result.persistedNoteId);
      }
      return result.persistedNoteId;
    },
    [addNote, updateNote],
  );

  const persistLatestDraft = useCallback(() => {
    return persistDraft({ ...latestDraftRef.current, notes: useNotesStore.getState().notes });
  }, [persistDraft]);

  const { restart } = useAutoSave({
    interval: preferences.autoSaveInterval,
    enabled: true,
    onSave: () => { persistLatestDraft(); },
  });

  const clearDraft = useCallback(() => {
    clearTimeout(pendingEditSave.current);
    pendingEditSave.current = undefined;
    resetVersionRef.current += 1;
    draftSessionKeyRef.current = createDraftSessionKey();
    loadedEditingNoteIdRef.current = null;
    latestDraftRef.current = {
      content: '',
      counts: EMPTY_COUNTS,
      coords: currentCoords,
      persistedNoteId: null,
      notes: useNotesStore.getState().notes,
      baseNote: null,
    };
    setPersistedNoteId(null);
    setDraftText({ content: '', counts: EMPTY_COUNTS });
    setResetText('');
    setCoords(currentCoords);
    onEditingNoteCleared();
  }, [currentCoords, onEditingNoteCleared]);

  const handleStartNewNote = useCallback(() => {
    persistLatestDraft();
    clearDraft();
    restart();
  }, [clearDraft, persistLatestDraft, restart]);

  const handleDeleteDraft = useCallback(() => {
    const noteId = latestDraftRef.current.persistedNoteId;
    const latestNotes = useNotesStore.getState().notes;
    if (noteId && latestNotes.some((note) => note.id === noteId)) {
      deleteNote(noteId);
    }
    clearDraft();
    restart();
  }, [clearDraft, deleteNote, restart]);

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
        if (loadedEditingNoteIdRef.current !== undefined) persistLatestDraft();
        loadedEditingNoteIdRef.current = null;
        latestDraftRef.current = { content: '', counts: EMPTY_COUNTS, coords, persistedNoteId: null, notes, baseNote: null };
        setPersistedNoteId(null);
        setDraftText({ content: '', counts: EMPTY_COUNTS });
        setResetText('');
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

    if (loadedEditingNoteIdRef.current !== undefined) persistLatestDraft();
    loadedEditingNoteIdRef.current = editingNoteId;
    const noteCoords = createNoteCoords(note);
    latestDraftRef.current = {
      content: note.content,
      counts: { characters: note.characterCount, words: note.wordCount },
      coords: noteCoords,
      persistedNoteId: note.id,
      notes,
      baseNote: note,
    };
    setPersistedNoteId(note.id);
    setDraftText({ content: note.content, counts: latestDraftRef.current.counts });
    setResetText(note.content);
    setCoords(noteCoords);
    restart();
  }, [coords, editingNoteId, notes, persistLatestDraft, restart]);

  useEffect(() => {
    if (!persistedNoteId || loadedEditingNoteIdRef.current !== persistedNoteId) {
      return;
    }

    const remoteNote = notes.find((note) => note.id === persistedNoteId);
    const baseNote = latestDraftRef.current.baseNote;
    if (hasUncommittedInput || !remoteNote || !baseNote || remoteNote.updatedAt === baseNote.updatedAt) {
      return;
    }

    const draft = latestDraftRef.current;
    if (hasDraftChangedFromNote(draft, baseNote)) {
      return;
    }

    const noteCoords = createNoteCoords(remoteNote);
    latestDraftRef.current = {
      content: remoteNote.content,
      counts: { characters: remoteNote.characterCount, words: remoteNote.wordCount },
      coords: noteCoords,
      persistedNoteId: remoteNote.id,
      notes,
      baseNote: remoteNote,
    };
    resetVersionRef.current += 1;
    setDraftText({ content: remoteNote.content, counts: latestDraftRef.current.counts });
    setResetText(remoteNote.content);
    setCoords(noteCoords);
  }, [hasUncommittedInput, notes, persistedNoteId]);

  useEffect(() => {
    onDeleteAvailabilityChange(canDeleteDraft);
  }, [canDeleteDraft, onDeleteAvailabilityChange]);

  useEffect(() => () => onDeleteAvailabilityChange(false), [onDeleteAvailabilityChange]);
  useEffect(
    () => () => {
      persistDraft({ ...latestDraftRef.current, notes: useNotesStore.getState().notes }, false);
    },
    [persistDraft],
  );

  useEffect(() => {
    if (!preferences.isLocationEnabled) {
      latestDraftRef.current = { ...latestDraftRef.current, coords: undefined };
      setCoords(undefined);
      setCurrentCoords(undefined);
      setLocationLabel(t('writing.location.none'));
      return;
    }

    let cancelled = false;
    void (async () => {
      const position = await getCurrentPosition();
      if (cancelled) return;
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
      if (cancelled || !shouldApplyCurrentLocationLabel(latestDraftRef.current.coords, position)) {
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
    return () => { cancelled = true; };
  }, [preferences.isLocationEnabled, t, language]);

  const handleChangeText = useCallback(
    (text: string, _editChange?: EditorTextChange) => {
      if (text === latestDraftRef.current.content) return;

      const draftText = { content: text, counts: createCounts(text) };
      latestDraftRef.current = { ...latestDraftRef.current, ...draftText };
      setDraftText(draftText);
      // Keep saving during continuous typing as well as after short edits.
      if (pendingEditSave.current === undefined) {
        pendingEditSave.current = setTimeout(() => {
          pendingEditSave.current = undefined;
          persistLatestDraft();
        }, EDIT_SAVE_DELAY_MS);
      }
    },
    [persistLatestDraft],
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

  const handleEditingState = useCallback((event: { documentReset: { documentKey: string; resetVersion: number }; hasUncommittedInput: boolean }) => {
    const activeDocumentKey = editingNoteId ? `note:${editingNoteId}` : draftSessionKeyRef.current;
    if (event.documentReset.documentKey !== activeDocumentKey || event.documentReset.resetVersion !== resetVersionRef.current) return;
    setHasUncommittedInput(event.hasUncommittedInput);
  }, [editingNoteId]);

  const documentKey = editingNoteId ? `note:${editingNoteId}` : draftSessionKeyRef.current;
  const handleAdjustLikeScore = useCallback((request: ScoreRequest) => {
    const activeDocumentKey = editingNoteId ? `note:${editingNoteId}` : draftSessionKeyRef.current;
    if (
      request.documentReset.documentKey !== activeDocumentKey ||
      request.documentReset.resetVersion !== resetVersionRef.current
    ) return false;
    const draft = {
      ...latestDraftRef.current,
      content: request.text,
      counts: createCounts(request.text),
    };
    const latestNotes = useNotesStore.getState().notes;
    const persistedId = persistDraft({ ...draft, notes: latestNotes });
    if (!persistedId) return false;
    if (!useNotesStore.getState().notes.some((note) => note.id === persistedId)) return false;
    useNotesStore.getState().setLikeScore(persistedId, request.delta);
    latestDraftRef.current = {
      ...latestDraftRef.current,
      notes: useNotesStore.getState().notes,
      baseNote: useNotesStore.getState().notes.find((note) => note.id === persistedId) ?? latestDraftRef.current.baseNote,
    };
    return true;
  }, [editingNoteId, persistDraft]);

  return {
    content,
    counts,
    coords,
    currentCoords,
    handleChangeText,
    persistLatestDraft,
    handleLocationConfirm,
    handleAdjustLikeScore,
    handleEditingState,
    canAdjustScore: Boolean(latestDraftRef.current.persistedNoteId || content.trim()),
    documentKey,
    resetVersion: resetVersionRef.current,
    resetText,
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
