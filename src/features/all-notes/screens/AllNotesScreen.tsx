import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  Alert,
  Animated,
  Easing,
  FlatList,
  PanResponder,
  Platform,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  useWindowDimensions,
  View,
} from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { GlassSurface } from '@/components/GlassSurface';
import { getMarkdownPlainTextPreview, NoteContentText } from '@/components/NoteContentText';
import { formatDateTime } from '@/utils/datetime';
import { formatLikeScore } from '@/utils/likes';
import { useNotesStore } from '@/store/useNotesStore';
import { useTheme, type ThemeColors } from '@/theme';
import { useTranslation } from '@/i18n';
import { triggerButtonHaptic } from '@/utils/haptics';
import type { DateFormatOption, Note } from '@/types/note';

const SORT_OPTIONS = ['likes', 'recent', 'oldest', 'length'] as const;
const DESKTOP_BREAKPOINT = 900;
const MOBILE_CONTAINER_PADDING = 20;
const SWIPE_DELETE_WIDTH = 92;
const SWIPE_DELETE_COMMIT_THRESHOLD = 96;
const SWIPE_DELETE_COMMIT_RATIO = 0.38;
const SWIPE_EXIT_EXTRA_DISTANCE = 56;
const SWIPE_REVEAL_THRESHOLD = 46;
const RANK_ACCENT_COLORS = ['#f59e0b', '#64748b', '#b45309'] as const;

type SortKey = typeof SORT_OPTIONS[number];

interface AllNotesScreenProps {
  bottomContentInset?: number;
  onEditNote: (id: string) => void;
}

