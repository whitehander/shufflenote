import { useEffect, useMemo, useState } from 'react';
import { ScrollView, StyleSheet, Text, TextInput, View, Pressable } from 'react-native';
import { useNotesStore } from '@/store/useNotesStore';
import {
  WRITING_BACKGROUND_COLORS_LIGHT,
  WRITING_BACKGROUND_COLORS_DARK,
  THEME_PREFERENCES,
  DATE_FORMAT_VALUES,
  DATE_FORMAT_LABELS,
} from '@/constants';
import { useTheme } from '@/theme';
import type { ThemePreference, DateFormatOption } from '@/types/note';

const DELAY_OPTIONS = ['안함', '직후', '이후'] as const;

type DelayOption = typeof DELAY_OPTIONS[number];

const deriveDelayState = (
  enabled: boolean,
  delaySeconds: number,
): { option: DelayOption; minutes: string; seconds: string } => {
  if (!enabled) {
    return { option: '안함', minutes: '0', seconds: '0' };
  }
  if (delaySeconds === 0) {
    return { option: '직후', minutes: '0', seconds: '0' };
  }
  const minutes = Math.floor(delaySeconds / 60);
  const seconds = delaySeconds % 60;
  return {
    option: '이후',
    minutes: String(minutes),
    seconds: String(seconds),
  };
};

export const SettingsScreen = () => {
  const preferences = useNotesStore((state) => state.preferences);
  const updatePreferences = useNotesStore((state) => state.updatePreferences);
  const { colors, mode } = useTheme();

  const { option: initialOption, minutes: initialMinutes, seconds: initialSeconds } = useMemo(
    () => deriveDelayState(preferences.autoNewNoteEnabled, preferences.autoNewNoteDelaySeconds),
    [preferences.autoNewNoteEnabled, preferences.autoNewNoteDelaySeconds],
  );

  const [delayOption, setDelayOption] = useState<DelayOption>(initialOption);
  const [minutesValue, setMinutesValue] = useState(initialMinutes);
  const [secondsValue, setSecondsValue] = useState(initialSeconds);

  useEffect(() => {
    const { option, minutes, seconds } = deriveDelayState(
      preferences.autoNewNoteEnabled,
      preferences.autoNewNoteDelaySeconds,
    );
    setDelayOption(option);
    setMinutesValue(minutes);
    setSecondsValue(seconds);
  }, [preferences.autoNewNoteEnabled, preferences.autoNewNoteDelaySeconds]);

  const applyDelay = (option: DelayOption, minutes: string, seconds: string) => {
    if (option === '안함') {
      updatePreferences({ autoNewNoteEnabled: false, autoNewNoteDelaySeconds: 0 });
      return;
    }

    const mins = Math.max(Number(minutes) || 0, 0);
    const secs = Math.max(Number(seconds) || 0, 0);
    const totalSeconds = option === '직후' ? 0 : mins * 60 + secs;
    updatePreferences({
      autoNewNoteEnabled: true,
      autoNewNoteDelaySeconds: totalSeconds,
    });
  };

  const handleOptionChange = (option: DelayOption) => {
    setDelayOption(option);
    if (option === '안함') {
      applyDelay(option, minutesValue, secondsValue);
    } else if (option === '직후') {
      applyDelay(option, minutesValue, secondsValue);
    } else {
      const mins = minutesValue === '0' && secondsValue === '0' ? '0' : minutesValue;
      setMinutesValue(mins);
      applyDelay(option, mins, secondsValue);
    }
  };

  const handleMinutesChange = (value: string) => {
    const sanitized = value.replace(/[^0-9]/g, '').slice(0, 3);
    setMinutesValue(sanitized);
    if (delayOption === '이후') {
      applyDelay('이후', sanitized, secondsValue);
    }
  };

  const handleSecondsChange = (value: string) => {
    const sanitized = value.replace(/[^0-9]/g, '').slice(0, 3);
    setSecondsValue(sanitized);
    if (delayOption === '이후') {
      applyDelay('이후', minutesValue, sanitized);
    }
  };

  const handleBackgroundChange = (color: string) => {
    if (mode === 'dark') {
      updatePreferences({ writingBackgroundColorDark: color });
      return;
    }
    updatePreferences({ writingBackgroundColor: color });
  };

  const writingColorOptions = mode === 'dark' ? WRITING_BACKGROUND_COLORS_DARK : WRITING_BACKGROUND_COLORS_LIGHT;
  const selectedWritingBackground = mode === 'dark' ? preferences.writingBackgroundColorDark : preferences.writingBackgroundColor;

  const handleThemePreferenceChange = (value: ThemePreference) => {
    updatePreferences({ themePreference: value });
  };

  const handleDateFormatChange = (value: DateFormatOption) => {
    updatePreferences({ dateFormat: value });
  };

  return (
    <ScrollView contentContainerStyle={[styles.container, { backgroundColor: colors.background }]}>
      <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
        <Text style={[styles.cardTitle, { color: colors.text }]}>새 노트 자동 전환</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>백그라운드에서 돌아왔을 때 새 노트를 열 타이밍을 고르세요.</Text>

        <View style={[styles.unitRow, { borderColor: colors.border, backgroundColor: colors.surface }]}> 
          {DELAY_OPTIONS.map((option) => {
            const active = delayOption === option;
            return (
              <Pressable
                key={option}
                style={[styles.unitButton, active && { backgroundColor: colors.sidebarItemActiveBackground }]}
                onPress={() => handleOptionChange(option)}
              >
                <Text style={[styles.unitText, { color: active ? colors.sidebarTextActive : colors.text }]}>{option}</Text>
              </Pressable>
            );
          })}
        </View>

        {delayOption === '이후' && (
          <View style={styles.delayInputGroup}>
            <View style={styles.delayInputWrapper}>
              <TextInput
                style={[styles.numberInput, { borderColor: colors.border, backgroundColor: colors.surface, color: colors.text }]}
                value={minutesValue}
                onChangeText={handleMinutesChange}
                keyboardType="number-pad"
                maxLength={3}
              />
              <Text style={[styles.inputUnitLabel, { color: colors.mutedText }]}>분</Text>
            </View>
            <View style={styles.delayInputWrapper}>
              <TextInput
                style={[styles.numberInput, { borderColor: colors.border, backgroundColor: colors.surface, color: colors.text }]}
                value={secondsValue}
                onChangeText={handleSecondsChange}
                keyboardType="number-pad"
                maxLength={3}
              />
              <Text style={[styles.inputUnitLabel, { color: colors.mutedText }]}>초</Text>
            </View>
          </View>
        )}
      </View>

      <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
        <Text style={[styles.cardTitle, { color: colors.text }]}>테마</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>앱 전체의 밝기 모드를 선택하세요.</Text>
        <View style={[styles.unitRow, { borderColor: colors.border, backgroundColor: colors.surface }]}> 
          {THEME_PREFERENCES.map((value) => {
            const active = preferences.themePreference === value;
            const label = value === 'system' ? '시스템' : value === 'light' ? '라이트' : '다크';
            return (
              <Pressable
                key={value}
                style={[styles.unitButton, active && { backgroundColor: colors.sidebarItemActiveBackground }]}
                onPress={() => handleThemePreferenceChange(value)}
              >
                <Text style={[styles.unitText, { color: active ? colors.sidebarTextActive : colors.text }]}>
                  {label}
                </Text>
              </Pressable>
            );
          })}
        </View>
      </View>

      <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
        <Text style={[styles.cardTitle, { color: colors.text }]}>날짜 형식</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>노트에 표시되는 날짜 형식을 선택하세요.</Text>
        <View style={[styles.unitRow, { borderColor: colors.border, backgroundColor: colors.surface }]}> 
          {DATE_FORMAT_VALUES.map((value) => {
            const active = preferences.dateFormat === value;
            return (
              <Pressable
                key={value}
                style={[styles.unitButton, active && { backgroundColor: colors.sidebarItemActiveBackground }]}
                onPress={() => handleDateFormatChange(value)}
              >
                <Text style={[styles.unitText, { color: active ? colors.sidebarTextActive : colors.text }]}>
                  {DATE_FORMAT_LABELS[value]}
                </Text>
              </Pressable>
            );
          })}
        </View>
      </View>

      <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
        <Text style={[styles.cardTitle, { color: colors.text }]}>작성 모드 배경색</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>글 작성 화면의 배경색을 선택하세요.</Text>
        <View style={styles.colorGrid}>
          {writingColorOptions.map((color) => {
            const active = selectedWritingBackground === color;
            const checkColor = isColorDark(color) ? '#f8fafc' : '#0f172a';
            return (
              <Pressable
                key={color}
                style={[
                  styles.colorSwatch,
                  { backgroundColor: color, borderColor: active ? colors.sidebarItemActiveBackground : 'transparent' },
                ]}
                onPress={() => handleBackgroundChange(color)}
              >
                {active && <Text style={[styles.colorSwatchCheck, { color: checkColor }]}>✓</Text>}
              </Pressable>
            );
          })}
        </View>
      </View>
    </ScrollView>
  );
};

