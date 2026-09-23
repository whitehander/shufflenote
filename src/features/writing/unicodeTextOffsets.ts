export interface TextRange {
  readonly start: number;
  readonly end: number;
}

export type UnicodeScalarRange = TextRange;

export const utf16RangeToUnicodeScalarRange = (
  text: string,
  range: TextRange,
): UnicodeScalarRange | undefined => {
  if (!isValidUtf16Range(text, range)) {
    return undefined;
  }

  return {
    start: countUnicodeScalarsBeforeUtf16Offset(text, range.start),
    end: countUnicodeScalarsBeforeUtf16Offset(text, range.end),
  };
};

export const isValidUtf16Range = (text: string, range: TextRange): boolean => {
  return (
    Number.isInteger(range.start) &&
    Number.isInteger(range.end) &&
    range.start >= 0 &&
    range.end >= range.start &&
    range.end <= text.length &&
    isWellFormedUtf16(text) &&
    isUtf16Boundary(text, range.start) &&
    isUtf16Boundary(text, range.end)
  );
};

export const unicodeScalarLength = (text: string): number | undefined => {
  if (!isWellFormedUtf16(text)) {
    return undefined;
  }

  return countUnicodeScalarsBeforeUtf16Offset(text, text.length);
};

export const isWellFormedUtf16 = (text: string): boolean => {
  for (let offset = 0; offset < text.length; offset += 1) {
    const codeUnit = text.charCodeAt(offset);

    if (isHighSurrogate(codeUnit)) {
      const nextCodeUnit = text.charCodeAt(offset + 1);

      if (!isLowSurrogate(nextCodeUnit)) {
        return false;
      }

      offset += 1;
    } else if (isLowSurrogate(codeUnit)) {
      return false;
    }
  }

  return true;
};

const isUtf16Boundary = (text: string, offset: number): boolean => {
  if (offset <= 0 || offset >= text.length) {
    return true;
  }

  const previousCodeUnit = text.charCodeAt(offset - 1);
  const nextCodeUnit = text.charCodeAt(offset);

  return !isHighSurrogate(previousCodeUnit) || !isLowSurrogate(nextCodeUnit);
};

const countUnicodeScalarsBeforeUtf16Offset = (text: string, utf16Offset: number): number => {
  let scalarCount = 0;

  for (let offset = 0; offset < utf16Offset; scalarCount += 1) {
    const codeUnit = text.charCodeAt(offset);
    const nextCodeUnit = text.charCodeAt(offset + 1);
    offset += isHighSurrogate(codeUnit) && isLowSurrogate(nextCodeUnit) && offset + 1 < utf16Offset
      ? 2
      : 1;
  }

  return scalarCount;
};

const isHighSurrogate = (codeUnit: number): boolean => codeUnit >= 0xd800 && codeUnit <= 0xdbff;

const isLowSurrogate = (codeUnit: number): boolean => codeUnit >= 0xdc00 && codeUnit <= 0xdfff;
