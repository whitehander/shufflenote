import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  InputAccessoryView,
  Keyboard,
  KeyboardAvoidingView,
  PanResponder,
  Platform,
  Pressable,
  StyleSheet,
  Text,
  useWindowDimensions,
  View,
} from 'react-native';
import { LocationPickerModal } from '@/features/writing/components/LocationPickerModal';
import { WritingEditorSurface } from '@/features/writing/components/WritingEditorSurface';
import { useWritingDraft } from '@/features/writing/useWritingDraft';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';
import { useNotesStore } from '@/store/useNotesStore';
import type { ShuffleNoteWritingEditorRef } from '@/components/ShuffleNoteWritingEditor';

interface WritingScreenProps {
  readonly registerNewNoteHandler: (handler: (() => void) | null) => void;
  readonly registerDeleteNoteHandler: (handler: (() => void) | null) => void;
  readonly editingNoteId: string | null;
  readonly onDeleteAvailabilityChange: (canDelete: boolean) => void;
  readonly onEditingNoteCleared: () => void;
  readonly registerPrepareWritingTransition?: (handler: (() => Promise<void>) | null) => void;
}

const WRITING_INPUT_ACCESSORY_ID = 'writing-note-input-accessory';

export const WritingScreen = ({
  registerNewNoteHandler,
  registerDeleteNoteHandler,
  editingNoteId,
  onDeleteAvailabilityChange,
  onEditingNoteCleared,
  registerPrepareWritingTransition,
}: WritingScreenProps) => {
  const { colors, mode } = useTheme();
  const { height: windowHeight } = useWindowDimensions();
  const { t } = useTranslation();
  const editorActionOrder = useNotesStore((state) => state.preferences.editorActionOrder);
  const nativeEditorRef = useRef<ShuffleNoteWritingEditorRef>(null);
  const [isKeyboardVisible, setKeyboardVisible] = useState(false);
  const [scoreBusy, setScoreBusy] = useState(false);
  const scoreBusyRef = useRef(false);
  const [scoreRequestCompletion, setScoreRequestCompletion] = useState<{ requestID: number; documentKey: string; resetVersion: number; success: boolean } | null>(null);
  const draft = useWritingDraft({
    registerNewNoteHandler,
    registerDeleteNoteHandler,
    editingNoteId,
    onDeleteAvailabilityChange,
    onEditingNoteCleared,
  });

  useEffect(() => {
    if (Platform.OS !== 'ios') return;
    const showSubscription = Keyboard.addListener('keyboardWillShow', () => setKeyboardVisible(true));
    const hideSubscription = Keyboard.addListener('keyboardWillHide', () => setKeyboardVisible(false));
    return () => {
      showSubscription.remove();
      hideSubscription.remove();
    };
  }, []);

  const transitionStateRef = useRef({
    persistLatestDraft: draft.persistLatestDraft,
    handleChangeText: draft.handleChangeText,
    documentKey: draft.documentKey,
    resetVersion: draft.resetVersion,
  });
  transitionStateRef.current = {
    persistLatestDraft: draft.persistLatestDraft,
    handleChangeText: draft.handleChangeText,
    documentKey: draft.documentKey,
    resetVersion: draft.resetVersion,
  };

  useEffect(() => {
    if (!registerPrepareWritingTransition) return;
    registerPrepareWritingTransition(async () => {
      const snapshot = await nativeEditorRef.current?.prepareForTransition();
      const current = transitionStateRef.current;
      if (snapshot) {
        if (
          snapshot.documentReset.documentKey !== current.documentKey ||
          snapshot.documentReset.resetVersion !== current.resetVersion
        ) return;
        current.handleChangeText(snapshot.text);
      }
      current.persistLatestDraft();
    });
    return () => registerPrepareWritingTransition(null);
  }, [registerPrepareWritingTransition]);

  const shouldHandleKeyboardDismissSwipe = useCallback(
    (gesture: { readonly dx: number; readonly dy: number; readonly y0: number }) => {
      const startedNearCenter = gesture.y0 > windowHeight * 0.28 && gesture.y0 < windowHeight * 0.72;
      return startedNearCenter && gesture.dy > 18 && gesture.dy > Math.abs(gesture.dx) * 1.3;
    },
    [windowHeight],
  );

  const panResponder = useMemo(
    () =>
      PanResponder.create({
        onMoveShouldSetPanResponderCapture: (_, gesture) => shouldHandleKeyboardDismissSwipe(gesture),
        onMoveShouldSetPanResponder: (_, gesture) => shouldHandleKeyboardDismissSwipe(gesture),
        onPanResponderRelease: (_, gesture) => {
          if (shouldHandleKeyboardDismissSwipe(gesture) && gesture.dy > 48) {
            Keyboard.dismiss();
          }
        },
        onPanResponderTerminationRequest: () => true,
      }),
    [shouldHandleKeyboardDismissSwipe],
  );

  const editorActionLabels = useMemo(() => ({
    ...Object.fromEntries(editorActionOrder.map((id) => [id, t(`writing.editorActions.${id}`)])),
    ...Object.fromEntries(
      ['copyFeedback', 'cutFeedback', 'deleteFeedback', 'shareFeedback', 'shareEmptyFeedback', 'plusOneFeedback', 'minusOneFeedback', 'findFeedback', 'undoFeedback', 'redoFeedback']
        .map((id) => [id, t(`writing.editorActions.${id}`)]),
    ),
    done: t('common.done'),
  }), [editorActionOrder, t]);
  const { documentKey, resetVersion, resetText } = draft;
  const documentReset = useMemo(() => ({ documentKey, resetVersion, text: resetText }), [documentKey, resetVersion, resetText]);

  return (
    <KeyboardAvoidingView
      behavior={Platform.OS === 'ios' ? 'padding' : undefined}
      style={[styles.container, { backgroundColor: colors.background }]}
    >
      <WritingEditorSurface
        backgroundColor={colors.background}
        colorScheme={mode}
        colors={colors}
        content={draft.content}
        isKeyboardVisible={isKeyboardVisible}
        counterText={t('writing.counter', { characters: draft.counts.characters, words: draft.counts.words })}
        editorActionOrder={editorActionOrder}
        editorActionLabels={editorActionLabels}
        inputAccessoryViewID={WRITING_INPUT_ACCESSORY_ID}
        locationAccessibilityLabel={t('writing.location.choose')}
        locationLabel={draft.locationLabel}
        onChangeText={draft.handleChangeText}
        onEditingState={draft.handleEditingState}
        onOpenLocationPicker={() => draft.setLocationPickerVisible(true)}
        panResponder={panResponder}
        placeholder={t('writing.placeholder')}
        nativeEditorRef={nativeEditorRef}
        documentReset={documentReset}
        scoreBusy={scoreBusy}
        canAdjustScore={draft.canAdjustScore}
        scoreRequestCompletion={scoreRequestCompletion}
        onScore={(event) => {
          if (scoreBusyRef.current || !draft.canAdjustScore) return;
          scoreBusyRef.current = true;
          setScoreBusy(true);
          const success = draft.handleAdjustLikeScore(event);
          setScoreRequestCompletion({ requestID: event.requestID, documentKey: event.documentReset.documentKey, resetVersion: event.documentReset.resetVersion, success });
          scoreBusyRef.current = false;
          setScoreBusy(false);
        }}
      />
      {Platform.OS !== 'ios' && <WritingInputAccessory colors={colors} t={t} />}
      {draft.isLocationPickerVisible && (
        <LocationPickerModal
          committedCoords={draft.coords}
          currentCoords={draft.currentCoords}
          onCancel={() => draft.setLocationPickerVisible(false)}
          onConfirm={draft.handleLocationConfirm}
        />
      )}
    </KeyboardAvoidingView>
  );
};

interface WritingInputAccessoryProps {
  readonly colors: ReturnType<typeof useTheme>['colors'];
  readonly t: ReturnType<typeof useTranslation>['t'];
}

const WritingInputAccessory = ({ colors, t }: WritingInputAccessoryProps) => (
  <InputAccessoryView backgroundColor={colors.surface} nativeID={WRITING_INPUT_ACCESSORY_ID}>
    <View style={[styles.keyboardAccessory, { backgroundColor: colors.surface, borderTopColor: colors.border }]}>
      <Pressable
        accessibilityLabel={t('common.done')}
        accessibilityRole="button"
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
);

const styles = StyleSheet.create({
  container: {
    flex: 1,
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
