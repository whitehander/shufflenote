import { ReactNode, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  Platform,
  Pressable,
  ScrollView,
  StyleProp,
  StyleSheet,
  Text,
  TextInput,
  TextStyle,
  View,
  ViewStyle,
} from 'react-native';
import type { ThemeMode } from '@/theme';

type MarkdownBlockType = 'paragraph' | 'heading1' | 'heading2' | 'heading3' | 'quote' | 'bullet' | 'ordered' | 'todo' | 'code' | 'divider';

interface MarkdownBlock {
  raw: string;
  text: string;
  type: MarkdownBlockType;
  checked?: boolean;
  order?: number;
}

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

const CONTINUABLE_TYPES = new Set<MarkdownBlockType>(['bullet', 'ordered', 'todo', 'quote']);

export const MarkdownWysiwygEditor = ({
  backgroundColor,
  borderColor,
  colorScheme,
  contentContainerStyle,
  mutedTextColor,
  onChangeText,
  placeholder,
  placeholderTextColor,
  selectionColor,
  style,
  textColor,
  value,
}: MarkdownWysiwygEditorProps) => {
  const inputRefs = useRef<Record<number, TextInput | null>>({});
  const [activeBlockIndex, setActiveBlockIndex] = useState(0);

  const lines = useMemo(() => {
    const splitLines = value.split('\n');
    return splitLines.length > 0 ? splitLines : [''];
  }, [value]);

  const blocks = useMemo(() => lines.map(parseMarkdownLine), [lines]);
  const isEmptyDocument = value.trim().length === 0;

  useEffect(() => {
    if (activeBlockIndex > blocks.length - 1) {
      setActiveBlockIndex(Math.max(blocks.length - 1, 0));
    }
  }, [activeBlockIndex, blocks.length]);

  useEffect(() => {
    const focusTimer = setTimeout(() => {
      inputRefs.current[activeBlockIndex]?.focus();
    }, 40);

    return () => clearTimeout(focusTimer);
  }, [activeBlockIndex, blocks.length]);

  const replaceLine = useCallback(
    (index: number, replacementLines: string[]) => {
      const nextLines = [...lines];
      nextLines.splice(index, 1, ...replacementLines);
      onChangeText(nextLines.length > 0 ? nextLines.join('\n') : '');
    },
    [lines, onChangeText],
  );

  const handleBlockTextChange = useCallback(
    (index: number, block: MarkdownBlock, nextText: string) => {
      const splitText = nextText.replace(/\r/g, '').split('\n');

      if (splitText.length > 1) {
        if (splitText[0].trim().length === 0 && CONTINUABLE_TYPES.has(block.type)) {
          replaceLine(index, ['']);
          setActiveBlockIndex(index);
          return;
        }

        const replacementLines = [
          createRawLineFromInput(block, splitText[0]),
          ...splitText.slice(1).map((line, offset) => createContinuationLine(block, line, offset + 1)),
        ];

        replaceLine(index, replacementLines);
        setActiveBlockIndex(index + replacementLines.length - 1);
        return;
      }

      replaceLine(index, [createRawLineFromInput(block, nextText)]);
    },
    [replaceLine],
  );

  const handleBackspaceOnEmptyBlock = useCallback(
    (index: number, block: MarkdownBlock) => {
      if (block.type === 'paragraph' || block.text.length > 0) {
        return;
      }

      replaceLine(index, ['']);
    },
    [replaceLine],
  );

  const handleToggleTodo = useCallback(
    (index: number, block: MarkdownBlock) => {
      if (block.type !== 'todo') {
        return;
      }

      replaceLine(index, [stringifyBlock({ ...block, checked: !block.checked })]);
    },
    [replaceLine],
  );

  return (
    <View style={[styles.container, { backgroundColor }, style]}>
      <ScrollView
        contentContainerStyle={[styles.scrollContent, contentContainerStyle]}
        keyboardDismissMode="interactive"
        keyboardShouldPersistTaps="handled"
      >
        {blocks.map((block, index) => {
          const isActive = index === activeBlockIndex;
          return (
            <View key={index} style={styles.blockShell}>
              {isActive ? (
                <EditableMarkdownBlock
                  backgroundColor={backgroundColor}
                  block={block}
                  borderColor={borderColor}
                  colorScheme={colorScheme}
                  inputRef={(node) => {
                    inputRefs.current[index] = node;
                  }}
                  isEmptyDocument={isEmptyDocument}
                  mutedTextColor={mutedTextColor}
                  onBackspace={() => handleBackspaceOnEmptyBlock(index, block)}
                  onChangeText={(nextText) => handleBlockTextChange(index, block, nextText)}
                  onFocus={() => setActiveBlockIndex(index)}
                  onToggleTodo={() => handleToggleTodo(index, block)}
                  placeholder={placeholder}
                  placeholderTextColor={placeholderTextColor}
                  selectionColor={selectionColor}
                  textColor={textColor}
                />
              ) : (
                <RenderedMarkdownBlock
                  backgroundColor={backgroundColor}
                  block={block}
                  borderColor={borderColor}
                  mutedTextColor={mutedTextColor}
                  onPress={() => setActiveBlockIndex(index)}
                  onToggleTodo={() => handleToggleTodo(index, block)}
                  textColor={textColor}
                />
              )}
            </View>
          );
        })}
      </ScrollView>
    </View>
  );
};

