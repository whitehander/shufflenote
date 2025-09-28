import { useMemo, useState } from 'react';
import { FlatList, StyleSheet, Text, TextInput, View } from 'react-native';
import { formatDateTime } from '@/utils/datetime';
import { useNotesStore } from '@/store/useNotesStore';
import { useTheme } from '@/theme';

const SORT_OPTIONS = [
  { key: 'recent', label: '최신순' },
  { key: 'oldest', label: '오래된순' },
  { key: 'likes', label: '좋아요순' },
  { key: 'length', label: '길이순' },
] as const;

type SortKey = typeof SORT_OPTIONS[number]['key'];

export const AllNotesScreen = () => {
  const notes = useNotesStore((state) => state.notes);
  const dateFormat = useNotesStore((state) => state.preferences.dateFormat);
  const [query, setQuery] = useState('');
  const [sortKey, setSortKey] = useState<SortKey>('recent');
  const { colors } = useTheme();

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
          placeholder="검색"
          placeholderTextColor={colors.mutedText}
          style={[styles.search, { borderColor: colors.border, backgroundColor: colors.surface, color: colors.text }]}
          value={query}
          onChangeText={setQuery}
        />
        <View style={styles.sortRow}>
          {SORT_OPTIONS.map((option) => (
            <Text
              key={option.key}
              style={[
                styles.sortChip,
                { backgroundColor: colors.surface, color: colors.text },
                sortKey === option.key && { backgroundColor: colors.sidebarItemActiveBackground, color: colors.sidebarTextActive },
              ]}
              onPress={() => setSortKey(option.key)}
            >
              {option.label}
            </Text>
          ))}
        </View>
      </View>

      <FlatList
        data={filtered}
        keyExtractor={(item) => item.id}
        contentContainerStyle={styles.list}
        renderItem={({ item }) => (
          <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
            <Text style={[styles.content, { color: colors.text }]} numberOfLines={3}>
              {item.content}
            </Text>
            <View style={styles.metaRow}>
              <Text style={[styles.meta, { color: colors.mutedText }]}>{formatDateTime(item.createdAt, dateFormat)}</Text>
              <Text style={[styles.meta, { color: colors.mutedText }]}>좋아요 {item.likeScore}</Text>
            </View>
          </View>
        )}
        ListEmptyComponent={
          <View style={styles.empty}>
            <Text style={[styles.emptyText, { color: colors.mutedText }]}>저장된 노트가 없습니다.</Text>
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
    paddingHorizontal: 12,
    paddingVertical: 6,
    borderRadius: 20,
    overflow: 'hidden',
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
