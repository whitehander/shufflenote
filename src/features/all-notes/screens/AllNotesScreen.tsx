import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  Alert,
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
import { formatDateTime } from '@/utils/datetime';
import { formatLikeScore } from '@/utils/likes';
import { useNotesStore } from '@/store/useNotesStore';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';
import { triggerButtonHaptic } from '@/utils/haptics';
import type { Note, NoteMailbox } from '@/types/note';

const SORT_OPTIONS = ['recent', 'oldest', 'likes', 'length'] as const;
const DESKTOP_BREAKPOINT = 900;
const MAILBOX_OPTIONS: Array<{ key: NoteMailbox; icon: keyof typeof Ionicons.glyphMap }> = [
  { key: 'inbox', icon: 'mail-outline' },
  { key: 'archive', icon: 'archive-outline' },
  { key: 'trash', icon: 'trash-outline' },
];

type SortKey = typeof SORT_OPTIONS[number];

export const AllNotesScreen = () => {
  const notes = useNotesStore((state) => state.notes);
  const deleteNote = useNotesStore((state) => state.deleteNote);
  const permanentlyDeleteNote = useNotesStore((state) => state.permanentlyDeleteNote);
  const moveNote = useNotesStore((state) => state.moveNote);
  const setLikeScore = useNotesStore((state) => state.setLikeScore);
  const updateNote = useNotesStore((state) => state.updateNote);
  const dateFormat = useNotesStore((state) => state.preferences.dateFormat);
  const [query, setQuery] = useState('');
  const [sortKey, setSortKey] = useState<SortKey>('recent');
  const [activeMailbox, setActiveMailbox] = useState<NoteMailbox>('inbox');
  const [draggingNoteId, setDraggingNoteId] = useState<string | null>(null);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [draftContent, setDraftContent] = useState('');
  const { width } = useWindowDimensions();
  const { colors, mode } = useTheme();
  const { t } = useTranslation();
  const isDesktopLayout = width >= DESKTOP_BREAKPOINT;

  const mailboxCounts = useMemo(
    () => notes.reduce<Record<NoteMailbox, number>>((counts, note) => {
      counts[note.mailbox] += 1;
      return counts;
    }, { inbox: 0, archive: 0, trash: 0 }),
    [notes],
  );

  const filtered = useMemo(() => {
    const lower = query.trim().toLowerCase();
    const mailboxNotes = notes.filter((note) => note.mailbox === activeMailbox);
    const next = lower
      ? mailboxNotes.filter((note) => note.content.toLowerCase().includes(lower))
      : mailboxNotes;

    return [...next].sort((a, b) => {
      switch (sortKey) {
        case 'recent':
          return b.createdAt - a.createdAt;
        case 'oldest':
          return a.createdAt - b.createdAt;
        case 'likes':
          return b.likeScore - a.likeScore;
        case 'length':
          return b.characterCount - a.characterCount;
        default:
          return 0;
      }
    });
  }, [activeMailbox, notes, query, sortKey]);

  const selectedNote = useMemo(
    () => filtered.find((note) => note.id === selectedId) ?? filtered[0] ?? null,
    [filtered, selectedId],
  );

  const draftCounts = useMemo(() => createCounts(draftContent), [draftContent]);
  const hasUnsavedChanges = Boolean(selectedNote && draftContent !== selectedNote.content);

  useEffect(() => {
    if (selectedId && filtered.some((note) => note.id === selectedId)) {
      return;
    }
    setSelectedId(filtered[0]?.id ?? null);
  }, [filtered, selectedId]);

  useEffect(() => {
    setDraftContent(selectedNote?.content ?? '');
  }, [selectedNote?.content, selectedNote?.id]);

  const saveDraft = useCallback(() => {
    if (!selectedNote || draftContent === selectedNote.content) {
      return;
    }
    updateNote(selectedNote.id, draftContent, draftCounts);
  }, [draftContent, draftCounts, selectedNote, updateNote]);

  const handleSelectNote = useCallback(
    (id: string) => {
      saveDraft();
      triggerButtonHaptic();
      setSelectedId(id);
    },
    [saveDraft],
  );

  const handleDeleteSelected = useCallback(() => {
    if (!selectedNote) {
      return;
    }

    const remove = () => {
      triggerButtonHaptic();
      if (selectedNote.mailbox === 'trash') {
        permanentlyDeleteNote(selectedNote.id);
      } else {
        deleteNote(selectedNote.id);
      }
    };

    if (Platform.OS === 'web' && typeof globalThis.confirm === 'function') {
      if (globalThis.confirm(t(selectedNote.mailbox === 'trash' ? 'allNotes.detail.permanentDeleteMessage' : 'allNotes.detail.deleteMessage'))) {
        remove();
      }
      return;
    }

    Alert.alert(
      t(selectedNote.mailbox === 'trash' ? 'allNotes.detail.permanentDeleteTitle' : 'allNotes.detail.deleteTitle'),
      t(selectedNote.mailbox === 'trash' ? 'allNotes.detail.permanentDeleteMessage' : 'allNotes.detail.deleteMessage'),
      [
      { text: t('common.cancel'), style: 'cancel' },
      {
        text: t(selectedNote.mailbox === 'trash' ? 'allNotes.detail.permanentDelete' : 'allNotes.detail.delete'),
        style: 'destructive',
        onPress: remove,
      },
    ]);
  }, [deleteNote, permanentlyDeleteNote, selectedNote, t]);

  const handleMoveSelected = useCallback(
    (mailbox: NoteMailbox) => {
      if (!selectedNote || selectedNote.mailbox === mailbox) {
        return;
      }
      triggerButtonHaptic();
      moveNote(selectedNote.id, mailbox);
    },
    [moveNote, selectedNote],
  );

  const handleDropNote = useCallback(
    (id: string, mailbox: NoteMailbox) => {
      const note = notes.find((candidate) => candidate.id === id);
      if (!note || note.mailbox === mailbox) {
        return;
      }
      triggerButtonHaptic();
      moveNote(id, mailbox);
    },
    [moveNote, notes],
  );

  const mailboxFromDropPoint = useCallback(
    (moveX: number, moveY: number): NoteMailbox | null => {
      if (moveY > 170) {
        return null;
      }
      const third = width / MAILBOX_OPTIONS.length;
      const index = Math.min(MAILBOX_OPTIONS.length - 1, Math.max(0, Math.floor(moveX / third)));
      return MAILBOX_OPTIONS[index]?.key ?? null;
    },
    [width],
  );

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

  const renderMailboxControls = () => (
    <View style={styles.mailboxRow}>
      {MAILBOX_OPTIONS.map((mailbox) => {
        const active = activeMailbox === mailbox.key;
        const count = mailboxCounts[mailbox.key];
        return (
          <Pressable
            key={mailbox.key}
            style={[
              styles.mailboxButton,
              {
                backgroundColor: active ? colors.sidebarItemActiveBackground : colors.card,
                borderColor: draggingNoteId ? colors.sidebarItemActiveBackground : active ? colors.sidebarItemActiveBackground : colors.border,
              },
            ]}
            onPress={() => {
              triggerButtonHaptic();
              setActiveMailbox(mailbox.key);
            }}
          >
            <Ionicons
              name={mailbox.icon}
              size={20}
              color={active ? colors.sidebarTextActive : colors.text}
            />
            <Text style={[styles.mailboxCount, { color: active ? colors.sidebarTextActive : colors.mutedText }]}>
              {count}
            </Text>
          </Pressable>
        );
      })}
    </View>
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

  const renderMobileNote = ({ item }: { item: Note }) => {
    const dragging = draggingNoteId === item.id;
    const panResponder = PanResponder.create({
      onMoveShouldSetPanResponder: () => dragging,
      onPanResponderRelease: (_, gesture) => {
        const targetMailbox = mailboxFromDropPoint(gesture.moveX, gesture.moveY);
        if (targetMailbox) {
          handleDropNote(item.id, targetMailbox);
        }
        setDraggingNoteId(null);
      },
      onPanResponderTerminate: () => {
        setDraggingNoteId(null);
      },
    });

    return (
      <View {...panResponder.panHandlers}>
        <Pressable
          style={[
            styles.card,
            {
              backgroundColor: colors.card,
              shadowColor: colors.iconShadow,
              borderColor: dragging ? colors.sidebarItemActiveBackground : 'transparent',
              opacity: dragging ? 0.82 : 1,
            },
          ]}
          onLongPress={() => {
            triggerButtonHaptic();
            setDraggingNoteId(item.id);
          }}
          delayLongPress={220}
        >
          <Text style={[styles.content, { color: colors.text }]} numberOfLines={3}>
            {item.content || t('allNotes.detail.emptyContent')}
          </Text>
          <View style={styles.metaRow}>
            <Text style={[styles.meta, { color: colors.mutedText }]}>{formatDateTime(item.createdAt, dateFormat)}</Text>
            <Text style={[styles.meta, { color: colors.mutedText }]}>{formatLikeScore(item.likeScore)}</Text>
          </View>
        </Pressable>
      </View>
    );
  };

  const renderDesktopNote = ({ item }: { item: Note }) => {
    const selected = selectedNote?.id === item.id;
    return (
      <Pressable
        style={[
          styles.desktopNoteRow,
          {
            backgroundColor: selected ? colors.sidebarItemActiveBackground : colors.card,
            borderColor: selected ? colors.sidebarItemActiveBackground : colors.border,
          },
        ]}
        onPress={() => handleSelectNote(item.id)}
      >
        <Text
          style={[styles.desktopNoteText, { color: selected ? colors.sidebarTextActive : colors.text }]}
          numberOfLines={2}
        >
          {item.content || t('allNotes.detail.emptyContent')}
        </Text>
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
              {t('allNotes.organizer.subtitle', { count: filtered.length })}
            </Text>
          </View>
          <View style={styles.summaryRow}>
            <SummaryItem
              label={t('allNotes.organizer.total')}
              value={filtered.length}
              color={colors.text}
              mutedColor={colors.mutedText}
            />
            <SummaryItem
              label={t('allNotes.organizer.liked')}
              value={filtered.filter((note) => note.likeScore > 0).length}
              color={colors.text}
              mutedColor={colors.mutedText}
            />
            <SummaryItem
              label={t('allNotes.organizer.words')}
              value={filtered.reduce((total, note) => total + note.wordCount, 0)}
              color={colors.text}
              mutedColor={colors.mutedText}
            />
          </View>
        </View>

        <View style={styles.desktopBody}>
          <View style={[styles.desktopListPane, { borderColor: colors.border, backgroundColor: colors.surface }]}>
            <View style={styles.desktopSearchBlock}>
              {renderMailboxControls()}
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
                      {selectedNote.content.split('\n').find(Boolean) || t('allNotes.detail.emptyContent')}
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
                    {selectedNote.mailbox === 'inbox' ? (
                      <IconAction
                        icon="archive-outline"
                        onPress={() => handleMoveSelected('archive')}
                        borderColor={colors.border}
                        backgroundColor={colors.card}
                        iconColor={colors.text}
                      />
                    ) : (
                      <IconAction
                        icon="mail-outline"
                        onPress={() => handleMoveSelected('inbox')}
                        borderColor={colors.border}
                        backgroundColor={colors.card}
                        iconColor={colors.text}
                      />
                    )}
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
        {renderMailboxControls()}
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
        contentContainerStyle={styles.list}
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
    padding: 20,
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
  mailboxRow: {
    flexDirection: 'row',
    gap: 8,
  },
  mailboxButton: {
    flex: 1,
    minHeight: 44,
    borderRadius: 12,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    flexDirection: 'row',
    gap: 6,
  },
  mailboxCount: {
    fontSize: 12,
    fontWeight: '800',
  },
  list: {
    gap: 12,
  },
  card: {
    borderRadius: 16,
    borderWidth: 1,
    padding: 18,
    shadowColor: '#000',
    shadowOpacity: 0.04,
    shadowOffset: { width: 0, height: 4 },
    shadowRadius: 10,
    elevation: 2,
  },
  content: {
    fontSize: 16,
    marginBottom: 12,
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
