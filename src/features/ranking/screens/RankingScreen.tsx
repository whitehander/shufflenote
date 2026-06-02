import { useMemo } from 'react';
import { FlatList, StyleSheet, Text, View } from 'react-native';
import { NoteContentText } from '@/components/NoteContentText';
import { formatDateTime } from '@/utils/datetime';
import { formatLikeScore } from '@/utils/likes';
import { useNotesStore } from '@/store/useNotesStore';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';

interface RankingScreenProps {
  bottomContentInset?: number;
}

export const RankingScreen = ({ bottomContentInset = 0 }: RankingScreenProps) => {
  const notes = useNotesStore((state) => state.notes);
  const dateFormat = useNotesStore((state) => state.preferences.dateFormat);
  const { t } = useTranslation();
  const { colors } = useTheme();

  const ranked = useMemo(() => {
    return [...notes].sort((a, b) => b.likeScore - a.likeScore || b.createdAt - a.createdAt);
  }, [notes]);

  return (
    <FlatList
      style={{ flex: 1, backgroundColor: colors.background }}
      data={ranked}
      contentContainerStyle={[
        styles.list,
        bottomContentInset > 0 ? { paddingBottom: bottomContentInset } : null,
      ]}
      keyExtractor={(item) => item.id}
      showsVerticalScrollIndicator={false}
      renderItem={({ item, index }) => (
        <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
          <View style={styles.header}>
            <Text style={[styles.rank, { color: colors.text }]}>#{index + 1}</Text>
            <Text style={[styles.likes, { color: colors.sidebarItemActiveBackground }]}>
              {formatLikeScore(item.likeScore)}
            </Text>
          </View>
          <NoteContentText
            content={item.content}
            firstLineStyle={styles.previewFirstLine}
            numberOfLines={4}
            restStyle={styles.previewRest}
            style={[styles.content, { color: colors.text }]}
          />
          <Text style={[styles.meta, { color: colors.mutedText }]}>{formatDateTime(item.createdAt, dateFormat)}</Text>
        </View>
      )}
      ListEmptyComponent={
        <View style={styles.empty}>
          <Text style={[styles.emptyText, { color: colors.mutedText }]}>{t('ranking.empty')}</Text>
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
    lineHeight: 23,
    marginBottom: 10,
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
