import { shouldSaveOnAppStateChange } from '../autoSavePolicy';

interface TestCase {
  readonly name: string;
  readonly run: () => void;
}

const equal = <T>(actual: T, expected: T, message: string): void => {
  if (actual !== expected) {
    throw new Error(`${message}: expected ${String(expected)}, got ${String(actual)}`);
  }
};

const tests: readonly TestCase[] = [
  {
    name: 'saves active draft before app leaves foreground',
    run: () => {
      equal(shouldSaveOnAppStateChange('active', 'inactive'), true, 'active to inactive should save before transition');
      equal(shouldSaveOnAppStateChange('active', 'background'), true, 'active to background should save before transition');
    },
  },
  {
    name: 'does not save when app only returns active',
    run: () => {
      equal(shouldSaveOnAppStateChange('background', 'active'), false, 'background to active should only restart timer');
    },
  },
];

for (const test of tests) {
  test.run();
  console.log(`PASS ${test.name}`);
}
