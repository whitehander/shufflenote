import { utf16RangeToUnicodeScalarRange, type TextRange } from '../unicodeTextOffsets';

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

const expectRange = (text: string, utf16Range: TextRange, expected: TextRange, message: string): void => {
  const actual = utf16RangeToUnicodeScalarRange(text, utf16Range);

  equal(actual?.start, expected.start, `${message} start`);
  equal(actual?.end, expected.end, `${message} end`);
};

const tests: readonly TestCase[] = [
  {
    name: 'keeps ASCII offsets unchanged',
    run: () => {
      expectRange('plain note', { start: 2, end: 7 }, { start: 2, end: 7 }, 'ASCII range');
    },
  },
  {
    name: 'keeps Korean BMP offsets unchanged',
    run: () => {
      expectRange('오늘 기록', { start: 1, end: 4 }, { start: 1, end: 4 }, 'Korean range');
    },
  },
  {
    name: 'counts combining marks as separate Unicode scalars',
    run: () => {
      const text = 'e\u0301 cafe';

      expectRange(text, { start: 0, end: 2 }, { start: 0, end: 2 }, 'combining mark range');
      expectRange(text, { start: 2, end: 7 }, { start: 2, end: 7 }, 'post-combining range');
    },
  },
  {
    name: 'maps family emoji UTF-16 length to its scalar length',
    run: () => {
      const text = 'a👨‍👩‍👧‍👦b';

      expectRange(text, { start: 1, end: text.length - 1 }, { start: 1, end: 8 }, 'family emoji range');
      expectRange(text, { start: text.length - 1, end: text.length }, { start: 8, end: 9 }, 'after family emoji range');
    },
  },
  {
    name: 'accepts exact start and end boundaries',
    run: () => {
      const text = '🌙note';

      expectRange(text, { start: 0, end: 0 }, { start: 0, end: 0 }, 'start cursor');
      expectRange(text, { start: text.length, end: text.length }, { start: 5, end: 5 }, 'end cursor');
      expectRange(text, { start: 0, end: text.length }, { start: 0, end: 5 }, 'whole text');
    },
  },
  {
    name: 'rejects invalid ranges',
    run: () => {
      const text = 'note';

      assertUndefined(utf16RangeToUnicodeScalarRange(text, { start: -1, end: 1 }), 'negative start should be invalid');
      assertUndefined(utf16RangeToUnicodeScalarRange(text, { start: 3, end: 2 }), 'reversed range should be invalid');
      assertUndefined(utf16RangeToUnicodeScalarRange(text, { start: 0, end: 5 }), 'out-of-bounds end should be invalid');
      assertUndefined(utf16RangeToUnicodeScalarRange(text, { start: 0.5, end: 1 }), 'fractional start should be invalid');
    },
  },
  {
    name: 'rejects boundaries that split surrogate pairs',
    run: () => {
      const text = 'a🌙b';

      assertUndefined(utf16RangeToUnicodeScalarRange(text, { start: 2, end: 2 }), 'split cursor should be invalid');
      assertUndefined(utf16RangeToUnicodeScalarRange(text, { start: 1, end: 2 }), 'split end should be invalid');
      assertUndefined(utf16RangeToUnicodeScalarRange(text, { start: 2, end: 4 }), 'split start should be invalid');
      expectRange(text, { start: 1, end: 3 }, { start: 1, end: 2 }, 'whole surrogate pair');
    },
  },
  {
    name: 'rejects malformed UTF-16 with lone surrogate code units',
    run: () => {
      assertUndefined(
        utf16RangeToUnicodeScalarRange('a\uD83Cb', { start: 0, end: 3 }),
        'lone high surrogate should be invalid',
      );
      assertUndefined(
        utf16RangeToUnicodeScalarRange('a\uDF19b', { start: 0, end: 3 }),
        'lone low surrogate should be invalid',
      );
    },
  },
];

for (const test of tests) {
  test.run();
  console.log(`PASS ${test.name}`);
}
