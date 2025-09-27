import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Animated,
  PanResponder,
  StyleSheet,
  Text,
  TouchableOpacity,
  View,
} from 'react-native';
import { useNotesStore } from '@/store/useNotesStore';
import { distanceInMeters, getCurrentPosition, reverseGeocodeShort } from '@/services/location';
import { useTheme } from '@/theme';

const ACTION_BUTTONS = [
  { key: 'dislike', label: '싫어요', delta: -1, color: '#64748b' },
  { key: 'skip', label: '스킵', delta: 0, color: '#2563eb' },
  { key: 'like', label: '좋아요', delta: 1, color: '#f43f5e' },
  { key: 'back', label: '이전', delta: 0, color: '#f59e0b' },
] as const;

type ActionKey = typeof ACTION_BUTTONS[number]['key'];

const HORIZONTAL_THRESHOLD = 90;
const VERTICAL_THRESHOLD = 120;
const ORB_SIZE = 160;

const formatKoreanDateTime = (value: number) => {
  const date = new Date(value);
  const pad = (input: number) => input.toString().padStart(2, '0');
  return `${date.getFullYear()}년 ${pad(date.getMonth() + 1)}월 ${pad(date.getDate())}일 ${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`;
};

export const ShuffleScreen = () => {
  const notes = useNotesStore((state) => state.notes);
  const setLikeScore = useNotesStore((state) => state.setLikeScore);
  const preferences = useNotesStore((state) => state.preferences);
  const { colors } = useTheme();

  const [useProximity, setUseProximity] = useState(false);
  const [coords, setCoords] = useState<{ latitude: number; longitude: number } | null>(null);
  const [loadingLocation, setLoadingLocation] = useState(false);
  const [deckOrder, setDeckOrder] = useState<string[]>([]);
  const [currentIndex, setCurrentIndex] = useState(0);
  const [history, setHistory] = useState<number[]>([]);
  const [locationLabels, setLocationLabels] = useState<Record<string, string>>({});

  const deckSignatureRef = useRef<string>('');
  const pan = useRef(new Animated.ValueXY()).current;
  const [isAnimating, setIsAnimating] = useState(false);

  useEffect(() => {
    if (!useProximity) {
      setCoords(null);
      return;
    }
    setLoadingLocation(true);
    getCurrentPosition()
      .then((position) => {
        setCoords(position);
      })
      .catch(() => {
        setCoords(null);
      })
      .finally(() => setLoadingLocation(false));
  }, [useProximity]);

  const filteredNotes = useMemo(() => {
    if (!useProximity || !coords) {
      return notes;
    }
    return notes.filter((note) => {
      if (note.latitude == null || note.longitude == null) {
        return false;
      }
      return (
        distanceInMeters(coords, { latitude: note.latitude, longitude: note.longitude }) <=
        preferences.locationFilterRadius
      );
    });
  }, [coords, notes, preferences.locationFilterRadius, useProximity]);

  const rebuildDeck = useCallback(
    (source: typeof filteredNotes) => {
      const ids = [...source.map((note) => note.id)];
      for (let i = ids.length - 1; i > 0; i -= 1) {
        const j = Math.floor(Math.random() * (i + 1));
        [ids[i], ids[j]] = [ids[j], ids[i]];
      }
      setDeckOrder(ids);
      setCurrentIndex(0);
      setHistory([]);
    },
    [],
  );

  useEffect(() => {
    const signature = filteredNotes.map((note) => note.id).join('|');
    if (signature === deckSignatureRef.current) {
      return;
    }
    deckSignatureRef.current = signature;
    rebuildDeck(filteredNotes);
  }, [filteredNotes, rebuildDeck]);

  const deckLength = deckOrder.length;
  const noteMap = useMemo(() => new Map(notes.map((note) => [note.id, note])), [notes]);
  const currentNoteId = deckOrder[currentIndex];
  const currentNote = currentNoteId ? noteMap.get(currentNoteId) ?? null : null;
  const remainingCount = currentNote ? Math.max(deckLength - currentIndex - 1, 0) : 0;
  const currentNoteLabel = currentNote ? locationLabels[currentNote.id] : undefined;

  const likeProgress = pan.x.interpolate({
    inputRange: [0, HORIZONTAL_THRESHOLD * 0.3, HORIZONTAL_THRESHOLD],
    outputRange: [0, 0.2, 1],
    extrapolate: 'clamp',
  });
  const dislikeProgress = pan.x.interpolate({
    inputRange: [-HORIZONTAL_THRESHOLD, -HORIZONTAL_THRESHOLD * 0.3, 0],
    outputRange: [1, 0.2, 0],
    extrapolate: 'clamp',
  });
  const skipUpProgress = pan.y.interpolate({
    inputRange: [-VERTICAL_THRESHOLD, -VERTICAL_THRESHOLD * 0.3, 0],
    outputRange: [1, 0.2, 0],
    extrapolate: 'clamp',
  });
  const skipDownProgress = pan.y.interpolate({
    inputRange: [0, VERTICAL_THRESHOLD * 0.3, VERTICAL_THRESHOLD],
    outputRange: [0, 0.2, 1],
    extrapolate: 'clamp',
  });
  const skipTintOpacity = pan.y.interpolate({
    inputRange: [-VERTICAL_THRESHOLD, -VERTICAL_THRESHOLD * 0.25, 0, VERTICAL_THRESHOLD * 0.25, VERTICAL_THRESHOLD],
    outputRange: [0.5, 0.18, 0, 0.18, 0.5],
    extrapolate: 'clamp',
  });
  const tilt = pan.x.interpolate({
    inputRange: [-200, 0, 200],
    outputRange: ['-8deg', '0deg', '8deg'],
  });

  const likeTintOpacity = likeProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [0, 0.45],
  });
  const dislikeTintOpacity = dislikeProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [0, 0.45],
  });

  const likeCircleScale = likeProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [0.7, 1.35],
  });
  const likeCircleTranslateX = likeProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [80, 0],
  });
  const dislikeCircleScale = dislikeProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [0.7, 1.35],
  });
  const dislikeCircleTranslateX = dislikeProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [-80, 0],
  });
  const skipUpCircleScale = skipUpProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [0.7, 1.3],
  });
  const skipUpCircleTranslateY = skipUpProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [-80, 0],
  });
  const skipDownCircleScale = skipDownProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [0.7, 1.3],
  });
  const skipDownCircleTranslateY = skipDownProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [80, 0],
  });

  const resetPosition = useCallback(() => {
    Animated.spring(pan, {
      toValue: { x: 0, y: 0 },
      useNativeDriver: true,
    }).start();
  }, [pan]);

  const applyAction = useCallback(
    (key: ActionKey) => {
      if (key === 'back') {
        setHistory((prev) => {
          if (prev.length === 0) {
            return prev;
          }
          const restored = [...prev];
          const previousIndex = restored.pop();
          if (previousIndex != null) {
            setCurrentIndex(previousIndex);
          }
          return restored;
        });
        return;
      }

      if (!currentNote) {
        return;
      }

      if (key === 'like') {
        setLikeScore(currentNote.id, 1);
      }
      if (key === 'dislike') {
        setLikeScore(currentNote.id, -1);
      }

      setHistory((prev) => [...prev, currentIndex]);
      setCurrentIndex((prev) => {
        const nextIndex = prev + 1;
        return nextIndex > deckLength ? deckLength : nextIndex;
      });
    },
    [currentIndex, currentNote, deckLength, setLikeScore],
  );

  const completeSwipe = useCallback(
    (action: ActionKey, toValue: { x: number; y: number }) => {
      if (!currentNote || isAnimating) {
        resetPosition();
        return;
      }
      setIsAnimating(true);
      Animated.timing(pan, {
        toValue,
        duration: 180,
        useNativeDriver: true,
      }).start(() => {
        pan.setValue({ x: 0, y: 0 });
        setIsAnimating(false);
        applyAction(action);
      });
    },
    [applyAction, currentNote, isAnimating, pan, resetPosition],
  );

  const panResponder = useMemo(
    () =>
      PanResponder.create({
        onMoveShouldSetPanResponder: (_, gesture) => {
          if (isAnimating || !currentNote) {
            return false;
          }
          return Math.abs(gesture.dx) > 10 || Math.abs(gesture.dy) > 10;
        },
        onPanResponderMove: Animated.event([null, { dx: pan.x, dy: pan.y }], { useNativeDriver: false }),
        onPanResponderRelease: (_, gesture) => {
          if (isAnimating || !currentNote) {
            resetPosition();
            return;
          }

          const { dx, dy } = gesture;
          if (Math.abs(dx) > Math.abs(dy) && Math.abs(dx) >= HORIZONTAL_THRESHOLD) {
            completeSwipe(dx > 0 ? 'like' : 'dislike', { x: dx > 0 ? 420 : -420, y: dy });
            return;
          }
          if (Math.abs(dy) >= VERTICAL_THRESHOLD) {
            completeSwipe('skip', { x: dx, y: dy < 0 ? -420 : 420 });
            return;
          }
          resetPosition();
        },
        onPanResponderTerminate: resetPosition,
      }),
    [completeSwipe, currentNote, isAnimating, pan.x, pan.y, resetPosition],
  );

  const handleManualAction = useCallback(
    (key: ActionKey) => {
      if (isAnimating) {
        return;
      }
      if (key === 'like') {
        completeSwipe('like', { x: 420, y: 0 });
        return;
      }
      if (key === 'dislike') {
        completeSwipe('dislike', { x: -420, y: 0 });
        return;
      }
      if (key === 'skip') {
        completeSwipe('skip', { x: 0, y: -420 });
        return;
      }
      applyAction(key);
    },
    [applyAction, completeSwipe, isAnimating],
  );

  const handleReshuffle = useCallback(() => {
    deckSignatureRef.current = filteredNotes.map((note) => note.id).join('|');
    rebuildDeck(filteredNotes);
  }, [filteredNotes, rebuildDeck]);

  const toggleProximity = useCallback(() => {
    setUseProximity((prev) => !prev);
  }, []);

  useEffect(() => {
    if (!currentNote || useProximity) {
      return;
    }
    if (currentNoteLabel) {
      return;
    }
    if (currentNote.latitude == null || currentNote.longitude == null) {
      setLocationLabels((prev) => {
        if (prev[currentNote.id]) {
          return prev;
        }
        return { ...prev, [currentNote.id]: '위치 정보 없음' };
      });
      return;
    }
    let cancelled = false;
    reverseGeocodeShort({ latitude: currentNote.latitude, longitude: currentNote.longitude })
      .then((label) => {
        if (cancelled) return;
        setLocationLabels((prev) => {
          if (prev[currentNote.id]) {
            return prev;
          }
          return { ...prev, [currentNote.id]: label };
        });
      })
      .catch(() => {
        if (cancelled) return;
        setLocationLabels((prev) => {
          if (prev[currentNote.id]) {
            return prev;
          }
          return { ...prev, [currentNote.id]: '위치 확인 실패' };
        });
      });
    return () => {
      cancelled = true;
    };
  }, [currentNote, currentNoteLabel, useProximity]);

  const proximityActive = useProximity && coords;

  const locationLabel = !useProximity && currentNote
    ? currentNoteLabel ?? (currentNote.latitude != null && currentNote.longitude != null ? '위치 확인 중...' : '위치 정보 없음')
    : null;

  return (
    <View style={[styles.container, { backgroundColor: colors.background }]}>
      <View style={styles.headerRow}>
        <TouchableOpacity
          style={[
            styles.proximityButton,
            { borderColor: colors.border, backgroundColor: colors.surface },
            proximityActive && {
              borderColor: colors.sidebarItemActiveBackground,
              backgroundColor: colors.surface,
            },
          ]}
          onPress={toggleProximity}
        >
          <Text style={styles.proximityEmoji}>📍</Text>
          <View
            style={[
              styles.statusBadge,
              {
                backgroundColor: proximityActive ? colors.sidebarItemActiveBackground : 'rgba(148, 163, 184, 0.3)',
              },
            ]}
          >
            <Text style={styles.statusLabel}>{proximityActive ? 'ON' : 'OFF'}</Text>
          </View>
        </TouchableOpacity>
      </View>

      {loadingLocation && (
        <View style={styles.loadingRow}>
          <ActivityIndicator />
          <Text style={[styles.loadingText, { color: colors.mutedText }]}>위치를 확인하는 중입니다…</Text>
        </View>
      )}

      {currentNote ? (
        <View style={styles.cardWrapper}>
          <View pointerEvents="none" style={styles.orbLayer}>
            <Animated.View
              style={[styles.swipeOrb, styles.swipeOrbLike, {
                opacity: likeProgress,
                transform: [{ translateX: likeCircleTranslateX }, { scale: likeCircleScale }],
              }]}
            />
            <Animated.View
              style={[styles.swipeOrb, styles.swipeOrbDislike, {
                opacity: dislikeProgress,
                transform: [{ translateX: dislikeCircleTranslateX }, { scale: dislikeCircleScale }],
              }]}
            />
            <Animated.View
              style={[styles.swipeOrb, styles.swipeOrbSkipTop, {
                opacity: skipUpProgress,
                transform: [{ translateY: skipUpCircleTranslateY }, { scale: skipUpCircleScale }],
              }]}
            />
            <Animated.View
              style={[styles.swipeOrb, styles.swipeOrbSkipBottom, {
                opacity: skipDownProgress,
                transform: [{ translateY: skipDownCircleTranslateY }, { scale: skipDownCircleScale }],
              }]}
            />
          </View>

          <Animated.View
            style={[
              styles.card,
              { backgroundColor: colors.card, shadowColor: colors.iconShadow },
              { transform: [{ translateX: pan.x }, { translateY: pan.y }, { rotate: tilt }] },
            ]}
            {...panResponder.panHandlers}
          >
            <View pointerEvents="none" style={styles.tintLayer}>
              <Animated.View
                style={[styles.tintOverlay, styles.tintOverlayLike, { opacity: likeTintOpacity }]}
              />
              <Animated.View
                style={[styles.tintOverlay, styles.tintOverlayDislike, { opacity: dislikeTintOpacity }]}
              />
              <Animated.View
                style={[styles.tintOverlay, styles.tintOverlaySkip, { opacity: skipTintOpacity }]}
              />
            </View>

            <View style={styles.cardHeader}>
              <Text style={[styles.cardMeta, { color: colors.mutedText }]}>남은 노트 {remainingCount}개</Text>
              <Text style={[styles.cardMeta, { color: colors.mutedText }]}>좋아요 {currentNote.likeScore}</Text>
            </View>

            {locationLabel && (
              <Text style={[styles.cardMeta, styles.locationMeta, { color: colors.mutedText }]}>📍 {locationLabel}</Text>
            )}

            <View style={styles.cardBody}>
              <Text style={[styles.noteContent, { color: colors.text }]}>{currentNote.content}</Text>
            </View>
            <Text style={[styles.cardFooter, { color: colors.mutedText }]}>작성일 {formatKoreanDateTime(currentNote.createdAt)}</Text>
          </Animated.View>
        </View>
      ) : (
        <View style={[styles.emptyState, { borderColor: colors.border }]}>
          <Text style={[styles.emptyTitle, { color: colors.text }]}>모든 노트를 확인했습니다.</Text>
          <Text style={[styles.emptyDescription, { color: colors.mutedText }]}>다시 셔플하여 새로운 순서로 확인해보세요.</Text>
          <TouchableOpacity
            style={[styles.shuffleButton, { backgroundColor: colors.sidebarItemActiveBackground }]}
            onPress={handleReshuffle}
          >
            <Text style={styles.shuffleLabel}>다시 셔플하기</Text>
          </TouchableOpacity>
        </View>
      )}

      <View style={styles.actionsRow}>
        {ACTION_BUTTONS.map((action) => (
          <TouchableOpacity
            key={action.key}
            style={[styles.actionButton, { backgroundColor: action.color }]}
            onPress={() => handleManualAction(action.key)}
            disabled={
              (action.key === 'back' && history.length === 0) ||
              (!currentNote && action.key !== 'back') ||
              isAnimating
            }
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
    paddingHorizontal: 20,
    paddingTop: 12,
    paddingBottom: 24,
    gap: 16,
  },
  headerRow: {
    flexDirection: 'row',
    justifyContent: 'flex-end',
  },
  proximityButton: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    paddingHorizontal: 16,
    paddingVertical: 10,
    borderRadius: 999,
    borderWidth: 1,
  },
  proximityEmoji: {
    fontSize: 18,
  },
  statusBadge: {
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: 999,
  },
  statusLabel: {
    color: '#fff',
    fontWeight: '700',
    fontSize: 11,
    letterSpacing: 0.4,
  },
  loadingRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 12,
  },
  loadingText: {
    fontSize: 13,
    fontWeight: '500',
  },
  cardWrapper: {
    flex: 1,
    justifyContent: 'center',
  },
  orbLayer: {
    ...StyleSheet.absoluteFillObject,
    overflow: 'visible',
  },
  swipeOrb: {
    position: 'absolute',
    width: ORB_SIZE,
    height: ORB_SIZE,
    borderRadius: ORB_SIZE / 2,
    opacity: 0,
    borderWidth: 2,
    shadowOpacity: 0.36,
    shadowRadius: 36,
    shadowOffset: { width: 0, height: 0 },
    elevation: 12,
  },
  swipeOrbLike: {
    right: -ORB_SIZE / 2,
    top: '50%',
    marginTop: -(ORB_SIZE / 2),
    backgroundColor: 'rgba(244, 63, 94, 0.22)',
    borderColor: 'rgba(244, 63, 94, 0.6)',
    shadowColor: '#f43f5e',
  },
  swipeOrbDislike: {
    left: -ORB_SIZE / 2,
    top: '50%',
    marginTop: -(ORB_SIZE / 2),
    backgroundColor: 'rgba(100, 116, 139, 0.22)',
    borderColor: 'rgba(100, 116, 139, 0.55)',
    shadowColor: '#64748b',
  },
  swipeOrbSkipTop: {
    top: -ORB_SIZE / 2,
    left: '50%',
    marginLeft: -(ORB_SIZE / 2),
    backgroundColor: 'rgba(37, 99, 235, 0.2)',
    borderColor: 'rgba(37, 99, 235, 0.5)',
    shadowColor: '#2563eb',
  },
  swipeOrbSkipBottom: {
    bottom: -ORB_SIZE / 2,
    left: '50%',
    marginLeft: -(ORB_SIZE / 2),
    backgroundColor: 'rgba(37, 99, 235, 0.2)',
    borderColor: 'rgba(37, 99, 235, 0.5)',
    shadowColor: '#2563eb',
  },
  card: {
    borderRadius: 18,
    padding: 20,
    shadowOpacity: 0.08,
    shadowOffset: { width: 0, height: 10 },
    shadowRadius: 18,
    elevation: 4,
    gap: 16,
    overflow: 'hidden',
  },
  tintLayer: {
    ...StyleSheet.absoluteFillObject,
    pointerEvents: 'none',
  },
  tintOverlay: {
    ...StyleSheet.absoluteFillObject,
  },
  tintOverlayLike: {
    backgroundColor: 'rgba(244, 63, 94, 0.18)',
  },
  tintOverlayDislike: {
    backgroundColor: 'rgba(100, 116, 139, 0.18)',
  },
  tintOverlaySkip: {
    backgroundColor: 'rgba(37, 99, 235, 0.18)',
  },
  cardHeader: {
    flexDirection: 'row',
    justifyContent: 'space-between',
  },
  cardMeta: {
    fontSize: 13,
    fontWeight: '600',
  },
  locationMeta: {
    marginTop: -6,
  },
  cardBody: {
    flexGrow: 1,
  },
  noteContent: {
    fontSize: 18,
    lineHeight: 26,
  },
  cardFooter: {
    fontSize: 12,
    fontWeight: '500',
  },
  emptyState: {
    flex: 1,
    borderWidth: 1,
    borderStyle: 'dashed',
    borderRadius: 16,
    alignItems: 'center',
    justifyContent: 'center',
    padding: 24,
    gap: 12,
  },
  emptyTitle: {
    fontSize: 18,
    fontWeight: '700',
  },
  emptyDescription: {
    fontSize: 13,
    textAlign: 'center',
  },
  shuffleButton: {
    marginTop: 8,
    paddingHorizontal: 24,
    paddingVertical: 12,
    borderRadius: 999,
  },
  shuffleLabel: {
    color: '#fff',
    fontWeight: '700',
    fontSize: 14,
  },
  actionsRow: {
    flexDirection: 'row',
    gap: 12,
  },
  actionButton: {
    flex: 1,
    paddingVertical: 14,
    borderRadius: 14,
    alignItems: 'center',
  },
  actionLabel: {
    color: '#fff',
    fontWeight: '700',
    fontSize: 15,
  },
});
