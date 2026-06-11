import { useCallback, useMemo } from 'react';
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

interface WritingScreenProps {
  readonly registerNewNoteHandler: (handler: (() => void) | null) => void;
  readonly registerDeleteNoteHandler: (handler: (() => void) | null) => void;
  readonly editingNoteId: string | null;
  readonly onDeleteAvailabilityChange: (canDelete: boolean) => void;
  readonly onEditingNoteCleared: () => void;
}

const WRITING_INPUT_ACCESSORY_ID = 'writing-note-input-accessory';

export const WritingScreen = ({
  registerNewNoteHandler,
  registerDeleteNoteHandler,
  editingNoteId,
  onDeleteAvailabilityChange,
  onEditingNoteCleared,
}: WritingScreenProps) => {
  const { colors, mode } = useTheme();
  const { height: windowHeight } = useWindowDimensions();
  const { t } = useTranslation();
  const draft = useWritingDraft({
    registerNewNoteHandler,
    registerDeleteNoteHandler,
    editingNoteId,
    onDeleteAvailabilityChange,
    onEditingNoteCleared,
  });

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
        counterText={t('writing.counter', { characters: draft.counts.characters, words: draft.counts.words })}
        inputAccessoryViewID={WRITING_INPUT_ACCESSORY_ID}
        locationAccessibilityLabel={t('writing.location.choose')}
        locationLabel={draft.locationLabel}
        onChangeText={draft.handleChangeText}
        onOpenLocationPicker={() => draft.setLocationPickerVisible(true)}
        panResponder={panResponder}
        placeholder={t('writing.placeholder')}
      />
      {Platform.OS === 'ios' && <WritingInputAccessory colors={colors} t={t} />}
      <LocationPickerModal
        committedCoords={draft.coords}
        currentCoords={draft.currentCoords}
        onCancel={() => draft.setLocationPickerVisible(false)}
        onConfirm={draft.handleLocationConfirm}
        visible={draft.isLocationPickerVisible}
      />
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
