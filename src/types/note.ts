export interface Note {
  id: string;
  content: string;
  createdAt: number;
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
}

export type ThemePreference = 'system' | 'light' | 'dark';
export type DateFormatOption = 'MDY' | 'DMY' | 'YMD';
