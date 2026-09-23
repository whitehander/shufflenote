import {
  isValidUtf16Range,
  isWellFormedUtf16,
  unicodeScalarLength,
  utf16RangeToUnicodeScalarRange,
  type TextRange,
  type UnicodeScalarRange,
} from './unicodeTextOffsets';

export interface EditorTextChange {
  readonly previousText: string;
  readonly nextText: string;
  readonly replacedUtf16Range: TextRange;
  readonly replacedUnicodeScalarRange: UnicodeScalarRange;
  readonly insertedText: string;
  readonly insertedUnicodeScalarLength: number;
  readonly source: 'selection' | 'diff';
}

export const createEditorTextChange = (
  previousText: string,
  nextText: string,
  selection: TextRange,
): EditorTextChange | undefined => {
  if (!isWellFormedUtf16(previousText) || !isWellFormedUtf16(nextText)) {
    return undefined;
  }

  return createSelectionBasedChange(previousText, nextText, selection)
    ?? createDiffBasedChange(previousText, nextText);
};

const createSelectionBasedChange = (
  previousText: string,
  nextText: string,
  selection: TextRange,
): EditorTextChange | undefined => {
  const replacedUnicodeScalarRange = utf16RangeToUnicodeScalarRange(previousText, selection);
  if (!replacedUnicodeScalarRange) {
    return undefined;
  }

  const replacedLength = selection.end - selection.start;
  const insertedLength = nextText.length - (previousText.length - replacedLength);
  if (insertedLength < 0) {
    return undefined;
  }

  const insertedUtf16Range = {
    start: selection.start,
    end: selection.start + insertedLength,
  };
  const previousPrefix = previousText.slice(0, selection.start);
  const previousSuffix = previousText.slice(selection.end);
  if (!nextText.startsWith(previousPrefix) || !nextText.endsWith(previousSuffix)) {
    return undefined;
  }
  if (!isValidUtf16Range(nextText, insertedUtf16Range)) {
    return undefined;
  }

  const insertedText = nextText.slice(insertedUtf16Range.start, insertedUtf16Range.end);
  const insertedUnicodeScalarLength = unicodeScalarLength(insertedText);
  if (insertedUnicodeScalarLength == null) {
    return undefined;
  }

  return {
    previousText,
    nextText,
    replacedUtf16Range: selection,
    replacedUnicodeScalarRange,
    insertedText,
    insertedUnicodeScalarLength,
    source: 'selection',
  };
};

const createDiffBasedChange = (previousText: string, nextText: string): EditorTextChange | undefined => {
  const range = findChangedUtf16Range(previousText, nextText);
  const replacedUnicodeScalarRange = utf16RangeToUnicodeScalarRange(previousText, range.previous);
  if (!replacedUnicodeScalarRange || !isValidUtf16Range(nextText, range.next)) {
    return undefined;
  }

  const insertedText = nextText.slice(range.next.start, range.next.end);
  const insertedUnicodeScalarLength = unicodeScalarLength(insertedText);
  if (insertedUnicodeScalarLength == null) {
    return undefined;
  }

  return {
    previousText,
    nextText,
    replacedUtf16Range: range.previous,
    replacedUnicodeScalarRange,
    insertedText,
    insertedUnicodeScalarLength,
    source: 'diff',
  };
};

const findChangedUtf16Range = (previousText: string, nextText: string) => {
  let prefixLength = 0;
  while (
    prefixLength < previousText.length &&
    prefixLength < nextText.length &&
    previousText[prefixLength] === nextText[prefixLength]
  ) {
    prefixLength += 1;
  }

  while (!isValidUtf16Range(previousText, { start: prefixLength, end: prefixLength })
    || !isValidUtf16Range(nextText, { start: prefixLength, end: prefixLength })) {
    prefixLength -= 1;
  }

  let previousSuffixStart = previousText.length;
  let nextSuffixStart = nextText.length;
  while (
    previousSuffixStart > prefixLength &&
    nextSuffixStart > prefixLength &&
    previousText[previousSuffixStart - 1] === nextText[nextSuffixStart - 1]
  ) {
    previousSuffixStart -= 1;
    nextSuffixStart -= 1;
  }

  while (
    !isValidUtf16Range(previousText, { start: previousSuffixStart, end: previousSuffixStart })
    || !isValidUtf16Range(nextText, { start: nextSuffixStart, end: nextSuffixStart })
  ) {
    previousSuffixStart += 1;
    nextSuffixStart += 1;
  }

  return {
    previous: { start: prefixLength, end: previousSuffixStart },
    next: { start: prefixLength, end: nextSuffixStart },
  };
};
