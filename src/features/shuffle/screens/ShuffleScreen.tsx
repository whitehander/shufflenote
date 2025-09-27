import { useEffect, useMemo, useState } from 'react';
import { ActivityIndicator, StyleSheet, Text, TouchableOpacity, View } from 'react-native';
import { useNotesStore } from '@/store/useNotesStore';
import { distanceInMeters, getCurrentPosition } from '@/services/location';
import { useTheme } from '@/theme';

const SWIPE_ACTIONS = [
  { key: 'like', label: '좋아요 +1', delta: 1, color: '#f43f5e' },
  { key: 'dislike', label: '싫어요 -1', delta: -1, color: '#6b7280' },
  { key: 'skip', label: '스킵', delta: 0, color: '#2563eb' },
  { key: 'back', label: '이전 노트', delta: 0, color: '#f97316' },
] as const;

type SwipeKey = typeof SWIPE_ACTIONS[number]['key'];

export const ShuffleScreen = () => {
  const notes = useNotesStore((state) => state.notes);
  const setLikeScore = useNotesStore((state) => state.setLikeScore);
  const preferences = useNotesStore((state) => state.preferences);
  const { colors } = useTheme();

  const [index, setIndex] = useState(0);
  const [history, setHistory] = useState<string[]>([]);
  const [coords, setCoords] = useState<{ latitude: number; longitude: number } | null>(null);
  const [loading, setLoading] = useState(false);
  const [useProximity, setUseProximity] = useState(false);

  useEffect(() => {
    if (!useProximity) {
      return;
    }
    setLoading(true);
    getCurrentPosition()
      .then((position) => {
        setCoords(position);
      })
      .finally(() => setLoading(false));
  }, [useProximity]);

  const shuffledNotes = useMemo(() => {
    const source = [...notes];
    const filtered = useProximity && coords
      ? source.filter((note) => {
          if (note.latitude == null || note.longitude == null) {
            return false;
          }
          return (
            distanceInMeters(coords, { latitude: note.latitude, longitude: note.longitude }) <=
            preferences.locationFilterRadius
          );
        })
      : source;

    return filtered.sort((a, b) => (a.createdAt < b.createdAt ? 1 : -1));
  }, [notes, useProximity, coords, preferences.locationFilterRadius]);

  useEffect(() => {
    setIndex(0);
    setHistory([]);
  }, [useProximity, notes]);

  const current = shuffledNotes[index];
  const remaining = Math.max(shuffledNotes.length - index - 1, 0);

  const handleAction = (key: SwipeKey) => {
    if (!current) {
      if (key === 'back' && history.length > 0) {
        const previousId = history.at(-1);
        if (!previousId) return;
        const previousIndex = shuffledNotes.findIndex((note) => note.id === previousId);
        if (previousIndex !== -1) {
          setIndex(previousIndex);
          setHistory((list) => list.slice(0, -1));
        }
      }
      return;
    }

    if (key === 'back') {
      const previousId = history.at(-1);
      if (!previousId) return;
      const previousIndex = shuffledNotes.findIndex((note) => note.id === previousId);
      if (previousIndex !== -1) {
        setIndex(previousIndex);
        setHistory((list) => list.slice(0, -1));
      }
      return;
    }

    if (key === 'like' || key === 'dislike') {
      const delta = key === 'like' ? 1 : -1;
      setLikeScore(current.id, delta);
    }

    setHistory((list) => [...list, current.id].slice(-10));

    setIndex((prev) => {
      const nextIndex = prev + 1;
      if (nextIndex >= shuffledNotes.length) {
        return shuffledNotes.length === 0 ? 0 : shuffledNotes.length - 1;
      }
      return nextIndex;
    });
  };

  return (
    <View style={[styles.container, { backgroundColor: colors.background }]}>
      <View style={styles.header}>
        <Text style={[styles.title, { color: colors.text }]}>셔플 노트</Text>
        <TouchableOpacity
          style={[
            styles.filterTag,
            { borderColor: colors.border, backgroundColor: colors.surface },
            useProximity && { borderColor: colors.sidebarItemActiveBackground, backgroundColor: colors.surface },
          ]}
          onPress={() => setUseProximity((prev) => !prev)}
        >
          <Text
            style={[
              styles.filterText,
              { color: useProximity ? colors.sidebarItemActiveBackground : colors.text },
            ]}
          >
            {useProximity ? '근처 노트만 보기' : '모든 노트'}
          </Text>
        </TouchableOpacity>
      </View>

      {loading && (
        <View style={styles.loading}>
          <ActivityIndicator />
          <Text style={[styles.loadingText, { color: colors.mutedText }]}>위치를 확인하는 중입니다…</Text>
        </View>
      )}

      {current ? (
        <View style={[styles.card, { backgroundColor: colors.card, shadowColor: colors.iconShadow }]}>
          <Text style={[styles.cardMeta, { color: colors.mutedText }]}>작성일: {new Date(current.createdAt).toLocaleString()}</Text>
          <Text style={[styles.cardContent, { color: colors.text }]}>{current.content}</Text>
          <Text style={[styles.cardMeta, { color: colors.mutedText }]}>좋아요: {current.likeScore}</Text>
          <Text style={[styles.cardMeta, { color: colors.mutedText }]}>남은 노트: {remaining}</Text>
        </View>
      ) : (
        <View style={styles.empty}>
          <Text style={[styles.emptyText, { color: colors.mutedText }]}>표시할 노트가 없습니다.</Text>
        </View>
      )}

      <View style={styles.actions}>
        {SWIPE_ACTIONS.map((action) => (
          <TouchableOpacity
            key={action.key}
            style={[styles.actionButton, { backgroundColor: action.color }]}
            onPress={() => handleAction(action.key)}
            disabled={!current && action.key !== 'back'}
          >
            <Text style={styles.actionLabel}>{action.label}</Text>
          </TouchableOpacity>
        ))}
      </View>
    </View>
  );
};

const styles = StyleSheet.create({
  container: {
    flex: 1,
    padding: 20,
    gap: 16,
  },
  header: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
  },
  title: {
    fontSize: 20,
    fontWeight: '700',
  },
  filterTag: {
    paddingHorizontal: 14,
    paddingVertical: 8,
    borderRadius: 999,
    borderWidth: 1,
  },
  filterText: {
    fontWeight: '600',
  },
  loading: {
    flexDirection: 'row',
    gap: 12,
    alignItems: 'center',
  },
  loadingText: {
    fontSize: 13,
    fontWeight: '500',
  },
  card: {
    flex: 1,
    borderRadius: 16,
    padding: 20,
    shadowColor: '#000',
    shadowOpacity: 0.05,
    shadowOffset: { width: 0, height: 6 },
    shadowRadius: 12,
    elevation: 3,
  },
  cardMeta: {
    marginBottom: 8,
  },
  cardContent: {
    flex: 1,
    fontSize: 18,
    lineHeight: 26,
    marginBottom: 12,
  },
  empty: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  actions: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    gap: 12,
  },
  actionButton: {
    flex: 1,
    paddingVertical: 14,
    borderRadius: 12,
    alignItems: 'center',
  },
  actionLabel: {
    color: '#fff',
    fontWeight: '700',
  },
});
