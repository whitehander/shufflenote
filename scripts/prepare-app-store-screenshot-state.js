#!/usr/bin/env node

const { execFileSync } = require('node:child_process');
const { existsSync, mkdirSync } = require('node:fs');
const { dirname, join } = require('node:path');

const bundleId = 'com.whitehander.shufflenotemobile';
const databaseName = 'shufflenote.db';
const args = process.argv.slice(2);
const routeIndex = args.indexOf('--route');
const routeValueIndex = routeIndex >= 0 ? routeIndex + 1 : -1;
const screenshotRoute = routeIndex >= 0 ? args[routeValueIndex] : null;
const device = args.find((arg, index) => index !== routeIndex && index !== routeValueIndex && !arg.startsWith('--')) ||
  process.env.SIMULATOR_UDID ||
  'booted';
const developerDir = process.env.DEVELOPER_DIR || '/Applications/Xcode.app/Contents/Developer';

function run(command, commandArgs, options = {}) {
  return execFileSync(command, commandArgs, {
    encoding: 'utf8',
    env: { ...process.env, DEVELOPER_DIR: developerDir },
    stdio: ['ignore', 'pipe', options.inheritStderr ? 'inherit' : 'pipe'],
  }).trim();
}

function sql(database, statement) {
  return run('/usr/bin/sqlite3', [database, statement]);
}

function trySql(database, statement) {
  try {
    sql(database, statement);
  } catch (error) {
    return false;
  }
  return true;
}

function sqlValue(value) {
  if (value === null || value === undefined) return 'NULL';
  if (typeof value === 'number') return String(value);
  return `'${String(value).replace(/'/g, "''")}'`;
}

function findDatabase(container) {
  const candidates = [
    join(container, 'Documents', 'SQLite', databaseName),
    join(container, 'Library', 'SQLite', databaseName),
    join(container, 'Documents', databaseName),
    join(container, 'Library', 'Application Support', 'SQLite', databaseName),
  ];

  const hit = candidates.find((candidate) => existsSync(candidate));
  if (hit) return hit;

  const discovered = run('/usr/bin/find', [container, '-name', databaseName, '-print', '-quit']);
  return discovered || candidates[0];
}

function ensureSchema(database) {
  mkdirSync(dirname(database), { recursive: true });
  sql(
    database,
    `
PRAGMA journal_mode = WAL;
CREATE TABLE IF NOT EXISTS notes (
  id TEXT PRIMARY KEY NOT NULL,
  content TEXT NOT NULL,
  createdAt INTEGER NOT NULL,
  likeScore INTEGER DEFAULT 0,
  latitude REAL,
  longitude REAL,
  characterCount INTEGER DEFAULT 0,
  wordCount INTEGER DEFAULT 0
);
CREATE TABLE IF NOT EXISTS user_preferences (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  autoSaveInterval INTEGER DEFAULT 600,
  isLocationEnabled INTEGER DEFAULT 1,
  locationFilterRadius INTEGER DEFAULT 1000,
  autoNewNoteEnabled INTEGER DEFAULT 1,
  autoNewNoteDelaySeconds INTEGER DEFAULT 0,
  writingBackgroundColor TEXT DEFAULT '#ffffff',
  writingBackgroundColorDark TEXT DEFAULT '#0f172a',
  themePreference TEXT DEFAULT 'system',
  dateFormat TEXT DEFAULT 'YMD',
  language TEXT DEFAULT 'ko',
  appStoreScreenshotRoute TEXT DEFAULT NULL
);
INSERT INTO user_preferences (id)
SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM user_preferences WHERE id = 1);
`,
  );

  const alterStatements = [
    'ALTER TABLE user_preferences ADD COLUMN autoNewNoteEnabled INTEGER DEFAULT 1',
    'ALTER TABLE user_preferences ADD COLUMN autoNewNoteDelaySeconds INTEGER DEFAULT 0',
    "ALTER TABLE user_preferences ADD COLUMN writingBackgroundColor TEXT DEFAULT '#ffffff'",
    "ALTER TABLE user_preferences ADD COLUMN writingBackgroundColorDark TEXT DEFAULT '#0f172a'",
    "ALTER TABLE user_preferences ADD COLUMN themePreference TEXT DEFAULT 'system'",
    "ALTER TABLE user_preferences ADD COLUMN dateFormat TEXT DEFAULT 'YMD'",
    "ALTER TABLE user_preferences ADD COLUMN language TEXT DEFAULT 'ko'",
    'ALTER TABLE user_preferences ADD COLUMN appStoreScreenshotRoute TEXT DEFAULT NULL',
  ];

  for (const statement of alterStatements) {
    trySql(database, statement);
  }
}

