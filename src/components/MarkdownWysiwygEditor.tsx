import { useCallback, useMemo } from 'react';
import { Platform, StyleProp, StyleSheet, TextStyle, View, ViewStyle } from 'react-native';
import MarkdownTextInput, { type MarkdownStyle } from '@expensify/react-native-live-markdown/src/MarkdownTextInput';
import type { MarkdownRange } from '@expensify/react-native-live-markdown/src/commonTypes';
import { NoteContentText } from '@/components/NoteContentText';
import type { ThemeMode } from '@/theme';

interface MarkdownWysiwygEditorProps {
  backgroundColor: string;
  borderColor: string;
  colorScheme: ThemeMode;
  contentContainerStyle?: StyleProp<ViewStyle>;
  mutedTextColor: string;
  onChangeText: (text: string) => void;
  placeholder: string;
  placeholderTextColor: string;
  selectionColor?: string;
  style?: StyleProp<ViewStyle>;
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
  const displayValue = useMemo(() => markdownToEditorText(value), [value]);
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

  const handleChangeText = useCallback(
    (nextText: string) => {
      onChangeText(editorTextToMarkdown(nextText));
    },
    [onChangeText],
  );

  const hasContent = value.trim().length > 0;

  return (
    <View style={[styles.container, { backgroundColor }, style]}>
      <NoteContentText
        content={value}
        fallback={placeholder}
        firstLineStyle={styles.renderedFirstLine}
        restStyle={styles.renderedRest}
        style={[
          styles.renderedText,
          {
            color: hasContent ? textColor : placeholderTextColor,
          },
        ]}
      />
      <MarkdownTextInput
        autoCapitalize="sentences"
        autoCorrect
        blurOnSubmit={false}
        cursorColor={selectionColor}
        keyboardAppearance={colorScheme === 'dark' ? 'dark' : 'light'}
        markdownStyle={markdownStyle}
        multiline
        onChangeText={handleChangeText}
        parser={parseShuffleMarkdown}
        placeholder=""
        placeholderTextColor="transparent"
        scrollEnabled
        selectionColor={selectionColor}
        style={[
          styles.input,
          {
            color: 'transparent',
          },
        ]}
        textAlignVertical="top"
        value={displayValue}
      />
    </View>
  );
};

const markdownToEditorText = (markdown: string) => {
  return markdown
    .split('\n')
    .map((line) => {
      const todoMatch = line.match(/^[-*]\s+\[([ xX])\]\s?(.*)$/);
      if (todoMatch) {
        return `${todoMatch[1].toLowerCase() === 'x' ? '☑' : '☐'} ${todoMatch[2] ?? ''}`;
      }

      const bulletMatch = line.match(/^[-*]\s(.*)$/);
      if (bulletMatch) {
        return `• ${bulletMatch[1] ?? ''}`;
      }

      return line;
    })
    .join('\n');
};

const editorTextToMarkdown = (text: string) => {
  return text
    .split('\n')
    .map((line) => {
      if (line === '•') {
        return '-';
      }

      const bulletMatch = line.match(/^•\s?(.*)$/);
      if (bulletMatch) {
        return `- ${bulletMatch[1] ?? ''}`;
      }

      if (line === '☐' || line === '☑') {
        return line === '☑' ? '- [x]' : '- [ ]';
      }

      const todoMatch = line.match(/^([☐☑])\s?(.*)$/);
      if (todoMatch) {
        return `- [${todoMatch[1] === '☑' ? 'x' : ' '}] ${todoMatch[2] ?? ''}`;
      }

      return line;
    })
    .join('\n');
};

