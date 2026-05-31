import * as SQLite from 'expo-sqlite';
import { useEffect } from 'react';
import {
  DATABASE_NAME,
  DEFAULT_AUTO_NEW_NOTE_DELAY_SECONDS,
  DEFAULT_AUTO_NEW_NOTE_ENABLED,
  DEFAULT_AUTO_SAVE_INTERVAL,
  DEFAULT_LOCATION_RADIUS,
  DEFAULT_WRITING_BACKGROUND_COLOR,
  DEFAULT_WRITING_BACKGROUND_COLOR_DARK,
  DEFAULT_THEME_PREFERENCE,
  DEFAULT_DATE_FORMAT,
  DEFAULT_LANGUAGE,
  DEFAULT_APP_STORE_SCREENSHOT_ROUTE,
  DEFAULT_ICLOUD_SYNC_ENABLED,
  DEFAULT_NOTE_MAILBOX,
  NOTE_MAILBOXES,
  TABLES,
} from '@/constants';
import type { DeletedNote, Note, NoteMailbox, UserPreferences } from '@/types/note';

type StoredPreferencesRow = Omit<UserPreferences, 'isLocationEnabled' | 'autoNewNoteEnabled' | 'iCloudSyncEnabled'> & {
  isLocationEnabled: number;
  autoNewNoteEnabled: number;
  iCloudSyncEnabled: number;
};

let db: SQLite.SQLiteDatabase | null = null;

export const getDatabase = () => {
  if (!db) {
    db = SQLite.openDatabaseSync(DATABASE_NAME);
  }
  return db;
};

