import type { PanResponderInstance } from 'react-native';
import { Platform, Pressable, StyleSheet, Text, View } from 'react-native';
import { useRef, type Ref } from 'react';
import { GlassSurface } from '@/components/GlassSurface';
import { MarkdownWysiwygEditor } from '@/components/MarkdownWysiwygEditor';
import type { EditorTextChange } from '@/features/writing/editorTextChange';
import type { ThemeColors, ThemeMode } from '@/theme';
import { shouldUseLightText } from '@/features/writing/writingText';
import { ShuffleNoteWritingEditor, type ShuffleNoteWritingEditorRef } from '@/components/ShuffleNoteWritingEditor';
import type { ShuffleNoteWritingEditorEditingStateEvent } from '@/components/ShuffleNoteWritingEditor';
import type { EditorActionID } from '@/features/writing/editorActions';

interface WritingEditorSurfaceProps {
  readonly backgroundColor: string;
  readonly colorScheme: ThemeMode;
  readonly colors: ThemeColors;
  readonly content: string;
  readonly isKeyboardVisible: boolean;
  readonly inputAccessoryViewID: string;
  readonly locationLabel: string;
  readonly locationAccessibilityLabel: string;
  readonly onChangeText: (text: string, editChange?: EditorTextChange) => void;
  readonly onOpenLocationPicker: () => void;
  readonly panResponder: PanResponderInstance;
  readonly placeholder: string;
  readonly counterText: string;
  readonly editorActionOrder: EditorActionID[];
  readonly editorActionLabels: Record<string, string>;
  readonly scoreBusy?: boolean;
  readonly canAdjustScore: boolean;
  readonly scoreRequestCompletion?: { requestID: number; documentKey: string; resetVersion: number; success: boolean } | null;
  readonly onScore: (event: { delta: 1 | -1; requestID: number; text: string; documentReset: { documentKey: string; resetVersion: number; sequence: number } }) => void;
  readonly onEditingState: (event: ShuffleNoteWritingEditorEditingStateEvent) => void;
  readonly nativeEditorRef?: Ref<ShuffleNoteWritingEditorRef>;
  readonly documentReset: { documentKey: string; resetVersion: number; text: string };
}

