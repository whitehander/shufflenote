import * as SQLite from 'expo-sqlite';
import { useEffect } from 'react';
import ShuffleNoteCloudKitModule from '../../modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKitModule';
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
  TABLES,
} from '@/constants';
import type { DeletedNote, Note, UserPreferences } from '@/types/note';
import { DEFAULT_EDITOR_ACTION_ORDER, normalizeEditorActionOrder } from '@/features/writing/editorActions';
import type { SharedNoteRequest } from '../../modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKit.types';
import { createCounts } from '@/features/writing/writingText';

type StoredPreferencesRow = Omit<UserPreferences, 'isLocationEnabled' | 'autoNewNoteEnabled' | 'iCloudSyncEnabled' | 'editorActionOrder'> & {
  isLocationEnabled: number;
  autoNewNoteEnabled: number;
  iCloudSyncEnabled: number;
  editorActionOrder: string | null;
};

let db: SQLite.SQLiteDatabase | null = null;
let databaseBootstrapped = false;
let syncCoreConfigured = false;
const SYNC_PENDING_NOTES_TABLE = 'sync_pending_notes';
const utf8ByteLength = (value: string) => {
  let bytes = 0;
  for (const character of value) {
    const codePoint = character.codePointAt(0) ?? 0;
    bytes += codePoint <= 0x7f ? 1 : codePoint <= 0x7ff ? 2 : codePoint <= 0xffff ? 3 : 4;
  }
  return bytes;
};

export const getDatabase = () => {
  if (!db) {
    db = SQLite.openDatabaseSync(DATABASE_NAME);
  }
  return db;
};

export const bootstrapDatabase = () => {
  if (!databaseBootstrapped) {
    initializeLocalDatabase(getDatabase());
    databaseBootstrapped = true;
  }

  configureSyncCoreDatabase();
};

const initializeLocalDatabase = (database: SQLite.SQLiteDatabase) => {
  database.execSync(`
    PRAGMA journal_mode = WAL;
    CREATE TABLE IF NOT EXISTS ${TABLES.notes} (
      id TEXT PRIMARY KEY NOT NULL,
      content TEXT NOT NULL,
      createdAt INTEGER NOT NULL,
      updatedAt INTEGER NOT NULL DEFAULT 0,
      likeScore INTEGER DEFAULT 0,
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
      iCloudSyncEnabled INTEGER DEFAULT ${DEFAULT_ICLOUD_SYNC_ENABLED ? 1 : 0},
      editorActionOrder TEXT DEFAULT NULL
    );
    CREATE TABLE IF NOT EXISTS ${TABLES.deletedNotes} (
      id TEXT PRIMARY KEY NOT NULL,
      deletedAt INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS ${SYNC_PENDING_NOTES_TABLE} (
      id TEXT PRIMARY KEY NOT NULL,
      isDeleted INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE IF NOT EXISTS share_import_receipts (
      requestId TEXT PRIMARY KEY NOT NULL,
      noteId TEXT NOT NULL,
      importedAt INTEGER NOT NULL
    );
    INSERT INTO ${TABLES.preferences} (id)
    SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM ${TABLES.preferences} WHERE id = 1);
  `);

  const existingPreferences = new Set(database.getAllSync<{ name: string }>(
    `PRAGMA table_info(${TABLES.preferences})`,
  ).map((column) => column.name));
  const existingNotes = new Set(database.getAllSync<{ name: string }>(
    `PRAGMA table_info(${TABLES.notes})`,
  ).map((column) => column.name));
  const preferenceMigrations = [
    ['autoNewNoteEnabled', `INTEGER DEFAULT ${DEFAULT_AUTO_NEW_NOTE_ENABLED ? 1 : 0}`],
    ['autoNewNoteDelaySeconds', `INTEGER DEFAULT ${DEFAULT_AUTO_NEW_NOTE_DELAY_SECONDS}`],
    ['writingBackgroundColor', `TEXT DEFAULT '${DEFAULT_WRITING_BACKGROUND_COLOR}'`],
    ['writingBackgroundColorDark', `TEXT DEFAULT '${DEFAULT_WRITING_BACKGROUND_COLOR_DARK}'`],
    ['themePreference', `TEXT DEFAULT '${DEFAULT_THEME_PREFERENCE}'`],
    ['dateFormat', `TEXT DEFAULT '${DEFAULT_DATE_FORMAT}'`],
    ['language', `TEXT DEFAULT '${DEFAULT_LANGUAGE}'`],
    ['appStoreScreenshotRoute', `TEXT DEFAULT NULL`],
    ['iCloudSyncEnabled', `INTEGER DEFAULT ${DEFAULT_ICLOUD_SYNC_ENABLED ? 1 : 0}`],
    ['editorActionOrder', `TEXT DEFAULT NULL`],
  ];
  database.withTransactionSync(() => {
    for (const [name, definition] of preferenceMigrations) {
      if (!existingPreferences.has(name)) {
        database.execSync(`ALTER TABLE ${TABLES.preferences} ADD COLUMN ${name} ${definition}`);
      }
    }
    if (!existingNotes.has('updatedAt')) {
      database.execSync(`ALTER TABLE ${TABLES.notes} ADD COLUMN updatedAt INTEGER DEFAULT 0`);
    }

    database.runSync(
      `UPDATE ${TABLES.notes}
       SET updatedAt = createdAt
       WHERE updatedAt IS NULL OR updatedAt = 0`,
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
           iCloudSyncEnabled = COALESCE(iCloudSyncEnabled, ?),
           editorActionOrder = COALESCE(editorActionOrder, ?)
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
      JSON.stringify(DEFAULT_EDITOR_ACTION_ORDER),
    );
  });
};

