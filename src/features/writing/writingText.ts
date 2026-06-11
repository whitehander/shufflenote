import type { Coordinates } from '@/services/location';
import type { NoteCounts } from '@/features/writing/writingDraftPersistence';

export const createCounts = (value: string): NoteCounts => {
  const trimmed = value.trim();
  return {
    characters: value.length,
    words: trimmed.length === 0 ? 0 : trimmed.split(/\s+/).filter(Boolean).length,
  };
};

export const formatLocationLabel = ({ latitude, longitude }: Coordinates): string => {
  const lat = latitude.toFixed(3);
  const lon = longitude.toFixed(3);
  return `${lat}°, ${lon}°`;
};

export const shouldUseLightText = (hex: string): boolean => {
  const normalized = hex.replace('#', '');
  if (normalized.length !== 6) {
    return false;
  }
  const r = parseInt(normalized.slice(0, 2), 16);
  const g = parseInt(normalized.slice(2, 4), 16);
  const b = parseInt(normalized.slice(4, 6), 16);
  const luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  return luminance < 140;
};
