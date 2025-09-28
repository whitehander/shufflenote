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
import * as Haptics from 'expo-haptics';
import { LinearGradient } from 'expo-linear-gradient';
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

type HapticKey = 'like' | 'dislike' | 'skipUp' | 'skipDown';

const HORIZONTAL_THRESHOLD = 90;
const VERTICAL_THRESHOLD = 120;
const ORB_SIZE = 110;
const PORTAL_SIZE = 150;
const PORTAL_RADIUS = PORTAL_SIZE / 2;

type ActionPortalKey = 'like' | 'dislike' | 'skipUp' | 'skipDown';

interface PortalVisual {
  background: string;
  accent: string;
}

const PORTAL_VISUALS: Record<ActionPortalKey, PortalVisual> = {
  like: {
    background: 'rgba(244, 63, 94, 0.22)',
    accent: '#f43f5e',
  },
  dislike: {
    background: 'rgba(100, 116, 139, 0.22)',
    accent: '#64748b',
  },
  skipUp: {
    background: 'rgba(37, 99, 235, 0.2)',
    accent: '#2563eb',
  },
  skipDown: {
    background: 'rgba(37, 99, 235, 0.2)',
    accent: '#2563eb',
  },
};

const ACTION_RESULT_META = {
  like: { label: '좋아요', accent: '#f43f5e' },
  dislike: { label: '싫어요', accent: '#64748b' },
  skip: { label: '스킵', accent: '#2563eb' },
} as const;

const formatKoreanDateTime = (value: number) => {
  const date = new Date(value);
  const pad = (input: number) => input.toString().padStart(2, '0');
  return `${date.getFullYear()}년 ${pad(date.getMonth() + 1)}월 ${pad(date.getDate())}일 ${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`;
};

const AnimatedLinearGradient = Animated.createAnimatedComponent(LinearGradient);

