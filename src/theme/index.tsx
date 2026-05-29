import { createContext, ReactNode, useContext, useMemo } from 'react';
import { useColorScheme } from 'react-native';
import { useNotesStore } from '@/store/useNotesStore';
import type { ThemePreference } from '@/types/note';

export type ThemeMode = 'light' | 'dark';

export interface ThemeColors {
  background: string;
  surface: string;
  card: string;
  text: string;
  mutedText: string;
  border: string;
  sidebarBackground: string;
  sidebarItemBackground: string;
  sidebarItemActiveBackground: string;
  sidebarText: string;
  sidebarTextActive: string;
  iconShadow: string;
  overlay: string;
  sheetBackground: string;
  glassTint: string;
  glassSurfaceFallback: string;
  glassControlFallback: string;
  glassBorder: string;
}

export interface Theme {
  mode: ThemeMode;
  colors: ThemeColors;
}

const lightColors: ThemeColors = {
  background: '#f8fafc',
  surface: '#ffffff',
  card: '#ffffff',
  text: '#0f172a',
  mutedText: '#64748b',
  border: 'rgba(15, 23, 42, 0.08)',
  sidebarBackground: '#111827',
  sidebarItemBackground: 'rgba(255,255,255,0.08)',
  sidebarItemActiveBackground: '#2563eb',
  sidebarText: '#e5e7eb',
  sidebarTextActive: '#ffffff',
  iconShadow: 'rgba(15, 23, 42, 0.12)',
  overlay: 'rgba(15, 23, 42, 0.35)',
  sheetBackground: '#ffffff',
  glassTint: 'rgba(255, 255, 255, 0.36)',
  glassSurfaceFallback: 'rgba(255, 255, 255, 0.88)',
  glassControlFallback: 'rgba(255, 255, 255, 0.72)',
  glassBorder: 'rgba(15, 23, 42, 0.1)',
};

const darkColors: ThemeColors = {
  background: '#0b1120',
  surface: '#111827',
  card: '#1f2937',
  text: '#f8fafc',
  mutedText: '#94a3b8',
  border: 'rgba(148, 163, 184, 0.25)',
  sidebarBackground: '#020617',
  sidebarItemBackground: 'rgba(148,163,184,0.08)',
  sidebarItemActiveBackground: '#2563eb',
  sidebarText: '#cbd5f5',
  sidebarTextActive: '#ffffff',
  iconShadow: 'rgba(2, 6, 23, 0.55)',
  overlay: 'rgba(2, 6, 23, 0.55)',
  sheetBackground: '#111827',
  glassTint: 'rgba(15, 23, 42, 0.5)',
  glassSurfaceFallback: 'rgba(15, 23, 42, 0.88)',
  glassControlFallback: 'rgba(30, 41, 59, 0.72)',
  glassBorder: 'rgba(226, 232, 240, 0.14)',
};

const ThemeContext = createContext<Theme | null>(null);

const resolveMode = (preference: ThemePreference, system: ThemeMode): ThemeMode => {
  if (preference === 'system') {
    return system;
  }
  return preference;
};

export const ThemeProvider = ({ children }: { children: ReactNode }) => {
  const systemScheme = useColorScheme();
  const preference = useNotesStore((state) => state.preferences.themePreference);

  const mode: ThemeMode = useMemo(
    () => resolveMode(preference, systemScheme === 'dark' ? 'dark' : 'light'),
    [preference, systemScheme],
  );

  const value: Theme = useMemo(
    () => ({ mode, colors: mode === 'dark' ? darkColors : lightColors }),
    [mode],
  );

  return <ThemeContext.Provider value={value}>{children}</ThemeContext.Provider>;
};

export const useTheme = (): Theme => {
  const context = useContext(ThemeContext);
  if (!context) {
    throw new Error('useTheme must be used within ThemeProvider');
  }
  return context;
};