export const WritingEditorSurface = ({
  backgroundColor,
  colorScheme,
  colors,
  content,
  isKeyboardVisible,
  inputAccessoryViewID,
  locationLabel,
  locationAccessibilityLabel,
  onChangeText,
  onOpenLocationPicker,
  panResponder,
  placeholder,
  counterText,
  editorActionOrder,
  editorActionLabels,
  scoreBusy,
  canAdjustScore,
  scoreRequestCompletion,
  onScore,
  onEditingState,
  nativeEditorRef,
  documentReset,
}: WritingEditorSurfaceProps) => {
  const lastNativeEvent = useRef({
    documentKey: documentReset.documentKey,
    resetVersion: documentReset.resetVersion,
    sequence: -1,
  });
  if (
    lastNativeEvent.current.documentKey !== documentReset.documentKey ||
    lastNativeEvent.current.resetVersion !== documentReset.resetVersion
  ) {
    lastNativeEvent.current = { documentKey: documentReset.documentKey, resetVersion: documentReset.resetVersion, sequence: -1 };
  }
  const isBackgroundDark = shouldUseLightText(backgroundColor);
  const editorTextColor = isBackgroundDark ? '#f8fafc' : '#111827';
  const placeholderColor = isBackgroundDark ? 'rgba(241, 245, 249, 0.7)' : 'rgba(15, 23, 42, 0.4)';
  const badgeTintColor = isBackgroundDark ? 'rgba(15, 23, 42, 0.5)' : 'rgba(255, 255, 255, 0.34)';
  const badgeFallbackColor = isBackgroundDark ? 'rgba(15, 23, 42, 0.52)' : 'rgba(255, 255, 255, 0.74)';

  return (
    <View style={styles.editorWrapper} {...(Platform.OS === 'ios' ? {} : panResponder.panHandlers)}>
      {Platform.OS === 'ios' ? (
        <ShuffleNoteWritingEditor
          actionOrder={editorActionOrder}
          actionLabels={editorActionLabels}
          backgroundColor={backgroundColor}
          onChangeText={(event) => {
            const { documentReset: eventReset } = event.nativeEvent;
            if (
              !eventReset ||
              eventReset.documentKey !== documentReset.documentKey ||
              eventReset.resetVersion !== documentReset.resetVersion ||
              eventReset.sequence <= lastNativeEvent.current.sequence
            ) {
              return;
            }
            lastNativeEvent.current.sequence = eventReset.sequence;
            onChangeText(event.nativeEvent.text);
          }}
          onScore={(event) => onScore(event.nativeEvent)}
          onEditingState={(event) => {
            const identity = event.nativeEvent.documentReset;
            if (identity.documentKey === documentReset.documentKey && identity.resetVersion === documentReset.resetVersion) {
              onEditingState(event.nativeEvent);
            }
          }}
          placeholder={placeholder}
          ref={nativeEditorRef}
          scoreBusy={scoreBusy}
          canAdjustScore={canAdjustScore}
          scoreRequestCompletion={scoreRequestCompletion}
          selectionColor={isBackgroundDark ? '#bfdbfe' : '#2563eb'}
          style={styles.editor}
          documentReset={documentReset}
          textColor={editorTextColor}
        />
      ) : (
        <MarkdownWysiwygEditor
          backgroundColor={backgroundColor}
          colorScheme={colorScheme}
          inputAccessoryViewID={inputAccessoryViewID}
          onChangeText={onChangeText}
          panHandlers={panResponder.panHandlers}
          placeholder={placeholder}
          placeholderTextColor={placeholderColor}
          selectionColor={isBackgroundDark ? '#bfdbfe' : '#2563eb'}
          style={styles.editor}
          textColor={editorTextColor}
          value={content}
        />
      )}
      {!isKeyboardVisible && (
        <GlassSurface
          colorScheme={colorScheme}
          fallbackStyle={{ backgroundColor: badgeFallbackColor, borderColor: colors.glassBorder }}
          style={[styles.counterBadge, { borderColor: colors.glassBorder }]}
          tintColor={badgeTintColor}
        >
          <Pressable
            accessibilityLabel={locationAccessibilityLabel}
            accessibilityRole="button"
            hitSlop={8}
            onPress={onOpenLocationPicker}
            style={styles.locationButton}
          >
            <Text style={[styles.counterText, isBackgroundDark && styles.counterTextDark]}>📍 {locationLabel}</Text>
          </Pressable>
        </GlassSurface>
      )}
      {!isKeyboardVisible && (
        <GlassSurface
          colorScheme={colorScheme}
          fallbackStyle={{ backgroundColor: badgeFallbackColor, borderColor: colors.glassBorder }}
          style={[styles.counterTrailing, { borderColor: colors.glassBorder }]}
          tintColor={badgeTintColor}
        >
          <Text style={[styles.counterTrailingText, isBackgroundDark && styles.counterTrailingTextDark]}>
            {counterText}
          </Text>
        </GlassSurface>
      )}
    </View>
  );
};

const styles = StyleSheet.create({
  editorWrapper: {
    flex: 1,
    position: 'relative',
    paddingHorizontal: Platform.OS === 'ios' ? 0 : 16,
    paddingVertical: 16,
  },
  editor: {
    flex: 1,
  },
  counterBadge: {
    position: 'absolute',
    left: Platform.OS === 'ios' ? 60 : 24,
    bottom: 24,
    borderRadius: 999,
    borderWidth: 1,
    overflow: 'hidden',
  },
  locationButton: {
    minHeight: 34,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 14,
    paddingVertical: 8,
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
    right: Platform.OS === 'ios' ? 60 : 24,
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
});
