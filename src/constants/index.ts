export const DEFAULT_AUTO_SAVE_INTERVAL = 600; // seconds
export const DEFAULT_LOCATION_RADIUS = 1000; // meters
export const DATABASE_NAME = 'shufflenote.db';
export const DEFAULT_AUTO_NEW_NOTE_ENABLED = true;
export const DEFAULT_AUTO_NEW_NOTE_DELAY_SECONDS = 0;
export const DEFAULT_WRITING_BACKGROUND_COLOR = '#ffffff';
export const DEFAULT_WRITING_BACKGROUND_COLOR_DARK = '#0f172a';
export const DEFAULT_THEME_PREFERENCE = 'system';
export const DEFAULT_DATE_FORMAT = 'YMD';
export const DEFAULT_LANGUAGE = 'ko';
export const DEFAULT_APP_STORE_SCREENSHOT_ROUTE = null;
export const DEFAULT_ICLOUD_SYNC_ENABLED = false;

export const WRITING_BACKGROUND_COLORS_LIGHT = [
  '#ffffff',
  '#fdf2f8',
  '#ecfeff',
  '#fef3c7',
  '#dcfce7',
  '#f5f3ff',
  '#fee2e2',
  '#dbeafe',
  '#ede9fe',
  '#fef9c3',
] as const;

export const WRITING_BACKGROUND_COLORS_DARK = [
  '#0f172a',
  '#111827',
  '#1e293b',
  '#7f1d1d',
  '#312e81',
  '#1d4ed8',
  '#164e63',
  '#14532d',
  '#3f3f46',
  '#1e1b4b',
] as const;

export const THEME_PREFERENCES = ['system', 'light', 'dark'] as const;
export const DATE_FORMAT_VALUES = ['MDY', 'DMY', 'YMD'] as const;
export const DATE_FORMAT_LABELS = {
  MDY: 'MM/DD/YY',
  DMY: 'DD/MM/YY',
  YMD: 'YY/MM/DD',
} as const;

export const LANGUAGE_OPTIONS = ['ko', 'en'] as const;
export const LANGUAGE_LABELS = {
  ko: '한국어',
  en: 'English',
} as const;
export const NOTE_MAILBOXES = ['inbox', 'archive', 'trash'] as const;
export const DEFAULT_NOTE_MAILBOX = 'inbox';

export const TABLES = {
  notes: 'notes',
  deletedNotes: 'deleted_notes',
  preferences: 'user_preferences',
} as const;
