import { useCallback, useEffect, useRef, useState } from 'react';
import {
  AppState,
  Alert,
  Dimensions,
  Keyboard,
  Linking,
  Platform,
  StyleSheet,
  Text,
  TouchableOpacity,
  useWindowDimensions,
  View,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Ionicons } from '@expo/vector-icons';
import { LinearGradient } from 'expo-linear-gradient';
import { Tabs } from 'react-native-screens';
import { GlassSurface } from '@/components/GlassSurface';
import { WritingScreen } from '@/features/writing/screens/WritingScreen';
import { ShuffleScreen } from '@/features/shuffle/screens/ShuffleScreen';
import { AllNotesScreen } from '@/features/all-notes/screens/AllNotesScreen';
import SettingsScreen from '@/features/settings/screens/SettingsScreen';
import { ICloudDriveService } from '@/services/iCloudDrive';
import { acknowledgeSharedOpenRequests, drainSharedNotes } from '@/services/shareCaptureService';
import { useNotesStore } from '@/store/useNotesStore';
import { useTheme } from '@/theme';
import { useTranslation } from '@/i18n';
import { triggerButtonHaptic } from '@/utils/haptics';
import { createNativeTabAppearance } from '@/navigation/nativeTabAppearance';

const MAIN_ROUTES = [
  { key: 'writing', icon: 'create' as const, sfSymbol: 'square.and.pencil' },
  { key: 'shuffle', icon: 'shuffle' as const, sfSymbol: 'shuffle' },
  { key: 'ranking', icon: 'trophy' as const, sfSymbol: 'trophy' },
] as const;

type MainRouteKey = typeof MAIN_ROUTES[number]['key'];
type RouteKey = MainRouteKey | 'settings';

const MENU_ROUTES = [
  ...MAIN_ROUTES,
  { key: 'settings', icon: 'settings' as const, sfSymbol: 'gearshape' },
] as const;

const isRouteKey = (value: string): value is RouteKey => {
  return MENU_ROUTES.some((route) => route.key === value);
};

const normalizeRouteKey = (value: string | null | undefined): RouteKey | null => {
  if (value === 'all') {
    return 'ranking';
  }
  return value && isRouteKey(value) ? value : null;
};

type NewNoteHandler = (() => void) | null;
type DeleteNoteHandler = (() => void) | null;

const DESKTOP_SIDEBAR_WIDTH = 220;
const DESKTOP_BREAKPOINT = 900;
const TOP_BAR_HEIGHT = 60;
const BOTTOM_MENU_HEIGHT = 68;
const IOS_NATIVE_TAB_BAR_BASE_HEIGHT = 49;
const BOTTOM_MENU_MIN_BOTTOM_GAP = 10;
const BOTTOM_MENU_EXTRA_CONTENT_GAP = 20;
const BOTTOM_MENU_COMPACT_CONTENT_GAP = 8;
const FIXED_BOTTOM_CONTROL_OFFSET = 24;
const SHUFFLE_CONTENT_TOP_GAP = 8;
const SHUFFLE_CONTENT_BOTTOM_LIFT = 14;

const usesFixedBottomControls = (route: RouteKey) => route === 'writing' || route === 'shuffle';