const getIntensityLevel = (progress: number) => {
  if (progress >= 0.85) return 3;
  if (progress >= 0.6) return 2;
  if (progress >= 0.35) return 1;
  return 0;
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
  const [actionResultKey, setActionResultKey] = useState<'like' | 'dislike' | 'skip' | null>(null);

  const deckSignatureRef = useRef<string>('');
  const pan = useRef(new Animated.ValueXY()).current;
  const cardEntrance = useRef(new Animated.Value(1)).current;
  const actionResultOpacity = useRef(new Animated.Value(0)).current;
  const actionResultScale = useRef(new Animated.Value(0.92)).current;
  const [isAnimating, setIsAnimating] = useState(false);
  const hapticLevelsRef = useRef<Record<HapticKey, number>>({
    like: 0,
    dislike: 0,
    skipUp: 0,
    skipDown: 0,
  });
  const confirmTimeoutRef = useRef<ReturnType<typeof setTimeout> | null>(null);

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
  const actionResultMeta = actionResultKey ? ACTION_RESULT_META[actionResultKey] : null;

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
  const likePortalScale = likeProgress.interpolate({ inputRange: [0, 1], outputRange: [0.6, 1] });
  const dislikePortalScale = dislikeProgress.interpolate({ inputRange: [0, 1], outputRange: [0.6, 1] });
  const skipUpPortalScale = skipUpProgress.interpolate({ inputRange: [0, 1], outputRange: [0.6, 1] });
  const skipDownPortalScale = skipDownProgress.interpolate({ inputRange: [0, 1], outputRange: [0.6, 1] });

  const cardLikeTintOpacity = likeProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [0, 0.45],
  });
  const cardDislikeTintOpacity = dislikeProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [0, 0.45],
  });
  const likeCircleTransform = [{ translateX: likeProgress.interpolate({ inputRange: [0, 1], outputRange: [80, 0] }) }, { scale: likeProgress.interpolate({ inputRange: [0, 1], outputRange: [0.7, 1.4] }) }];
  const dislikeCircleTransform = [{ translateX: dislikeProgress.interpolate({ inputRange: [0, 1], outputRange: [-80, 0] }) }, { scale: dislikeProgress.interpolate({ inputRange: [0, 1], outputRange: [0.7, 1.4] }) }];
  const skipUpCircleTransform = [{ translateY: skipUpProgress.interpolate({ inputRange: [0, 1], outputRange: [-80, 0] }) }, { scale: skipUpProgress.interpolate({ inputRange: [0, 1], outputRange: [0.7, 1.3] }) }];
  const skipDownCircleTransform = [{ translateY: skipDownProgress.interpolate({ inputRange: [0, 1], outputRange: [80, 0] }) }, { scale: skipDownProgress.interpolate({ inputRange: [0, 1], outputRange: [0.7, 1.3] }) }];

  const resetHapticLevels = useCallback(() => {
    hapticLevelsRef.current = { like: 0, dislike: 0, skipUp: 0, skipDown: 0 };
  }, []);

  const triggerDirectionalHaptic = useCallback((key: HapticKey, progress: number) => {
    const level = getIntensityLevel(progress);
    const previous = hapticLevelsRef.current[key];
    if (level > previous) {
      const style = level === 1
        ? Haptics.ImpactFeedbackStyle.Light
        : level === 2
          ? Haptics.ImpactFeedbackStyle.Medium
          : Haptics.ImpactFeedbackStyle.Heavy;
      void Haptics.impactAsync(style);
      hapticLevelsRef.current[key] = level;
    } else if (level === 0 && previous !== 0) {
      hapticLevelsRef.current[key] = 0;
    }
  }, []);

  useEffect(() => {
    const subscription = pan.addListener(({ x, y }) => {
      if (!currentNote) {
        resetHapticLevels();
        return;
      }
      const likeProg = x > 0 ? Math.min(x / HORIZONTAL_THRESHOLD, 1) : 0;
      const dislikeProg = x < 0 ? Math.min(-x / HORIZONTAL_THRESHOLD, 1) : 0;
      const skipUpProg = y < 0 ? Math.min(-y / VERTICAL_THRESHOLD, 1) : 0;
      const skipDownProg = y > 0 ? Math.min(y / VERTICAL_THRESHOLD, 1) : 0;
      triggerDirectionalHaptic('like', likeProg);
      triggerDirectionalHaptic('dislike', dislikeProg);
      triggerDirectionalHaptic('skipUp', skipUpProg);
      triggerDirectionalHaptic('skipDown', skipDownProg);
    });

    return () => {
      pan.removeListener(subscription);
    };
  }, [currentNote, pan, triggerDirectionalHaptic, resetHapticLevels]);

  useEffect(() => () => {
    if (confirmTimeoutRef.current) {
      clearTimeout(confirmTimeoutRef.current);
      confirmTimeoutRef.current = null;
    }
  }, []);

  const animateCardEntrance = useCallback(() => {
    cardEntrance.stopAnimation();
    cardEntrance.setValue(0.9);
    Animated.spring(cardEntrance, {
      toValue: 1,
      tension: 160,
      friction: 12,
      useNativeDriver: true,
    }).start();
  }, [cardEntrance]);

  useEffect(() => {
    if (!currentNote) {
      return;
    }
    animateCardEntrance();
  }, [animateCardEntrance, currentNote?.id]);

  const resetPosition = useCallback(() => {
    resetHapticLevels();
    Animated.spring(pan, {
      toValue: { x: 0, y: 0 },
      useNativeDriver: true,
    }).start();
  }, [pan, resetHapticLevels]);

  const triggerConfirmHaptic = useCallback(() => {
    void Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Rigid);
    if (confirmTimeoutRef.current) {
      clearTimeout(confirmTimeoutRef.current);
    }
    confirmTimeoutRef.current = setTimeout(() => {
      void Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Heavy);
      confirmTimeoutRef.current = null;
    }, 55);
  }, []);

  const showActionResult = useCallback(
    (key: 'like' | 'dislike' | 'skip') => {
      setActionResultKey(key);
      actionResultOpacity.stopAnimation();
      actionResultScale.stopAnimation();
      actionResultOpacity.setValue(0);
      actionResultScale.setValue(0.92);
      Animated.sequence([
        Animated.parallel([
          Animated.timing(actionResultOpacity, {
            toValue: 1,
            duration: 120,
            useNativeDriver: true,
          }),
          Animated.timing(actionResultScale, {
            toValue: 1,
            duration: 180,
            useNativeDriver: true,
          }),
        ]),
        Animated.delay(320),
        Animated.parallel([
          Animated.timing(actionResultOpacity, {
            toValue: 0,
            duration: 240,
            useNativeDriver: true,
          }),
          Animated.timing(actionResultScale, {
            toValue: 1.08,
            duration: 240,
            useNativeDriver: true,
          }),
        ]),
      ]).start(({ finished }) => {
        if (finished) {
          setActionResultKey(null);
        }
      });
    },
    [actionResultOpacity, actionResultScale],
  );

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
        resetHapticLevels();
        return;
      }

      if (!currentNote) {
        return;
      }

      if (key === 'like') {
        setLikeScore(currentNote.id, 1);
        showActionResult('like');
      }
      if (key === 'dislike') {
        setLikeScore(currentNote.id, -1);
        showActionResult('dislike');
      }
      if (key === 'skip') {
        showActionResult('skip');
      }
      triggerConfirmHaptic();

      setHistory((prev) => [...prev, currentIndex]);
      setCurrentIndex((prev) => {
        const nextIndex = prev + 1;
        return nextIndex > deckLength ? deckLength : nextIndex;
      });
      resetHapticLevels();
    },
    [currentNote, currentIndex, deckLength, resetHapticLevels, setLikeScore, showActionResult, triggerConfirmHaptic],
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
        duration: 200,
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
    resetHapticLevels();
  }, [filteredNotes, rebuildDeck, resetHapticLevels]);

  const toggleProximity = useCallback(() => {
    setUseProximity((prev) => !prev);
    resetHapticLevels();
  }, [resetHapticLevels]);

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
          <View pointerEvents="none" style={styles.portalLayer}>
            <Animated.View
              style={[
                styles.portalHalf,
                styles.portalHalfRight,
                {
                  backgroundColor: PORTAL_VISUALS.like.background,
                  borderColor: PORTAL_VISUALS.like.accent,
                  opacity: likeProgress,
                  transform: [{ scaleY: likePortalScale }],
                },
              ]}
            />
            <Animated.View
              style={[
                styles.portalHalf,
                styles.portalHalfLeft,
                {
                  backgroundColor: PORTAL_VISUALS.dislike.background,
                  borderColor: PORTAL_VISUALS.dislike.accent,
                  opacity: dislikeProgress,
                  transform: [{ scaleY: dislikePortalScale }],
                },
              ]}
            />
            <Animated.View
              style={[
                styles.portalHalf,
                styles.portalHalfTop,
                {
                  backgroundColor: PORTAL_VISUALS.skipUp.background,
                  borderColor: PORTAL_VISUALS.skipUp.accent,
                  opacity: skipUpProgress,
                  transform: [{ scaleX: skipUpPortalScale }],
                },
              ]}
            />
            <Animated.View
              style={[
                styles.portalHalf,
                styles.portalHalfBottom,
                {
                  backgroundColor: PORTAL_VISUALS.skipDown.background,
                  borderColor: PORTAL_VISUALS.skipDown.accent,
                  opacity: skipDownProgress,
                  transform: [{ scaleX: skipDownPortalScale }],
                },
              ]}
            />
          </View>
          <View pointerEvents="none" style={styles.orbLayer}>
            <AnimatedLinearGradient
              colors={['rgba(244, 63, 94, 0.65)', 'rgba(244, 63, 94, 0)']}
              start={{ x: 1, y: 0.5 }}
              end={{ x: 0, y: 0.5 }}
              style={[
                styles.gradOrbBase,
                styles.gradOrbLike,
                {
                  opacity: Animated.multiply(likeProgress, 0.92),
                  transform: likeCircleTransform,
                },
              ]}
            />
            <AnimatedLinearGradient
              colors={['rgba(100, 116, 139, 0.65)', 'rgba(100, 116, 139, 0)']}
              start={{ x: 0, y: 0.5 }}
              end={{ x: 1, y: 0.5 }}
              style={[
                styles.gradOrbBase,
                styles.gradOrbDislike,
                {
                  opacity: Animated.multiply(dislikeProgress, 0.92),
                  transform: dislikeCircleTransform,
                },
              ]}
            />
            <AnimatedLinearGradient
              colors={['rgba(37, 99, 235, 0.6)', 'rgba(37, 99, 235, 0)']}
              start={{ x: 0.5, y: 0 }}
              end={{ x: 0.5, y: 1 }}
              style={[
                styles.gradOrbBase,
                styles.gradOrbSkipTop,
                {
                  opacity: Animated.multiply(skipUpProgress, 0.92),
                  transform: skipUpCircleTransform,
                },
              ]}
            />
            <AnimatedLinearGradient
              colors={['rgba(37, 99, 235, 0.6)', 'rgba(37, 99, 235, 0)']}
              start={{ x: 0.5, y: 1 }}
              end={{ x: 0.5, y: 0 }}
              style={[
                styles.gradOrbBase,
                styles.gradOrbSkipBottom,
                {
                  opacity: Animated.multiply(skipDownProgress, 0.92),
                  transform: skipDownCircleTransform,
                },
              ]}
            />
          </View>

          <Animated.View
            style={[
              styles.card,
              { backgroundColor: colors.card, shadowColor: colors.iconShadow },
              { transform: [{ scale: cardEntrance }, { translateX: pan.x }, { translateY: pan.y }, { rotate: tilt }] },
            ]}
            {...panResponder.panHandlers}
          >
            <View pointerEvents="none" style={styles.tintLayer}>
              <Animated.View style={[styles.tintOverlay, styles.tintOverlayLike, { opacity: cardLikeTintOpacity }]} />
              <Animated.View style={[styles.tintOverlay, styles.tintOverlayDislike, { opacity: cardDislikeTintOpacity }]} />
              <Animated.View style={[styles.tintOverlay, styles.tintOverlaySkip, { opacity: skipTintOpacity }]} />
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
          {actionResultMeta && (
            <Animated.View
              pointerEvents="none"
              style={[
                styles.actionResultOverlay,
                {
                  opacity: actionResultOpacity,
                  transform: [{ scale: actionResultScale }],
                },
              ]}
            >
              <Text style={[styles.actionResultText, { color: actionResultMeta.accent }]}>{actionResultMeta.label}</Text>
            </Animated.View>
          )}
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
    position: 'relative',
  },
  portalLayer: {
    ...StyleSheet.absoluteFillObject,
  },
  portalHalf: {
    position: 'absolute',
    borderWidth: 1,
  },
  portalHalfRight: {
    width: PORTAL_RADIUS,
    height: PORTAL_SIZE,
    right: -PORTAL_RADIUS * 0.6,
    top: '50%',
    marginTop: -PORTAL_RADIUS,
    borderTopRightRadius: PORTAL_RADIUS,
    borderBottomRightRadius: PORTAL_RADIUS,
  },
  portalHalfLeft: {
    width: PORTAL_RADIUS,
    height: PORTAL_SIZE,
    left: -PORTAL_RADIUS * 0.6,
    top: '50%',
    marginTop: -PORTAL_RADIUS,
    borderTopLeftRadius: PORTAL_RADIUS,
    borderBottomLeftRadius: PORTAL_RADIUS,
  },
  portalHalfTop: {
    width: PORTAL_SIZE,
    height: PORTAL_RADIUS,
    top: -PORTAL_RADIUS * 0.6,
    left: '50%',
    marginLeft: -PORTAL_RADIUS,
    borderTopLeftRadius: PORTAL_RADIUS,
    borderTopRightRadius: PORTAL_RADIUS,
  },
  portalHalfBottom: {
    width: PORTAL_SIZE,
    height: PORTAL_RADIUS,
    bottom: -PORTAL_RADIUS * 0.6,
    left: '50%',
    marginLeft: -PORTAL_RADIUS,
    borderBottomLeftRadius: PORTAL_RADIUS,
    borderBottomRightRadius: PORTAL_RADIUS,
  },
  actionResultOverlay: {
    position: 'absolute',
    top: '45%',
    alignSelf: 'center',
    paddingHorizontal: 18,
    paddingVertical: 10,
    borderRadius: 999,
    backgroundColor: 'rgba(15, 23, 42, 0.82)',
  },
  actionResultText: {
    fontSize: 15,
    fontWeight: '700',
    letterSpacing: 0.5,
  },
  orbLayer: {
    position: 'absolute',
    top: 0,
    right: 0,
    bottom: 0,
    left: 0,
    overflow: 'visible',
  },
  gradOrbBase: {
    position: 'absolute',
    width: ORB_SIZE,
    height: ORB_SIZE,
    borderRadius: ORB_SIZE / 2,
    opacity: 0,
    overflow: 'hidden',
    shadowOpacity: 0.32,
    shadowRadius: 28,
    shadowOffset: { width: 0, height: 0 },
    elevation: 12,
  },
  gradOrbLike: {
    right: -ORB_SIZE / 2,
    top: '50%',
    marginTop: -(ORB_SIZE / 2),
    shadowColor: '#f43f5e',
  },
  gradOrbDislike: {
    left: -ORB_SIZE / 2,
    top: '50%',
    marginTop: -(ORB_SIZE / 2),
    shadowColor: '#64748b',
  },
  gradOrbSkipTop: {
    top: -ORB_SIZE / 2,
    left: '50%',
    marginLeft: -(ORB_SIZE / 2),
    shadowColor: '#2563eb',
  },
  gradOrbSkipBottom: {
    bottom: -ORB_SIZE / 2,
    left: '50%',
    marginLeft: -(ORB_SIZE / 2),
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
    backgroundColor: 'rgba(244, 63, 94, 0.22)',
  },
  tintOverlayDislike: {
    backgroundColor: 'rgba(100, 116, 139, 0.22)',
  },
  tintOverlaySkip: {
    backgroundColor: 'rgba(37, 99, 235, 0.22)',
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