const styles = StyleSheet.create({
  container: {
    padding: 20,
    gap: 20,
  },
  card: {
    borderRadius: 20,
    padding: 20,
    shadowOpacity: 0.08,
    shadowOffset: { width: 0, height: 6 },
    shadowRadius: 12,
    elevation: 3,
    gap: 16,
  },
  cardTitle: {
    fontSize: 18,
    fontWeight: '700',
  },
  description: {
    fontSize: 13,
    marginTop: 4,
  },
  sectionSpacing: {
    marginBottom: 12,
  },
  unitRow: {
    flexDirection: 'row',
    gap: 8,
    overflow: 'hidden',
    borderRadius: 12,
    borderWidth: 1,
    borderColor: '#cbd5f5',
    backgroundColor: '#f8fafc',
  },
  unitButton: {
    flex: 1,
    paddingVertical: 10,
    alignItems: 'center',
  },
  unitText: {
    fontWeight: '600',
  },
  delayInputGroup: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 12,
    marginTop: 12,
  },
  delayInputWrapper: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    flex: 1,
  },
  numberInput: {
    flex: 1,
    borderRadius: 10,
    borderWidth: 1,
    paddingVertical: 8,
    paddingHorizontal: 12,
    fontSize: 16,
    fontWeight: '600',
  },
  inputUnitLabel: {
    fontSize: 14,
    minWidth: 16,
  },
  colorGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: 12,
    marginTop: 8,
  },
  colorSwatch: {
    width: 44,
    height: 44,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
    borderWidth: 2,
  },
  colorSwatchCheck: {
    fontWeight: '700',
  },
});

const isColorDark = (hex: string) => {
  const normalized = hex.replace('#', '');
  if (normalized.length !== 6) {
    return false;
  }
  const r = parseInt(normalized.slice(0, 2), 16);
  const g = parseInt(normalized.slice(2, 4), 16);
  const b = parseInt(normalized.slice(4, 6), 16);
  const luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  return luminance < 150;
};

export default SettingsScreen;