export const AllNotesScreen = ({ bottomContentInset = 0, onEditNote }: AllNotesScreenProps) => {
  const notes = useNotesStore((state) => state.notes);
  const deleteNote = useNotesStore((state) => state.deleteNote);
  const setLikeScore = useNotesStore((state) => state.setLikeScore);
  const updateNote = useNotesStore((state) => state.updateNote);
  const dateFormat = useNotesStore((state) => state.preferences.dateFormat);
  const [query, setQuery] = useState('');
  const [sortKey, setSortKey] = useState<SortKey>('likes');
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [draftContent, setDraftContent] = useState('');
  const [isSwipeActionActive, setIsSwipeActionActive] = useState(false);
  const { width } = useWindowDimensions();
  const { colors, mode } = useTheme();
  const { t } = useTranslation();
  const isDesktopLayout = width >= DESKTOP_BREAKPOINT;
  const mobileListBottomInset =
    bottomContentInset > 0 ? Math.max(bottomContentInset - MOBILE_CONTAINER_PADDING, 0) : 0;

  const filtered = useMemo(() => {
    const lower = query.trim().toLowerCase();
    const next = lower
      ? notes.filter((note) => note.content.toLowerCase().includes(lower))
      : notes;

    return [...next].sort((a, b) => {
      switch (sortKey) {
        case 'recent':
          return b.createdAt - a.createdAt;
        case 'oldest':
          return a.createdAt - b.createdAt;
        case 'likes':
          return b.likeScore - a.likeScore || b.createdAt - a.createdAt;
        case 'length':
          return b.characterCount - a.characterCount;
        default:
          return 0;
      }
    });
  }, [notes, query, sortKey]);

  const selectedNote = useMemo(
    () => notes.find((note) => note.id === selectedId) ?? filtered[0] ?? null,
    [filtered, notes, selectedId],
  );

  const draftCounts = useMemo(() => createCounts(draftContent), [draftContent]);
  const hasUnsavedChanges = Boolean(selectedNote && draftContent !== selectedNote.content);
  const isRankingSort = sortKey === 'likes';

  useEffect(() => {
    if (selectedId && notes.some((note) => note.id === selectedId)) {
      return;
    }
    setSelectedId(filtered[0]?.id ?? null);
  }, [filtered, notes, selectedId]);

  useEffect(() => {
    setDraftContent(selectedNote?.content ?? '');
  }, [selectedNote?.content, selectedNote?.id]);

  const saveDraft = useCallback(() => {
    if (!selectedNote || draftContent === selectedNote.content) {
      return;
    }
    updateNote(selectedNote.id, draftContent, draftCounts);
  }, [draftContent, draftCounts, selectedNote, updateNote]);

  const handleOpenNote = useCallback(
    (id: string) => {
      saveDraft();
      triggerButtonHaptic();
      onEditNote(id);
    },
    [onEditNote, saveDraft],
  );

  const handleDeleteNote = useCallback(
    (id: string) => {
      triggerButtonHaptic();
      deleteNote(id);
    },
    [deleteNote],
  );

  const handleDeleteSelected = useCallback(() => {
    if (!selectedNote) {
      return;
    }

    const remove = () => {
      triggerButtonHaptic();
      deleteNote(selectedNote.id);
    };

    if (Platform.OS === 'web' && typeof globalThis.confirm === 'function') {
      if (globalThis.confirm(t('allNotes.detail.deleteMessage'))) {
        remove();
      }
      return;
    }

    Alert.alert(t('allNotes.detail.deleteTitle'), t('allNotes.detail.deleteMessage'), [
      { text: t('common.cancel'), style: 'cancel' },
      { text: t('allNotes.detail.delete'), style: 'destructive', onPress: remove },
    ]);
  }, [deleteNote, selectedNote, t]);

  const handleLikeDelta = useCallback(
    (delta: number) => {
      if (!selectedNote) {
        return;
      }
      triggerButtonHaptic();
      setLikeScore(selectedNote.id, delta);
    },
    [selectedNote, setLikeScore],
  );

  const renderSortControls = () => (
    <View style={styles.sortRow}>
      {SORT_OPTIONS.map((option) => {
        const active = sortKey === option;
        return (
          <GlassSurface
            key={option}
            colorScheme={mode}
            fallbackStyle={{
              backgroundColor: active ? colors.sidebarItemActiveBackground : colors.glassControlFallback,
              borderColor: active ? colors.sidebarItemActiveBackground : colors.glassBorder,
            }}
            glassEffectStyle="regular"
            isInteractive
            style={[
              styles.sortChip,
              { borderColor: active ? colors.sidebarItemActiveBackground : colors.glassBorder },
            ]}
            tintColor={active ? colors.sidebarItemActiveBackground : colors.glassTint}
          >
            <Pressable
              style={styles.sortChipButton}
              onPress={() => {
                triggerButtonHaptic();
                setSortKey(option);
              }}
            >
              <Text style={[styles.sortChipText, { color: active ? colors.sidebarTextActive : colors.text }]}>
                {t(`allNotes.sort.${option}`)}
              </Text>
            </Pressable>
          </GlassSurface>
        );
      })}
    </View>
  );

  const getRankForIndex = (index: number) => (isRankingSort && index < 3 ? index + 1 : null);

  const renderMobileNote = ({ item, index }: { item: Note; index: number }) => (
    <SwipeableNoteCard
      colors={colors}
      dateFormat={dateFormat}
      note={item}
      onDelete={() => handleDeleteNote(item.id)}
      onPress={() => handleOpenNote(item.id)}
      onSwipeActionActiveChange={setIsSwipeActionActive}
      rank={getRankForIndex(index)}
      t={t}
    />
  );

  const renderDesktopNote = ({ item, index }: { item: Note; index: number }) => {
    const selected = selectedNote?.id === item.id;
    const rank = getRankForIndex(index);
    const rankAccent = getRankAccent(rank);
    return (
      <Pressable
        style={[
          styles.desktopNoteRow,
          {
            backgroundColor: selected ? colors.sidebarItemActiveBackground : colors.card,
            borderColor: selected ? colors.sidebarItemActiveBackground : rankAccent ?? colors.border,
          },
          rankAccent && !selected ? styles.rankedCard : null,
        ]}
        onLongPress={() => handleDeleteNote(item.id)}
        onPress={() => handleOpenNote(item.id)}
      >
        {rankAccent && <RankBadge accentColor={rankAccent} rank={rank} />}
        <NoteContentText
          content={item.content}
          fallback={t('allNotes.detail.emptyContent')}
          firstLineStyle={styles.previewFirstLine}
          restStyle={styles.previewRest}
          style={[styles.desktopNoteText, { color: selected ? colors.sidebarTextActive : colors.text }]}
          numberOfLines={2}
        />
        <View style={styles.desktopNoteMetaRow}>
          <Text style={[styles.desktopNoteMeta, { color: selected ? colors.sidebarTextActive : colors.mutedText }]}>
            {formatDateTime(item.createdAt, dateFormat)}
          </Text>
          <Text style={[styles.desktopNoteMeta, { color: selected ? colors.sidebarTextActive : colors.mutedText }]}>
            {formatLikeScore(item.likeScore)}
          </Text>
        </View>
      </Pressable>
    );
  };

  if (isDesktopLayout) {
    return (
      <View style={[styles.desktopContainer, { backgroundColor: colors.background }]}>
        <View style={styles.desktopHeader}>
          <View>
            <Text style={[styles.desktopTitle, { color: colors.text }]}>{t('allNotes.organizer.title')}</Text>
            <Text style={[styles.desktopSubtitle, { color: colors.mutedText }]}>
              {t('allNotes.organizer.subtitle', { count: notes.length })}
            </Text>
          </View>
          <View style={styles.summaryRow}>
            <SummaryItem
              label={t('allNotes.organizer.total')}
              value={notes.length}
              color={colors.text}
              mutedColor={colors.mutedText}
            />
            <SummaryItem
              label={t('allNotes.organizer.liked')}
              value={notes.filter((note) => note.likeScore > 0).length}
              color={colors.text}
              mutedColor={colors.mutedText}
            />
            <SummaryItem
              label={t('allNotes.organizer.words')}
              value={notes.reduce((total, note) => total + note.wordCount, 0)}
              color={colors.text}
              mutedColor={colors.mutedText}
            />
          </View>
        </View>

        <View style={styles.desktopBody}>
          <View style={[styles.desktopListPane, { borderColor: colors.border, backgroundColor: colors.surface }]}>
            <View style={styles.desktopSearchBlock}>
              <TextInput
                placeholder={t('allNotes.searchPlaceholder')}
                placeholderTextColor={colors.mutedText}
                style={[
                  styles.search,
                  { borderColor: colors.border, backgroundColor: colors.card, color: colors.text },
                ]}
                value={query}
                onChangeText={setQuery}
              />
              {renderSortControls()}
            </View>
            <FlatList
              data={filtered}
              keyExtractor={(item) => item.id}
              contentContainerStyle={styles.desktopList}
              renderItem={renderDesktopNote}
              showsVerticalScrollIndicator={false}
              ListEmptyComponent={
                <View style={styles.empty}>
                  <Text style={[styles.emptyText, { color: colors.mutedText }]}>{t('allNotes.empty')}</Text>
                </View>
              }
            />
          </View>

          <View style={[styles.detailPane, { borderColor: colors.border, backgroundColor: colors.surface }]}>
            {selectedNote ? (
              <>
                <View style={styles.detailToolbar}>
                  <View>
                    <Text style={[styles.detailEyebrow, { color: colors.mutedText }]}>
                      {formatDateTime(selectedNote.createdAt, dateFormat)}
                    </Text>
                    <Text style={[styles.detailTitle, { color: colors.text }]} numberOfLines={1}>
                      {getMarkdownPlainTextPreview(selectedNote.content, t('allNotes.detail.emptyContent'))}
                    </Text>
                  </View>
                  <View style={styles.detailActions}>
                    <IconAction
                      icon="remove"
                      onPress={() => handleLikeDelta(-1)}
                      borderColor={colors.border}
                      backgroundColor={colors.card}
                      iconColor={colors.text}
                    />
                    <Text style={[styles.detailLikeScore, { color: colors.text }]}>
                      {formatLikeScore(selectedNote.likeScore)}
                    </Text>
                    <IconAction
                      icon="add"
                      onPress={() => handleLikeDelta(1)}
                      borderColor={colors.border}
                      backgroundColor={colors.card}
                      iconColor={colors.text}
                    />
                    <IconAction
                      icon="trash-outline"
                      onPress={handleDeleteSelected}
                      borderColor={colors.border}
                      backgroundColor={colors.card}
                      iconColor="#dc2626"
                    />
                  </View>
                </View>

                <TextInput
                  style={[
                    styles.detailEditor,
                    { borderColor: colors.border, backgroundColor: colors.card, color: colors.text },
                  ]}
                  multiline
                  placeholder={t('writing.placeholder')}
                  placeholderTextColor={colors.mutedText}
                  value={draftContent}
                  onChangeText={setDraftContent}
                  onBlur={saveDraft}
                  textAlignVertical="top"
                />

                <View style={styles.detailFooter}>
                  <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={styles.metaChips}>
                    <MetaChip
                      label={t('allNotes.detail.updatedAt')}
                      value={formatDateTime(selectedNote.updatedAt, dateFormat)}
                      color={colors.text}
                      mutedColor={colors.mutedText}
                      borderColor={colors.border}
                    />
                    <MetaChip
                      label={t('allNotes.detail.characters')}
                      value={draftCounts.characters}
                      color={colors.text}
                      mutedColor={colors.mutedText}
                      borderColor={colors.border}
                    />
                    <MetaChip
                      label={t('allNotes.detail.words')}
                      value={draftCounts.words}
                      color={colors.text}
                      mutedColor={colors.mutedText}
                      borderColor={colors.border}
                    />
                  </ScrollView>
                  <Pressable
                    style={[
                      styles.saveButton,
                      {
                        backgroundColor: hasUnsavedChanges ? colors.sidebarItemActiveBackground : colors.card,
                        borderColor: hasUnsavedChanges ? colors.sidebarItemActiveBackground : colors.border,
                      },
                    ]}
                    onPress={() => {
                      triggerButtonHaptic();
                      saveDraft();
                    }}
                  >
                    <Ionicons
                      name={hasUnsavedChanges ? 'save-outline' : 'checkmark-circle-outline'}
                      size={18}
                      color={hasUnsavedChanges ? colors.sidebarTextActive : colors.mutedText}
                    />
                    <Text
                      style={[
                        styles.saveButtonText,
                        { color: hasUnsavedChanges ? colors.sidebarTextActive : colors.mutedText },
                      ]}
                    >
                      {hasUnsavedChanges ? t('allNotes.detail.save') : t('allNotes.detail.saved')}
                    </Text>
                  </Pressable>
                </View>
              </>
            ) : (
              <View style={styles.detailEmpty}>
                <Ionicons name="reader-outline" size={34} color={colors.mutedText} />
                <Text style={[styles.emptyText, { color: colors.mutedText }]}>{t('allNotes.organizer.empty')}</Text>
              </View>
            )}
          </View>
        </View>
      </View>
    );
  }

  return (
    <View style={[styles.container, { backgroundColor: colors.background }]}>
      <View style={styles.searchRow}>
        <TextInput
          placeholder={t('allNotes.searchPlaceholder')}
          placeholderTextColor={colors.mutedText}
          style={[styles.search, { borderColor: colors.border, backgroundColor: colors.surface, color: colors.text }]}
          value={query}
          onChangeText={setQuery}
        />
        {renderSortControls()}
      </View>

      <FlatList
        data={filtered}
        keyExtractor={(item) => item.id}
        contentContainerStyle={[
          styles.list,
          mobileListBottomInset > 0 ? { paddingBottom: mobileListBottomInset } : null,
        ]}
        scrollEnabled={!isSwipeActionActive}
        showsVerticalScrollIndicator={false}
        renderItem={renderMobileNote}
        ListEmptyComponent={
          <View style={styles.empty}>
            <Text style={[styles.emptyText, { color: colors.mutedText }]}>{t('allNotes.empty')}</Text>
          </View>
        }
      />
    </View>
  );
};

