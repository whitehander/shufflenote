import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  KeyboardAvoidingView,
  Keyboard,
  PanResponder,
  Platform,
  StyleSheet,
  Text,
  TextInput,
  useWindowDimensions,
  View,
} from 'react-native';
import { useNotesStore } from '@/store/useNotesStore';
import { getCurrentPosition, reverseGeocodeShort, UNKNOWN_LOCATION_TOKEN, LOCATION_FAILED_TOKEN } from '@/services/location';
import { useAutoSave } from '@/hooks/useAutoSave';
import { GlassSurface } from '@/components/GlassSurface';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';

interface WritingScreenProps {
  registerNewNoteHandler: (handler: (() => void) | null) => void;
}

export const WritingScreen = ({ registerNewNoteHandler }: WritingScreenProps) => {
  const addNote = useNotesStore((state) => state.addNote);
  const preferences = useNotesStore((state) => state.preferences);
  const { colors, mode } = useTheme();
  const { height: windowHeight } = useWindowDimensions();
  const { t, language } = useTranslation();
  const writingBackgroundColor =
    mode === 'dark' ? preferences.writingBackgroundColorDark : preferences.writingBackgroundColor;

  const [content, setContent] = useState('');
  const [coords, setCoords] = useState<{ latitude: number; longitude: number } | undefined>();
  const [locationLabel, setLocationLabel] = useState(t('writing.location.none'));

  const counts = useMemo(() => {
    const trimmed = content.trim();
    const words = trimmed.length === 0 ? 0 : trimmed.split(/\s+/).filter(Boolean).length;
    return {
      characters: content.length,
      words,
    };
  }, [content]);

  const handlePersist = useCallback(async () => {
    if (content.trim()) {
      addNote(content, counts, coords);
    }
    setContent('');
  }, [addNote, content, counts, coords]);

  const { restart } = useAutoSave({
    interval: preferences.autoSaveInterval,
    enabled: true,
    onSave: async () => {
      await handlePersist();
    },
  });

  useEffect(() => {
    registerNewNoteHandler(() => {
      void handlePersist();
      restart();
    });

    return () => registerNewNoteHandler(null);
  }, [handlePersist, registerNewNoteHandler, restart]);

  useEffect(() => {
    if (!preferences.isLocationEnabled) {
      setCoords(undefined);
      setLocationLabel(t('writing.location.none'));
      return;
    }

    (async () => {
      const position = await getCurrentPosition();
      if (position) {
        setCoords(position);
        const label = await reverseGeocodeShort(position);
        if (label === UNKNOWN_LOCATION_TOKEN) {
          setLocationLabel(formatLocationLabel(position));
        } else if (label === LOCATION_FAILED_TOKEN) {
          setLocationLabel(t('writing.location.none'));
        } else {
          setLocationLabel(label);
        }
      } else {
        setLocationLabel(t('writing.location.loading'));
      }
    })();
  }, [preferences.isLocationEnabled, t, language]);

  const handleChangeText = useCallback((text: string) => {
    setContent(text);
    restart();
  }, [restart]);

  const shouldHandleKeyboardDismissSwipe = useCallback(
    (gesture: { dx: number; dy: number; y0: number }) => {
      const startedNearCenter = gesture.y0 > windowHeight * 0.28 && gesture.y0 < windowHeight * 0.72;
      return startedNearCenter && gesture.dy > 18 && gesture.dy > Math.abs(gesture.dx) * 1.3;
    },
    [windowHeight],
  );

  const panResponder = useMemo(
    () =>
      PanResponder.create({
        onMoveShouldSetPanResponderCapture: (_, gesture) => shouldHandleKeyboardDismissSwipe(gesture),
        onMoveShouldSetPanResponder: (_, gesture) => {
          return shouldHandleKeyboardDismissSwipe(gesture);
        },
        onPanResponderRelease: (_, gesture) => {
          if (shouldHandleKeyboardDismissSwipe(gesture) && gesture.dy > 48) {
            Keyboard.dismiss();
          }
        },
        onPanResponderTerminationRequest: () => true,
      }),
    [shouldHandleKeyboardDismissSwipe],
  );

  const isBackgroundDark = shouldUseLightText(writingBackgroundColor);
  const inputBackgroundColor = writingBackgroundColor;
  const placeholderColor = isBackgroundDark ? 'rgba(241, 245, 249, 0.7)' : 'rgba(15, 23, 42, 0.4)';
  const badgeTintColor = isBackgroundDark ? 'rgba(15, 23, 42, 0.5)' : 'rgba(255, 255, 255, 0.34)';
  const badgeFallbackColor = isBackgroundDark ? 'rgba(15, 23, 42, 0.52)' : 'rgba(255, 255, 255, 0.74)';

  return (
    <KeyboardAvoidingView
      style={[styles.container, { backgroundColor: writingBackgroundColor }]}
      behavior={Platform.OS === 'ios' ? 'padding' : undefined}
    >
      <View style={styles.editorWrapper} {...panResponder.panHandlers}>
        <TextInput
          style={[
            styles.input,
            {
              color: isBackgroundDark ? '#f8fafc' : '#111827',
              backgroundColor: inputBackgroundColor,
            },
          ]}
          multiline
          placeholder={t('writing.placeholder')}
          placeholderTextColor={placeholderColor}
          value={content}
          onChangeText={handleChangeText}
          textAlignVertical="top"
          {...panResponder.panHandlers}
        />
        <GlassSurface
          colorScheme={mode}
          fallbackStyle={{ backgroundColor: badgeFallbackColor, borderColor: colors.glassBorder }}
          style={[styles.counterBadge, { borderColor: colors.glassBorder }]}
          tintColor={badgeTintColor}
        >
          <Text style={[styles.counterText, isBackgroundDark && styles.counterTextDark]}>📍 {locationLabel}</Text>
        </GlassSurface>
        <GlassSurface
          colorScheme={mode}
          fallbackStyle={{ backgroundColor: badgeFallbackColor, borderColor: colors.glassBorder }}
          style={[styles.counterTrailing, { borderColor: colors.glassBorder }]}
          tintColor={badgeTintColor}
        >
          <Text style={[styles.counterTrailingText, isBackgroundDark && styles.counterTrailingTextDark]}>
            {t('writing.counter', { characters: counts.characters, words: counts.words })}
          </Text>
        </GlassSurface>
      </View>
    </KeyboardAvoidingView>
  );
};

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
  editorWrapper: {
    flex: 1,
    position: 'relative',
    paddingHorizontal: 16,
    paddingVertical: 16,
  },
  input: {
    flex: 1,
    borderRadius: 0,
    borderWidth: 0,
    paddingHorizontal: 28,
    paddingVertical: 34,
    fontSize: 17,
    lineHeight: 26,
  },
  counterBadge: {
    position: 'absolute',
    left: 24,
    bottom: 24,
    paddingHorizontal: 14,
    paddingVertical: 8,
    borderRadius: 999,
    borderWidth: 1,
    overflow: 'hidden',
  },
  counterText: {
    color: '#0f172a',
    fontSize: 12,
    fontWeight: '600',
  },
  counterTextDark: {
    color: '#f8fafc',
  },
  counterTrailing: {
    position: 'absolute',
    right: 24,
    bottom: 24,
    paddingHorizontal: 12,
    paddingVertical: 8,
    borderRadius: 999,
    borderWidth: 1,
    overflow: 'hidden',
  },
  counterTrailingText: {
    color: '#e2e8f0',
    fontSize: 11,
    fontWeight: '600',
  },
  counterTrailingTextDark: {
    color: '#f8fafc',
  },
});

const formatLocationLabel = ({ latitude, longitude }: { latitude: number; longitude: number }) => {
  const lat = latitude.toFixed(3);
  const lon = longitude.toFixed(3);
  return `${lat}°, ${lon}°`;
};

const shouldUseLightText = (hex: string) => {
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
