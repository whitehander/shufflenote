import { Ionicons } from '@expo/vector-icons';
import type { ComponentProps } from 'react';

type IconName = ComponentProps<typeof Ionicons>['name'];

interface TabBarIconProps {
  name: IconName;
  color: string;
  focused: boolean;
}

export const TabBarIcon = ({ name, color, focused }: TabBarIconProps) => {
  return <Ionicons name={name} size={focused ? 22 : 20} color={color} />;
};
