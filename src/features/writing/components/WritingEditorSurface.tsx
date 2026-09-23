import type { PanResponderInstance } from 'react-native';
import { Platform, Pressable, StyleSheet, Text, View } from 'react-native';
import { GlassSurface } from '@/components/GlassSurface';
import { MarkdownWysiwygEditor } from '@/components/MarkdownWysiwygEditor';
import type { EditorTextChange } from '@/features/writing/editorTextChange';
import type { ThemeColors, ThemeMode } from '@/theme';
import { shouldUseLightText } from '@/features/writing/writingText';

interface WritingEditorSurfaceProps {
  readonly backgroundColor: string;
  readonly colorScheme: ThemeMode;
  readonly colors: ThemeColors;
  readonly content: string;
  readonly inputAccessoryViewID: string;
  readonly locationLabel: string;
  readonly locationAccessibilityLabel: string;
  readonly onChangeText: (text: string, editChange?: EditorTextChange) => void;
  readonly onOpenLocationPicker: () => void;
  readonly panResponder: PanResponderInstance;
  readonly placeholder: string;
  readonly counterText: string;
}

export const WritingEditorSurface = ({
  backgroundColor,
  colorScheme,
  colors,
  content,
  inputAccessoryViewID,
  locationLabel,
  locationAccessibilityLabel,
  onChangeText,
  onOpenLocationPicker,
  panResponder,
  placeholder,
  counterText,
}: WritingEditorSurfaceProps) => {
  const isBackgroundDark = shouldUseLightText(backgroundColor);
  const editorTextColor = isBackgroundDark ? '#f8fafc' : '#111827';
  const placeholderColor = isBackgroundDark ? 'rgba(241, 245, 249, 0.7)' : 'rgba(15, 23, 42, 0.4)';
  const badgeTintColor = isBackgroundDark ? 'rgba(15, 23, 42, 0.5)' : 'rgba(255, 255, 255, 0.34)';
  const badgeFallbackColor = isBackgroundDark ? 'rgba(15, 23, 42, 0.52)' : 'rgba(255, 255, 255, 0.74)';

  return (
    <View style={styles.editorWrapper} {...panResponder.panHandlers}>
      <MarkdownWysiwygEditor
        backgroundColor={backgroundColor}
        colorScheme={colorScheme}
        inputAccessoryViewID={Platform.OS === 'ios' ? inputAccessoryViewID : undefined}
        onChangeText={onChangeText}
        panHandlers={panResponder.panHandlers}
        placeholder={placeholder}
        placeholderTextColor={placeholderColor}
        selectionColor={isBackgroundDark ? '#bfdbfe' : '#2563eb'}
        style={styles.editor}
        textColor={editorTextColor}
        value={content}
      />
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
    </View>
  );
};

const styles = StyleSheet.create({
  editorWrapper: {
    flex: 1,
    position: 'relative',
    paddingHorizontal: 16,
    paddingVertical: 16,
  },
  editor: {
    flex: 1,
  },
  counterBadge: {
    position: 'absolute',
    left: 24,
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
});