interface EditableMarkdownBlockProps {
  backgroundColor: string;
  block: MarkdownBlock;
  borderColor: string;
  colorScheme: ThemeMode;
  inputRef: (node: TextInput | null) => void;
  isEmptyDocument: boolean;
  mutedTextColor: string;
  onBackspace: () => void;
  onChangeText: (text: string) => void;
  onFocus: () => void;
  onToggleTodo: () => void;
  placeholder: string;
  placeholderTextColor: string;
  selectionColor?: string;
  textColor: string;
}

const EditableMarkdownBlock = ({
  backgroundColor,
  block,
  borderColor,
  colorScheme,
  inputRef,
  isEmptyDocument,
  mutedTextColor,
  onBackspace,
  onChangeText,
  onFocus,
  onToggleTodo,
  placeholder,
  placeholderTextColor,
  selectionColor,
  textColor,
}: EditableMarkdownBlockProps) => {
  const blockTextStyle = getBlockTextStyle(block.type);
  const editableText = getEditableText(block);
  const hasMarker = hasEditableMarker(block.type);

  return (
    <View style={[styles.editableBlock, block.type === 'code' && styles.codeBlock, block.type === 'code' && { borderColor }]}>
      <View style={[styles.editableMarkerSlot, !hasMarker && styles.emptyMarkerSlot]}>
        {block.type === 'todo' ? (
          <Pressable
            accessibilityRole="checkbox"
            accessibilityState={{ checked: Boolean(block.checked) }}
            hitSlop={8}
            onPress={(event) => {
              event.stopPropagation();
              onToggleTodo();
            }}
            style={[styles.checkbox, { borderColor: mutedTextColor }, block.checked && { backgroundColor: textColor, borderColor: textColor }]}
          >
            {block.checked ? <View style={[styles.checkboxTick, { borderColor: backgroundColor }]} /> : null}
          </Pressable>
        ) : null}
        {block.type === 'bullet' ? <View style={[styles.bulletDot, { backgroundColor: textColor }]} /> : null}
        {block.type === 'ordered' ? <Text style={[styles.orderedMarker, { color: mutedTextColor }]}>{block.order ?? 1}.</Text> : null}
        {block.type === 'quote' ? <View style={[styles.quoteBar, { backgroundColor: borderColor }]} /> : null}
      </View>
      <TextInput
        ref={inputRef}
        autoCapitalize="sentences"
        autoCorrect
        blurOnSubmit={false}
        cursorColor={selectionColor}
        keyboardAppearance={colorScheme === 'dark' ? 'dark' : 'light'}
        multiline
        onChangeText={onChangeText}
        onFocus={onFocus}
        onKeyPress={({ nativeEvent }) => {
          if (nativeEvent.key === 'Backspace') {
            onBackspace();
          }
        }}
        placeholder={isEmptyDocument ? placeholder : ''}
        placeholderTextColor={placeholderTextColor}
        scrollEnabled={false}
        selectionColor={selectionColor}
        style={[styles.input, blockTextStyle, { color: textColor }]}
        textAlignVertical="top"
        value={editableText}
      />
    </View>
  );
};

interface RenderedMarkdownBlockProps {
  backgroundColor: string;
  block: MarkdownBlock;
  borderColor: string;
  mutedTextColor: string;
  onPress: () => void;
  onToggleTodo: () => void;
  textColor: string;
}

