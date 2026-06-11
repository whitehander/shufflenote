import { useCallback, useEffect, useRef, useState } from 'react';
import { AppState } from 'react-native';
import { DEFAULT_AUTO_SAVE_INTERVAL } from '@/constants';
import { shouldSaveOnAppStateChange } from '@/hooks/autoSavePolicy';

interface AutoSaveOptions {
  interval?: number;
  enabled?: boolean;
  onSave: () => Promise<void> | void;
}

export const useAutoSave = ({ interval = DEFAULT_AUTO_SAVE_INTERVAL, enabled = true, onSave }: AutoSaveOptions) => {
  const [remaining, setRemaining] = useState(interval);
  const timerRef = useRef<ReturnType<typeof setInterval> | undefined>(undefined);
  const onSaveRef = useRef(onSave);
  const appState = useRef(AppState.currentState);

  useEffect(() => {
    onSaveRef.current = onSave;
  }, [onSave]);

  const clearTimer = useCallback(() => {
    if (timerRef.current) {
      clearInterval(timerRef.current);
      timerRef.current = undefined;
    }
  }, []);

  const restart = useCallback(() => {
    clearTimer();
    setRemaining(interval);
    if (!enabled) {
      return;
    }
    timerRef.current = setInterval(async () => {
      setRemaining((prev) => {
        if (prev <= 1) {
          void onSaveRef.current();
          return interval;
        }
        return prev - 1;
      });
    }, 1000);
  }, [clearTimer, enabled, interval]);

  useEffect(() => {
    const subscription = AppState.addEventListener('change', (nextState) => {
      if (enabled && shouldSaveOnAppStateChange(appState.current, nextState)) {
        void onSaveRef.current();
      }
      if (appState.current.match(/inactive|background/) && nextState === 'active') {
        restart();
      }
      appState.current = nextState;
    });

    return () => subscription.remove();
  }, [restart]);

  useEffect(() => {
    if (!enabled) {
      clearTimer();
      return undefined;
    }

    restart();
    return clearTimer;
  }, [clearTimer, enabled, restart]);

  return {
    remaining,
    restart,
    stop: clearTimer,
  };
};
