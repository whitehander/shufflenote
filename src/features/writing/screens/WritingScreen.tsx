import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  KeyboardAvoidingView,
  Keyboard,
  InputAccessoryView,
  PanResponder,
  Platform,
  Pressable,
  StyleSheet,
  Text,
  TextInput,
  useWindowDimensions,
  View,
} from 'react-native';
import { useNotesStore } from '@/store/useNotesStore';
import { getCurrentPosition, reverseGeocodeShort, UNKNOWN_LOCATION_TOKEN, LOCATION_FAILED_TOKEN } from '@/services/location';
import { useAutoSave } from '@/hooks/useAutoSave';
import { GlassSurface } from '@/components/GlassSurface';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';

interface WritingScreenProps {
  registerNewNoteHandler: (handler: (() => void) | null) => void;
  registerDeleteNoteHandler: (handler: (() => void) | null) => void;
  editingNoteId: string | null;
  onDeleteAvailabilityChange: (canDelete: boolean) => void;
  onEditingNoteCleared: () => void;
}

type NoteCounts = { characters: number; words: number };

interface DraftSnapshot {
  content: string;
  counts: NoteCounts;
  coords?: { latitude: number; longitude: number };
  persistedNoteId: string | null;
  notes: ReturnType<typeof useNotesStore.getState>['notes'];
}

const EMPTY_COUNTS: NoteCounts = { characters: 0, words: 0 };
const WRITING_INPUT_ACCESSORY_ID = 'writing-note-input-accessory';