const RenderedMarkdownBlock = ({
  backgroundColor,
  block,
  borderColor,
  mutedTextColor,
  onPress,
  onToggleTodo,
  textColor,
}: RenderedMarkdownBlockProps) => {
  if (block.raw.length === 0) {
    return <Pressable onPress={onPress} style={styles.emptyBlock} />;
  }

  if (block.type === 'divider') {
    return (
      <Pressable onPress={onPress} style={styles.dividerBlock}>
        <View style={[styles.dividerLine, { backgroundColor: borderColor }]} />
      </Pressable>
    );
  }

  if (block.type === 'todo') {
    return (
      <Pressable onPress={onPress} style={styles.rowBlock}>
        <Pressable
          accessibilityRole="checkbox"
          accessibilityState={{ checked: Boolean(block.checked) }}
          hitSlop={8}
          onPress={(event) => {
            event.stopPropagation();
            onToggleTodo();
          }}
          style={[styles.checkbox, { borderColor: mutedTextColor }, block.checked && { backgroundColor: textColor, borderColor: textColor }]}
        >
          {block.checked ? <View style={[styles.checkboxTick, { borderColor: backgroundColor }]} /> : null}
        </Pressable>
        <Text style={[styles.paragraphText, block.checked && styles.todoDoneText, { color: textColor }]}>
          {renderInlineMarkdown(block.text, textColor, mutedTextColor)}
        </Text>
      </Pressable>
    );
  }

  if (block.type === 'bullet') {
    return (
      <Pressable onPress={onPress} style={styles.rowBlock}>
        <View style={[styles.bulletDot, { backgroundColor: textColor }]} />
        <Text style={[styles.paragraphText, { color: textColor }]}>{renderInlineMarkdown(block.text, textColor, mutedTextColor)}</Text>
      </Pressable>
    );
  }

  if (block.type === 'ordered') {
    return (
      <Pressable onPress={onPress} style={styles.rowBlock}>
        <Text style={[styles.orderedMarker, { color: mutedTextColor }]}>{block.order ?? 1}.</Text>
        <Text style={[styles.paragraphText, { color: textColor }]}>{renderInlineMarkdown(block.text, textColor, mutedTextColor)}</Text>
      </Pressable>
    );
  }

  if (block.type === 'quote') {
    return (
      <Pressable onPress={onPress} style={styles.quoteBlock}>
        <View style={[styles.quoteBar, { backgroundColor: borderColor }]} />
        <Text style={[styles.quoteText, { color: mutedTextColor }]}>{renderInlineMarkdown(block.text, textColor, mutedTextColor)}</Text>
      </Pressable>
    );
  }

  if (block.type === 'code') {
    return (
      <Pressable onPress={onPress} style={[styles.codeBlock, { borderColor }]}>
        <Text style={[styles.codeText, { color: textColor }]}>{block.text}</Text>
      </Pressable>
    );
  }

  return (
    <Pressable onPress={onPress}>
      <Text style={[styles.paragraphText, getBlockTextStyle(block.type), { color: textColor }]}>
        {renderInlineMarkdown(block.text, textColor, mutedTextColor)}
      </Text>
    </Pressable>
  );
};

