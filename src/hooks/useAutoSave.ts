import { useEffect, useRef, useState } from 'react';
import { AppState } from 'react-native';
import { DEFAULT_AUTO_SAVE_INTERVAL } from '@/constants';

interface AutoSaveOptions {
  interval?: number;
  enabled?: boolean;
  onSave: () => Promise<void> | void;
}

export const useAutoSave = ({ interval = DEFAULT_AUTO_SAVE_INTERVAL, enabled = true, onSave }: AutoSaveOptions) => {
  const [remaining, setRemaining] = useState(interval);
  const timerRef = useRef<ReturnType<typeof setInterval> | undefined>(undefined);
  const appState = useRef(AppState.currentState);

  const clearTimer = () => {
    if (timerRef.current) {
      clearInterval(timerRef.current);
      timerRef.current = undefined;
    }
  };

  const restart = () => {
    clearTimer();
    setRemaining(interval);
    timerRef.current = setInterval(async () => {
      setRemaining((prev) => {
        if (prev <= 1) {
          void onSave();
          return interval;
        }
        return prev - 1;
      });
    }, 1000);
  };

  useEffect(() => {
    const subscription = AppState.addEventListener('change', (nextState) => {
      if (appState.current.match(/inactive|background/) && nextState === 'active') {
        restart();
      }
      appState.current = nextState;
    });

    return () => subscription.remove();
  }, []);

  useEffect(() => {
    if (!enabled) {
      clearTimer();
      return undefined;
    }

    restart();
    return clearTimer;
  }, [interval, enabled]);

  return {
    remaining,
    restart,
    stop: clearTimer,
  };
};
