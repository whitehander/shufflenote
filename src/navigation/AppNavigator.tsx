import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  Animated,
  AppState,
  Dimensions,
  Keyboard,
  PanResponder,
  StyleSheet,
  Text,
  TouchableOpacity,
  useWindowDimensions,
  View,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Ionicons } from '@expo/vector-icons';
import { LinearGradient } from 'expo-linear-gradient';
import { GlassSurface } from '@/components/GlassSurface';
import { WritingScreen } from '@/features/writing/screens/WritingScreen';
import { ShuffleScreen } from '@/features/shuffle/screens/ShuffleScreen';
import { RankingScreen } from '@/features/ranking/screens/RankingScreen';
import { AllNotesScreen } from '@/features/all-notes/screens/AllNotesScreen';
import SettingsScreen from '@/features/settings/screens/SettingsScreen';
import { CloudKitService } from '@/services/cloudKit';
import { useNotesStore } from '@/store/useNotesStore';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';
import { triggerButtonHaptic } from '@/utils/haptics';

const MAIN_ROUTES = [
  { key: 'writing', icon: 'create' as const },
  { key: 'shuffle', icon: 'shuffle' as const },
  { key: 'ranking', icon: 'trophy' as const },
  { key: 'all', icon: 'reader' as const },
] as const;

type MainRouteKey = typeof MAIN_ROUTES[number]['key'];
type RouteKey = MainRouteKey | 'settings';

type NewNoteHandler = (() => void) | null;
type DeleteNoteHandler = (() => void) | null;

const SIDEBAR_WIDTH = 180;
const DESKTOP_SIDEBAR_WIDTH = 220;
const DESKTOP_BREAKPOINT = 900;
const TOP_BAR_HEIGHT = 60;

