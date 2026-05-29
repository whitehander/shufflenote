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

interface ThemeBackgrounds {
  lightBackground: string;
  darkBackground: string;
}

interface HslColor {
  h: number;
  s: number;
  l: number;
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

export const createThemeColors = (mode: ThemeMode, backgrounds: ThemeBackgrounds): ThemeColors => {
  const baseColors = mode === 'dark' ? darkColors : lightColors;
  const background = mode === 'dark' ? backgrounds.darkBackground : backgrounds.lightBackground;
  const sidebarColors = createSidebarColors(mode, background, baseColors);

  return {
    ...baseColors,
    background,
    ...sidebarColors,
  };
};

const createSidebarColors = (
  mode: ThemeMode,
  background: string,
  baseColors: ThemeColors,
): Pick<ThemeColors, 'sidebarBackground' | 'sidebarItemActiveBackground' | 'sidebarText' | 'sidebarTextActive'> => {
  const hsl = hexToHsl(background);
  if (!hsl || hsl.s < 0.08) {
    return {
      sidebarBackground: baseColors.sidebarBackground,
      sidebarItemActiveBackground: baseColors.sidebarItemActiveBackground,
      sidebarText: baseColors.sidebarText,
      sidebarTextActive: baseColors.sidebarTextActive,
    };
  }

  const sidebarBackground =
    mode === 'dark'
      ? hslToHex({ h: hsl.h, s: clamp(hsl.s * 0.78, 0.2, 0.48), l: clamp(hsl.l - 0.12, 0.08, 0.22) })
      : hslToHex({ h: hsl.h, s: clamp(hsl.s * 0.62, 0.2, 0.42), l: 0.18 });
  const sidebarItemActiveBackground =
    mode === 'dark'
      ? hslToHex({ h: hsl.h, s: clamp(hsl.s * 0.92, 0.44, 0.72), l: clamp(hsl.l + 0.12, 0.34, 0.5) })
      : hslToHex({ h: hsl.h, s: clamp(hsl.s * 0.82, 0.44, 0.68), l: 0.36 });
  const sidebarText = hslToHex({ h: hsl.h, s: clamp(hsl.s * 0.22, 0.12, 0.28), l: 0.88 });

  return {
    sidebarBackground,
    sidebarItemActiveBackground,
    sidebarText,
    sidebarTextActive: '#ffffff',
  };
};

const hexToHsl = (hex: string): HslColor | null => {
  const normalized = hex.replace('#', '');
  if (!/^[0-9a-fA-F]{6}$/.test(normalized)) {
    return null;
  }

  const r = parseInt(normalized.slice(0, 2), 16) / 255;
  const g = parseInt(normalized.slice(2, 4), 16) / 255;
  const b = parseInt(normalized.slice(4, 6), 16) / 255;
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const delta = max - min;
  const l = (max + min) / 2;

  if (delta === 0) {
    return { h: 0, s: 0, l };
  }

  const s = delta / (1 - Math.abs(2 * l - 1));
  let h = 0;
  if (max === r) {
    h = ((g - b) / delta) % 6;
  } else if (max === g) {
    h = (b - r) / delta + 2;
  } else {
    h = (r - g) / delta + 4;
  }

  return {
    h: (h * 60 + 360) % 360,
    s,
    l,
  };
};

const hslToHex = ({ h, s, l }: HslColor) => {
  const chroma = (1 - Math.abs(2 * l - 1)) * s;
  const x = chroma * (1 - Math.abs(((h / 60) % 2) - 1));
  const m = l - chroma / 2;
  const sector = Math.floor(h / 60);

  const [r1, g1, b1] =
    sector === 0 ? [chroma, x, 0] :
    sector === 1 ? [x, chroma, 0] :
    sector === 2 ? [0, chroma, x] :
    sector === 3 ? [0, x, chroma] :
    sector === 4 ? [x, 0, chroma] :
    [chroma, 0, x];

  return `#${[r1, g1, b1]
    .map((channel) => Math.round((channel + m) * 255).toString(16).padStart(2, '0'))
    .join('')}`;
};

const clamp = (value: number, min: number, max: number) => {
  return Math.min(Math.max(value, min), max);
};
