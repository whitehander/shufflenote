import { useCallback, useEffect, useRef, useState } from 'react';
import { StyleProp, StyleSheet, TextInput, TextStyle } from 'react-native';
import type {
  GestureResponderHandlers,
  NativeSyntheticEvent,
  TextInputKeyPressEventData,
  TextInputProps,
  TextInputSelectionChangeEventData,
} from 'react-native';
import type { ThemeMode } from '@/theme';

interface MarkdownWysiwygEditorProps {
  backgroundColor: string;
  colorScheme: ThemeMode;
  inputAccessoryViewID?: TextInputProps['inputAccessoryViewID'];
  onChangeText: (text: string) => void;
  panHandlers?: GestureResponderHandlers;
  placeholder: string;
  placeholderTextColor: string;
  selectionColor?: string;
  style?: StyleProp<TextStyle>;
  textColor: string;
  value: string;
}

interface TextSelection {
  start: number;
  end: number;
}

export const MarkdownWysiwygEditor = ({
  backgroundColor,
  colorScheme,
  inputAccessoryViewID,
  onChangeText,
  panHandlers,
  placeholder,
  placeholderTextColor,
  selectionColor,
  style,
  textColor,
  value,
}: MarkdownWysiwygEditorProps) => {
  const [selectionOverride, setSelectionOverride] = useState<TextSelection | undefined>();
  const selectionRef = useRef<TextSelection>({ start: value.length, end: value.length });
  const ignoredNativeTextsRef = useRef<string[]>([]);

  useEffect(() => {
    if (selectionRef.current.start <= value.length && selectionRef.current.end <= value.length) {
      return;
    }

    const nextSelection = { start: value.length, end: value.length };
    selectionRef.current = nextSelection;
    setSelectionOverride(nextSelection);
  }, [value]);

  const overrideSelection = useCallback((nextSelection: TextSelection) => {
    selectionRef.current = nextSelection;
    setSelectionOverride(nextSelection);
  }, []);

  const handleSelectionChange = useCallback(
    (event: NativeSyntheticEvent<TextInputSelectionChangeEventData>) => {
      selectionRef.current = event.nativeEvent.selection;
      setSelectionOverride(undefined);
    },
    [],
  );

  const handleChangeText = useCallback(
    (nextText: string) => {
      if (ignoredNativeTextsRef.current.includes(nextText)) {
        ignoredNativeTextsRef.current = [];
        return;
      }

      const transformedChange = transformListChange(value, nextText, selectionRef.current);
      if (transformedChange) {
        overrideSelection(transformedChange.selection);
        onChangeText(transformedChange.text);
        return;
      }

      onChangeText(nextText);
    },
    [onChangeText, overrideSelection, value],
  );

  const handleKeyPress = useCallback(
    (event: NativeSyntheticEvent<TextInputKeyPressEventData>) => {
      if (event.nativeEvent.key !== 'Enter') {
        return;
      }

      const clampedSelection = clampSelection(selectionRef.current, value.length);
      const transformedChange = transformEmptyListExit(value, clampedSelection);
      if (!transformedChange) {
        return;
      }

      ignoredNativeTextsRef.current = [
        insertTextAtSelection(value, '\n', clampedSelection),
        insertTextAtSelection(transformedChange.text, '\n', transformedChange.selection),
      ];
      overrideSelection(transformedChange.selection);
      onChangeText(transformedChange.text);
    },
    [onChangeText, overrideSelection, value],
  );

  return (
    <TextInput
      autoCapitalize="sentences"
      autoCorrect
      blurOnSubmit={false}
      cursorColor={selectionColor}
      inputAccessoryViewID={inputAccessoryViewID}
      keyboardAppearance={colorScheme === 'dark' ? 'dark' : 'light'}
      multiline
      onChangeText={handleChangeText}
      onKeyPress={handleKeyPress}
      onSelectionChange={handleSelectionChange}
      placeholder={placeholder}
      placeholderTextColor={placeholderTextColor}
      scrollEnabled
      selection={selectionOverride ? clampSelection(selectionOverride, value.length) : undefined}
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
      {...panHandlers}
    />
  );
};