function insert(table, values) {
  const columns = Object.keys(values);
  return `INSERT INTO ${table} (${columns.join(', ')}) VALUES (${columns.map((column) => sqlValue(values[column])).join(', ')});`;
}

function note(id, minutesAgo, content, likeScore, latitude = null, longitude = null) {
  const createdAt = Date.now() - minutesAgo * 60 * 1000;
  const characters = content.length;
  const words = content.trim().split(/\s+/).filter(Boolean).length;
  return insert('notes', {
    id,
    content,
    createdAt,
    likeScore,
    latitude,
    longitude,
    characterCount: characters,
    wordCount: words,
  });
}

const validRoutes = new Set(['writing', 'shuffle', 'ranking', 'all', 'settings']);
if (screenshotRoute && !validRoutes.has(screenshotRoute)) {
  throw new Error(`Invalid screenshot route: ${screenshotRoute}`);
}

const dataContainer = run('/usr/bin/xcrun', ['simctl', 'get_app_container', device, bundleId, 'data'], {
  inheritStderr: true,
});
const database = findDatabase(dataContainer);
ensureSchema(database);

if (screenshotRoute) {
  sql(
    database,
    `UPDATE user_preferences SET appStoreScreenshotRoute = ${sqlValue(screenshotRoute)}, language = 'ko' WHERE id = 1;`,
  );
  console.log(`Prepared ${bundleId} screenshot route ${screenshotRoute} on ${device}: ${database}`);
  process.exit(0);
}

const statements = [
  'DELETE FROM notes;',
  `UPDATE user_preferences
   SET autoSaveInterval = 600,
       isLocationEnabled = 0,
       locationFilterRadius = 1000,
       autoNewNoteEnabled = 1,
       autoNewNoteDelaySeconds = 0,
       writingBackgroundColor = '#f8fafc',
       writingBackgroundColorDark = '#0f172a',
       themePreference = 'light',
       dateFormat = 'YMD',
       language = 'ko',
       appStoreScreenshotRoute = 'writing'
   WHERE id = 1;`,
  note('seed-001', 8, '다음 제품 아이디어는 짧게 적고 나중에 섞어서 다시 본다.', 9, 37.5665, 126.9780),
  note('seed-002', 35, '회의 중 나온 문장을 그대로 남기기. 판단은 나중에.', 7, 37.5079, 127.0631),
  note('seed-003', 75, '글감이 막히면 최근 노트를 랜덤으로 넘겨서 한 문장만 이어 쓰기.', 12, null, null),
  note('seed-004', 140, '좋았던 표현에는 +1, 지금 필요 없는 생각은 스킵한다.', 5, 35.1796, 129.0756),
  note('seed-005', 280, '장소가 붙은 메모는 그 근처에서 다시 떠오를 가능성이 높다.', 3, 37.5519, 126.9918),
  note('seed-006', 520, '긴 목록보다 우연히 다시 만나는 한 장의 카드가 더 잘 읽힌다.', 11, null, null),
  note('seed-007', 860, '초안은 완벽하게 쓰지 말고 빨리 저장한다.', 6, 37.3947, 127.1112),
  note('seed-008', 1240, '한 주에 한 번 랭킹을 보고 계속 남길 생각을 고른다.', 8, null, null),
];

sql(database, `BEGIN IMMEDIATE;\n${statements.join('\n')}\nCOMMIT;`);
console.log(`Prepared ${bundleId} App Store screenshot state on ${device}: ${database}`);