interface SummaryItemProps {
  label: string;
  value: number;
  color: string;
  mutedColor: string;
}

const SummaryItem = ({ label, value, color, mutedColor }: SummaryItemProps) => (
  <View style={styles.summaryItem}>
    <Text style={[styles.summaryValue, { color }]}>{value}</Text>
    <Text style={[styles.summaryLabel, { color: mutedColor }]}>{label}</Text>
  </View>
);

interface SwipeableNoteCardProps {
  colors: ThemeColors;
  dateFormat: DateFormatOption;
  note: Note;
  onDelete: () => void;
  onPress: () => void;
  onSwipeActionActiveChange: (isActive: boolean) => void;
  rank: number | null;
  t: ReturnType<typeof useTranslation>['t'];
}

const SwipeableNoteCard = ({
  colors,
  dateFormat,
  note,
  onDelete,
  onPress,
  onSwipeActionActiveChange,
  rank,
  t,
}: SwipeableNoteCardProps) => {
  const translateX = useRef(new Animated.Value(0)).current;
  const deletingRef = useRef(false);
  const openRef = useRef(false);
  const startXRef = useRef(0);
  const { width } = useWindowDimensions();
  const rankAccent = getRankAccent(rank);
  const swipeExitDistance = Math.max(
    width - MOBILE_CONTAINER_PADDING * 2 + SWIPE_EXIT_EXTRA_DISTANCE,
    SWIPE_DELETE_WIDTH,
  );
  const swipeDeleteCommitThreshold = Math.max(
    SWIPE_DELETE_COMMIT_THRESHOLD,
    swipeExitDistance * SWIPE_DELETE_COMMIT_RATIO,
  );

  const animateTo = useCallback(
    (value: number) => {
      openRef.current = value < 0;
      onSwipeActionActiveChange(openRef.current);
      Animated.spring(translateX, {
        toValue: value,
        tension: 180,
        friction: 18,
        useNativeDriver: true,
      }).start();
    },
    [onSwipeActionActiveChange, translateX],
  );

  const animateOffscreenAndDelete = useCallback(() => {
    if (deletingRef.current) {
      return;
    }
    deletingRef.current = true;
    openRef.current = true;
    onSwipeActionActiveChange(true);
    Animated.timing(translateX, {
      toValue: -swipeExitDistance,
      duration: 220,
      easing: Easing.out(Easing.cubic),
      useNativeDriver: true,
    }).start(({ finished }) => {
      onSwipeActionActiveChange(false);
      if (finished) {
        onDelete();
        return;
      }
      deletingRef.current = false;
    });
  }, [onDelete, onSwipeActionActiveChange, swipeExitDistance, translateX]);

  const handleDelete = useCallback(() => {
    animateOffscreenAndDelete();
  }, [animateOffscreenAndDelete]);

  const handlePress = useCallback(() => {
    if (openRef.current) {
      animateTo(0);
      return;
    }
    onPress();
  }, [animateTo, onPress]);

  useEffect(() => {
    return () => {
      onSwipeActionActiveChange(false);
    };
  }, [onSwipeActionActiveChange]);

  const panResponder = useMemo(
    () =>
      PanResponder.create({
        onMoveShouldSetPanResponder: (_, gesture) => {
          const isHorizontal = Math.abs(gesture.dx) > Math.abs(gesture.dy) * 1.2;
          return isHorizontal && (gesture.dx < -12 || (openRef.current && gesture.dx > 12));
        },
        onPanResponderGrant: () => {
          onSwipeActionActiveChange(true);
          startXRef.current = openRef.current ? -SWIPE_DELETE_WIDTH : 0;
          translateX.stopAnimation((value) => {
            startXRef.current = value;
          });
        },
        onPanResponderMove: (_, gesture) => {
          const next = Math.max(-swipeExitDistance, Math.min(0, startXRef.current + gesture.dx));
          translateX.setValue(next);
        },
        onPanResponderRelease: (_, gesture) => {
          const next = Math.max(-swipeExitDistance, Math.min(0, startXRef.current + gesture.dx));
          if (next <= -swipeDeleteCommitThreshold) {
            animateOffscreenAndDelete();
            return;
          }
          animateTo(next <= -SWIPE_REVEAL_THRESHOLD ? -SWIPE_DELETE_WIDTH : 0);
        },
        onPanResponderTerminate: () => {
          animateTo(openRef.current ? -SWIPE_DELETE_WIDTH : 0);
        },
      }),
    [
      animateOffscreenAndDelete,
      animateTo,
      onSwipeActionActiveChange,
      swipeDeleteCommitThreshold,
      swipeExitDistance,
      translateX,
    ],
  );

  return (
    <View style={styles.swipeRow}>
      <View style={styles.swipeActionPane}>
        <Pressable style={styles.swipeDeleteButton} onPress={handleDelete}>
          <Ionicons name="trash-outline" size={20} color="#fff" />
          <Text style={styles.swipeDeleteText}>{t('allNotes.detail.delete')}</Text>
        </Pressable>
      </View>

      <Animated.View style={{ transform: [{ translateX }] }} {...panResponder.panHandlers}>
        <Pressable
          delayLongPress={450}
          onLongPress={handleDelete}
          onPress={handlePress}
          style={[
            styles.card,
            { backgroundColor: colors.card, shadowColor: colors.iconShadow },
            rankAccent ? styles.rankedCard : null,
            rankAccent ? { borderColor: rankAccent } : null,
          ]}
        >
          {rankAccent && <RankBadge accentColor={rankAccent} rank={rank} />}
          <NoteContentText
            content={note.content}
            fallback={t('allNotes.detail.emptyContent')}
            firstLineStyle={styles.previewFirstLine}
            numberOfLines={3}
            restStyle={styles.previewRest}
            style={[styles.content, { color: colors.text }]}
          />
          <View style={styles.metaRow}>
            <Text style={[styles.meta, { color: colors.mutedText }]}>{formatDateTime(note.createdAt, dateFormat)}</Text>
            <Text style={[styles.meta, { color: colors.mutedText }]}>{formatLikeScore(note.likeScore)}</Text>
          </View>
        </Pressable>
      </Animated.View>
    </View>
  );
};

