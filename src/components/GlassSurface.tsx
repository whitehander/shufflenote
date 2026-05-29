import type { ReactNode } from 'react';
import { StyleProp, View, ViewStyle } from 'react-native';
import {
  GlassView,
  isGlassEffectAPIAvailable,
  isLiquidGlassAvailable,
  type GlassColorScheme,
  type GlassViewProps,
} from 'expo-glass-effect';

interface GlassSurfaceProps {
  children?: ReactNode;
  colorScheme?: GlassColorScheme;
  fallbackStyle?: StyleProp<ViewStyle>;
  glassEffectStyle?: GlassViewProps['glassEffectStyle'];
  isInteractive?: boolean;
  style?: StyleProp<ViewStyle>;
  tintColor?: string;
}

const canUseLiquidGlass = () => {
  try {
    return isLiquidGlassAvailable() && isGlassEffectAPIAvailable();
  } catch {
    return false;
  }
};

export const GlassSurface = ({
  children,
  colorScheme = 'auto',
  fallbackStyle,
  glassEffectStyle = 'regular',
  isInteractive = false,
  style,
  tintColor,
}: GlassSurfaceProps) => {
  if (canUseLiquidGlass()) {
    return (
      <GlassView
        colorScheme={colorScheme}
        glassEffectStyle={glassEffectStyle}
        isInteractive={isInteractive}
        style={style}
        tintColor={tintColor}
      >
        {children}
      </GlassView>
    );
  }

  return <View style={[style, fallbackStyle]}>{children}</View>;
};
