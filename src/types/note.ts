export interface Note {
  id: string;
  content: string;
  createdAt: number;
  updatedAt: number;
  likeScore: number;
  latitude?: number | null;
  longitude?: number | null;
  characterCount: number;
  wordCount: number;
}

export interface UserPreferences {
  autoSaveInterval: number; // seconds
  isLocationEnabled: boolean;
  locationFilterRadius: number; // meters
  autoNewNoteEnabled: boolean;
  autoNewNoteDelaySeconds: number;
  writingBackgroundColor: string;
  writingBackgroundColorDark: string;
  themePreference: ThemePreference;
  dateFormat: DateFormatOption;
  language: LanguageOption;
  appStoreScreenshotRoute?: AppStoreScreenshotRoute | null;
  iCloudSyncEnabled: boolean;
  editorActionOrder: import('../features/writing/editorActions').EditorActionID[];
}

export interface DeletedNote {
  id: string;
  deletedAt: number;
}

export type ThemePreference = 'system' | 'light' | 'dark';
export type DateFormatOption = 'MDY' | 'DMY' | 'YMD';
export type LanguageOption = 'ko' | 'en';
export type AppStoreScreenshotRoute = 'writing' | 'shuffle' | 'ranking' | 'all' | 'settings';
