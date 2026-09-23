import { createEditorTextChange } from '../editorTextChange';
import type { TextRange } from '../unicodeTextOffsets';

interface TestCase {
  readonly name: string;
  readonly run: () => void;
}

const equal = <T>(actual: T, expected: T, message: string): void => {
  if (actual !== expected) {
    throw new Error(`${message}: expected ${String(expected)}, got ${String(actual)}`);
  }
};

const assertUndefined = (actual: unknown, message: string): void => {
  if (actual !== undefined) {
    throw new Error(`${message}: expected undefined, got ${JSON.stringify(actual)}`);
  }
};

const expectChange = (
  previousText: string,
  nextText: string,
  selection: TextRange,
  expected: {
    readonly source: 'selection' | 'diff';
    readonly replacedUtf16Range: TextRange;
    readonly replacedUnicodeScalarRange: TextRange;
    readonly insertedText: string;
    readonly insertedUnicodeScalarLength: number;
  },
  message: string,
): void => {
  const actual = createEditorTextChange(previousText, nextText, selection);
  if (!actual) {
    throw new Error(`${message}: expected an editor change`);
  }

  equal(actual.source, expected.source, `${message} source`);
  equal(actual.replacedUtf16Range.start, expected.replacedUtf16Range.start, `${message} UTF-16 start`);
  equal(actual.replacedUtf16Range.end, expected.replacedUtf16Range.end, `${message} UTF-16 end`);
  equal(
    actual.replacedUnicodeScalarRange.start,
    expected.replacedUnicodeScalarRange.start,
    `${message} scalar start`,
  );
  equal(actual.replacedUnicodeScalarRange.end, expected.replacedUnicodeScalarRange.end, `${message} scalar end`);
  equal(actual.insertedText, expected.insertedText, `${message} inserted text`);
  equal(
    actual.insertedUnicodeScalarLength,
    expected.insertedUnicodeScalarLength,
    `${message} inserted scalar length`,
  );
};

const tests: readonly TestCase[] = [
  {
    name: 'maps selected emoji replacement from UTF-16 to Unicode scalar range',
    run: () => {
      expectChange(
        'a🌙b',
        'a달b',
        { start: 1, end: 3 },
        {
          source: 'selection',
          replacedUtf16Range: { start: 1, end: 3 },
          replacedUnicodeScalarRange: { start: 1, end: 2 },
          insertedText: '달',
          insertedUnicodeScalarLength: 1,
        },
        'emoji replacement',
      );
    },
  },
  {
    name: 'keeps combining marks as separate scalar offsets',
    run: () => {
      expectChange(
        'e\u0301 cafe',
        'e\u0301 caf!',
        { start: 6, end: 7 },
        {
          source: 'selection',
          replacedUtf16Range: { start: 6, end: 7 },
          replacedUnicodeScalarRange: { start: 6, end: 7 },
          insertedText: '!',
          insertedUnicodeScalarLength: 1,
        },
        'combining mark replacement',
      );
    },
  },
  {
    name: 'falls back to diff when undo removes an emoji away from the current selection',
    run: () => {
      expectChange(
        '초안 🌙 완료',
        '초안  완료',
        { start: 7, end: 7 },
        {
          source: 'diff',
          replacedUtf16Range: { start: 3, end: 5 },
          replacedUnicodeScalarRange: { start: 3, end: 4 },
          insertedText: '',
          insertedUnicodeScalarLength: 0,
        },
        'undo emoji deletion',
      );
    },
  },
  {
    name: 'falls back to diff for a remote/autocorrect style replacement',
    run: () => {
      expectChange(
        '오늘 메모 draft',
        '오늘 메모 초안',
        { start: 0, end: 0 },
        {
          source: 'diff',
          replacedUtf16Range: { start: 6, end: 11 },
          replacedUnicodeScalarRange: { start: 6, end: 11 },
          insertedText: '초안',
          insertedUnicodeScalarLength: 2,
        },
        'diff replacement',
      );
    },
  },
  {
    name: 'rejects malformed text instead of producing a bridge operation',
    run: () => {
      assertUndefined(
        createEditorTextChange('a\uD83Cb', 'a🌙b', { start: 1, end: 2 }),
        'malformed previous text should not produce operation',
      );
      assertUndefined(
        createEditorTextChange('a🌙b', 'a\uDF19b', { start: 1, end: 3 }),
        'malformed next text should not produce operation',
      );
    },
  },
];

for (const test of tests) {
  test.run();
  console.log(`PASS ${test.name}`);
}