export const bootstrapDatabase = () => {
  const database = getDatabase();
  database.execSync(`
    PRAGMA journal_mode = WAL;
    CREATE TABLE IF NOT EXISTS ${TABLES.notes} (
      id TEXT PRIMARY KEY NOT NULL,
      content TEXT NOT NULL,
      createdAt INTEGER NOT NULL,
      updatedAt INTEGER NOT NULL DEFAULT 0,
      likeScore INTEGER DEFAULT 0,
      mailbox TEXT NOT NULL DEFAULT '${DEFAULT_NOTE_MAILBOX}',
      latitude REAL,
      longitude REAL,
      characterCount INTEGER DEFAULT 0,
      wordCount INTEGER DEFAULT 0
    );
    CREATE TABLE IF NOT EXISTS ${TABLES.preferences} (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      autoSaveInterval INTEGER DEFAULT ${DEFAULT_AUTO_SAVE_INTERVAL},
      isLocationEnabled INTEGER DEFAULT 1,
      locationFilterRadius INTEGER DEFAULT ${DEFAULT_LOCATION_RADIUS},
      autoNewNoteEnabled INTEGER DEFAULT ${DEFAULT_AUTO_NEW_NOTE_ENABLED ? 1 : 0},
      autoNewNoteDelaySeconds INTEGER DEFAULT ${DEFAULT_AUTO_NEW_NOTE_DELAY_SECONDS},
      writingBackgroundColor TEXT DEFAULT '${DEFAULT_WRITING_BACKGROUND_COLOR}',
      writingBackgroundColorDark TEXT DEFAULT '${DEFAULT_WRITING_BACKGROUND_COLOR_DARK}',
      themePreference TEXT DEFAULT '${DEFAULT_THEME_PREFERENCE}',
      dateFormat TEXT DEFAULT '${DEFAULT_DATE_FORMAT}',
      language TEXT DEFAULT '${DEFAULT_LANGUAGE}',
      appStoreScreenshotRoute TEXT DEFAULT NULL,
      iCloudSyncEnabled INTEGER DEFAULT ${DEFAULT_ICLOUD_SYNC_ENABLED ? 1 : 0}
    );
    CREATE TABLE IF NOT EXISTS ${TABLES.deletedNotes} (
      id TEXT PRIMARY KEY NOT NULL,
      deletedAt INTEGER NOT NULL
    );
    INSERT INTO ${TABLES.preferences} (id)
    SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM ${TABLES.preferences} WHERE id = 1);
  `);

  const alterStatements = [
    `ALTER TABLE ${TABLES.preferences} ADD COLUMN autoNewNoteEnabled INTEGER DEFAULT ${DEFAULT_AUTO_NEW_NOTE_ENABLED ? 1 : 0}`,
    `ALTER TABLE ${TABLES.preferences} ADD COLUMN autoNewNoteDelaySeconds INTEGER DEFAULT ${DEFAULT_AUTO_NEW_NOTE_DELAY_SECONDS}`,
    `ALTER TABLE ${TABLES.preferences} ADD COLUMN writingBackgroundColor TEXT DEFAULT '${DEFAULT_WRITING_BACKGROUND_COLOR}'`,
    `ALTER TABLE ${TABLES.preferences} ADD COLUMN writingBackgroundColorDark TEXT DEFAULT '${DEFAULT_WRITING_BACKGROUND_COLOR_DARK}'`,
    `ALTER TABLE ${TABLES.preferences} ADD COLUMN themePreference TEXT DEFAULT '${DEFAULT_THEME_PREFERENCE}'`,
    `ALTER TABLE ${TABLES.preferences} ADD COLUMN dateFormat TEXT DEFAULT '${DEFAULT_DATE_FORMAT}'`,
    `ALTER TABLE ${TABLES.preferences} ADD COLUMN language TEXT DEFAULT '${DEFAULT_LANGUAGE}'`,
    `ALTER TABLE ${TABLES.preferences} ADD COLUMN appStoreScreenshotRoute TEXT DEFAULT NULL`,
    `ALTER TABLE ${TABLES.preferences} ADD COLUMN iCloudSyncEnabled INTEGER DEFAULT ${DEFAULT_ICLOUD_SYNC_ENABLED ? 1 : 0}`,
    `ALTER TABLE ${TABLES.notes} ADD COLUMN updatedAt INTEGER DEFAULT 0`,
    `ALTER TABLE ${TABLES.notes} ADD COLUMN mailbox TEXT NOT NULL DEFAULT '${DEFAULT_NOTE_MAILBOX}'`,
  ];

  for (const statement of alterStatements) {
    try {
     database.execSync(statement);
    } catch (error) {
      // Column already exists; ignore
    }
  }

  database.runSync(
    `UPDATE ${TABLES.notes}
     SET updatedAt = createdAt
     WHERE updatedAt IS NULL OR updatedAt = 0`,
  );
  database.runSync(
    `UPDATE ${TABLES.notes}
     SET mailbox = ?
     WHERE mailbox IS NULL OR mailbox NOT IN (${NOTE_MAILBOXES.map(() => '?').join(', ')})`,
    DEFAULT_NOTE_MAILBOX,
    ...NOTE_MAILBOXES,
  );

  database.runSync(
    `UPDATE ${TABLES.preferences}
     SET autoNewNoteEnabled = COALESCE(autoNewNoteEnabled, ?),
         autoNewNoteDelaySeconds = COALESCE(autoNewNoteDelaySeconds, ?),
         writingBackgroundColor = COALESCE(writingBackgroundColor, ?),
         writingBackgroundColorDark = COALESCE(writingBackgroundColorDark, ?),
         themePreference = COALESCE(themePreference, ?),
         dateFormat = COALESCE(dateFormat, ?),
         language = COALESCE(language, ?),
         appStoreScreenshotRoute = COALESCE(appStoreScreenshotRoute, ?),
         iCloudSyncEnabled = COALESCE(iCloudSyncEnabled, ?)
     WHERE id = 1`,
    DEFAULT_AUTO_NEW_NOTE_ENABLED ? 1 : 0,
    DEFAULT_AUTO_NEW_NOTE_DELAY_SECONDS,
    DEFAULT_WRITING_BACKGROUND_COLOR,
    DEFAULT_WRITING_BACKGROUND_COLOR_DARK,
    DEFAULT_THEME_PREFERENCE,
    DEFAULT_DATE_FORMAT,
    DEFAULT_LANGUAGE,
    DEFAULT_APP_STORE_SCREENSHOT_ROUTE,
    DEFAULT_ICLOUD_SYNC_ENABLED ? 1 : 0,
  );
};

export const useDatabaseBootstrap = () => {
  useEffect(() => {
    bootstrapDatabase();
  }, []);
};