export const AppNavigator = () => {
  const insets = useSafeAreaInsets();
  const { width } = useWindowDimensions();
  const [activeRoute, setActiveRoute] = useState<RouteKey>(() => {
    const initialWidth = Dimensions.get('window').width;
    return initialWidth >= DESKTOP_BREAKPOINT && Platform.OS !== 'ios' ? 'ranking' : 'writing';
  });
  const [editingNoteId, setEditingNoteId] = useState<string | null>(null);
  const [canDeleteWritingNote, setCanDeleteWritingNote] = useState(false);
  const newNoteHandler = useRef<NewNoteHandler>(null);
  const deleteNoteHandler = useRef<DeleteNoteHandler>(null);
  const prepareWritingTransition = useRef<(() => Promise<void>) | null>(null);
  const transitionPromise = useRef<Promise<void> | null>(null);
  const lastBackgroundTime = useRef<number | null>(null);

  const hydrate = useNotesStore((state) => state.hydrate);
  const syncWithCloud = useNotesStore((state) => state.syncWithCloud);
  const autoNewNoteEnabled = useNotesStore((state) => state.preferences.autoNewNoteEnabled);
  const autoNewNoteDelaySeconds = useNotesStore((state) => state.preferences.autoNewNoteDelaySeconds);
  const appStoreScreenshotRoute = useNotesStore((state) => state.preferences.appStoreScreenshotRoute);
  const iCloudSyncEnabled = useNotesStore((state) => state.preferences.iCloudSyncEnabled);
  const { colors, mode } = useTheme();
  const { t } = useTranslation();
  const shouldRenderTopBar = activeRoute === 'writing';
  const showNewNote = shouldRenderTopBar;
  const isNativeTabsLayout = Platform.OS === 'ios';
  const isDesktopLayout = width >= DESKTOP_BREAKPOINT && Platform.OS !== 'ios';
  const bottomMenuBottomGap = Math.max(insets.bottom, BOTTOM_MENU_MIN_BOTTOM_GAP);
  const bottomNavigationContentInset =
    BOTTOM_MENU_HEIGHT + bottomMenuBottomGap + BOTTOM_MENU_EXTRA_CONTENT_GAP;
  const scrollableNativeTabsContentInset =
    IOS_NATIVE_TAB_BAR_BASE_HEIGHT + insets.bottom + BOTTOM_MENU_EXTRA_CONTENT_GAP;
  const compactNativeTabsContentInset = Math.max(
    IOS_NATIVE_TAB_BAR_BASE_HEIGHT + insets.bottom + BOTTOM_MENU_COMPACT_CONTENT_GAP - FIXED_BOTTOM_CONTROL_OFFSET,
    0,
  );
  const shuffleNativeTabsContentInset = compactNativeTabsContentInset + SHUFFLE_CONTENT_BOTTOM_LIFT;
  const nativeTabAppearance = createNativeTabAppearance(colors);

  const getTopContentInset = (route: RouteKey) => {
    if (route === 'shuffle') {
      return insets.top + SHUFFLE_CONTENT_TOP_GAP;
    }
    if (route === 'ranking' || route === 'settings') {
      return insets.top;
    }
    return insets.top + TOP_BAR_HEIGHT;
  };

  const getNativeBottomContentInset = (route: RouteKey) => {
    if (route === 'shuffle') {
      return shuffleNativeTabsContentInset;
    }
    if (usesFixedBottomControls(route)) {
      return compactNativeTabsContentInset;
    }
    return 0;
  };

  const registerNewNoteHandler = useCallback((handler: NewNoteHandler) => {
    newNoteHandler.current = handler;
  }, []);

  const registerDeleteNoteHandler = useCallback((handler: DeleteNoteHandler) => {
    deleteNoteHandler.current = handler;
  }, []);

  const registerPrepareWritingTransition = useCallback((handler: (() => Promise<void>) | null) => {
    prepareWritingTransition.current = handler;
  }, []);

  const runWritingTransition = useCallback((action: () => void) => {
    if (transitionPromise.current) return transitionPromise.current;
    const prepare = prepareWritingTransition.current;
    const operation = (prepare ? prepare() : Promise.resolve()).then(action);
    transitionPromise.current = operation.finally(() => {
      transitionPromise.current = null;
    });
    return transitionPromise.current;
  }, []);

  const openSharedNote = useCallback(async (noteId: string) => {
    while (transitionPromise.current) {
      await transitionPromise.current.catch(() => undefined);
    }
    await runWritingTransition(() => {
      setEditingNoteId(noteId);
      setActiveRoute('writing');
    });
  }, [runWritingTransition]);

  const processSharedNotes = useCallback(async (url?: string) => {
    if (Platform.OS !== 'ios') return { consumedOpen: false, syncRequested: false };
    let preferredRequestId: string | undefined;
    if (url) {
      const match = /^shufflenote:\/\/shared-note\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/i.exec(url);
      if (!match) return { consumedOpen: false, syncRequested: false };
      preferredRequestId = match[1].toLowerCase();
    }
    try {
      const result = await drainSharedNotes(preferredRequestId);
      if (result.failedCount > 0) Alert.alert(t('common.error'), t('shareCapture.importFailed'));
      if (!result.openIntent) return { consumedOpen: false, syncRequested: result.syncRequested };
      if (result.openIntent.noteId) await openSharedNote(result.openIntent.noteId);
      await acknowledgeSharedOpenRequests(result.openIntent.requestIds);
      return { consumedOpen: true, syncRequested: result.syncRequested };
    } catch (error) {
      console.warn('Shared note import will retry on a later launch:', error instanceof Error ? error.message : String(error));
      Alert.alert(t('common.error'), t('shareCapture.importFailed'));
      return { consumedOpen: false, syncRequested: false };
    }
  }, [openSharedNote, t]);
  const processSharedNotesRef = useRef(processSharedNotes);
  processSharedNotesRef.current = processSharedNotes;

  const clearEditingNote = useCallback(() => {
    setEditingNoteId(null);
  }, []);

  const handleEditNote = useCallback(
    (noteId: string) => {
      void runWritingTransition(() => {
        setEditingNoteId(noteId);
        setActiveRoute('writing');
      });
    },
    [runWritingTransition],
  );

  const handleRouteChange = useCallback(
    (route: RouteKey) => {
      if (activeRoute === 'writing' && route !== 'writing') {
        Keyboard.dismiss();
      }
      void runWritingTransition(() => setActiveRoute(route));
    },
    [activeRoute, runWritingTransition],
  );

  const triggerNewNote = useCallback(() => {
    void runWritingTransition(() => {
      setEditingNoteId(null);
      setCanDeleteWritingNote(false);
      if (activeRoute !== 'writing') {
        setActiveRoute('writing');
        requestAnimationFrame(() => newNoteHandler.current?.());
        return;
      }
      newNoteHandler.current?.();
    });
  }, [activeRoute, runWritingTransition]);

  const triggerDeleteNote = useCallback(() => {
    if (activeRoute !== 'writing') {
      return;
    }
    void runWritingTransition(() => deleteNoteHandler.current?.());
  }, [activeRoute, runWritingTransition]);

  useEffect(() => {
    hydrate({ sync: false });
    void processSharedNotesRef.current().then((result) => {
      if (!result.syncRequested && useNotesStore.getState().preferences.iCloudSyncEnabled) {
        return useNotesStore.getState().syncWithCloud();
      }
    }).catch((error) => console.warn('Initial app refresh failed:', error instanceof Error ? error.message : String(error)));
  }, [hydrate]);

  useEffect(() => {
    if (Platform.OS !== 'ios') return;
    let alive = true;
    const subscription = Linking.addEventListener('url', ({ url }) => { void processSharedNotes(url); });
    void Linking.getInitialURL().then((url) => { if (alive && url) void processSharedNotes(url); }).catch((error) => {
      console.warn('Could not read initial share URL:', error instanceof Error ? error.message : String(error));
    });
    return () => { alive = false; subscription.remove(); };
  }, [processSharedNotes]);

  useEffect(() => {
    if (iCloudSyncEnabled) {
      void ICloudDriveService.ensureSubscription().catch((error) => {
        console.error('iCloud Drive setup failed:', error instanceof Error ? error.message : String(error));
      });
    }
    const subscription = ICloudDriveService.subscribeToRemoteChanges(() => {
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
    const screenshotRoute = normalizeRouteKey(appStoreScreenshotRoute);
    if (screenshotRoute) {
      setActiveRoute(screenshotRoute);
    }
  }, [appStoreScreenshotRoute]);

  const screenBackgroundColor = colors.background;

  const renderRouteContent = useCallback((route: RouteKey) => {
    switch (route) {
      case 'writing':
        return (
          <WritingScreen
            editingNoteId={editingNoteId}
            onDeleteAvailabilityChange={setCanDeleteWritingNote}
            onEditingNoteCleared={clearEditingNote}
            registerDeleteNoteHandler={registerDeleteNoteHandler}
            registerNewNoteHandler={registerNewNoteHandler}
            registerPrepareWritingTransition={registerPrepareWritingTransition}
          />
        );
      case 'shuffle':
        return <ShuffleScreen />;
      case 'ranking':
        return (
          <AllNotesScreen
            bottomContentInset={isNativeTabsLayout ? scrollableNativeTabsContentInset : 0}
            onEditNote={handleEditNote}
          />
        );
      case 'settings':
        return <SettingsScreen bottomContentInset={isNativeTabsLayout ? scrollableNativeTabsContentInset : 0} />;
      default:
        return (
          <WritingScreen
            editingNoteId={editingNoteId}
            onDeleteAvailabilityChange={setCanDeleteWritingNote}
            onEditingNoteCleared={clearEditingNote}
            registerDeleteNoteHandler={registerDeleteNoteHandler}
            registerNewNoteHandler={registerNewNoteHandler}
            registerPrepareWritingTransition={registerPrepareWritingTransition}
          />
        );
    }
  }, [
    clearEditingNote,
    editingNoteId,
    handleEditNote,
    isNativeTabsLayout,
    registerDeleteNoteHandler,
    registerNewNoteHandler,
    registerPrepareWritingTransition,
    scrollableNativeTabsContentInset,
  ]);

  const renderActiveRoute = useCallback(
    () => renderRouteContent(activeRoute),
    [activeRoute, renderRouteContent],
  );

  useEffect(() => {
    const subscription = AppState.addEventListener('change', (nextState) => {
      if (nextState === 'background' || nextState === 'inactive') {
        lastBackgroundTime.current = Date.now();
        return;
      }

      if (nextState === 'active') {
        void (async () => {
          const shareResult = await processSharedNotes();
          if (iCloudSyncEnabled && !shareResult.syncRequested) await syncWithCloud();
          const last = lastBackgroundTime.current;
          lastBackgroundTime.current = null;
          if (shareResult.consumedOpen || !autoNewNoteEnabled || last == null) return;
          if (Date.now() - last >= autoNewNoteDelaySeconds * 1000) triggerNewNote();
        })().catch((error) => console.warn('Foreground refresh failed:', error instanceof Error ? error.message : String(error)));
      }
    });

    return () => {
      subscription.remove();
    };
  }, [autoNewNoteEnabled, autoNewNoteDelaySeconds, iCloudSyncEnabled, syncWithCloud, triggerNewNote, processSharedNotes]);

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
              <Text
                style={[styles.sidebarLabel, { color: focused ? colors.sidebarTextActive : colors.sidebarText }]}
              >
                {t(`nav.tabs.${route.key}`)}
              </Text>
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

  const renderTopBar = () => (
    <View style={[styles.topBarContainer, { paddingTop: insets.top + 12 }]} pointerEvents="box-none">
      <View style={styles.topBar}>
        <View style={styles.iconButtonPlaceholder} />
        <View style={styles.topBarTitleWrapper} />
        {showNewNote ? (
          <View style={styles.topBarActions}>
            {activeRoute === 'writing' && canDeleteWritingNote && (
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
  );

  const renderNativeTabs = () => (
    <Tabs.Host
      experimentalControlNavigationStateInJS
      nativeContainerStyle={{ backgroundColor: screenBackgroundColor }}
      onNativeFocusChange={(event) => {
        const nextRoute = event.nativeEvent.tabKey;
        if (isRouteKey(nextRoute)) {
          handleRouteChange(nextRoute);
        }
      }}
      tabBarControllerMode="tabBar"
      tabBarMinimizeBehavior="never"
      tabBarTintColor={colors.sidebarItemActiveBackground}
    >
      {MENU_ROUTES.map((route) => {
        const label = t(`nav.tabs.${route.key}`);
        return (
          <Tabs.Screen
            key={route.key}
            experimental_userInterfaceStyle={mode}
            icon={{ ios: { type: 'sfSymbol', name: route.sfSymbol } }}
            isFocused={activeRoute === route.key}
            overrideScrollViewContentInsetAdjustmentBehavior
            scrollEdgeAppearance={nativeTabAppearance}
            scrollEdgeEffects={{ bottom: 'hidden' }}
            style={{ backgroundColor: screenBackgroundColor }}
            standardAppearance={nativeTabAppearance}
            tabBarItemAccessibilityLabel={label}
            tabKey={route.key}
            title={label}
          >
            <View
              collapsable={false}
              style={[
                styles.nativeTabScreen,
                {
                  paddingHorizontal: route.key === 'writing' ? 0 : 20,
                  backgroundColor: screenBackgroundColor,
                  paddingBottom: getNativeBottomContentInset(route.key),
                  paddingTop: getTopContentInset(route.key),
                },
              ]}
            >
              {renderRouteContent(route.key)}
            </View>
          </Tabs.Screen>
        );
      })}
    </Tabs.Host>
  );

  const renderBottomMenu = () => (
    <View
      pointerEvents="box-none"
      style={[styles.bottomMenuContainer, { paddingBottom: bottomMenuBottomGap }]}
    >
      <GlassSurface
        colorScheme={mode}
        fallbackStyle={{
          backgroundColor: colors.glassSurfaceFallback,
          borderColor: colors.glassBorder,
        }}
        glassEffectStyle="regular"
        isInteractive
        style={[styles.bottomMenuGlass, { borderColor: colors.glassBorder }]}
        tintColor={colors.glassTint}
      >
        {MENU_ROUTES.map((route) => {
          const focused = route.key === activeRoute;
          const label = t(`nav.tabs.${route.key}`);
          return (
            <TouchableOpacity
              key={route.key}
              accessibilityLabel={label}
              accessibilityRole="tab"
              accessibilityState={{ selected: focused }}
              activeOpacity={0.78}
              onPress={() => {
                triggerButtonHaptic();
                handleRouteChange(route.key);
              }}
              style={styles.bottomMenuItem}
            >
              <View
                style={[
                  styles.bottomMenuIconPill,
                  focused && { backgroundColor: colors.sidebarItemActiveBackground },
                ]}
              >
                <Ionicons
                  name={route.icon}
                  size={focused ? 22 : 21}
                  color={focused ? colors.sidebarTextActive : colors.mutedText}
                />
              </View>
              <Text
                adjustsFontSizeToFit
                allowFontScaling={false}
                minimumFontScale={0.75}
                numberOfLines={1}
                style={[
                  styles.bottomMenuLabel,
                  { color: focused ? colors.sidebarItemActiveBackground : colors.mutedText },
                ]}
              >
                {label}
              </Text>
            </TouchableOpacity>
          );
        })}
      </GlassSurface>
    </View>
  );

  if (isNativeTabsLayout) {
    return (
      <View style={[styles.root, { backgroundColor: screenBackgroundColor }]}>
        {renderNativeTabs()}
        {shouldRenderTopBar && renderTopBar()}
      </View>
    );
  }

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
      <View style={[styles.content, { backgroundColor: screenBackgroundColor }]}>
        <View
          style={[
            styles.screenWrapper,
            {
              paddingBottom: bottomNavigationContentInset,
              paddingTop: getTopContentInset(activeRoute),
              backgroundColor: screenBackgroundColor,
            },
          ]}
        >
          {renderActiveRoute()}
        </View>
      </View>

      {shouldRenderTopBar && renderTopBar()}

      {renderBottomMenu()}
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
  nativeTabScreen: {
    flex: 1,
    paddingHorizontal: 20,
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
  iconButtonPlaceholder: {
    width: 44,
    height: 44,
  },
  bottomMenuContainer: {
    position: 'absolute',
    left: 0,
    right: 0,
    bottom: 0,
    zIndex: 24,
    paddingHorizontal: 12,
    pointerEvents: 'box-none',
  },
  bottomMenuGlass: {
    height: BOTTOM_MENU_HEIGHT,
    borderRadius: 28,
    borderWidth: StyleSheet.hairlineWidth,
    flexDirection: 'row',
    alignItems: 'center',
    overflow: 'hidden',
    paddingHorizontal: 6,
  },
  bottomMenuItem: {
    flex: 1,
    minWidth: 0,
    height: '100%',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 3,
    paddingHorizontal: 2,
  },
  bottomMenuIconPill: {
    width: 38,
    height: 30,
    borderRadius: 15,
    alignItems: 'center',
    justifyContent: 'center',
  },
  bottomMenuLabel: {
    width: '100%',
    fontSize: 10,
    lineHeight: 12,
    fontWeight: '700',
    textAlign: 'center',
  },
});