interface MetaChipProps {
  label: string;
  value: string | number;
  color: string;
  mutedColor: string;
  borderColor: string;
}

const MetaChip = ({ label, value, color, mutedColor, borderColor }: MetaChipProps) => (
  <View style={[styles.metaChip, { borderColor }]}>
    <Text style={[styles.metaChipLabel, { color: mutedColor }]}>{label}</Text>
    <Text style={[styles.metaChipValue, { color }]}>{value}</Text>
  </View>
);

interface IconActionProps {
  icon: keyof typeof Ionicons.glyphMap;
  onPress: () => void;
  borderColor: string;
  backgroundColor: string;
  iconColor: string;
}

const IconAction = ({ icon, onPress, borderColor, backgroundColor, iconColor }: IconActionProps) => (
  <Pressable style={[styles.iconAction, { borderColor, backgroundColor }]} onPress={onPress}>
    <Ionicons name={icon} size={18} color={iconColor} />
  </Pressable>
);

const getRankAccent = (rank: number | null) => {
  if (!rank || rank > RANK_ACCENT_COLORS.length) {
    return null;
  }
  return RANK_ACCENT_COLORS[rank - 1];
};

const RankBadge = ({ accentColor, rank }: { accentColor: string; rank: number | null }) => {
  if (!rank) {
    return null;
  }

  return (
    <View style={[styles.rankBadge, { backgroundColor: accentColor }]}>
      <Text style={styles.rankBadgeText}>#{rank}</Text>
    </View>
  );
};

