import * as Haptics from 'expo-haptics';

export const triggerButtonHaptic = () => {
  void Haptics.selectionAsync().catch(() => undefined);
};
