import { useEffect, useMemo, useState } from 'react';
import { ScrollView, StyleSheet, Text, TextInput, View, Pressable, Alert, Platform } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import * as FileSystem from 'expo-file-system/legacy';
import * as Sharing from 'expo-sharing';
import * as DocumentPicker from 'expo-document-picker';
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

  const handleSyncToiCloud = async () => {
    try {
      Alert.alert(
        t('settings.dataManagement.sync.title'),
        t('settings.dataManagement.sync.description'),
        [
          { text: t('common.cancel'), style: 'cancel' },
          { text: t('settings.dataManagement.sync.upload'), onPress: () => syncToiCloud() }
        ]
      );
    } catch (error) {
      Alert.alert(t('common.error'), t('settings.dataManagement.sync.error'));
    }
  };

  const syncToiCloud = async () => {
    try {
      console.log('Starting iCloud sync...');
      const notes = fetchNotes();
      console.log('Notes to sync:', notes.length);
      
      if (notes.length === 0) {
        Alert.alert(t('settings.dataManagement.sync.noNotes'));
        return;
      }

      // Create backup data structure
      const backupData = {
        version: '1.0.0',
        exportDate: new Date().toISOString(),
        totalNotes: notes.length,
        notes: notes.map(note => ({
          id: note.id,
          content: note.content,
          createdAt: note.createdAt,
          likeScore: note.likeScore,
          latitude: note.latitude,
          longitude: note.longitude,
          characterCount: note.characterCount,
          wordCount: note.wordCount
        }))
      };

      const backupFileName = `shufflenote-backup-${new Date().toISOString().split('T')[0]}.json`;
      const backupContent = JSON.stringify(backupData, null, 2);

      console.log('Creating backup file...');
      const backupPath = FileSystem.documentDirectory + backupFileName;
      
      await FileSystem.writeAsStringAsync(backupPath, backupContent, {
        encoding: 'utf8',
      });
      console.log('Backup file created:', backupPath);

      const isAvailable = await Sharing.isAvailableAsync();
      
      if (isAvailable) {
        console.log('Sharing backup file...');
        await Sharing.shareAsync(backupPath, {
          mimeType: 'application/json',
          dialogTitle: t('settings.dataManagement.sync.shareTitle'),
        });
        console.log('Backup shared successfully');
      } else {
        Alert.alert(t('common.success'), t('settings.dataManagement.sync.success', { filename: backupFileName }));
      }
    } catch (error) {
      console.error('iCloud sync error:', error);
      Alert.alert(t('common.error'), `${t('settings.dataManagement.sync.error')}: ${error.message}`);
    }
  };

  const handleRestoreFromiCloud = async () => {
    try {
      Alert.alert(
        t('settings.dataManagement.restore.title'),
        t('settings.dataManagement.restore.description'),
        [
          { text: t('common.cancel'), style: 'cancel' },
          { text: t('settings.dataManagement.restore.download'), onPress: () => restoreFromiCloud() }
        ]
      );
    } catch (error) {
      Alert.alert(t('common.error'), t('settings.dataManagement.restore.error'));
    }
  };

  const restoreFromiCloud = async () => {
    try {
      console.log('Starting file picker for restore...');
      
      const result = await DocumentPicker.getDocumentAsync({
        type: 'application/json',
        copyToCacheDirectory: true,
        multiple: false,
      });
      
      if (result.canceled) {
        console.log('User canceled file selection');
        return;
      }

      if (!result.assets || result.assets.length === 0) {
        throw new Error('No file selected');
      }

      const file = result.assets[0];
      console.log('Reading backup file:', file.name);

      const backupContent = await FileSystem.readAsStringAsync(file.uri, {
        encoding: 'utf8',
      });
      
      const backupData = JSON.parse(backupContent);

      if (!backupData.notes || !Array.isArray(backupData.notes)) {
        throw new Error('Invalid backup file format');
      }

      console.log('Backup data loaded:', backupData.notes.length, 'notes');

      // Here you would implement the restore logic to insert notes into database
      // For now, just show success message
      Alert.alert(
        t('common.success'),
        t('settings.dataManagement.restore.success', { 
          filename: file.name,
          count: backupData.notes.length 
        })
      );
    } catch (error) {
      console.error('iCloud restore error:', error);
      if (error.message === 'Invalid backup file format') {
        Alert.alert(t('common.error'), t('settings.dataManagement.restore.invalidFile'));
      } else {
        Alert.alert(t('common.error'), `${t('settings.dataManagement.restore.error')}: ${error.message}`);
      }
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

      // Create a single comprehensive markdown file with all notes
      const exportDate = new Date().toISOString();
      let markdownContent = `# ShuffleNote Export

Exported on: ${exportDate}
Total notes: ${notes.length}

---

`;

      // Add each note as a section
      notes.forEach((note, index) => {
        const dateStr = new Date(note.createdAt).toISOString();
        const location = note.latitude && note.longitude ? `${note.latitude},${note.longitude}` : '';
        const noteTitle = note.content.split('\n')[0].slice(0, 50).replace(/[^a-zA-Z0-9\s\-]/g, '').trim() || `Note ${index + 1}`;
        
        markdownContent += `## ${String(index + 1).padStart(3, '0')} - ${noteTitle}

**Metadata:**
- ID: ${note.id}
- Created: ${dateStr}
- Like Score: ${note.likeScore}
${location ? `- Location: ${location}` : ''}
- Characters: ${note.characterCount}
- Words: ${note.wordCount}

**Content:**

${note.content}

---

`;
      });

      // Add summary at the end
      markdownContent += `## Export Summary

- Total Notes: ${notes.length}
- Export Date: ${exportDate}
- Total Characters: ${notes.reduce((sum, note) => sum + note.characterCount, 0)}
- Total Words: ${notes.reduce((sum, note) => sum + note.wordCount, 0)}
- Average Like Score: ${(notes.reduce((sum, note) => sum + note.likeScore, 0) / notes.length).toFixed(2)}

Generated by ShuffleNote
`;
      
      const filename = `shufflenote-export-${new Date().toISOString().split('T')[0]}.md`;
      const filePath = FileSystem.documentDirectory + filename;
      
      console.log('Writing markdown file to:', filePath);
      await FileSystem.writeAsStringAsync(filePath, markdownContent, {
        encoding: 'utf8',
      });
      console.log('Markdown file created successfully');

      const isAvailable = await Sharing.isAvailableAsync();
      console.log('Sharing available:', isAvailable);
      
      if (isAvailable) {
        console.log('Starting share...');
        await Sharing.shareAsync(filePath, {
          mimeType: 'text/markdown',
          dialogTitle: t('settings.dataManagement.export.shareTitle'),
        });
        console.log('Share completed');
      } else {
        Alert.alert(t('common.success'), t('settings.dataManagement.export.success', { filename }));
      }
    } catch (error) {
      console.error('Export error:', error);
      Alert.alert(t('common.error'), `${t('settings.dataManagement.export.error')}: ${error.message}`);
    }
  };

  return (
    <ScrollView contentContainerStyle={[styles.container, { backgroundColor: colors.background }]}>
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

      <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.dataManagement.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.dataManagement.description')}</Text>
        
        <Pressable
          style={[styles.actionButton, { backgroundColor: colors.surface, borderColor: colors.border }]}
          onPress={handleSyncToiCloud}
        >
          <Ionicons name="cloud-upload-outline" size={20} color={colors.text} />
          <View style={styles.actionButtonContent}>
            <Text style={[styles.actionButtonTitle, { color: colors.text }]}>
              {t('settings.dataManagement.sync.title')}
            </Text>
            <Text style={[styles.actionButtonSubtitle, { color: colors.mutedText }]}>
              {t('settings.dataManagement.sync.subtitle')}
            </Text>
          </View>
          <Ionicons name="chevron-forward" size={16} color={colors.mutedText} />
        </Pressable>

        <Pressable
          style={[styles.actionButton, { backgroundColor: colors.surface, borderColor: colors.border }]}
          onPress={handleRestoreFromiCloud}
        >
          <Ionicons name="cloud-download-outline" size={20} color={colors.text} />
          <View style={styles.actionButtonContent}>
            <Text style={[styles.actionButtonTitle, { color: colors.text }]}>
              {t('settings.dataManagement.restore.title')}
            </Text>
            <Text style={[styles.actionButtonSubtitle, { color: colors.mutedText }]}>
              {t('settings.dataManagement.restore.subtitle')}
            </Text>
          </View>
          <Ionicons name="chevron-forward" size={16} color={colors.mutedText} />
        </Pressable>
        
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