export const AppNavigator = () => {
  const insets = useSafeAreaInsets();
  const { width } = useWindowDimensions();
  const [activeRoute, setActiveRoute] = useState<RouteKey>(() => {
    const initialWidth = Dimensions.get('window').width;
    return initialWidth >= DESKTOP_BREAKPOINT ? 'all' : 'writing';
  });
  const [editingNoteId, setEditingNoteId] = useState<string | null>(null);
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const translateX = useRef(new Animated.Value(-SIDEBAR_WIDTH)).current;
  const newNoteHandler = useRef<NewNoteHandler>(null);
  const deleteNoteHandler = useRef<DeleteNoteHandler>(null);
  const lastBackgroundTime = useRef<number | null>(null);

  const hydrate = useNotesStore((state) => state.hydrate);
  const syncWithCloud = useNotesStore((state) => state.syncWithCloud);
  const autoNewNoteEnabled = useNotesStore((state) => state.preferences.autoNewNoteEnabled);
  const autoNewNoteDelaySeconds = useNotesStore((state) => state.preferences.autoNewNoteDelaySeconds);
  const appStoreScreenshotRoute = useNotesStore((state) => state.preferences.appStoreScreenshotRoute);
  const iCloudSyncEnabled = useNotesStore((state) => state.preferences.iCloudSyncEnabled);
  const { colors, mode } = useTheme();
  const { t } = useTranslation();
  const showNewNote = activeRoute !== 'shuffle';
  const isDesktopLayout = width >= DESKTOP_BREAKPOINT;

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

  const registerDeleteNoteHandler = useCallback((handler: DeleteNoteHandler) => {
    deleteNoteHandler.current = handler;
  }, []);

  const clearEditingNote = useCallback(() => {
    setEditingNoteId(null);
  }, []);

  const handleEditNote = useCallback(
    (noteId: string) => {
      setEditingNoteId(noteId);
      setActiveRoute('writing');
      if (!isDesktopLayout) {
        closeSidebar();
      }
    },
    [closeSidebar, isDesktopLayout],
  );

  const handleRouteChange = useCallback(
    (route: RouteKey) => {
      setActiveRoute(route);
      if (!isDesktopLayout) {
        closeSidebar();
      }
    },
    [closeSidebar, isDesktopLayout],
  );

  const triggerNewNote = useCallback(() => {
    setEditingNoteId(null);
    if (activeRoute !== 'writing') {
      setActiveRoute('writing');
      if (!isDesktopLayout) {
        closeSidebar();
      }
      requestAnimationFrame(() => newNoteHandler.current?.());
      return;
    }
    if (!isDesktopLayout) {
      closeSidebar();
    }
    newNoteHandler.current?.();
  }, [activeRoute, closeSidebar, isDesktopLayout]);

  const triggerDeleteNote = useCallback(() => {
    if (activeRoute !== 'writing') {
      return;
    }
    deleteNoteHandler.current?.();
  }, [activeRoute]);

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

  useEffect(() => {
    if (iCloudSyncEnabled) {
      void CloudKitService.ensureSubscription().catch((error) => {
        console.error('CloudKit subscription setup failed:', error instanceof Error ? error.message : String(error));
      });
    }
    const subscription = CloudKitService.subscribeToRemoteChanges(() => {
      void syncWithCloud();
    });

    return () => {
      subscription.remove();
    };
  }, [iCloudSyncEnabled, syncWithCloud]);

  useEffect(() => {
    if (!appStoreScreenshotRoute) {
      return;
    }
    setActiveRoute(appStoreScreenshotRoute);
  }, [appStoreScreenshotRoute]);

  const screenBackgroundColor = colors.background;

  const renderActiveRoute = useCallback(() => {
    switch (activeRoute) {
      case 'writing':
        return (
          <WritingScreen
            editingNoteId={editingNoteId}
            onEditingNoteCleared={clearEditingNote}
            registerDeleteNoteHandler={registerDeleteNoteHandler}
            registerNewNoteHandler={registerNewNoteHandler}
          />
        );
      case 'shuffle':
        return <ShuffleScreen />;
      case 'ranking':
        return <RankingScreen />;
      case 'all':
        return <AllNotesScreen onEditNote={handleEditNote} />;
      case 'settings':
        return <SettingsScreen />;
      default:
        return (
          <WritingScreen
            editingNoteId={editingNoteId}
            onEditingNoteCleared={clearEditingNote}
            registerDeleteNoteHandler={registerDeleteNoteHandler}
            registerNewNoteHandler={registerNewNoteHandler}
          />
        );
    }
  }, [
    activeRoute,
    clearEditingNote,
    editingNoteId,
    handleEditNote,
    registerDeleteNoteHandler,
    registerNewNoteHandler,
  ]);

  useEffect(() => {
    const subscription = AppState.addEventListener('change', (nextState) => {
      if (nextState === 'background' || nextState === 'inactive') {
        lastBackgroundTime.current = Date.now();
        return;
      }

      if (nextState === 'active') {
        if (iCloudSyncEnabled) {
          void syncWithCloud();
        }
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
  }, [autoNewNoteEnabled, autoNewNoteDelaySeconds, iCloudSyncEnabled, syncWithCloud, triggerNewNote]);

  const renderDesktopSidebar = () => (
    <GlassSurface
      colorScheme="dark"
      fallbackStyle={{ backgroundColor: colors.sidebarBackground }}
      style={[
        styles.sidebarGlass,
        styles.desktopSidebarGlass,
        {
          borderColor: colors.glassBorder,
          paddingTop: insets.top + 18,
        },
      ]}
      tintColor={colors.sidebarBackground}
    >
      <View style={styles.sidebarHeader}>
        <Text style={[styles.sidebarAppName, { color: colors.sidebarTextActive }]}>ShuffleNote</Text>
      </View>
      {MAIN_ROUTES.map((route, index) => {
        const focused = route.key === activeRoute;
        return (
          <View key={route.key}>
            <TouchableOpacity
              style={[
                styles.sidebarItem,
                focused && { backgroundColor: colors.sidebarItemActiveBackground },
              ]}
              onPress={() => {
                triggerButtonHaptic();
                handleRouteChange(route.key);
              }}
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
            {index < MAIN_ROUTES.length - 1 && (
              <LinearGradient
                colors={[colors.glassBorder, 'transparent']}
                start={{ x: 0, y: 0 }}
                end={{ x: 1, y: 0 }}
                style={styles.sidebarSeparator}
              />
            )}
          </View>
        );
      })}

      <View style={styles.sidebarFooterSpacer} />
      <LinearGradient
        colors={[colors.glassBorder, 'transparent']}
        start={{ x: 0, y: 0 }}
        end={{ x: 1, y: 0 }}
        style={styles.sidebarSeparator}
      />
      <TouchableOpacity
        style={styles.sidebarItem}
        onPress={() => {
          triggerButtonHaptic();
          triggerNewNote();
        }}
        activeOpacity={0.8}
      >
        <Ionicons name="add-circle" size={19} color={colors.sidebarText} />
        <Text style={[styles.sidebarLabel, { color: colors.sidebarText }]}>{t('nav.actions.newNote')}</Text>
      </TouchableOpacity>
      <LinearGradient
        colors={[colors.glassBorder, 'transparent']}
        start={{ x: 0, y: 0 }}
        end={{ x: 1, y: 0 }}
        style={styles.sidebarSeparator}
      />
      <TouchableOpacity
        style={[
          styles.sidebarItem,
          activeRoute === 'settings' && { backgroundColor: colors.sidebarItemActiveBackground },
        ]}
        onPress={() => {
          triggerButtonHaptic();
          handleRouteChange('settings');
        }}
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
    </GlassSurface>
  );

  if (isDesktopLayout) {
    return (
      <View style={[styles.root, styles.desktopRoot, { backgroundColor: screenBackgroundColor }]}>
        <View style={styles.desktopSidebar}>{renderDesktopSidebar()}</View>
        <View style={[styles.desktopContent, { backgroundColor: screenBackgroundColor }]}>
          {renderActiveRoute()}
        </View>
      </View>
    );
  }

  return (
    <View style={[styles.root, { backgroundColor: screenBackgroundColor }]}>
      <Animated.View
        style={[
          styles.sidebar,
          {
            transform: [{ translateX }],
          },
        ]}
      >
        <GlassSurface
          colorScheme="dark"
          fallbackStyle={{ backgroundColor: colors.sidebarBackground }}
          style={[
            styles.sidebarGlass,
            {
              borderColor: colors.glassBorder,
              paddingTop: insets.top + 12,
            },
          ]}
          tintColor={colors.sidebarBackground}
        >
          <View style={styles.sidebarHeader}>
            <Text style={[styles.sidebarAppName, { color: colors.sidebarTextActive }]}>ShuffleNote</Text>
          </View>
          {MAIN_ROUTES.map((route, index) => {
            const focused = route.key === activeRoute;
            return (
              <View key={route.key}>
                <TouchableOpacity
                  style={[
                    styles.sidebarItem,
                    { backgroundColor: 'transparent' },
                    focused && { backgroundColor: colors.sidebarItemActiveBackground },
                  ]}
                  onPress={() => {
                    triggerButtonHaptic();
                    handleRouteChange(route.key);
                  }}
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
                {index < MAIN_ROUTES.length - 1 && (
                  <LinearGradient
                    colors={[colors.glassBorder, 'transparent']}
                    start={{ x: 0, y: 0 }}
                    end={{ x: 1, y: 0 }}
                    style={styles.sidebarSeparator}
                  />
                )}
              </View>
            );
          })}

          <View style={styles.sidebarFooterSpacer} />
          <LinearGradient
            colors={[colors.glassBorder, 'transparent']}
            start={{ x: 0, y: 0 }}
            end={{ x: 1, y: 0 }}
            style={styles.sidebarSeparator}
          />
          <TouchableOpacity
            style={[
              styles.sidebarItem,
              { backgroundColor: 'transparent' },
              activeRoute === 'settings' && { backgroundColor: colors.sidebarItemActiveBackground },
            ]}
            onPress={() => {
              triggerButtonHaptic();
              handleRouteChange('settings');
            }}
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
        </GlassSurface>
      </Animated.View>

      {sidebarOpen && (
        <TouchableOpacity
          style={[styles.backdrop, { backgroundColor: 'transparent' }]}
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

      <View style={[styles.topBarContainer, { paddingTop: insets.top + 12 }]} pointerEvents="box-none">
        <View style={styles.topBar}>
          <GlassSurface
            colorScheme={mode}
            fallbackStyle={{
              backgroundColor: colors.glassControlFallback,
              borderColor: colors.glassBorder,
            }}
            glassEffectStyle="regular"
            isInteractive
            style={[styles.iconGlass, { borderColor: colors.glassBorder }]}
            tintColor={colors.glassTint}
          >
            <TouchableOpacity
              onPress={() => {
                triggerButtonHaptic();
                toggleSidebar();
              }}
              style={styles.iconButton}
              hitSlop={16}
            >
              <Ionicons name="menu" size={24} color={colors.text} />
            </TouchableOpacity>
          </GlassSurface>
          <View style={styles.topBarTitleWrapper} />
          {showNewNote ? (
            <View style={styles.topBarActions}>
              {activeRoute === 'writing' && (
                <GlassSurface
                  colorScheme={mode}
                  fallbackStyle={{
                    backgroundColor: colors.glassControlFallback,
                    borderColor: colors.glassBorder,
                  }}
                  glassEffectStyle="regular"
                  isInteractive
                  style={[styles.iconGlass, { borderColor: colors.glassBorder }]}
                  tintColor={colors.glassTint}
                >
                  <TouchableOpacity
                    onPress={() => {
                      triggerButtonHaptic();
                      triggerDeleteNote();
                    }}
                    style={styles.iconButton}
                    hitSlop={16}
                  >
                    <Ionicons name="trash-outline" size={24} color="#dc2626" />
                  </TouchableOpacity>
                </GlassSurface>
              )}
              <GlassSurface
                colorScheme={mode}
                fallbackStyle={{
                  backgroundColor: colors.glassControlFallback,
                  borderColor: colors.glassBorder,
                }}
                glassEffectStyle="regular"
                isInteractive
                style={[styles.iconGlass, { borderColor: colors.glassBorder }]}
                tintColor={colors.glassTint}
              >
                <TouchableOpacity
                  onPress={() => {
                    triggerButtonHaptic();
                    triggerNewNote();
                  }}
                  style={styles.iconButton}
                  hitSlop={16}
                >
                  <Ionicons name="add-circle" size={28} color={colors.text} />
                </TouchableOpacity>
              </GlassSurface>
            </View>
          ) : (
            <View style={styles.iconButtonPlaceholder} />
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
  desktopRoot: {
    flexDirection: 'row',
  },
  desktopSidebar: {
    width: DESKTOP_SIDEBAR_WIDTH,
  },
  desktopContent: {
    flex: 1,
    minWidth: 0,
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
    zIndex: 30,
  },
  sidebarGlass: {
    flex: 1,
    paddingHorizontal: 0,
    paddingBottom: 24,
    borderRightWidth: 1,
    borderTopRightRadius: 28,
    borderBottomRightRadius: 28,
    overflow: 'hidden',
  },
  desktopSidebarGlass: {
    borderTopRightRadius: 0,
    borderBottomRightRadius: 0,
  },
  sidebarHeader: {
    marginBottom: 24,
    paddingHorizontal: 16,
  },
  sidebarAppName: {
    fontSize: 20,
    fontWeight: '700',
    letterSpacing: 0.4,
  },
  sidebarItem: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingVertical: 14,
    paddingHorizontal: 16,
    borderRadius: 0,
    gap: 12,
    marginBottom: 0,
  },
  sidebarLabel: {
    fontSize: 15,
    fontWeight: '600',
  },
  sidebarSeparator: {
    height: 1,
    width: '100%',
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
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    borderRadius: 999,
  },
  iconGlass: {
    width: 44,
    height: 44,
    borderRadius: 22,
    borderWidth: 1,
    overflow: 'hidden',
  },
  topBarTitleWrapper: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 12,
  },
  topBarActions: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
  },
  topBarTitle: {
    fontSize: 16,
    fontWeight: '700',
  },
  iconButtonPlaceholder: {
    width: 44,
    height: 44,
  },
});
