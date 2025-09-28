import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Animated, AppState, Keyboard, PanResponder, StyleSheet, Text, TouchableOpacity, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Ionicons } from '@expo/vector-icons';
import { WritingScreen } from '@/features/writing/screens/WritingScreen';
import { ShuffleScreen } from '@/features/shuffle/screens/ShuffleScreen';
import { RankingScreen } from '@/features/ranking/screens/RankingScreen';
import { AllNotesScreen } from '@/features/all-notes/screens/AllNotesScreen';
import SettingsScreen from '@/features/settings/screens/SettingsScreen';
import { useNotesStore } from '@/store/useNotesStore';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';

const MAIN_ROUTES = [
  { key: 'writing', icon: 'create' as const },
  { key: 'shuffle', icon: 'shuffle' as const },
  { key: 'ranking', icon: 'trophy' as const },
  { key: 'all', icon: 'reader' as const },
] as const;

type MainRouteKey = typeof MAIN_ROUTES[number]['key'];
type RouteKey = MainRouteKey | 'settings';

type NewNoteHandler = (() => void) | null;

const SIDEBAR_WIDTH = 260;
const TOP_BAR_HEIGHT = 60;

export const AppNavigator = () => {
  const insets = useSafeAreaInsets();
  const [activeRoute, setActiveRoute] = useState<RouteKey>('writing');
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const translateX = useRef(new Animated.Value(-SIDEBAR_WIDTH)).current;
  const newNoteHandler = useRef<NewNoteHandler>(null);
  const lastBackgroundTime = useRef<number | null>(null);

  const hydrate = useNotesStore((state) => state.hydrate);
  const writingBackgroundColorLight = useNotesStore((state) => state.preferences.writingBackgroundColor);
  const writingBackgroundColorDark = useNotesStore((state) => state.preferences.writingBackgroundColorDark);
  const autoNewNoteEnabled = useNotesStore((state) => state.preferences.autoNewNoteEnabled);
  const autoNewNoteDelaySeconds = useNotesStore((state) => state.preferences.autoNewNoteDelaySeconds);
  const { colors, mode } = useTheme();
  const { t } = useTranslation();
  const writingBackgroundColor = mode === 'dark' ? writingBackgroundColorDark : writingBackgroundColorLight;
  const activeTitle = t(`nav.titles.${activeRoute}`);
  const showNewNote = activeRoute !== 'shuffle';

  const openSidebar = useCallback(() => {
    if (activeRoute === 'writing') {
      Keyboard.dismiss();
    }
    setSidebarOpen(true);
    Animated.timing(translateX, {
      toValue: 0,
      duration: 180,
      useNativeDriver: true,
    }).start();
  }, [activeRoute, translateX]);

  const closeSidebar = useCallback(() => {
    Animated.timing(translateX, {
      toValue: -SIDEBAR_WIDTH,
      duration: 180,
      useNativeDriver: true,
    }).start(() => setSidebarOpen(false));
  }, [translateX]);

  const toggleSidebar = useCallback(() => {
    sidebarOpen ? closeSidebar() : openSidebar();
  }, [sidebarOpen, closeSidebar, openSidebar]);

  const registerNewNoteHandler = useCallback((handler: NewNoteHandler) => {
    newNoteHandler.current = handler;
  }, []);

  const handleRouteChange = useCallback(
    (route: RouteKey) => {
      setActiveRoute(route);
      closeSidebar();
    },
    [closeSidebar],
  );

  const triggerNewNote = useCallback(() => {
    if (activeRoute !== 'writing') {
      setActiveRoute('writing');
      closeSidebar();
      requestAnimationFrame(() => newNoteHandler.current?.());
      return;
    }
    closeSidebar();
    newNoteHandler.current?.();
  }, [activeRoute, closeSidebar]);

  const panResponder = useMemo(
    () =>
      PanResponder.create({
        onMoveShouldSetPanResponder: (_, g) => {
          const { dx, dy, moveX } = g;
          if (Math.abs(dx) <= Math.abs(dy)) return false;
          if (!sidebarOpen) {
            return dx > 15 && moveX < 60;
          }
          return dx < -15;
        },
        onPanResponderMove: (_, g) => {
          if (!sidebarOpen && g.dx > 40) {
            openSidebar();
          } else if (sidebarOpen && g.dx < -40) {
            closeSidebar();
          }
        },
        onPanResponderRelease: (_, g) => {
          if (!sidebarOpen && g.dx > 60) {
            openSidebar();
          } else if (sidebarOpen && g.dx < -60) {
            closeSidebar();
          }
        },
      }),
    [sidebarOpen, closeSidebar, openSidebar],
  );

  useEffect(() => {
    hydrate();
  }, [hydrate]);

  const screenBackgroundColor = activeRoute === 'writing' ? writingBackgroundColor : colors.background;

  const renderActiveRoute = useCallback(() => {
    switch (activeRoute) {
      case 'writing':
        return <WritingScreen registerNewNoteHandler={registerNewNoteHandler} />;
      case 'shuffle':
        return <ShuffleScreen />;
      case 'ranking':
        return <RankingScreen />;
      case 'all':
        return <AllNotesScreen />;
      case 'settings':
        return <SettingsScreen />;
      default:
        return <WritingScreen registerNewNoteHandler={registerNewNoteHandler} />;
    }
  }, [activeRoute, registerNewNoteHandler]);

  useEffect(() => {
    const subscription = AppState.addEventListener('change', (nextState) => {
      if (nextState === 'background' || nextState === 'inactive') {
        lastBackgroundTime.current = Date.now();
        return;
      }

      if (nextState === 'active') {
        const last = lastBackgroundTime.current;
        lastBackgroundTime.current = null;
        if (!autoNewNoteEnabled || last == null) {
          return;
        }
        const diff = Date.now() - last;
        if (diff >= autoNewNoteDelaySeconds * 1000) {
          triggerNewNote();
        }
      }
    });

    return () => {
      subscription.remove();
    };
  }, [autoNewNoteEnabled, autoNewNoteDelaySeconds, triggerNewNote]);

  // 파란색과 흰색 이중 선이 꼬인 리본처럼 보이도록 각 레이어의 위치와 방향을 정의한다.
  const twistLayers = useMemo(
    () => [
      { offset: 0, direction: 1 },
      { offset: 16, direction: -1 },
      { offset: 32, direction: 1 },
    ],
    [],
  );

  return (
    <View style={[styles.root, { backgroundColor: screenBackgroundColor }]}>
      <Animated.View
        style={[
          styles.sidebar,
          {
            paddingTop: insets.top + 12,
            transform: [{ translateX }],
            backgroundColor: colors.sidebarBackground,
          },
        ]}
      >
        <View style={styles.sidebarHeader}>
          <View style={styles.sidebarBrandMark}>
            {twistLayers.map((layer, index) => {
              const angle = 32;
              const translate = 10;
              return (
                <View key={`twist-${index}`}>
                  <View
                    style={[
                      styles.sidebarTwistLine,
                      {
                        backgroundColor: colors.sidebarItemActiveBackground,
                        transform: [
                          { translateY: layer.offset },
                          { rotate: `${layer.direction * angle}deg` },
                          { translateX: layer.direction * -translate },
                        ],
                      },
                    ]}
                  />
                  <View
                    style={[
                      styles.sidebarTwistLine,
                      {
                        backgroundColor: '#ffffff',
                        transform: [
                          { translateY: layer.offset },
                          { rotate: `${layer.direction * -angle}deg` },
                          { translateX: layer.direction * translate },
                        ],
                      },
                    ]}
                  />
                </View>
              );
            })}
          </View>
          <View style={styles.sidebarTitleWrap}>
            <Text style={[styles.sidebarAppName, { color: colors.sidebarTextActive }]}>ShuffleNote</Text>
          </View>
        </View>
        {MAIN_ROUTES.map((route) => {
          const focused = route.key === activeRoute;
          return (
            <TouchableOpacity
              key={route.key}
              style={[
                styles.sidebarItem,
                { backgroundColor: colors.sidebarItemBackground },
                focused && { backgroundColor: colors.sidebarItemActiveBackground },
              ]}
              onPress={() => handleRouteChange(route.key)}
              activeOpacity={0.8}
            >
              <Ionicons
                name={route.icon}
                size={18}
                color={focused ? colors.sidebarTextActive : colors.sidebarText}
              />
              <Animated.Text
                style={[styles.sidebarLabel, { color: focused ? colors.sidebarTextActive : colors.sidebarText }]}
              >
                {t(`nav.tabs.${route.key}`)}
              </Animated.Text>
            </TouchableOpacity>
          );
        })}

        <View style={styles.sidebarFooterSpacer} />
        <TouchableOpacity
          style={[
            styles.sidebarItem,
            { backgroundColor: colors.sidebarItemBackground },
            activeRoute === 'settings' && { backgroundColor: colors.sidebarItemActiveBackground },
          ]}
          onPress={() => handleRouteChange('settings')}
          activeOpacity={0.8}
        >
          <Ionicons
            name="settings"
            size={18}
            color={activeRoute === 'settings' ? colors.sidebarTextActive : colors.sidebarText}
          />
          <Text style={[styles.sidebarLabel, { color: activeRoute === 'settings' ? colors.sidebarTextActive : colors.sidebarText }]}>
            {t('nav.tabs.settings')}
          </Text>
        </TouchableOpacity>
      </Animated.View>

      {sidebarOpen && (
        <TouchableOpacity
          style={[styles.backdrop, { backgroundColor: colors.overlay }]}
          activeOpacity={1}
          onPress={closeSidebar}
        />
      )}

      <View style={[styles.content, { backgroundColor: screenBackgroundColor }]} {...panResponder.panHandlers}>
        <View
          style={[
            styles.screenWrapper,
            {
              paddingBottom: insets.bottom + 12,
              paddingTop: insets.top + TOP_BAR_HEIGHT,
              backgroundColor: screenBackgroundColor,
            },
          ]}
        >
          {renderActiveRoute()}
        </View>
      </View>

      <View
        style={[styles.topBarContainer, { paddingTop: insets.top + 12, backgroundColor: screenBackgroundColor }]}
        pointerEvents="box-none"
      >
        <View style={styles.topBar}>
          <TouchableOpacity
            onPress={toggleSidebar}
            style={[styles.iconButton, { backgroundColor: colors.iconBackground, shadowColor: colors.iconShadow }]}
            hitSlop={16}
          >
            <Ionicons name="menu" size={24} color={colors.text} />
          </TouchableOpacity>
          <View style={styles.topBarTitleWrapper}>
            <Text style={[styles.topBarTitle, { color: colors.text }]} numberOfLines={1}>
              {activeTitle}
            </Text>
          </View>
          {showNewNote ? (
            <TouchableOpacity
              onPress={triggerNewNote}
              style={[styles.iconButton, { backgroundColor: colors.iconBackground, shadowColor: colors.iconShadow }]}
              hitSlop={16}
            >
              <Ionicons name="add-circle" size={28} color={colors.text} />
            </TouchableOpacity>
          ) : (
            <View style={[styles.iconButton, styles.iconButtonPlaceholder, { backgroundColor: colors.iconBackground }]}>
              <Ionicons name="add-circle" size={28} color={colors.text} />
            </View>
          )}
        </View>
      </View>
    </View>
  );
};

