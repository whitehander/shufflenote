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
import { createEditorTextChange, type EditorTextChange } from '@/features/writing/editorTextChange';

interface MarkdownWysiwygEditorProps {
  backgroundColor: string;
  colorScheme: ThemeMode;
  inputAccessoryViewID?: TextInputProps['inputAccessoryViewID'];
  /**
   * An open-document session owns value application while composing/merging.
   * The ordinary writing path remains controlled; this mode exists only for a
   * session that applies native CRDT patches without a whole-string RN update.
   */
  nativeSession?: boolean;
  onNativeTextInputReady?: (input: TextInput | null) => void;
  onChangeText: (text: string, editChange?: EditorTextChange) => void;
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
  nativeSession = false,
  onChangeText,
  onNativeTextInputReady,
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

      const clampedSelection = clampSelection(selectionRef.current, value.length);
      const editChange = createEditorTextChange(value, nextText, clampedSelection);
      const transformedChange = transformListChange(value, editChange);
      if (transformedChange) {
        overrideSelection(transformedChange.selection);
        onChangeText(transformedChange.text);
        return;
      }

      onChangeText(nextText, editChange);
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
      defaultValue={nativeSession ? value : undefined}
      onChangeText={nativeSession ? undefined : handleChangeText}
      onKeyPress={nativeSession ? undefined : handleKeyPress}
      ref={onNativeTextInputReady}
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
      value={nativeSession ? undefined : value}
      {...panHandlers}
    />
  );
};

const transformListChange = (previousText: string, editChange: EditorTextChange | undefined) => {
  const effectiveSelection = getCollapsedReplacementSelection(editChange);

  if (!editChange?.insertedText || !effectiveSelection) {
    return null;
  }

  if (editChange.insertedText === '\n') {
    return transformListEnter(previousText, effectiveSelection);
  }

  if (editChange.insertedText === ' ') {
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

const getCollapsedReplacementSelection = (editChange: EditorTextChange | undefined): TextSelection | undefined => {
  if (!editChange || editChange.replacedUtf16Range.start !== editChange.replacedUtf16Range.end) {
    return undefined;
  }

  return {
    start: editChange.replacedUtf16Range.start,
    end: editChange.replacedUtf16Range.end,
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
  const start = Math.max(0, Math.min(selection.start, textLength));
  const end = Math.max(start, Math.min(selection.end, textLength));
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
