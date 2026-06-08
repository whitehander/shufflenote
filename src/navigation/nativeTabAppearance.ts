import type { TabsScreenAppearance } from 'react-native-screens/lib/typescript/components/tabs/TabsScreen.types';
import type { ThemeColors } from '@/theme';

const createNativeTabItemAppearance = (colors: ThemeColors): NonNullable<TabsScreenAppearance['stacked']> => ({
  normal: {
    tabBarItemIconColor: colors.mutedText,
    tabBarItemTitleFontColor: colors.mutedText,
  },
  selected: {
    tabBarItemIconColor: colors.sidebarItemActiveBackground,
    tabBarItemTitleFontColor: colors.sidebarItemActiveBackground,
    tabBarItemTitleFontWeight: '600',
  },
});

export const createNativeTabAppearance = (colors: ThemeColors): TabsScreenAppearance => {
  const itemAppearance = createNativeTabItemAppearance(colors);

  return {
    compactInline: itemAppearance,
    inline: itemAppearance,
    stacked: itemAppearance,
    tabBarBackgroundColor: colors.background,
    tabBarBlurEffect: 'none',
    tabBarShadowColor: colors.border,
  };
};
