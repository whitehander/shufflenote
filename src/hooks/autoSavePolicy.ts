import type { AppStateStatus } from 'react-native';

export const shouldSaveOnAppStateChange = (currentState: AppStateStatus, nextState: AppStateStatus): boolean => {
  return currentState === 'active' && (nextState === 'inactive' || nextState === 'background');
};