const parseMarkdownLine = (raw: string): MarkdownBlock => {
  const todoMatch = raw.match(/^[-*]\s+\[([ xX])\]\s?(.*)$/);
  if (todoMatch) {
    return {
      raw,
      text: todoMatch[2] ?? '',
      type: 'todo',
      checked: todoMatch[1].toLowerCase() === 'x',
    };
  }

  const headingMatch = raw.match(/^(#{1,3})\s(.*)$/);
  if (headingMatch) {
    const level = headingMatch[1].length;
    return {
      raw,
      text: headingMatch[2] ?? '',
      type: level === 1 ? 'heading1' : level === 2 ? 'heading2' : 'heading3',
    };
  }

  const orderedMatch = raw.match(/^(\d+)\.\s(.*)$/);
  if (orderedMatch) {
    return {
      raw,
      text: orderedMatch[2] ?? '',
      type: 'ordered',
      order: Number(orderedMatch[1]),
    };
  }

  const bulletMatch = raw.match(/^[-*]\s(.*)$/);
  if (bulletMatch) {
    return {
      raw,
      text: bulletMatch[1] ?? '',
      type: 'bullet',
    };
  }

  const quoteMatch = raw.match(/^>\s?(.*)$/);
  if (quoteMatch) {
    return {
      raw,
      text: quoteMatch[1] ?? '',
      type: 'quote',
    };
  }

  const codeMatch = raw.match(/^(?:`{3}\s?| {4})(.*)$/);
  if (codeMatch) {
    return {
      raw,
      text: codeMatch[1] ?? '',
      type: 'code',
    };
  }

  if (/^(?:-{3,}|\*{3,})$/.test(raw.trim())) {
    return {
      raw,
      text: '',
      type: 'divider',
    };
  }

  return {
    raw,
    text: raw,
    type: 'paragraph',
  };
};

const getEditableText = (block: MarkdownBlock) => {
  if (block.type === 'divider') {
    return block.raw;
  }

  return block.text;
};

const hasEditableMarker = (type: MarkdownBlockType) => {
  return type === 'todo' || type === 'bullet' || type === 'ordered' || type === 'quote';
};

const createRawLineFromInput = (block: MarkdownBlock, text: string) => {
  if (block.type === 'divider') {
    return text;
  }

  if (block.type === 'paragraph') {
    const shortcutBlock = parseShortcut(text);
    if (shortcutBlock) {
      return stringifyBlock(shortcutBlock);
    }
  }

  return stringifyBlock({ ...block, text });
};

const createContinuationLine = (block: MarkdownBlock, text: string, offset: number) => {
  if (block.type === 'bullet') {
    return stringifyBlock({ ...block, text });
  }

  if (block.type === 'ordered') {
    return stringifyBlock({ ...block, order: (block.order ?? 1) + offset, text });
  }

  if (block.type === 'todo') {
    return stringifyBlock({ ...block, checked: false, text });
  }

  if (block.type === 'quote') {
    return stringifyBlock({ ...block, text });
  }

  const shortcutBlock = parseShortcut(text);
  return shortcutBlock ? stringifyBlock(shortcutBlock) : text;
};

const parseShortcut = (text: string): MarkdownBlock | null => {
  const headingMatch = text.match(/^(#{1,3})\s$/);
  if (headingMatch) {
    const level = headingMatch[1].length;
    return {
      raw: text,
      text: '',
      type: level === 1 ? 'heading1' : level === 2 ? 'heading2' : 'heading3',
    };
  }

  if (/^[-*]\s$/.test(text)) {
    return { raw: text, text: '', type: 'bullet' };
  }

  const orderedMatch = text.match(/^(\d+)\.\s$/);
  if (orderedMatch) {
    return { raw: text, text: '', type: 'ordered', order: Number(orderedMatch[1]) };
  }

  const todoMatch = text.match(/^[-*]\s+\[([ xX])\]\s$/);
  if (todoMatch) {
    return {
      raw: text,
      text: '',
      type: 'todo',
      checked: todoMatch[1].toLowerCase() === 'x',
    };
  }

  if (text === '> ') {
    return { raw: text, text: '', type: 'quote' };
  }

  if (/^`{3}\s$/.test(text)) {
    return { raw: text, text: '', type: 'code' };
  }

  return null;
};

const stringifyBlock = (block: MarkdownBlock) => {
  switch (block.type) {
    case 'heading1':
      return `# ${block.text}`;
    case 'heading2':
      return `## ${block.text}`;
    case 'heading3':
      return `### ${block.text}`;
    case 'quote':
      return `> ${block.text}`;
    case 'bullet':
      return `- ${block.text}`;
    case 'ordered':
      return `${block.order ?? 1}. ${block.text}`;
    case 'todo':
      return `- [${block.checked ? 'x' : ' '}] ${block.text}`;
    case 'code':
      return `\`\`\` ${block.text}`;
    case 'divider':
      return block.raw;
    case 'paragraph':
    default:
      return block.text;
  }
};

const getBlockTextStyle = (type: MarkdownBlockType): StyleProp<TextStyle> => {
  switch (type) {
    case 'heading1':
      return styles.heading1Text;
    case 'heading2':
      return styles.heading2Text;
    case 'heading3':
      return styles.heading3Text;
    case 'code':
      return styles.codeText;
    case 'quote':
      return styles.quoteText;
    default:
      return styles.paragraphText;
  }
};

const renderInlineMarkdown = (text: string, textColor: string, mutedTextColor: string): ReactNode => {
  if (text.length === 0) {
    return null;
  }

  const segments: ReactNode[] = [];
  const pattern = /(`[^`]+`|\*\*[^*]+\*\*|__[^_]+__|~~[^~]+~~|\*[^*\s][^*]*\*|_[^_\s][^_]*_)/g;
  let lastIndex = 0;
  let match: RegExpExecArray | null;

  while ((match = pattern.exec(text)) !== null) {
    if (match.index > lastIndex) {
      segments.push(text.slice(lastIndex, match.index));
    }

    const token = match[0];
    segments.push(renderMarkdownToken(token, segments.length, textColor, mutedTextColor));
    lastIndex = match.index + token.length;
  }

  if (lastIndex < text.length) {
    segments.push(text.slice(lastIndex));
  }

  return segments;
};

const renderMarkdownToken = (token: string, key: number, textColor: string, mutedTextColor: string) => {
  if (token.startsWith('`') && token.endsWith('`')) {
    return (
      <Text key={key} style={[styles.inlineCodeText, { color: textColor, borderColor: mutedTextColor }]}>
        {token.slice(1, -1)}
      </Text>
    );
  }

  if (token.startsWith('**') && token.endsWith('**')) {
    return (
      <Text key={key} style={styles.boldText}>
        {token.slice(2, -2)}
      </Text>
    );
  }

  if (token.startsWith('__') && token.endsWith('__')) {
    return (
      <Text key={key} style={styles.boldText}>
        {token.slice(2, -2)}
      </Text>
    );
  }

  if (token.startsWith('~~') && token.endsWith('~~')) {
    return (
      <Text key={key} style={styles.strikeText}>
        {token.slice(2, -2)}
      </Text>
    );
  }

  return (
    <Text key={key} style={styles.italicText}>
      {token.slice(1, -1)}
    </Text>
  );
};

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
  scrollContent: {
    flexGrow: 1,
    paddingHorizontal: 28,
    paddingTop: 34,
    paddingBottom: 104,
    gap: 6,
  },
  blockShell: {
    minHeight: 28,
  },
  input: {
    flex: 1,
    margin: 0,
    minHeight: 28,
    paddingHorizontal: 0,
    paddingVertical: 0,
  },
  emptyBlock: {
    minHeight: 28,
  },
  rowBlock: {
    alignItems: 'flex-start',
    flexDirection: 'row',
    gap: 10,
    minHeight: 28,
    paddingTop: 1,
  },
  editableBlock: {
    alignItems: 'flex-start',
    flexDirection: 'row',
    gap: 10,
    minHeight: 28,
  },
  editableMarkerSlot: {
    alignItems: 'center',
    alignSelf: 'stretch',
    minHeight: 28,
    width: 26,
  },
  emptyMarkerSlot: {
    width: 0,
  },
  paragraphText: {
    flex: 1,
    fontSize: 17,
    lineHeight: 26,
  },
  heading1Text: {
    fontSize: 30,
    fontWeight: '800',
    lineHeight: 38,
  },
  heading2Text: {
    fontSize: 24,
    fontWeight: '800',
    lineHeight: 32,
  },
  heading3Text: {
    fontSize: 19,
    fontWeight: '700',
    lineHeight: 27,
  },
  bulletDot: {
    borderRadius: 999,
    height: 6,
    marginLeft: 3,
    marginTop: 10,
    width: 6,
  },
  orderedMarker: {
    fontSize: 16,
    fontVariant: ['tabular-nums'],
    fontWeight: '600',
    lineHeight: 26,
    minWidth: 26,
    textAlign: 'right',
  },
  checkbox: {
    alignItems: 'center',
    borderRadius: 5,
    borderWidth: 1.5,
    height: 19,
    justifyContent: 'center',
    marginTop: 4,
    width: 19,
  },
  checkboxTick: {
    borderBottomWidth: 2,
    borderRightWidth: 2,
    height: 10,
    transform: [{ rotate: '45deg' }],
    width: 6,
  },
  todoDoneText: {
    opacity: 0.62,
    textDecorationLine: 'line-through',
  },
  quoteBlock: {
    flexDirection: 'row',
    gap: 12,
    minHeight: 30,
  },
  quoteBar: {
    alignSelf: 'stretch',
    borderRadius: 999,
    minHeight: 26,
    width: 3,
  },
  quoteText: {
    flex: 1,
    fontSize: 17,
    fontStyle: 'italic',
    lineHeight: 26,
  },
  codeBlock: {
    borderLeftWidth: 3,
    borderRadius: 6,
    paddingHorizontal: 12,
    paddingVertical: 8,
  },
  codeText: {
    flex: 1,
    fontFamily: Platform.select({ android: 'monospace', default: 'Menlo' }),
    fontSize: 15,
    lineHeight: 23,
  },
  dividerBlock: {
    height: 28,
    justifyContent: 'center',
  },
  dividerLine: {
    height: StyleSheet.hairlineWidth,
  },
  boldText: {
    fontWeight: '800',
  },
  italicText: {
    fontStyle: 'italic',
  },
  strikeText: {
    textDecorationLine: 'line-through',
  },
  inlineCodeText: {
    borderRadius: 5,
    borderWidth: StyleSheet.hairlineWidth,
    fontFamily: Platform.select({ android: 'monospace', default: 'Menlo' }),
    fontSize: 15,
    paddingHorizontal: 4,
  },
});
