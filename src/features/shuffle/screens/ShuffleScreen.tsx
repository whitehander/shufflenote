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
import { GlassSurface } from '@/components/GlassSurface';
import { NoteContentText } from '@/components/NoteContentText';
import { useNotesStore } from '@/store/useNotesStore';
import { distanceInMeters, getCurrentPosition, reverseGeocodeShort, UNKNOWN_LOCATION_TOKEN, LOCATION_FAILED_TOKEN } from '@/services/location';
import { useTheme } from '@/theme';
import { formatDateTime } from '@/utils/datetime';
import { triggerButtonHaptic } from '@/utils/haptics';
import { formatLikeScore } from '@/utils/likes';
import { useTranslation } from '@/i18n';

const ACTION_BUTTONS = [
  { key: 'dislike', delta: -1, color: '#64748b' },
  { key: 'skip', delta: 0, color: '#2563eb' },
  { key: 'like', delta: 1, color: '#f43f5e' },
  { key: 'back', delta: 0, color: '#f59e0b' },
] as const;

type ActionKey = typeof ACTION_BUTTONS[number]['key'];

type HapticKey = 'like' | 'dislike' | 'skipUp' | 'skipDown';

const HORIZONTAL_THRESHOLD = 90;
const VERTICAL_THRESHOLD = 120;
const ACTION_RESULT_ACCENT = {
  like: '#f43f5e',
  dislike: '#64748b',
  skip: '#2563eb',
} as const;