export const useDatabaseBootstrap = () => {
  useEffect(() => {
    bootstrapDatabase();
  }, []);
};

export const insertNote = (note: Note) => {
  bootstrapDatabase();
  const database = getDatabase();
  database.withTransactionSync(() => {
    database.runSync(
      `INSERT OR REPLACE INTO ${TABLES.notes}
       (id, content, createdAt, updatedAt, likeScore, latitude, longitude, characterCount, wordCount)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);`,
      note.id,
      note.content,
      note.createdAt,
      note.updatedAt,
      note.likeScore,
      note.latitude ?? null,
      note.longitude ?? null,
      note.characterCount,
      note.wordCount,
    );
    recordPendingSyncCoreChange(note.id, false);
  });
  commitSyncCoreLocalNote(note);
};

export const importSharedNote = (request: SharedNoteRequest): { status: 'inserted' | 'alreadyImported'; noteId: string; note: Note | null } => {
  bootstrapDatabase();
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(request.requestId) ||
      request.schemaVersion !== 1 || typeof request.content !== 'string' ||
      request.content.trim().length === 0 || utf8ByteLength(request.content) > 1_048_576 ||
      !Number.isSafeInteger(request.createdAt) || !['text', 'url'].includes(request.sourceKind)) {
    throw new Error('Invalid shared note request');
  }
  const noteId = `share-${request.requestId}`;
  const database = getDatabase();
  let result: { status: 'inserted' | 'alreadyImported'; note: Note | null } = { status: 'inserted', note: null };
  database.withTransactionSync(() => {
    const receipt = database.getFirstSync<{ noteId: string }>('SELECT noteId FROM share_import_receipts WHERE requestId = ?', request.requestId);
    if (receipt) {
      result = { status: 'alreadyImported', note: database.getFirstSync<Note>(`SELECT * FROM ${TABLES.notes} WHERE id = ?`, receipt.noteId) ?? null };
      return;
    }
    const live = database.getFirstSync<{ id: string }>(`SELECT id FROM ${TABLES.notes} WHERE id = ?`, noteId);
    const deleted = database.getFirstSync<{ id: string }>(`SELECT id FROM ${TABLES.deletedNotes} WHERE id = ?`, noteId);
    if (live || deleted) throw new Error('Shared note ID conflicts with existing local data');
    const counts = createCounts(request.content);
    const note: Note = {
      id: noteId, content: request.content, createdAt: request.createdAt, updatedAt: request.createdAt,
      likeScore: 0, latitude: null, longitude: null,
      characterCount: counts.characters, wordCount: counts.words,
    };
    database.runSync(
      `INSERT INTO ${TABLES.notes} (id,content,createdAt,updatedAt,likeScore,latitude,longitude,characterCount,wordCount) VALUES (?,?,?,?,?,?,?,?,?)`,
      note.id, note.content, note.createdAt, note.updatedAt, 0, null, null, note.characterCount, note.wordCount,
    );
    recordPendingSyncCoreChange(note.id, false);
    database.runSync('INSERT INTO share_import_receipts(requestId,noteId,importedAt) VALUES(?,?,?)', request.requestId, note.id, Date.now());
    result = { status: 'inserted', note };
  });
  if (result.status === 'inserted' && result.note) commitSyncCoreLocalNote(result.note);
  return { status: result.status, noteId, note: result.note };
};

