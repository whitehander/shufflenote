import { useEffect, useMemo, useState } from 'react';
import { ScrollView, StyleSheet, Text, TextInput, View, Pressable, Alert } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import * as FileSystem from 'expo-file-system/legacy';
import * as Sharing from 'expo-sharing';
import { fetchNotes } from '@/services/database';
import { useNotesStore } from '@/store/useNotesStore';
import {
  WRITING_BACKGROUND_COLORS_LIGHT,
  WRITING_BACKGROUND_COLORS_DARK,
  THEME_PREFERENCES,
  DATE_FORMAT_VALUES,
  DATE_FORMAT_LABELS,
  LANGUAGE_OPTIONS,
  LANGUAGE_LABELS,
} from '@/constants';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';
import type { ThemePreference, DateFormatOption, LanguageOption } from '@/types/note';

const DELAY_OPTIONS = ['none', 'immediate', 'later'] as const;

type DelayOption = typeof DELAY_OPTIONS[number];

const deriveDelayState = (
  enabled: boolean,
  delaySeconds: number,
): { option: DelayOption; minutes: string; seconds: string } => {
  if (!enabled) {
    return { option: 'none', minutes: '0', seconds: '0' };
  }
  if (delaySeconds === 0) {
    return { option: 'immediate', minutes: '0', seconds: '0' };
  }
  const minutes = Math.floor(delaySeconds / 60);
  const seconds = delaySeconds % 60;
  return {
    option: 'later',
    minutes: String(minutes),
    seconds: String(seconds),
  };
};

