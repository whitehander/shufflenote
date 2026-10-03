import { useEffect, useMemo, useRef, useState } from 'react';
import type { ReactNode } from 'react';
import { Alert, LayoutAnimation, PanResponder, Platform, Pressable, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import * as FileSystem from 'expo-file-system/legacy';
import * as Sharing from 'expo-sharing';
import { GlassSurface } from '@/components/GlassSurface';
import { fetchNotes } from '@/services/database';
import { useNotesStore } from '@/store/useNotesStore';
import {
  DATABASE_NAME,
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
import { triggerButtonHaptic } from '@/utils/haptics';
import type { ThemePreference, DateFormatOption, LanguageOption } from '@/types/note';
import { editorActionLabelKey, type EditorActionID } from '@/features/writing/editorActions';
import ShuffleNoteCloudKitModule from '../../../../modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKitModule';
import type { LocalSQLiteInventoryResult } from '../../../../modules/shufflenote-cloud-kit/src/ShuffleNoteCloudKit.types';

const DELAY_OPTIONS = ['none', 'immediate', 'later'] as const;
const SETTINGS_CONTAINER_PADDING = 20;

type DelayOption = typeof DELAY_OPTIONS[number];

type LocalInventoryState =
  | { status: 'idle' }
  | { status: 'loading' }
  | { status: 'result'; result: LocalSQLiteInventoryResult }
  | { status: 'error' }
  | { status: 'unavailable' };

interface SettingsScreenProps {
  bottomContentInset?: number;
}

const getErrorMessage = (error: unknown) => {
  return error instanceof Error ? error.message : String(error);
};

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

const SettingsCard = ({ children }: { children: ReactNode }) => {
  const { colors, mode } = useTheme();

  return (
    <GlassSurface
      colorScheme={mode}
      fallbackStyle={{ backgroundColor: colors.glassSurfaceFallback, borderColor: colors.glassBorder }}
      style={[styles.card, { borderColor: colors.glassBorder }]}
      tintColor={colors.glassTint}
    >
      {children}
    </GlassSurface>
  );
};

const SettingsOptionButton = ({
  active,
  label,
  onPress,
}: {
  active: boolean;
  label: string;
  onPress: () => void;
}) => {
  const { colors, mode } = useTheme();

  const handlePress = () => {
    triggerButtonHaptic();
    onPress();
  };

  return (
    <GlassSurface
      colorScheme={mode}
      fallbackStyle={{
        backgroundColor: active ? colors.sidebarItemActiveBackground : colors.glassControlFallback,
        borderColor: active ? colors.sidebarItemActiveBackground : colors.glassBorder,
      }}
      glassEffectStyle="regular"
      isInteractive
      style={[styles.unitOptionGlass, { borderColor: active ? colors.sidebarItemActiveBackground : colors.glassBorder }]}
      tintColor={active ? colors.sidebarItemActiveBackground : colors.glassTint}
    >
      <Pressable style={styles.unitButton} onPress={handlePress}>
        <Text
          adjustsFontSizeToFit
          minimumFontScale={0.78}
          numberOfLines={1}
          style={[styles.unitText, { color: active ? colors.sidebarTextActive : colors.text }]}
        >
          {label}
        </Text>
      </Pressable>
    </GlassSurface>
  );
};

const EDITOR_ACTION_ROW_HEIGHT = 66;

const EditorActionOrderRow = ({
  actionID,
  index,
  totalCount,
  label,
  handleLabel,
  onDragStateChange,
  onMoveTo,
}: {
  actionID: EditorActionID;
  index: number;
  totalCount: number;
  label: string;
  handleLabel: string;
  onDragStateChange: (dragging: boolean) => void;
  onMoveTo: (destination: number) => void;
}) => {
  const { colors } = useTheme();
  const startIndexRef = useRef(index);
  const indexRef = useRef(index);
  const lastTargetRef = useRef(index);
  const onMoveToRef = useRef(onMoveTo);
  const onDragStateChangeRef = useRef(onDragStateChange);
  indexRef.current = index;
  onMoveToRef.current = onMoveTo;
  onDragStateChangeRef.current = onDragStateChange;
  const finishDrag = () => onDragStateChangeRef.current(false);
  const panResponder = useMemo(() => PanResponder.create({
    onStartShouldSetPanResponder: () => true,
    onMoveShouldSetPanResponder: (_, gesture) => Math.abs(gesture.dy) > 3,
    onMoveShouldSetPanResponderCapture: (_, gesture) => Math.abs(gesture.dy) > 3,
    onPanResponderGrant: () => {
      startIndexRef.current = indexRef.current;
      lastTargetRef.current = indexRef.current;
      onDragStateChangeRef.current(true);
      triggerButtonHaptic();
    },
    onPanResponderMove: (_, gesture) => {
      const offset = Math.round(gesture.dy / EDITOR_ACTION_ROW_HEIGHT);
      const target = Math.max(0, Math.min(totalCount - 1, startIndexRef.current + offset));
      if (target === lastTargetRef.current) return;
      lastTargetRef.current = target;
      LayoutAnimation.configureNext(LayoutAnimation.Presets.easeInEaseOut);
      onMoveToRef.current(target);
    },
    onPanResponderRelease: finishDrag,
    onPanResponderTerminate: finishDrag,
    onPanResponderTerminationRequest: () => false,
    onShouldBlockNativeResponder: () => true,
  }), [actionID, totalCount]);

  return (
    <View style={styles.editorActionRow}>
      <Text style={[styles.editorActionLabel, { color: colors.text }]}>{label}</Text>
      <View
        accessibilityLabel={handleLabel}
        accessibilityRole="adjustable"
        style={styles.editorActionDragHandle}
        {...panResponder.panHandlers}
      >
        <Ionicons name="reorder-three" size={28} color={colors.mutedText} />
      </View>
    </View>
  );
};

export const SettingsScreen = ({ bottomContentInset = 0 }: SettingsScreenProps) => {
  const preferences = useNotesStore((state) => state.preferences);
  const updatePreferences = useNotesStore((state) => state.updatePreferences);
  const setICloudSyncEnabled = useNotesStore((state) => state.setICloudSyncEnabled);
  const cloudSync = useNotesStore((state) => state.cloudSync);
  const { colors, mode } = useTheme();
  const { t } = useTranslation();

  const { option: initialOption, minutes: initialMinutes, seconds: initialSeconds } = useMemo(
    () => deriveDelayState(preferences.autoNewNoteEnabled, preferences.autoNewNoteDelaySeconds),
    [preferences.autoNewNoteEnabled, preferences.autoNewNoteDelaySeconds],
  );

  const [delayOption, setDelayOption] = useState<DelayOption>(initialOption);
  const [minutesValue, setMinutesValue] = useState(initialMinutes);
  const [secondsValue, setSecondsValue] = useState(initialSeconds);
  const [localInventory, setLocalInventory] = useState<LocalInventoryState>({ status: 'idle' });
  const [showEditorActionOrder, setShowEditorActionOrder] = useState(false);
  const [isDraggingEditorAction, setIsDraggingEditorAction] = useState(false);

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

  const handleEditorActionMoveTo = (id: EditorActionID, destination: number) => {
    const current = preferences.editorActionOrder;
    const source = current.indexOf(id);
    if (source < 0 || source === destination || destination < 0 || destination >= current.length) return;
    const next = [...current];
    next.splice(source, 1);
    next.splice(destination, 0, id);
    updatePreferences({ editorActionOrder: next });
  };

  const handleExportNotes = async () => {
    try {
      Alert.alert(
        t('settings.dataManagement.export.title'),
        t('settings.dataManagement.export.description'),
        [
          { text: t('common.cancel'), style: 'cancel', onPress: triggerButtonHaptic },
          {
            text: t('common.export'),
            onPress: () => {
              triggerButtonHaptic();
              void exportNotesToMarkdown();
            },
          },
        ]
      );
    } catch (error) {
      Alert.alert(t('common.error'), t('settings.dataManagement.export.error'));
    }
  };

  const handleCloudSyncToggle = async () => {
    const nextEnabled = !preferences.iCloudSyncEnabled;
    const result = await setICloudSyncEnabled(nextEnabled);
    if (nextEnabled && !result) {
      const detail = useNotesStore.getState().cloudSync.lastError;
      Alert.alert(
        t('common.error'),
        detail
          ? `${t('settings.dataManagement.sync.error')}\n\n${detail}`
          : t('settings.dataManagement.sync.error'),
      );
    }
  };

  const handleLocalInventoryCheck = async () => {
    triggerButtonHaptic();
    if (Platform.OS !== 'ios') {
      setLocalInventory({ status: 'unavailable' });
      return;
    }

    setLocalInventory({ status: 'loading' });
    await new Promise((resolve) => setTimeout(resolve, 0));
    try {
      const result = ShuffleNoteCloudKitModule.localSQLiteInventory(DATABASE_NAME);
      setLocalInventory({ status: 'result', result });
    } catch {
      setLocalInventory({ status: 'error' });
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
      Alert.alert(t('common.error'), `${t('settings.dataManagement.export.error')}: ${getErrorMessage(error)}`);
    }
  };

  return (
    <ScrollView
      style={{ backgroundColor: colors.background }}
      contentContainerStyle={[
        styles.container,
        {
          backgroundColor: colors.background,
          paddingBottom: bottomContentInset > 0 ? bottomContentInset : SETTINGS_CONTAINER_PADDING,
        },
      ]}
      showsVerticalScrollIndicator={false}
      showsHorizontalScrollIndicator={false}
      scrollEnabled={!isDraggingEditorAction}
    >
      {showEditorActionOrder ? (
        <>
          <Pressable
            accessibilityRole="button"
            onPress={() => {
              triggerButtonHaptic();
              setIsDraggingEditorAction(false);
              setShowEditorActionOrder(false);
            }}
            style={styles.settingsSubpageHeader}
          >
            <Ionicons name="chevron-back" size={22} color={colors.text} />
            <Text style={[styles.settingsSubpageTitle, { color: colors.text }]}>{t('settings.editorActions.title')}</Text>
          </Pressable>
          <SettingsCard>
            <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.editorActions.description')}</Text>
            {preferences.editorActionOrder.map((id: EditorActionID, index: number) => (
              <EditorActionOrderRow
                key={id}
                actionID={id}
                index={index}
                totalCount={preferences.editorActionOrder.length}
                label={t(editorActionLabelKey(id))}
                handleLabel={t('settings.editorActions.dragHandle', { action: t(editorActionLabelKey(id)) })}
                onDragStateChange={setIsDraggingEditorAction}
                onMoveTo={(destination) => handleEditorActionMoveTo(id, destination)}
              />
            ))}
          </SettingsCard>
        </>
      ) : (
        <SettingsCard>
          <Pressable
            accessibilityRole="button"
            onPress={() => {
              triggerButtonHaptic();
              setShowEditorActionOrder(true);
            }}
            style={styles.settingsNavigationRow}
          >
            <View style={styles.settingsNavigationCopy}>
              <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.editorActions.title')}</Text>
              <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.editorActions.openDescription')}</Text>
            </View>
            <Ionicons name="chevron-forward" size={20} color={colors.mutedText} />
          </Pressable>
        </SettingsCard>
      )}

      {!showEditorActionOrder && <>
      <SettingsCard>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.language.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.language.description')}</Text>
        <View style={styles.unitRow}>
          {LANGUAGE_OPTIONS.map((value) => {
            const active = preferences.language === value;
            return (
              <SettingsOptionButton
                key={value}
                active={active}
                label={LANGUAGE_LABELS[value]}
                onPress={() => handleLanguageChange(value)}
              />
            );
          })}
        </View>
      </SettingsCard>

      <SettingsCard>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.dateFormat.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.dateFormat.description')}</Text>
        <View style={styles.unitRow}>
          {DATE_FORMAT_VALUES.map((value) => {
            const active = preferences.dateFormat === value;
            return (
              <SettingsOptionButton
                key={value}
                active={active}
                label={DATE_FORMAT_LABELS[value]}
                onPress={() => handleDateFormatChange(value)}
              />
            );
          })}
        </View>
      </SettingsCard>

      <SettingsCard>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.autoNewNote.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.autoNewNote.description')}</Text>

        <View style={styles.unitRow}>
          {DELAY_OPTIONS.map((option) => {
            const active = delayOption === option;
            return (
              <SettingsOptionButton
                key={option}
                active={active}
                label={t(`settings.delayOptions.${option}`)}
                onPress={() => handleOptionChange(option)}
              />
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
      </SettingsCard>

      <SettingsCard>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.theme.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.theme.description')}</Text>
        <View style={styles.unitRow}>
          {THEME_PREFERENCES.map((value) => {
            const active = preferences.themePreference === value;
            return (
              <SettingsOptionButton
                key={value}
                active={active}
                label={t(`settings.theme.${value}`)}
                onPress={() => handleThemePreferenceChange(value)}
              />
            );
          })}
        </View>
      </SettingsCard>

      <SettingsCard>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.writingBackground.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.writingBackground.description')}</Text>
        <View style={styles.colorGrid}>
          {writingColorOptions.map((color) => {
            const active = selectedWritingBackground === color;
            const checkColor = isColorDark(color) ? '#f8fafc' : '#0f172a';
            return (
              <GlassSurface
                key={color}
                colorScheme={mode}
                fallbackStyle={{ backgroundColor: color, borderColor: active ? colors.sidebarItemActiveBackground : colors.glassBorder }}
                glassEffectStyle="regular"
                isInteractive
                style={[
                  styles.colorSwatch,
                  { borderColor: active ? colors.sidebarItemActiveBackground : colors.glassBorder },
                ]}
                tintColor={color}
              >
                <Pressable
                  style={styles.colorSwatchButton}
                  onPress={() => {
                    triggerButtonHaptic();
                    handleBackgroundChange(color);
                  }}
                >
                  {active && <Text style={[styles.colorSwatchCheck, { color: checkColor }]}>✓</Text>}
                </Pressable>
              </GlassSurface>
            );
          })}
        </View>
      </SettingsCard>

      <SettingsCard>
        <Text style={[styles.cardTitle, { color: colors.text }]}>{t('settings.dataManagement.title')}</Text>
        <Text style={[styles.description, { color: colors.mutedText }]}>{t('settings.dataManagement.description')}</Text>

        <GlassSurface
          colorScheme={mode}
          fallbackStyle={{ backgroundColor: colors.glassControlFallback, borderColor: colors.glassBorder }}
          glassEffectStyle="regular"
          isInteractive
          style={[styles.actionButtonGlass, { borderColor: colors.glassBorder }]}
          tintColor={colors.glassTint}
        >
          <Pressable
            style={styles.actionButton}
            disabled={cloudSync.syncing}
            onPress={() => {
              if (cloudSync.syncing) {
                return;
              }
              triggerButtonHaptic();
              void handleCloudSyncToggle();
            }}
          >
            <Ionicons
              name={preferences.iCloudSyncEnabled ? 'cloud-done-outline' : 'cloud-upload-outline'}
              size={20}
              color={colors.text}
            />
            <View style={styles.actionButtonContent}>
              <Text style={[styles.actionButtonTitle, { color: colors.text }]}>
                {t('settings.dataManagement.sync.title')}
              </Text>
              <Text style={[styles.actionButtonSubtitle, { color: colors.mutedText }]}>
                {cloudSync.syncing
                  ? t('settings.dataManagement.sync.syncing')
                  : cloudSync.lastError ?? (preferences.iCloudSyncEnabled
                    ? t('settings.dataManagement.sync.enabledSubtitle')
                    : t('settings.dataManagement.sync.subtitle'))}
              </Text>
            </View>
            <View
              style={[
                styles.syncStatusPill,
                {
                  backgroundColor: preferences.iCloudSyncEnabled
                    ? colors.sidebarItemActiveBackground
                    : colors.glassControlFallback,
                  borderColor: preferences.iCloudSyncEnabled ? colors.sidebarItemActiveBackground : colors.glassBorder,
                },
              ]}
            >
              <Text
                style={[
                  styles.syncStatusText,
                  { color: preferences.iCloudSyncEnabled ? colors.sidebarTextActive : colors.mutedText },
                ]}
              >
                {preferences.iCloudSyncEnabled
                  ? t('settings.dataManagement.sync.enabled')
                  : t('settings.dataManagement.sync.disabled')}
              </Text>
            </View>
          </Pressable>
        </GlassSurface>

        <GlassSurface
          colorScheme={mode}
          fallbackStyle={{ backgroundColor: colors.glassControlFallback, borderColor: colors.glassBorder }}
          glassEffectStyle="regular"
          isInteractive
          style={[styles.actionButtonGlass, { borderColor: colors.glassBorder }]}
          tintColor={colors.glassTint}
        >
          <Pressable
            style={styles.actionButton}
            onPress={() => {
              triggerButtonHaptic();
              handleExportNotes();
            }}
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
        </GlassSurface>

        <GlassSurface
          colorScheme={mode}
          fallbackStyle={{ backgroundColor: colors.glassControlFallback, borderColor: colors.glassBorder }}
          glassEffectStyle="regular"
          isInteractive={localInventory.status !== 'loading'}
          style={[styles.actionButtonGlass, { borderColor: colors.glassBorder }]}
          tintColor={colors.glassTint}
        >
          <Pressable
            style={styles.actionButton}
            disabled={localInventory.status === 'loading'}
            onPress={() => {
              void handleLocalInventoryCheck();
            }}
          >
            <Ionicons name="document-text-outline" size={20} color={colors.text} />
            <View style={styles.actionButtonContent}>
              <Text
                style={[styles.actionButtonTitle, { color: colors.text }]}
              >
                {t('settings.dataManagement.localInventory.title')}
              </Text>
              <Text
                style={[styles.actionButtonSubtitle, { color: colors.mutedText }]}
              >
                {getLocalInventorySubtitle(localInventory, t)}
              </Text>
              {localInventory.status === 'result' && (
                <View style={styles.inventoryCountsRow}>
                  <Text
                    style={[styles.inventoryCountText, { color: colors.mutedText }]}
                  >
                    {t('settings.dataManagement.localInventory.liveCount', {
                      count: localInventory.result.liveCount ?? t('settings.dataManagement.localInventory.unknownCount'),
                    })}
                  </Text>
                  <Text
                    style={[styles.inventoryCountText, { color: colors.mutedText }]}
                  >
                    {t('settings.dataManagement.localInventory.tombstoneCount', {
                      count: localInventory.result.tombstoneCount ?? t('settings.dataManagement.localInventory.unknownCount'),
                    })}
                  </Text>
                </View>
              )}
            </View>
            <Ionicons name="search-outline" size={16} color={colors.mutedText} />
          </Pressable>
        </GlassSurface>
      </SettingsCard>
      </>}
    </ScrollView>
  );
};

const getLocalInventorySubtitle = (
  localInventory: LocalInventoryState,
  t: (key: string, params?: Record<string, string | number | undefined>) => string,
) => {
  switch (localInventory.status) {
    case 'idle':
      return t('settings.dataManagement.localInventory.subtitle');
    case 'loading':
      return t('settings.dataManagement.localInventory.loading');
    case 'result':
      return localInventory.result.success
        ? t(`settings.dataManagement.localInventory.completeness.${localInventory.result.completeness}`)
        : t('settings.dataManagement.localInventory.error');
    case 'error':
      return t('settings.dataManagement.localInventory.error');
    case 'unavailable':
      return t('settings.dataManagement.localInventory.unavailable');
  }
};

const styles = StyleSheet.create({
  container: {
    padding: SETTINGS_CONTAINER_PADDING,
    gap: 20,
  },
  editorActionRow: {
    minHeight: EDITOR_ACTION_ROW_HEIGHT,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  editorActionLabel: {
    fontSize: 15,
    fontWeight: '600',
  },
  editorActionDragHandle: {
    minWidth: 48,
    minHeight: 48,
    alignItems: 'center',
    justifyContent: 'center',
  },
  settingsNavigationRow: {
    minHeight: 64,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 16,
  },
  settingsNavigationCopy: {
    flex: 1,
    gap: 4,
  },
  settingsSubpageHeader: {
    minHeight: 44,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    marginBottom: -8,
  },
  settingsSubpageTitle: {
    fontSize: 20,
    fontWeight: '700',
  },
  card: {
    borderRadius: 20,
    padding: 20,
    borderWidth: 1,
    overflow: 'hidden',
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
    flexWrap: 'wrap',
    gap: 8,
  },
  unitOptionGlass: {
    flex: 1,
    minWidth: 72,
    borderRadius: 14,
    borderWidth: 1,
    overflow: 'hidden',
  },
  unitButton: {
    paddingVertical: 10,
    paddingHorizontal: 8,
    alignItems: 'center',
  },
  unitText: {
    width: '100%',
    fontWeight: '600',
    includeFontPadding: false,
    textAlign: 'center',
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
    borderWidth: 2,
    overflow: 'hidden',
  },
  colorSwatchButton: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  colorSwatchCheck: {
    fontWeight: '700',
  },
  actionButtonGlass: {
    borderRadius: 12,
    borderWidth: 1,
    overflow: 'hidden',
  },
  actionButton: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: 16,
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
  syncStatusPill: {
    borderRadius: 999,
    borderWidth: 1,
    paddingHorizontal: 10,
    paddingVertical: 5,
  },
  syncStatusText: {
    fontSize: 12,
    fontWeight: '700',
  },
  inventoryCountsRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: 10,
    marginTop: 8,
  },
  inventoryCountText: {
    fontSize: 12,
    fontWeight: '600',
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