export const fetchNotes = (): Note[] => {
  bootstrapDatabase();
  const database = getDatabase();
  const result = database.getAllSync<Note>(`SELECT * FROM ${TABLES.notes} ORDER BY createdAt DESC`);
  return result ?? [];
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
  coords?: { latitude: number; longitude: number },
  updatedAt = Date.now(),
) => {
  bootstrapDatabase();
  const database = getDatabase();
  database.withTransactionSync(() => {
    database.runSync(
      `UPDATE ${TABLES.notes}
       SET content = ?,
           characterCount = ?,
           wordCount = ?,
           latitude = COALESCE(?, latitude),
           longitude = COALESCE(?, longitude),
           updatedAt = ?
       WHERE id = ?`,
      content,
      counts.characters,
      counts.words,
      coords?.latitude ?? null,
      coords?.longitude ?? null,
      updatedAt,
      id,
    );
    recordPendingSyncCoreChange(id, false);
  });
  const note = database.getFirstSync<Note>(`SELECT * FROM ${TABLES.notes} WHERE id = ?`, id);
  if (note) {
    commitSyncCoreLocalNote(note);
  }
};

export const deleteNote = (id: string, deletedAt = Date.now()) => {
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
    recordPendingSyncCoreChange(id, true);
  });
  deleteSyncCoreLocalNote(id);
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

  database.withTransactionSync(() => {
    for (const id of ids) {
      database.runSync(`DELETE FROM ${TABLES.deletedNotes} WHERE id = ?`, id);
    }
  });
};

export const replaceSyncedNotes = (notes: Note[]) => {
  if (notes.length === 0) return;

  bootstrapDatabase();
  const database = getDatabase();

  database.withTransactionSync(() => {
    for (const note of notes) {
      database.runSync(
        `INSERT INTO ${TABLES.notes}
         (id, content, createdAt, updatedAt, likeScore, latitude, longitude, characterCount, wordCount)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           content = excluded.content,
           createdAt = excluded.createdAt,
           updatedAt = excluded.updatedAt,
           likeScore = excluded.likeScore,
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
        note.latitude ?? null,
        note.longitude ?? null,
        note.characterCount,
        note.wordCount,
      );
    }
  });
};

export const removeSyncedNotes = (ids: string[]) => {
  if (ids.length === 0) {
    return;
  }

  bootstrapDatabase();
  const database = getDatabase();

  database.withTransactionSync(() => {
    for (const id of ids) {
      database.runSync(`DELETE FROM ${TABLES.notes} WHERE id = ?`, id);
    }
  });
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
            iCloudSyncEnabled,
            editorActionOrder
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
    editorActionOrder: normalizeEditorActionOrder(row?.editorActionOrder),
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
         iCloudSyncEnabled = ?,
         editorActionOrder = ?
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
    JSON.stringify(normalizeEditorActionOrder(next.editorActionOrder)),
  );
};

const configureSyncCoreDatabase = () => {
  if (syncCoreConfigured) {
    return;
  }

  try {
    const configured = ShuffleNoteCloudKitModule.configureSyncCore(DATABASE_NAME);
    if (!configured.success) {
      return;
    }
    const recovered = ShuffleNoteCloudKitModule.recoverLocalProjection(DATABASE_NAME);
    if (!recovered.success) {
      console.warn('ShuffleNote SyncCore local projection recovery did not complete.');
      return;
    }
    syncCoreConfigured = true;
  } catch (error) {
    console.warn('ShuffleNote SyncCore database configuration failed:', syncCoreErrorMessage(error));
  }
};

const commitSyncCoreLocalNote = (note: Note) => {
  try {
    const result = ShuffleNoteCloudKitModule.commitLocalDocument(DATABASE_NAME, {
      id: note.id,
      content: note.content,
      createdAt: note.createdAt,
      updatedAt: note.updatedAt,
      likeScore: note.likeScore,
      latitude: note.latitude ?? null,
      longitude: note.longitude ?? null,
      characterCount: note.characterCount,
      wordCount: note.wordCount,
    });
    if (result.success) {
      clearPendingSyncCoreChange(note.id);
    }
  } catch (error) {
    console.warn('ShuffleNote SyncCore local note commit failed:', syncCoreErrorMessage(error));
  }
};

const deleteSyncCoreLocalNote = (id: string) => {
  try {
    const result = ShuffleNoteCloudKitModule.deleteLocalDocument(DATABASE_NAME, id);
    if (result.success) {
      clearPendingSyncCoreChange(id);
    }
  } catch (error) {
    console.warn('ShuffleNote SyncCore local note delete failed:', syncCoreErrorMessage(error));
  }
};

const recordPendingSyncCoreChange = (id: string, isDeleted: boolean) => {
  getDatabase().runSync(
    `INSERT INTO ${SYNC_PENDING_NOTES_TABLE} (id, isDeleted) VALUES (?, ?)
     ON CONFLICT(id) DO UPDATE SET isDeleted = excluded.isDeleted`,
    id,
    isDeleted ? 1 : 0,
  );
};

const clearPendingSyncCoreChange = (id: string) => {
  getDatabase().runSync(`DELETE FROM ${SYNC_PENDING_NOTES_TABLE} WHERE id = ?`, id);
};

const syncCoreErrorMessage = (error: unknown) => error instanceof Error ? error.message : String(error);