export const insertNote = (note: Note) => {
  bootstrapDatabase();
  const database = getDatabase();
  database.runSync(
    `INSERT OR REPLACE INTO ${TABLES.notes}
     (id, content, createdAt, updatedAt, likeScore, mailbox, latitude, longitude, characterCount, wordCount)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);`,
    note.id,
    note.content,
    note.createdAt,
    note.updatedAt,
    note.likeScore,
    note.mailbox ?? DEFAULT_NOTE_MAILBOX,
    note.latitude ?? null,
    note.longitude ?? null,
    note.characterCount,
    note.wordCount,
  );
};

export const fetchNotes = (): Note[] => {
  bootstrapDatabase();
  const database = getDatabase();
  const result = database.getAllSync<Note>(`SELECT * FROM ${TABLES.notes} ORDER BY createdAt DESC`);
  return (result ?? []).map(normalizeStoredNote);
};

export const updateLikeScore = (id: string, delta: number, updatedAt = Date.now()) => {
  bootstrapDatabase();
  const database = getDatabase();
  database.runSync(
    `UPDATE ${TABLES.notes}
     SET likeScore = likeScore + ?,
         updatedAt = ?
     WHERE id = ?`,
    delta,
    updatedAt,
    id,
  );
};

export const updateNoteContent = (
  id: string,
  content: string,
  counts: { characters: number; words: number },
  updatedAt = Date.now(),
) => {
  bootstrapDatabase();
  const database = getDatabase();
  database.runSync(
    `UPDATE ${TABLES.notes}
     SET content = ?,
         characterCount = ?,
         wordCount = ?,
         updatedAt = ?
     WHERE id = ?`,
    content,
    counts.characters,
    counts.words,
    updatedAt,
    id,
  );
};

export const updateNoteMailbox = (id: string, mailbox: NoteMailbox, updatedAt = Date.now()) => {
  bootstrapDatabase();
  const database = getDatabase();
  database.runSync(
    `UPDATE ${TABLES.notes}
     SET mailbox = ?,
         updatedAt = ?
     WHERE id = ?`,
    mailbox,
    updatedAt,
    id,
  );
};

export const permanentlyDeleteNote = (id: string, deletedAt = Date.now()) => {
  bootstrapDatabase();
  const database = getDatabase();
  database.withTransactionSync(() => {
    database.runSync(`DELETE FROM ${TABLES.notes} WHERE id = ?`, id);
    database.runSync(
      `INSERT INTO ${TABLES.deletedNotes} (id, deletedAt)
       VALUES (?, ?)
       ON CONFLICT(id) DO UPDATE SET deletedAt = excluded.deletedAt`,
      id,
      deletedAt,
    );
  });
};

export const fetchDeletedNotes = (): DeletedNote[] => {
  bootstrapDatabase();
  const database = getDatabase();
  const result = database.getAllSync<DeletedNote>(
    `SELECT id, deletedAt FROM ${TABLES.deletedNotes} ORDER BY deletedAt ASC`,
  );
  return result ?? [];
};

export const clearSyncedDeletedNotes = (ids: string[]) => {
  if (ids.length === 0) {
    return;
  }

  bootstrapDatabase();
  const database = getDatabase();

  for (const id of ids) {
    database.runSync(`DELETE FROM ${TABLES.deletedNotes} WHERE id = ?`, id);
  }
};

export const replaceSyncedNotes = (notes: Note[]) => {
  bootstrapDatabase();
  const database = getDatabase();

  for (const note of notes) {
    database.runSync(
      `INSERT INTO ${TABLES.notes}
       (id, content, createdAt, updatedAt, likeScore, mailbox, latitude, longitude, characterCount, wordCount)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(id) DO UPDATE SET
         content = excluded.content,
         createdAt = excluded.createdAt,
         updatedAt = excluded.updatedAt,
         likeScore = excluded.likeScore,
         mailbox = excluded.mailbox,
         latitude = excluded.latitude,
         longitude = excluded.longitude,
         characterCount = excluded.characterCount,
         wordCount = excluded.wordCount
       WHERE excluded.updatedAt >= ${TABLES.notes}.updatedAt`,
      note.id,
      note.content,
      note.createdAt,
      note.updatedAt,
      note.likeScore,
      note.mailbox ?? DEFAULT_NOTE_MAILBOX,
      note.latitude ?? null,
      note.longitude ?? null,
      note.characterCount,
      note.wordCount,
    );
  }
};

