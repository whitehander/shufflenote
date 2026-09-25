import fs from 'fs';

interface TestCase {
  readonly name: string;
  readonly run: () => void;
}

const readSource = (path: string) => fs.readFileSync(`${process.cwd()}/${path}`, 'utf8');

const assert = (condition: boolean, message: string): void => {
  if (!condition) {
    throw new Error(message);
  }
};

const settingsSource = readSource('src/features/settings/screens/SettingsScreen.tsx');
const i18nSource = readSource('src/i18n/index.ts');

const tests: readonly TestCase[] = [
  {
    name: 'local SQLite inventory is only wired behind the manual settings action',
    run: () => {
      assert(
        settingsSource.includes("useState<LocalInventoryState>({ status: 'idle' })"),
        'inventory state should start idle instead of running at render/startup',
      );
      assert(
        settingsSource.includes('void handleLocalInventoryCheck();'),
        'inventory should be triggered from the settings button press handler',
      );
      assert(
        settingsSource.includes('ShuffleNoteCloudKitModule.localSQLiteInventory(DATABASE_NAME)'),
        'settings action should call the native local SQLite inventory API with the app database name',
      );
      assert(
        settingsSource.includes("Platform.OS !== 'ios'"),
        'non-iOS platforms should be guarded before the native inventory call',
      );
    },
  },
  {
    name: 'inventory UI limits rendered data to status and aggregate counts',
    run: () => {
      assert(!settingsSource.includes('fingerprint'), 'fingerprints should not be rendered in settings');
      assert(!settingsSource.includes('message: string'), 'native error details should not be stored for display');
      assert(settingsSource.includes('liveCount'), 'live aggregate count should be rendered');
      assert(settingsSource.includes('tombstoneCount'), 'tombstone aggregate count should be rendered');
    },
  },
  {
    name: 'inventory copy is localized for every supported locale',
    run: () => {
      const keyOccurrences = i18nSource.match(/localInventory:/g)?.length ?? 0;
      assert(keyOccurrences === 2, 'ko and en locale trees should both define localInventory copy');
      assert(i18nSource.includes("title: '이전 자료 점검'"), 'Korean title should be localized');
      assert(i18nSource.includes("title: 'Check Previous Data'"), 'English title should be localized');
      assert(i18nSource.includes("complete: '점검 완료'"), 'Korean completeness copy should be localized');
      assert(i18nSource.includes("complete: 'Check complete'"), 'English completeness copy should be localized');
    },
  },
];

for (const test of tests) {
  test.run();
  console.log(`PASS ${test.name}`);
}
