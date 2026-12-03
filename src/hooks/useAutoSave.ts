import { useCallback, useEffect, useRef } from 'react';
import { AppState } from 'react-native';
import { DEFAULT_AUTO_SAVE_INTERVAL } from '@/constants';
import { shouldSaveOnAppStateChange } from '@/hooks/autoSavePolicy';

interface AutoSaveOptions {
  interval?: number;
  enabled?: boolean;
  onSave: () => Promise<void> | void;
}

export const useAutoSave = ({ interval = DEFAULT_AUTO_SAVE_INTERVAL, enabled = true, onSave }: AutoSaveOptions) => {
  const timerRef = useRef<ReturnType<typeof setInterval> | undefined>(undefined);
  const onSaveRef = useRef(onSave);
  const appState = useRef(AppState.currentState);

  useEffect(() => {
    onSaveRef.current = onSave;
  }, [onSave]);

  const clearTimer = useCallback(() => {
    if (timerRef.current !== undefined) {
      clearInterval(timerRef.current);
      timerRef.current = undefined;
    }
  }, []);

  const restart = useCallback(() => {
    clearTimer();
    if (!enabled || appState.current !== 'active') return;

    timerRef.current = setInterval(() => {
      void onSaveRef.current();
    }, Math.max(1, interval) * 1000);
  }, [clearTimer, enabled, interval]);

  useEffect(() => {
    const subscription = AppState.addEventListener('change', (nextState) => {
      const previousState = appState.current;
      appState.current = nextState;
      if (nextState === 'active') {
        restart();
      } else {
        clearTimer();
        if (enabled && shouldSaveOnAppStateChange(previousState, nextState)) {
          void onSaveRef.current();
        }
      }
    });

    restart();
    return () => {
      clearTimer();
      subscription.remove();
    };
  }, [clearTimer, enabled, restart]);

  return {
    restart,
    stop: clearTimer,
  };
};
