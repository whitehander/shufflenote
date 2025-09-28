import { useMemo } from 'react';
import { FlatList, StyleSheet, Text, View } from 'react-native';
import { formatDateTime } from '@/utils/datetime';
import { useNotesStore } from '@/store/useNotesStore';
import { useTheme } from '@/theme';

export const RankingScreen = () => {
  const notes = useNotesStore((state) => state.notes);
  const dateFormat = useNotesStore((state) => state.preferences.dateFormat);
  const { colors } = useTheme();

  const ranked = useMemo(() => {
    return [...notes].sort((a, b) => b.likeScore - a.likeScore || b.createdAt - a.createdAt);
  }, [notes]);

  return (
    <FlatList
      style={{ flex: 1, backgroundColor: colors.background }}
      data={ranked}
      contentContainerStyle={styles.list}
      keyExtractor={(item) => item.id}
      renderItem={({ item, index }) => (
        <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
          <View style={styles.header}>
            <Text style={[styles.rank, { color: colors.text }]}>#{index + 1}</Text>
            <Text style={[styles.likes, { color: colors.sidebarItemActiveBackground }]}>좋아요 {item.likeScore}</Text>
          </View>
          <Text style={[styles.content, { color: colors.text }]} numberOfLines={4}>
            {item.content}
          </Text>
          <Text style={[styles.meta, { color: colors.mutedText }]}>{formatDateTime(item.createdAt, dateFormat)}</Text>
        </View>
      )}
      ListEmptyComponent={
        <View style={styles.empty}>
          <Text style={[styles.emptyText, { color: colors.mutedText }]}>아직 좋아요를 받은 노트가 없습니다.</Text>
        </View>
      }
    />
  );
};

const styles = StyleSheet.create({
  list: {
    padding: 20,
    gap: 14,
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
  header: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    marginBottom: 8,
  },
  rank: {
    fontSize: 16,
    fontWeight: '700',
  },
  likes: {
    fontWeight: '600',
  },
  content: {
    fontSize: 16,
    marginBottom: 10,
  },
  meta: {
    fontSize: 12,
  },
  empty: {
    marginTop: 120,
    alignItems: 'center',
  },
});