const styles = StyleSheet.create({
  root: {
    flex: 1,
  },
  content: {
    flex: 1,
  },
  topBarContainer: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    zIndex: 25,
    pointerEvents: 'box-none',
  },
  topBar: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 12,
    paddingHorizontal: 20,
  },
  sidebar: {
    position: 'absolute',
    top: 0,
    left: 0,
    width: SIDEBAR_WIDTH,
    bottom: 0,
    paddingHorizontal: 20,
    paddingBottom: 24,
    zIndex: 30,
  },
  sidebarHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 12,
    marginBottom: 24,
  },
  sidebarBrandMark: {
    width: 76,
    height: 48,
    position: 'relative',
    justifyContent: 'center',
  },
  sidebarTitleWrap: {
    flexDirection: 'column',
    gap: 6,
    flex: 1,
    justifyContent: 'center',
  },
  sidebarAppName: {
    fontSize: 20,
    fontWeight: '700',
    letterSpacing: 0.4,
  },
  sidebarTwistLine: {
    position: 'absolute',
    width: 84,
    height: 6,
    borderRadius: 999,
    opacity: 0.95,
  },
  sidebarItem: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingVertical: 14,
    paddingHorizontal: 16,
    borderRadius: 12,
    gap: 12,
    marginBottom: 12,
  },
  sidebarLabel: {
    fontSize: 15,
    fontWeight: '600',
  },
  sidebarFooterSpacer: {
    flex: 1,
  },
  backdrop: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    bottom: 0,
    zIndex: 20,
  },
  screenWrapper: {
    flex: 1,
    paddingHorizontal: 20,
  },
  iconButton: {
    padding: 8,
    borderRadius: 999,
  },
  topBarTitleWrapper: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 12,
  },
  topBarTitle: {
    fontSize: 16,
    fontWeight: '700',
  },
  iconButtonPlaceholder: {
    opacity: 0,
  },
});