export const SettingsScreen = () => {
  const preferences = useNotesStore((state) => state.preferences);
  const updatePreferences = useNotesStore((state) => state.updatePreferences);
  const { colors, mode } = useTheme();
  const { t } = useTranslation();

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
    if (option === 'none') {
      updatePreferences({ autoNewNoteEnabled: false, autoNewNoteDelaySeconds: 0 });
      return;
    }

    const mins = Math.max(Number(minutes) || 0, 0);
    const secs = Math.max(Number(seconds) || 0, 0);
    const totalSeconds = option === 'immediate' ? 0 : mins * 60 + secs;
    updatePreferences({
      autoNewNoteEnabled: true,
      autoNewNoteDelaySeconds: totalSeconds,
    });
  };

  const handleOptionChange = (option: DelayOption) => {
    setDelayOption(option);
    if (option === 'none') {
      applyDelay(option, minutesValue, secondsValue);
    } else if (option === 'immediate') {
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
    if (delayOption === 'later') {
      applyDelay('later', sanitized, secondsValue);
    }
  };

  const handleSecondsChange = (value: string) => {
    const sanitized = value.replace(/[^0-9]/g, '').slice(0, 3);
    setSecondsValue(sanitized);
    if (delayOption === 'later') {
      applyDelay('later', minutesValue, sanitized);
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

  const handleLanguageChange = (value: LanguageOption) => {
    updatePreferences({ language: value });
  };

  const handleExportNotes = async () => {
    try {
      Alert.alert(
        t('settings.dataManagement.export.title'),
        t('settings.dataManagement.export.description'),
        [
          { text: t('common.cancel'), style: 'cancel' },
          { text: t('common.export'), onPress: () => exportNotesToMarkdown() }
        ]
      );
    } catch (error) {
      Alert.alert(t('common.error'), t('settings.dataManagement.export.error'));
    }
  };

  const exportNotesToMarkdown = async () => {
    try {
      console.log('Starting export...');
      const notes = fetchNotes();
      console.log('Notes fetched:', notes.length);
      
      if (notes.length === 0) {
        Alert.alert(t('settings.dataManagement.export.noNotes'));
        return;
      }

      // Dynamic import JSZip
      const JSZip = require('jszip');
      const zip = new JSZip();

      // Create individual markdown files in memory
      notes.forEach((note, index) => {
        const dateStr = new Date(note.createdAt).toISOString();
        const location = note.latitude && note.longitude ? `${note.latitude},${note.longitude}` : '';
        const noteTitle = note.content.split('\n')[0].slice(0, 50).replace(/[^a-zA-Z0-9\s\-]/g, '').trim() || `note-${index + 1}`;
        const safeFilename = `${String(index + 1).padStart(3, '0')}-${noteTitle}.md`;
        
        const markdownContent = `---
id: ${note.id}
created: ${dateStr}
likeScore: ${note.likeScore}
${location ? `location: ${location}` : ''}
characters: ${note.characterCount}
words: ${note.wordCount}
---

${note.content}
`;

        zip.file(safeFilename, markdownContent);
        console.log('Added file to ZIP:', safeFilename);
      });

      // Create README file
      const readmeContent = `# ShuffleNote Export

Exported on: ${new Date().toISOString()}
Total notes: ${notes.length}

## Files

${notes.map((note, index) => {
  const noteTitle = note.content.split('\n')[0].slice(0, 50).replace(/[^a-zA-Z0-9\s\-]/g, '').trim() || `note-${index + 1}`;
  const safeFilename = `${String(index + 1).padStart(3, '0')}-${noteTitle}.md`;
  const dateStr = new Date(note.createdAt).toLocaleDateString();
  return `- **${safeFilename}** - ${dateStr} (${note.likeScore} likes)`;
}).join('\n')}

## Usage

Each markdown file contains:
- YAML frontmatter with metadata
- Note content in markdown format
- Unique ID for data management
- Creation timestamp and like score
- Location data (if available)
`;

      zip.file('README.md', readmeContent);

      console.log('Generating ZIP file...');
      const zipContent = await zip.generateAsync({ 
        type: 'base64',
        compression: 'DEFLATE',
        compressionOptions: { level: 6 }
      });
      
      const zipFilename = `shufflenote-export-${new Date().toISOString().split('T')[0]}.zip`;
      const zipPath = FileSystem.documentDirectory + zipFilename;
      
      console.log('Writing ZIP file to:', zipPath);
      await FileSystem.writeAsStringAsync(zipPath, zipContent, {
        encoding: 'base64',
      });
      console.log('ZIP file created successfully');

      const isAvailable = await Sharing.isAvailableAsync();
      console.log('Sharing available:', isAvailable);
      
      if (isAvailable) {
        console.log('Starting share...');
        await Sharing.shareAsync(zipPath, {
          mimeType: 'application/zip',
          dialogTitle: t('settings.dataManagement.export.shareTitle'),
        });
        console.log('Share completed');
      } else {
        Alert.alert(t('common.success'), t('settings.dataManagement.export.success', { filename: zipFilename }));
      }
    } catch (error) {
      console.error('Export error:', error);
      Alert.alert(t('common.error'), `${t('settings.dataManagement.export.error')}: ${error.message}`);
    }
  };

  return (
    <ScrollView contentContainerStyle={[styles.container, { backgroundColor: colors.background }]}>
      <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.dataManagement.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.dataManagement.description')}</Text>
        
        <Pressable
          style={[styles.actionButton, { backgroundColor: colors.surface, borderColor: colors.border }]}
          onPress={handleExportNotes}
        >
          <Ionicons name="download-outline" size={20} color={colors.text} />
          <View style={styles.actionButtonContent}>
            <Text style={[styles.actionButtonTitle, { color: colors.text }]}>
              {t('settings.dataManagement.export.title')}
            </Text>
            <Text style={[styles.actionButtonSubtitle, { color: colors.mutedText }]}>
              {t('settings.dataManagement.export.subtitle')}
            </Text>
          </View>
          <Ionicons name="chevron-forward" size={16} color={colors.mutedText} />
        </Pressable>
      </View>

      <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.language.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.language.description')}</Text>
        <View style={[styles.unitRow, { borderColor: colors.border, backgroundColor: colors.surface }]}> 
          {LANGUAGE_OPTIONS.map((value) => {
            const active = preferences.language === value;
            return (
              <Pressable
                key={value}
                style={[styles.unitButton, active && { backgroundColor: colors.sidebarItemActiveBackground }]}
                onPress={() => handleLanguageChange(value)}
              >
                <Text style={[styles.unitText, { color: active ? colors.sidebarTextActive : colors.text }]}>
                  {LANGUAGE_LABELS[value]}
                </Text>
              </Pressable>
            );
          })}
        </View>
      </View>

      <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.dateFormat.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.dateFormat.description')}</Text>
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
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.autoNewNote.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.autoNewNote.description')}</Text>

        <View style={[styles.unitRow, { borderColor: colors.border, backgroundColor: colors.surface }]}> 
          {DELAY_OPTIONS.map((option) => {
            const active = delayOption === option;
            return (
              <Pressable
                key={option}
                style={[styles.unitButton, active && { backgroundColor: colors.sidebarItemActiveBackground }]}
                onPress={() => handleOptionChange(option)}
              >
                <Text style={[styles.unitText, { color: active ? colors.sidebarTextActive : colors.text }]}>
                  {t(`settings.delayOptions.${option}`)}
                </Text>
              </Pressable>
            );
          })}
        </View>

        {delayOption === 'later' && (
          <View style={styles.delayInputGroup}>
            <View style={styles.delayInputWrapper}>
              <TextInput
                style={[styles.numberInput, { borderColor: colors.border, backgroundColor: colors.surface, color: colors.text }]}
                value={minutesValue}
                onChangeText={handleMinutesChange}
                keyboardType="number-pad"
                maxLength={3}
              />
              <Text style={[styles.inputUnitLabel, { color: colors.mutedText }]}>{t('settings.inputUnits.minutes')}</Text>
            </View>
            <View style={styles.delayInputWrapper}>
              <TextInput
                style={[styles.numberInput, { borderColor: colors.border, backgroundColor: colors.surface, color: colors.text }]}
                value={secondsValue}
                onChangeText={handleSecondsChange}
                keyboardType="number-pad"
                maxLength={3}
              />
              <Text style={[styles.inputUnitLabel, { color: colors.mutedText }]}>{t('settings.inputUnits.seconds')}</Text>
            </View>
          </View>
        )}
      </View>

      <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.theme.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.theme.description')}</Text>
        <View style={[styles.unitRow, { borderColor: colors.border, backgroundColor: colors.surface }]}> 
          {THEME_PREFERENCES.map((value) => {
            const active = preferences.themePreference === value;
            return (
              <Pressable
                key={value}
                style={[styles.unitButton, active && { backgroundColor: colors.sidebarItemActiveBackground }]}
                onPress={() => handleThemePreferenceChange(value)}
              >
                <Text style={[styles.unitText, { color: active ? colors.sidebarTextActive : colors.text }]}>
                  {t(`settings.theme.${value}`)}
                </Text>
              </Pressable>
            );
          })}
        </View>
      </View>

      <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.writingBackground.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.writingBackground.description')}</Text>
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
  actionButton: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: 16,
    borderRadius: 12,
    borderWidth: 1,
    gap: 12,
  },
  actionButtonContent: {
    flex: 1,
  },
  actionButtonTitle: {
    fontSize: 16,
    fontWeight: '600',
  },
  actionButtonSubtitle: {
    fontSize: 13,
    marginTop: 2,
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
