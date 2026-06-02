import { useMemo } from 'react';
import { Platform, StyleProp, StyleSheet, TextStyle } from 'react-native';
import { MarkdownTextInput, parseExpensiMark, type MarkdownStyle } from '@expensify/react-native-live-markdown';
import type { ThemeMode } from '@/theme';

interface MarkdownWysiwygEditorProps {
  backgroundColor: string;
  borderColor: string;
  colorScheme: ThemeMode;
  mutedTextColor: string;
  onChangeText: (text: string) => void;
  placeholder: string;
  placeholderTextColor: string;
  selectionColor?: string;
  style?: StyleProp<TextStyle>;
  textColor: string;
  value: string;
}

const FONT_FAMILY_MONOSPACE = Platform.select({
  ios: 'Courier',
  default: 'monospace',
});

export const MarkdownWysiwygEditor = ({
  backgroundColor,
  borderColor,
  colorScheme,
  mutedTextColor,
  onChangeText,
  placeholder,
  placeholderTextColor,
  selectionColor,
  style,
  textColor,
  value,
}: MarkdownWysiwygEditorProps) => {
  const markdownStyle = useMemo<MarkdownStyle>(
    () => ({
      syntax: {
        color: mutedTextColor,
      },
      link: {
        color: selectionColor ?? '#2563eb',
      },
      h1: {
        fontSize: 28,
      },
      blockquote: {
        borderColor,
        borderWidth: 4,
        marginLeft: 0,
        paddingLeft: 12,
      },
      code: {
        fontFamily: FONT_FAMILY_MONOSPACE,
        fontSize: 17,
        color: textColor,
        backgroundColor: colorScheme === 'dark' ? 'rgba(15, 23, 42, 0.6)' : 'rgba(15, 23, 42, 0.08)',
        borderColor,
        borderWidth: 1,
        borderRadius: 4,
        padding: 2,
      },
      pre: {
        fontFamily: FONT_FAMILY_MONOSPACE,
        fontSize: 16,
        color: textColor,
        backgroundColor: colorScheme === 'dark' ? 'rgba(15, 23, 42, 0.72)' : 'rgba(15, 23, 42, 0.08)',
        borderColor,
        borderWidth: 1,
        borderRadius: 6,
        padding: 4,
      },
    }),
    [borderColor, colorScheme, mutedTextColor, selectionColor, textColor],
  );

  return (
    <MarkdownTextInput
      autoCapitalize="sentences"
      autoCorrect
      blurOnSubmit={false}
      cursorColor={selectionColor}
      keyboardAppearance={colorScheme === 'dark' ? 'dark' : 'light'}
      markdownStyle={markdownStyle}
      multiline
      onChangeText={onChangeText}
      parser={parseExpensiMark}
      placeholder={placeholder}
      placeholderTextColor={placeholderTextColor}
      scrollEnabled
      selectionColor={selectionColor}
      style={[
        styles.input,
        {
          backgroundColor,
          color: textColor,
        },
        style,
      ]}
      textAlignVertical="top"
      value={value}
    />
  );
};

const styles = StyleSheet.create({
  input: {
    borderRadius: 22,
    flex: 1,
    fontSize: 19,
    minHeight: 180,
    overflow: 'hidden',
    paddingBottom: 96,
    paddingHorizontal: 18,
    paddingTop: 18,
  },
});