const transformListChange = (previousText: string, nextText: string, selection: TextSelection) => {
  const clampedSelection = clampSelection(selection, previousText.length);
  const insertedTextFromSelection = getInsertedText(previousText, nextText, clampedSelection);
  const inferredInsertion = inferSingleCharacterInsertion(previousText, nextText);
  const insertedText = insertedTextFromSelection ?? inferredInsertion?.insertedText;
  const effectiveSelection = insertedTextFromSelection ? clampedSelection : inferredInsertion?.selection;

  if (!insertedText || !effectiveSelection) {
    return null;
  }

  if (insertedText === '\n') {
    return transformListEnter(previousText, effectiveSelection);
  }

  if (insertedText === ' ') {
    return transformEmptyListExit(previousText, effectiveSelection);
  }

  return null;
};

const insertTextAtSelection = (text: string, insertedText: string, selection: TextSelection) => {
  return `${text.slice(0, selection.start)}${insertedText}${text.slice(selection.end)}`;
};

const transformListEnter = (text: string, selection: TextSelection) => {
  const lineRange = getLineRange(text, selection.start);
  const lineBeforeCursor = text.slice(lineRange.start, selection.start);
  const lineAfterCursor = text.slice(selection.end, lineRange.end);

  if (isEmptyListItem(lineBeforeCursor, lineAfterCursor)) {
    return removeCurrentListTag(text, lineRange);
  }

  if (!lineBeforeCursor.startsWith('- ')) {
    return null;
  }

  const nextText = `${text.slice(0, selection.start)}\n- ${text.slice(selection.end)}`;
  const nextCursor = selection.start + 3;
  return {
    text: nextText,
    selection: { start: nextCursor, end: nextCursor },
  };
};

const transformEmptyListExit = (text: string, selection: TextSelection) => {
  const lineRange = getLineRange(text, selection.start);
  const lineBeforeCursor = text.slice(lineRange.start, selection.start);
  const lineAfterCursor = text.slice(selection.end, lineRange.end);

  if (!isEmptyListItem(lineBeforeCursor, lineAfterCursor)) {
    return null;
  }

  return removeCurrentListTag(text, lineRange);
};

const removeCurrentListTag = (text: string, lineRange: { start: number; end: number }) => {
  const nextText = `${text.slice(0, lineRange.start)}${text.slice(lineRange.end)}`;
  const nextCursor = lineRange.start;
  return {
    text: nextText,
    selection: { start: nextCursor, end: nextCursor },
  };
};

const getInsertedText = (previousText: string, nextText: string, selection: TextSelection) => {
  const replacedLength = selection.end - selection.start;
  const insertedLength = nextText.length - (previousText.length - replacedLength);
  if (insertedLength <= 0) {
    return null;
  }

  const previousPrefix = previousText.slice(0, selection.start);
  const previousSuffix = previousText.slice(selection.end);
  if (!nextText.startsWith(previousPrefix) || !nextText.endsWith(previousSuffix)) {
    return null;
  }

  return nextText.slice(selection.start, selection.start + insertedLength);
};

const inferSingleCharacterInsertion = (previousText: string, nextText: string) => {
  if (nextText.length !== previousText.length + 1) {
    return null;
  }

  let insertionIndex = 0;
  while (insertionIndex < previousText.length && previousText[insertionIndex] === nextText[insertionIndex]) {
    insertionIndex += 1;
  }

  let previousEnd = previousText.length - 1;
  let nextEnd = nextText.length - 1;
  while (previousEnd >= insertionIndex && previousText[previousEnd] === nextText[nextEnd]) {
    previousEnd -= 1;
    nextEnd -= 1;
  }

  return {
    insertedText: nextText[insertionIndex],
    selection: { start: insertionIndex, end: insertionIndex },
  };
};

const getLineRange = (text: string, index: number) => {
  const lineStart = text.lastIndexOf('\n', Math.max(0, index - 1)) + 1;
  const nextNewline = text.indexOf('\n', index);
  const lineEnd = nextNewline === -1 ? text.length : nextNewline;
  return {
    start: lineStart,
    end: lineEnd,
  };
};

const isEmptyListItem = (lineBeforeCursor: string, lineAfterCursor: string) => {
  return lineBeforeCursor === '- ' && lineAfterCursor.length === 0;
};

const clampSelection = (selection: TextSelection, textLength: number) => {
  const start = Math.min(selection.start, textLength);
  const end = Math.min(selection.end, textLength);
  return { start, end };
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
