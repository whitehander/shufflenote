import { useMemo, useState } from 'react';
import { FlatList, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';
import { GlassSurface } from '@/components/GlassSurface';
import { formatDateTime } from '@/utils/datetime';
import { formatLikeScore } from '@/utils/likes';
import { useNotesStore } from '@/store/useNotesStore';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';
import { triggerButtonHaptic } from '@/utils/haptics';

const SORT_OPTIONS = ['recent', 'oldest', 'likes', 'length'] as const;

type SortKey = typeof SORT_OPTIONS[number];

export const AllNotesScreen = () => {
  const notes = useNotesStore((state) => state.notes);
  const dateFormat = useNotesStore((state) => state.preferences.dateFormat);
  const [query, setQuery] = useState('');
  const [sortKey, setSortKey] = useState<SortKey>('recent');
  const { colors, mode } = useTheme();
  const { t } = useTranslation();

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
          return b.likeScore - a.likeScore;
        case 'length':
          return b.characterCount - a.characterCount;
        default:
          return 0;
      }
    });
  }, [notes, query, sortKey]);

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
      </View>

      <FlatList
        data={filtered}
        keyExtractor={(item) => item.id}
        contentContainerStyle={styles.list}
        showsVerticalScrollIndicator={false}
        renderItem={({ item }) => (
          <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
            <Text style={[styles.content, { color: colors.text }]} numberOfLines={3}>
              {item.content}
            </Text>
            <View style={styles.metaRow}>
              <Text style={[styles.meta, { color: colors.mutedText }]}>{formatDateTime(item.createdAt, dateFormat)}</Text>
              <Text style={[styles.meta, { color: colors.mutedText }]}>{formatLikeScore(item.likeScore)}</Text>
            </View>
          </View>
        )}
        ListEmptyComponent={
          <View style={styles.empty}>
            <Text style={[styles.emptyText, { color: colors.mutedText }]}>{t('allNotes.empty')}</Text>
          </View>
        }
      />
    </View>
  );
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
  card: {
    borderRadius: 16,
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
  },
});