export const WritingScreen = ({
  registerNewNoteHandler,
  registerDeleteNoteHandler,
  editingNoteId,
  onDeleteAvailabilityChange,
  onEditingNoteCleared,
}: WritingScreenProps) => {
  const notes = useNotesStore((state) => state.notes);
  const addNote = useNotesStore((state) => state.addNote);
  const deleteNote = useNotesStore((state) => state.deleteNote);
  const updateNote = useNotesStore((state) => state.updateNote);
  const preferences = useNotesStore((state) => state.preferences);
  const { colors, mode } = useTheme();
  const { height: windowHeight } = useWindowDimensions();
  const { t, language } = useTranslation();
  const writingBackgroundColor = colors.background;
  const loadedEditingNoteIdRef = useRef<string | null | undefined>(undefined);
  const latestDraftRef = useRef<DraftSnapshot>({
    content: '',
    counts: EMPTY_COUNTS,
    persistedNoteId: null,
    notes: [],
  });

  const [content, setContent] = useState('');
  const [persistedNoteId, setPersistedNoteId] = useState<string | null>(null);
  const [coords, setCoords] = useState<{ latitude: number; longitude: number } | undefined>();
  const [locationLabel, setLocationLabel] = useState(t('writing.location.none'));

  const counts = useMemo(() => createCounts(content), [content]);
  const canDeleteDraft = Boolean(content.trim()) || persistedNoteId != null || editingNoteId != null;

  const persistDraft = useCallback(
    (draft: DraftSnapshot, shouldTrackNewNote = true) => {
      const persistedNote = draft.persistedNoteId
        ? draft.notes.find((note) => note.id === draft.persistedNoteId)
        : null;

      if (persistedNote) {
        if (
          persistedNote.content !== draft.content ||
          persistedNote.characterCount !== draft.counts.characters ||
          persistedNote.wordCount !== draft.counts.words
        ) {
          updateNote(persistedNote.id, draft.content, draft.counts);
        }
        return persistedNote.id;
      }

      if (!draft.content.trim()) {
        return null;
      }

      const noteId = addNote(draft.content, draft.counts, draft.coords);
      const latestNotes = useNotesStore.getState().notes;
      latestDraftRef.current = { ...draft, persistedNoteId: noteId, notes: latestNotes };

      if (shouldTrackNewNote) {
        setPersistedNoteId(noteId);
      }
      return noteId;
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
      coords,
      persistedNoteId: null,
      notes: useNotesStore.getState().notes,
    };
    setPersistedNoteId(null);
    setContent('');
    onEditingNoteCleared();
  }, [coords, onEditingNoteCleared]);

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
        latestDraftRef.current = {
          content: '',
          counts: EMPTY_COUNTS,
          coords,
          persistedNoteId: null,
          notes,
        };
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
    latestDraftRef.current = {
      content: note.content,
      counts: { characters: note.characterCount, words: note.wordCount },
      coords,
      persistedNoteId: note.id,
      notes,
    };
    setPersistedNoteId(note.id);
    setContent(note.content);
    restart();
  }, [coords, editingNoteId, notes, restart]);

  useEffect(() => {
    latestDraftRef.current = { content, counts, coords, persistedNoteId, notes };
  }, [content, counts, coords, notes, persistedNoteId]);

  useEffect(() => {
    onDeleteAvailabilityChange(canDeleteDraft);
  }, [canDeleteDraft, onDeleteAvailabilityChange]);

  useEffect(() => {
    return () => {
      onDeleteAvailabilityChange(false);
    };
  }, [onDeleteAvailabilityChange]);

  useEffect(() => {
    return () => {
      persistDraft(latestDraftRef.current, false);
    };
  }, [persistDraft]);

  useEffect(() => {
    if (!preferences.isLocationEnabled) {
      setCoords(undefined);
      setLocationLabel(t('writing.location.none'));
      return;
    }

    (async () => {
      const position = await getCurrentPosition();
      if (position) {
        setCoords(position);
        const label = await reverseGeocodeShort(position);
        if (label === UNKNOWN_LOCATION_TOKEN) {
          setLocationLabel(formatLocationLabel(position));
        } else if (label === LOCATION_FAILED_TOKEN) {
          setLocationLabel(t('writing.location.none'));
        } else {
          setLocationLabel(label);
        }
      } else {
        setLocationLabel(t('writing.location.loading'));
      }
    })();
  }, [preferences.isLocationEnabled, t, language]);

  const handleChangeText = useCallback(
    (text: string) => {
      latestDraftRef.current = {
        ...latestDraftRef.current,
        content: text,
        counts: createCounts(text),
      };
      setContent(text);
      restart();
    },
    [restart],
  );

  const shouldHandleKeyboardDismissSwipe = useCallback(
    (gesture: { dx: number; dy: number; y0: number }) => {
      const startedNearCenter = gesture.y0 > windowHeight * 0.28 && gesture.y0 < windowHeight * 0.72;
      return startedNearCenter && gesture.dy > 18 && gesture.dy > Math.abs(gesture.dx) * 1.3;
    },
    [windowHeight],
  );

  const panResponder = useMemo(
    () =>
      PanResponder.create({
        onMoveShouldSetPanResponderCapture: (_, gesture) => shouldHandleKeyboardDismissSwipe(gesture),
        onMoveShouldSetPanResponder: (_, gesture) => {
          return shouldHandleKeyboardDismissSwipe(gesture);
        },
        onPanResponderRelease: (_, gesture) => {
          if (shouldHandleKeyboardDismissSwipe(gesture) && gesture.dy > 48) {
            Keyboard.dismiss();
          }
        },
        onPanResponderTerminationRequest: () => true,
      }),
    [shouldHandleKeyboardDismissSwipe],
  );

  const isBackgroundDark = shouldUseLightText(writingBackgroundColor);
  const inputBackgroundColor = writingBackgroundColor;
  const placeholderColor = isBackgroundDark ? 'rgba(241, 245, 249, 0.7)' : 'rgba(15, 23, 42, 0.4)';
  const badgeTintColor = isBackgroundDark ? 'rgba(15, 23, 42, 0.5)' : 'rgba(255, 255, 255, 0.34)';
  const badgeFallbackColor = isBackgroundDark ? 'rgba(15, 23, 42, 0.52)' : 'rgba(255, 255, 255, 0.74)';

  return (
    <KeyboardAvoidingView
      style={[styles.container, { backgroundColor: writingBackgroundColor }]}
      behavior={Platform.OS === 'ios' ? 'padding' : undefined}
    >
      <View style={styles.editorWrapper} {...panResponder.panHandlers}>
        <TextInput
          style={[
            styles.input,
            {
              color: isBackgroundDark ? '#f8fafc' : '#111827',
              backgroundColor: inputBackgroundColor,
            },
          ]}
          multiline
          placeholder={t('writing.placeholder')}
          placeholderTextColor={placeholderColor}
          value={content}
          onChangeText={handleChangeText}
          inputAccessoryViewID={Platform.OS === 'ios' ? WRITING_INPUT_ACCESSORY_ID : undefined}
          keyboardAppearance={mode === 'dark' ? 'dark' : 'light'}
          textAlignVertical="top"
          {...panResponder.panHandlers}
        />
        <GlassSurface
          colorScheme={mode}
          fallbackStyle={{ backgroundColor: badgeFallbackColor, borderColor: colors.glassBorder }}
          style={[styles.counterBadge, { borderColor: colors.glassBorder }]}
          tintColor={badgeTintColor}
        >
          <Text style={[styles.counterText, isBackgroundDark && styles.counterTextDark]}>📍 {locationLabel}</Text>
        </GlassSurface>
        <GlassSurface
          colorScheme={mode}
          fallbackStyle={{ backgroundColor: badgeFallbackColor, borderColor: colors.glassBorder }}
          style={[styles.counterTrailing, { borderColor: colors.glassBorder }]}
          tintColor={badgeTintColor}
        >
          <Text style={[styles.counterTrailingText, isBackgroundDark && styles.counterTrailingTextDark]}>
            {t('writing.counter', { characters: counts.characters, words: counts.words })}
          </Text>
        </GlassSurface>
      </View>
      {Platform.OS === 'ios' && (
        <InputAccessoryView
          backgroundColor={colors.surface}
          nativeID={WRITING_INPUT_ACCESSORY_ID}
        >
          <View
            style={[
              styles.keyboardAccessory,
              {
                backgroundColor: colors.surface,
                borderTopColor: colors.border,
              },
            ]}
          >
            <Pressable
              accessibilityRole="button"
              accessibilityLabel={t('common.done')}
              hitSlop={8}
              onPress={Keyboard.dismiss}
              style={styles.keyboardAccessoryButton}
            >
              <Text style={[styles.keyboardAccessoryText, { color: colors.sidebarItemActiveBackground }]}>
                {t('common.done')}
              </Text>
            </Pressable>
          </View>
        </InputAccessoryView>
      )}
    </KeyboardAvoidingView>
  );
};

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
  editorWrapper: {
    flex: 1,
    position: 'relative',
    paddingHorizontal: 16,
    paddingVertical: 16,
  },
  input: {
    flex: 1,
    borderRadius: 0,
    borderWidth: 0,
    paddingHorizontal: 28,
    paddingVertical: 34,
    fontSize: 17,
    lineHeight: 26,
  },
  counterBadge: {
    position: 'absolute',
    left: 24,
    bottom: 24,
    paddingHorizontal: 14,
    paddingVertical: 8,
    borderRadius: 999,
    borderWidth: 1,
    overflow: 'hidden',
  },
  counterText: {
    color: '#0f172a',
    fontSize: 12,
    fontWeight: '600',
  },
  counterTextDark: {
    color: '#f8fafc',
  },
  counterTrailing: {
    position: 'absolute',
    right: 24,
    bottom: 24,
    paddingHorizontal: 12,
    paddingVertical: 8,
    borderRadius: 999,
    borderWidth: 1,
    overflow: 'hidden',
  },
  counterTrailingText: {
    color: '#e2e8f0',
    fontSize: 11,
    fontWeight: '600',
  },
  counterTrailingTextDark: {
    color: '#f8fafc',
  },
  keyboardAccessory: {
    minHeight: 44,
    borderTopWidth: StyleSheet.hairlineWidth,
    alignItems: 'flex-end',
    justifyContent: 'center',
    paddingHorizontal: 12,
  },
  keyboardAccessoryButton: {
    minHeight: 36,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 12,
  },
  keyboardAccessoryText: {
    fontSize: 16,
    fontWeight: '700',
  },
});

const createCounts = (value: string): NoteCounts => {
  const trimmed = value.trim();
  return {
    characters: value.length,
    words: trimmed.length === 0 ? 0 : trimmed.split(/\s+/).filter(Boolean).length,
  };
};

const formatLocationLabel = ({ latitude, longitude }: { latitude: number; longitude: number }) => {
  const lat = latitude.toFixed(3);
  const lon = longitude.toFixed(3);
  return `${lat}°, ${lon}°`;
};

const shouldUseLightText = (hex: string) => {
  const normalized = hex.replace('#', '');
  if (normalized.length !== 6) {
    return false;
  }
  const r = parseInt(normalized.slice(0, 2), 16);
  const g = parseInt(normalized.slice(2, 4), 16);
  const b = parseInt(normalized.slice(4, 6), 16);
  const luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  return luminance < 140;
};