const LOCATION_PLACEHOLDER = {
  none: '__NONE__',
  error: '__ERROR__',
} as const;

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
  const { colors, mode } = useTheme();
  const { t } = useTranslation();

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
    const inboxNotes = notes.filter((note) => note.mailbox === 'inbox');
    if (!useProximity || !coords) {
      return inboxNotes;
    }
    return inboxNotes.filter((note) => {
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
  const actionResultAccent = actionResultKey ? ACTION_RESULT_ACCENT[actionResultKey] : null;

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

  const cardLikeTintOpacity = likeProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [0, 0.45],
  });
  const cardDislikeTintOpacity = dislikeProgress.interpolate({
    inputRange: [0, 1],
    outputRange: [0, 0.45],
  });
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
      triggerButtonHaptic();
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
    triggerButtonHaptic();
    deckSignatureRef.current = filteredNotes.map((note) => note.id).join('|');
    rebuildDeck(filteredNotes);
    resetHapticLevels();
  }, [filteredNotes, rebuildDeck, resetHapticLevels]);

  const toggleProximity = useCallback(() => {
    triggerButtonHaptic();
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
        return { ...prev, [currentNote.id]: LOCATION_PLACEHOLDER.none };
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
          let normalized = label;
          if (label === UNKNOWN_LOCATION_TOKEN) {
            normalized = LOCATION_PLACEHOLDER.none;
          } else if (label === LOCATION_FAILED_TOKEN) {
            normalized = LOCATION_PLACEHOLDER.error;
          }
          return { ...prev, [currentNote.id]: normalized };
        });
      })
      .catch(() => {
        if (cancelled) return;
        setLocationLabels((prev) => {
          if (prev[currentNote.id]) {
            return prev;
          }
          return { ...prev, [currentNote.id]: LOCATION_PLACEHOLDER.error };
        });
      });
    return () => {
      cancelled = true;
    };
  }, [currentNote, currentNoteLabel, useProximity]);

  const proximityActive = useProximity && coords;

  const resolveStoredLocationLabel = useCallback((value: string | undefined) => {
    if (value === LOCATION_PLACEHOLDER.none) {
      return t('shuffle.location.none');
    }
    if (value === LOCATION_PLACEHOLDER.error) {
      return t('shuffle.location.error');
    }
    return value;
  }, [t]);

  const locationLabel = !useProximity && currentNote
    ? resolveStoredLocationLabel(currentNoteLabel) ?? (currentNote.latitude != null && currentNote.longitude != null ? t('shuffle.location.loading') : t('shuffle.location.none'))
    : null;

  return (
    <View style={[styles.container, { backgroundColor: colors.background }]}>
      <View style={styles.headerRow}>
        <GlassSurface
          colorScheme={mode}
          fallbackStyle={{ backgroundColor: colors.glassControlFallback, borderColor: colors.glassBorder }}
          glassEffectStyle="regular"
          isInteractive
          style={[
            styles.proximityGlass,
            { borderColor: proximityActive ? colors.sidebarItemActiveBackground : colors.glassBorder },
          ]}
          tintColor={proximityActive ? colors.sidebarItemActiveBackground : colors.glassTint}
        >
          <TouchableOpacity style={styles.proximityButton} onPress={toggleProximity} activeOpacity={0.85}>
            <Text style={styles.proximityEmoji}>📍</Text>
            <View
              style={[
                styles.statusBadge,
                {
                  backgroundColor: proximityActive ? colors.sidebarItemActiveBackground : 'rgba(148, 163, 184, 0.3)',
                },
              ]}
            >
              <Text style={styles.statusLabel}>
                {proximityActive ? t('shuffle.proximity.on') : t('shuffle.proximity.off')}
              </Text>
            </View>
          </TouchableOpacity>
        </GlassSurface>
      </View>

      {loadingLocation && (
        <View style={styles.loadingRow}>
          <ActivityIndicator />
          <Text style={[styles.loadingText, { color: colors.mutedText }]}>{t('shuffle.loadingLocation')}</Text>
        </View>
      )}

      {currentNote ? (
        <View style={styles.cardWrapper}>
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
              <Text style={[styles.cardMeta, { color: colors.mutedText }]}>
                {t('shuffle.remaining', { count: remainingCount })}
              </Text>
              <Text style={[styles.cardMeta, { color: colors.mutedText }]}>
                {formatLikeScore(currentNote.likeScore)}
              </Text>
            </View>

            {locationLabel && (
              <Text style={[styles.cardMeta, styles.locationMeta, { color: colors.mutedText }]}>📍 {locationLabel}</Text>
            )}

            <View style={styles.cardBody}>
              <NoteContentText
                content={currentNote.content}
                firstLineStyle={styles.noteFirstLine}
                restStyle={styles.noteRest}
                style={[styles.noteContent, { color: colors.text }]}
              />
            </View>
            <Text style={[styles.cardFooter, { color: colors.mutedText }]}>
              {t('shuffle.recordedAt', { datetime: formatDateTime(currentNote.createdAt, preferences.dateFormat) })}
            </Text>
          </Animated.View>
          {actionResultKey && actionResultAccent && (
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
              <Text style={[styles.actionResultText, { color: actionResultAccent }]}>
                {t(`shuffle.result.${actionResultKey}`)}
              </Text>
            </Animated.View>
          )}
        </View>
      ) : (
        <View style={[styles.emptyState, { borderColor: colors.border }]}>
          <Text style={[styles.emptyTitle, { color: colors.text }]}>{t('shuffle.emptyTitle')}</Text>
          <Text style={[styles.emptyDescription, { color: colors.mutedText }]}>{t('shuffle.emptyDescription')}</Text>
          <GlassSurface
            colorScheme={mode}
            fallbackStyle={{ backgroundColor: colors.sidebarItemActiveBackground }}
            glassEffectStyle="regular"
            isInteractive
            style={styles.shuffleButtonGlass}
            tintColor={colors.sidebarItemActiveBackground}
          >
            <TouchableOpacity style={styles.shuffleButton} onPress={handleReshuffle} activeOpacity={0.85}>
              <Text style={styles.shuffleLabel}>{t('shuffle.reshuffle')}</Text>
            </TouchableOpacity>
          </GlassSurface>
        </View>
      )}

      <View style={styles.actionsRow}>
        {ACTION_BUTTONS.map((action) => {
          const disabled =
            (action.key === 'back' && history.length === 0) ||
            (!currentNote && action.key !== 'back') ||
            isAnimating;

          return (
            <GlassSurface
              key={action.key}
              colorScheme={mode}
              fallbackStyle={{
                backgroundColor: disabled ? colors.glassControlFallback : action.color,
                borderColor: disabled ? colors.glassBorder : action.color,
              }}
              glassEffectStyle="regular"
              isInteractive
              style={[styles.actionButtonGlass, { borderColor: disabled ? colors.glassBorder : action.color }]}
              tintColor={disabled ? colors.glassTint : action.color}
            >
              <TouchableOpacity
                style={styles.actionButton}
                onPress={() => handleManualAction(action.key)}
                disabled={disabled}
                activeOpacity={0.85}
              >
                <Text style={[styles.actionLabel, disabled && { color: colors.mutedText }]}>
                  {t(`shuffle.actions.${action.key}`)}
                </Text>
              </TouchableOpacity>
            </GlassSurface>
          );
        })}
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
  proximityGlass: {
    borderRadius: 999,
    borderWidth: 1,
    overflow: 'hidden',
  },
  proximityButton: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    paddingHorizontal: 16,
    paddingVertical: 10,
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
    minHeight: 0,
    position: 'relative',
    paddingTop: 8,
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
  card: {
    flex: 1,
    height: '100%',
    maxHeight: '100%',
    minHeight: 0,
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
    flex: 1,
    minHeight: 0,
    maxHeight: '100%',
    overflow: 'hidden',
  },
  noteContent: {
    fontSize: 18,
    lineHeight: 26,
    flexShrink: 1,
  },
  noteFirstLine: {
    fontSize: 21,
    lineHeight: 29,
    fontWeight: '800',
  },
  noteRest: {
    fontSize: 18,
    lineHeight: 26,
    fontWeight: '400',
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
    paddingHorizontal: 24,
    paddingVertical: 12,
    borderRadius: 999,
  },
  shuffleButtonGlass: {
    marginTop: 8,
    borderRadius: 999,
    overflow: 'hidden',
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
  actionButtonGlass: {
    flex: 1,
    borderRadius: 18,
    borderWidth: 1,
    overflow: 'hidden',
  },
  actionButton: {
    paddingVertical: 14,
    alignItems: 'center',
  },
  actionLabel: {
    color: '#fff',
    fontWeight: '700',
    fontSize: 15,
  },
});