export const removeSyncedNotes = (ids: string[]) => {
  if (ids.length === 0) {
    return;
  }

  bootstrapDatabase();
  const database = getDatabase();

  for (const id of ids) {
    database.runSync(`DELETE FROM ${TABLES.notes} WHERE id = ?`, id);
  }
};

export const fetchPreferences = (): UserPreferences => {
  bootstrapDatabase();
  const database = getDatabase();
  const row = database.getFirstSync<StoredPreferencesRow>(
    `SELECT autoSaveInterval,
            isLocationEnabled,
            locationFilterRadius,
            autoNewNoteEnabled,
            autoNewNoteDelaySeconds,
            writingBackgroundColor,
            writingBackgroundColorDark,
            themePreference,
            dateFormat,
            language,
            appStoreScreenshotRoute,
            iCloudSyncEnabled
     FROM ${TABLES.preferences}
     WHERE id = 1`
  );

  return {
    autoSaveInterval: row?.autoSaveInterval ?? DEFAULT_AUTO_SAVE_INTERVAL,
    isLocationEnabled: Boolean(row?.isLocationEnabled ?? 1),
    locationFilterRadius: row?.locationFilterRadius ?? DEFAULT_LOCATION_RADIUS,
    autoNewNoteEnabled: Boolean(row?.autoNewNoteEnabled ?? (DEFAULT_AUTO_NEW_NOTE_ENABLED ? 1 : 0)),
    autoNewNoteDelaySeconds: row?.autoNewNoteDelaySeconds ?? DEFAULT_AUTO_NEW_NOTE_DELAY_SECONDS,
    writingBackgroundColor: row?.writingBackgroundColor ?? DEFAULT_WRITING_BACKGROUND_COLOR,
    writingBackgroundColorDark: row?.writingBackgroundColorDark ?? DEFAULT_WRITING_BACKGROUND_COLOR_DARK,
    themePreference: (row?.themePreference as typeof DEFAULT_THEME_PREFERENCE | undefined) ?? DEFAULT_THEME_PREFERENCE,
    dateFormat: (row?.dateFormat as typeof DEFAULT_DATE_FORMAT | undefined) ?? DEFAULT_DATE_FORMAT,
    language: (row?.language as typeof DEFAULT_LANGUAGE | undefined) ?? DEFAULT_LANGUAGE,
    appStoreScreenshotRoute: row?.appStoreScreenshotRoute ?? DEFAULT_APP_STORE_SCREENSHOT_ROUTE,
    iCloudSyncEnabled: Boolean(row?.iCloudSyncEnabled ?? (DEFAULT_ICLOUD_SYNC_ENABLED ? 1 : 0)),
  };
};

export const updatePreferences = (preferences: Partial<UserPreferences>) => {
  bootstrapDatabase();
  const database = getDatabase();
  const current = fetchPreferences();
  const next: UserPreferences = {
    ...current,
    ...preferences,
  };

  database.runSync(
    `UPDATE ${TABLES.preferences}
     SET autoSaveInterval = ?,
         isLocationEnabled = ?,
         locationFilterRadius = ?,
         autoNewNoteEnabled = ?,
         autoNewNoteDelaySeconds = ?,
         writingBackgroundColor = ?,
         writingBackgroundColorDark = ?,
         themePreference = ?,
         dateFormat = ?,
         language = ?,
         appStoreScreenshotRoute = ?,
         iCloudSyncEnabled = ?
     WHERE id = 1`,
    next.autoSaveInterval,
    next.isLocationEnabled ? 1 : 0,
    next.locationFilterRadius,
    next.autoNewNoteEnabled ? 1 : 0,
    next.autoNewNoteDelaySeconds,
    next.writingBackgroundColor,
    next.writingBackgroundColorDark,
    next.themePreference,
    next.dateFormat,
    next.language,
    next.appStoreScreenshotRoute ?? DEFAULT_APP_STORE_SCREENSHOT_ROUTE,
    next.iCloudSyncEnabled ? 1 : 0,
  );
};

const normalizeStoredNote = (note: Note): Note => ({
  ...note,
  mailbox: normalizeMailbox(note.mailbox),
});

const normalizeMailbox = (mailbox: string | null | undefined): NoteMailbox => (
  NOTE_MAILBOXES.includes(mailbox as NoteMailbox) ? mailbox as NoteMailbox : DEFAULT_NOTE_MAILBOX
);
