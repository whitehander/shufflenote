import { createContext, ReactNode, useContext, useMemo } from 'react';
import { useColorScheme } from 'react-native';
import { useNotesStore } from '@/store/useNotesStore';
import { createThemeColors, type Theme, type ThemeMode } from '@/theme/background';
import type { ThemePreference } from '@/types/note';

export type { Theme, ThemeColors, ThemeMode } from '@/theme/background';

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
  const lightBackground = useNotesStore((state) => state.preferences.writingBackgroundColor);
  const darkBackground = useNotesStore((state) => state.preferences.writingBackgroundColorDark);

  const mode: ThemeMode = useMemo(
    () => resolveMode(preference, systemScheme === 'dark' ? 'dark' : 'light'),
    [preference, systemScheme],
  );

  const value: Theme = useMemo(
    () => ({ mode, colors: createThemeColors(mode, { lightBackground, darkBackground }) }),
    [mode, lightBackground, darkBackground],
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