const createCounts = (content: string) => {
  const trimmed = content.trim();
  return {
    characters: content.length,
    words: trimmed.length === 0 ? 0 : trimmed.split(/\s+/).filter(Boolean).length,
  };
};

const styles = StyleSheet.create({
  container: {
    flex: 1,
    padding: MOBILE_CONTAINER_PADDING,
  },
  searchRow: {
    marginBottom: 16,
    gap: 12,
  },
  search: {
    borderRadius: 12,
    borderWidth: 1,
    paddingHorizontal: 16,
    paddingVertical: 12,
    fontSize: 15,
  },
  sortRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: 8,
  },
  sortChip: {
    borderRadius: 20,
    borderWidth: 1,
    overflow: 'hidden',
  },
  sortChipButton: {
    paddingHorizontal: 12,
    paddingVertical: 6,
  },
  sortChipText: {
    fontWeight: '600',
  },
  list: {
    gap: 12,
  },
  swipeRow: {
    position: 'relative',
    borderRadius: 16,
    overflow: 'hidden',
  },
  swipeActionPane: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    bottom: 0,
    alignItems: 'flex-end',
    backgroundColor: '#dc2626',
    borderRadius: 16,
    overflow: 'hidden',
  },
  swipeDeleteButton: {
    width: '100%',
    height: '100%',
    alignItems: 'flex-end',
    justifyContent: 'center',
    gap: 4,
    paddingRight: 24,
  },
  swipeDeleteText: {
    color: '#fff',
    fontSize: 12,
    fontWeight: '800',
  },
  card: {
    borderRadius: 16,
    padding: 18,
    shadowColor: '#000',
    shadowOpacity: 0.04,
    shadowOffset: { width: 0, height: 4 },
    shadowRadius: 10,
    elevation: 2,
  },
  rankedCard: {
    borderWidth: 1.5,
  },
  rankBadge: {
    alignSelf: 'flex-start',
    borderRadius: 999,
    marginBottom: 12,
    minWidth: 46,
    paddingHorizontal: 12,
    paddingVertical: 6,
  },
  rankBadgeText: {
    color: '#fff',
    fontSize: 13,
    fontWeight: '900',
    textAlign: 'center',
  },
  content: {
    fontSize: 16,
    lineHeight: 23,
    marginBottom: 12,
  },
  previewFirstLine: {
    fontSize: 18,
    lineHeight: 25,
    fontWeight: '800',
  },
  previewRest: {
    fontSize: 16,
    lineHeight: 23,
    fontWeight: '400',
  },
  metaRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
  },
  meta: {
    fontSize: 12,
  },
  empty: {
    marginTop: 120,
    alignItems: 'center',
  },
  emptyText: {
    fontSize: 14,
    fontWeight: '500',
    textAlign: 'center',
  },
  desktopContainer: {
    flex: 1,
    padding: 24,
    gap: 18,
  },
  desktopHeader: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    gap: 24,
  },
  desktopTitle: {
    fontSize: 24,
    fontWeight: '800',
  },
  desktopSubtitle: {
    fontSize: 13,
    fontWeight: '600',
    marginTop: 4,
  },
  summaryRow: {
    flexDirection: 'row',
    gap: 10,
  },
  summaryItem: {
    minWidth: 96,
    alignItems: 'flex-end',
  },
  summaryValue: {
    fontSize: 22,
    fontWeight: '800',
  },
  summaryLabel: {
    fontSize: 12,
    fontWeight: '700',
  },
  desktopBody: {
    flex: 1,
    flexDirection: 'row',
    gap: 16,
    minHeight: 0,
  },
  desktopListPane: {
    width: 360,
    borderWidth: 1,
    borderRadius: 8,
    padding: 14,
    gap: 12,
  },
  desktopSearchBlock: {
    gap: 10,
  },
  desktopList: {
    gap: 8,
    paddingBottom: 8,
  },
  desktopNoteRow: {
    borderWidth: 1,
    borderRadius: 8,
    paddingHorizontal: 14,
    paddingVertical: 12,
    gap: 10,
  },
  desktopNoteText: {
    fontSize: 14,
    fontWeight: '700',
    lineHeight: 20,
  },
  desktopNoteMetaRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    gap: 10,
  },
  desktopNoteMeta: {
    fontSize: 11,
    fontWeight: '700',
  },
  detailPane: {
    flex: 1,
    borderWidth: 1,
    borderRadius: 8,
    padding: 18,
    gap: 16,
    minWidth: 0,
  },
  detailToolbar: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 16,
  },
  detailEyebrow: {
    fontSize: 12,
    fontWeight: '700',
  },
  detailTitle: {
    fontSize: 20,
    fontWeight: '800',
    marginTop: 4,
  },
  detailActions: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
  },
  detailLikeScore: {
    minWidth: 64,
    textAlign: 'center',
    fontSize: 13,
    fontWeight: '800',
  },
  iconAction: {
    width: 36,
    height: 36,
    borderRadius: 8,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  detailEditor: {
    flex: 1,
    minHeight: 320,
    borderWidth: 1,
    borderRadius: 8,
    paddingHorizontal: 18,
    paddingVertical: 16,
    fontSize: 16,
    lineHeight: 24,
  },
  detailFooter: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 14,
  },
  metaChips: {
    gap: 8,
  },
  metaChip: {
    borderWidth: 1,
    borderRadius: 8,
    paddingHorizontal: 12,
    paddingVertical: 8,
    gap: 2,
  },
  metaChipLabel: {
    fontSize: 11,
    fontWeight: '700',
  },
  metaChipValue: {
    fontSize: 13,
    fontWeight: '800',
  },
  saveButton: {
    height: 40,
    minWidth: 116,
    borderRadius: 8,
    borderWidth: 1,
    paddingHorizontal: 14,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 8,
  },
  saveButtonText: {
    fontSize: 13,
    fontWeight: '800',
  },
  detailEmpty: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 12,
  },
});