function parseShuffleMarkdown(input: string): MarkdownRange[] {
  'worklet';

  const ranges: MarkdownRange[] = [];
  let lineStart = 0;

  while (lineStart <= input.length) {
    const newlineIndex = input.indexOf('\n', lineStart);
    const lineEnd = newlineIndex === -1 ? input.length : newlineIndex;
    const line = input.slice(lineStart, lineEnd);
    const lineLength = lineEnd - lineStart;

    if (lineLength > 0) {
      const headingMatch = /^(#{1,3})\s/.exec(line);
      if (headingMatch) {
        const markerLength = headingMatch[0].length;
        ranges.push({
          type: 'h1',
          start: lineStart,
          length: lineLength,
        });
        ranges.push({
          type: 'syntax',
          start: lineStart,
          length: markerLength,
          syntaxType: 'opening',
        });
      }

      const todoMatch = /^[-*]\s+\[([ xX])\]\s?/.exec(line);
      if (todoMatch) {
        const markerLength = todoMatch[0].length;
        ranges.push({
          type: 'syntax',
          start: lineStart,
          length: markerLength,
          syntaxType: 'opening',
        });
        if (todoMatch[1].toLowerCase() === 'x') {
          ranges.push({
            type: 'strikethrough',
            start: lineStart + markerLength,
            length: Math.max(lineLength - markerLength, 0),
          });
        }
      } else {
        const bulletMatch = /^(?:[-*]|•)\s/.exec(line);
        if (bulletMatch) {
          ranges.push({
            type: 'syntax',
            start: lineStart,
            length: bulletMatch[0].length,
            syntaxType: 'opening',
          });
        }
      }

      const orderedMatch = /^\d+\.\s/.exec(line);
      if (orderedMatch) {
        ranges.push({
          type: 'syntax',
          start: lineStart,
          length: orderedMatch[0].length,
          syntaxType: 'opening',
        });
      }

      const quoteMatch = /^>\s?/.exec(line);
      if (quoteMatch) {
        ranges.push({
          type: 'syntax',
          start: lineStart,
          length: quoteMatch[0].length,
          syntaxType: 'opening',
        });
        ranges.push({
          type: 'blockquote',
          start: lineStart + quoteMatch[0].length,
          length: Math.max(lineLength - quoteMatch[0].length, 0),
        });
      }
    }

    addInlineMarkdownRanges(input, lineStart, lineEnd, ranges);

    if (newlineIndex === -1) {
      break;
    }
    lineStart = newlineIndex + 1;
  }

  ranges.sort((a, b) => {
    if (a.start === b.start) {
      return b.length - a.length;
    }
    return a.start - b.start;
  });

  return ranges;
}

function addInlineMarkdownRanges(input: string, start: number, end: number, ranges: MarkdownRange[]) {
  'worklet';

  addDelimitedRanges(input, start, end, '**', 'bold', ranges);
  addDelimitedRanges(input, start, end, '__', 'bold', ranges);
  addDelimitedRanges(input, start, end, '~~', 'strikethrough', ranges);
  addDelimitedRanges(input, start, end, '`', 'code', ranges);
  addDelimitedRanges(input, start, end, '*', 'italic', ranges);
  addDelimitedRanges(input, start, end, '_', 'italic', ranges);
  addLinkRanges(input, start, end, ranges);
}

function addDelimitedRanges(
  input: string,
  start: number,
  end: number,
  delimiter: string,
  type: MarkdownRange['type'],
  ranges: MarkdownRange[],
) {
  'worklet';

  let cursor = start;
  const delimiterLength = delimiter.length;

  while (cursor < end) {
    const opening = input.indexOf(delimiter, cursor);
    if (opening === -1 || opening + delimiterLength >= end) {
      break;
    }

    if (delimiterLength === 1) {
      const nextCharacter = input[opening + delimiterLength];
      const previousCharacter = opening > start ? input[opening - 1] : '';
      if (nextCharacter === delimiter || previousCharacter === delimiter || nextCharacter === ' ') {
        cursor = opening + delimiterLength;
        continue;
      }
    }

    const closing = input.indexOf(delimiter, opening + delimiterLength);
    if (closing === -1 || closing >= end) {
      break;
    }

    const contentStart = opening + delimiterLength;
    const contentLength = closing - contentStart;
    if (contentLength > 0) {
      ranges.push({
        type: 'syntax',
        start: opening,
        length: delimiterLength,
        syntaxType: 'opening',
      });
      ranges.push({
        type,
        start: contentStart,
        length: contentLength,
      });
      ranges.push({
        type: 'syntax',
        start: closing,
        length: delimiterLength,
        syntaxType: 'closing',
      });
    }

    cursor = closing + delimiterLength;
  }
}

function addLinkRanges(input: string, start: number, end: number, ranges: MarkdownRange[]) {
  'worklet';

  let cursor = start;

  while (cursor < end) {
    const labelOpening = input.indexOf('[', cursor);
    if (labelOpening === -1 || labelOpening >= end) {
      break;
    }

    const labelClosing = input.indexOf(']', labelOpening + 1);
    if (labelClosing === -1 || labelClosing + 1 >= end || input[labelClosing + 1] !== '(') {
      cursor = labelOpening + 1;
      continue;
    }

    const urlClosing = input.indexOf(')', labelClosing + 2);
    if (urlClosing === -1 || urlClosing >= end) {
      break;
    }

    const labelLength = labelClosing - labelOpening - 1;
    if (labelLength > 0) {
      ranges.push({
        type: 'syntax',
        start: labelOpening,
        length: 1,
        syntaxType: 'opening',
      });
      ranges.push({
        type: 'link',
        start: labelOpening + 1,
        length: labelLength,
      });
      ranges.push({
        type: 'syntax',
        start: labelClosing,
        length: urlClosing - labelClosing + 1,
        syntaxType: 'closing',
      });
    }

    cursor = urlClosing + 1;
  }
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
    borderRadius: 22,
    overflow: 'hidden',
    position: 'relative',
  },
  renderedText: {
    bottom: 0,
    fontSize: 19,
    left: 0,
    lineHeight: 28,
    paddingBottom: 96,
    paddingHorizontal: 18,
    paddingTop: 18,
    position: 'absolute',
    right: 0,
    top: 0,
  },
  renderedFirstLine: {
    fontSize: 19,
    lineHeight: 28,
  },
  renderedRest: {
    fontSize: 19,
    lineHeight: 28,
  },
  input: {
    ...StyleSheet.absoluteFillObject,
    backgroundColor: 'transparent',
    fontSize: 19,
    lineHeight: 28,
    minHeight: 180,
    paddingBottom: 96,
    paddingHorizontal: 18,
    paddingTop: 18,
  },
});
