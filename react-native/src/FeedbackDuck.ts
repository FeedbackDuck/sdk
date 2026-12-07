import { useEffect, useState } from 'react';
import { mapConfigToNative } from './configMapper';
import type {
  FeedbackDuckConfig,
  FeedbackDuckState,
  FeedbackDuckSubscription,
} from './FeedbackDuck.types';
import NativeFeedbackDuck from './NativeFeedbackDuck';

const DEFAULT_STATE: FeedbackDuckState = {
  bubbleEnabled: false,
  shakeEnabled: false,
  hasWaitingDraft: false,
  isPresented: false,
};

function statesEqual(a: FeedbackDuckState, b: FeedbackDuckState): boolean {
  return (
    a.bubbleEnabled === b.bubbleEnabled &&
    a.shakeEnabled === b.shakeEnabled &&
    a.hasWaitingDraft === b.hasWaitingDraft &&
    a.isPresented === b.isPresented
  );
}

/**
 * React Native / Expo entrypoint for the native Feedback Duck SDK.
 */
export const FeedbackDuck = {
  /**
   * Configures the native Feedback Duck SDK and attaches the overlay when `attachOverlay` is not false.
   * An invalid endpoint logs an error and disables the SDK without crashing.
   */
  configure(config: FeedbackDuckConfig): void {
    const mapped = mapConfigToNative(config);
    if (!mapped.ok) {
      console.error(`FeedbackDuck: ${mapped.error}`);
      NativeFeedbackDuck.disable();
      return;
    }
    NativeFeedbackDuck.configure(mapped.payload);
  },

  /**
   * Opens the native feedback flow. Programmatic presentation does not play the open quack.
   */
  present(): void {
    NativeFeedbackDuck.present();
  },

  /**
   * Updates and persists the user's floating bubble preference.
   */
  setBubbleEnabled(enabled: boolean): void {
    NativeFeedbackDuck.setBubbleEnabled(enabled);
  },

  /**
   * Updates and persists the user's shake-to-feedback preference.
   */
  setShakeEnabled(enabled: boolean): void {
    NativeFeedbackDuck.setShakeEnabled(enabled);
  },

  /**
   * Installs the floating bubble and shake overlay on the active window/activity.
   */
  attachOverlay(): void {
    NativeFeedbackDuck.attachOverlay();
  },

  /**
   * Removes the floating bubble and shake overlay.
   */
  detachOverlay(): void {
    NativeFeedbackDuck.detachOverlay();
  },

  /**
   * Returns the current native Feedback Duck state snapshot.
   */
  getState(): FeedbackDuckState {
    return NativeFeedbackDuck.getState() ?? DEFAULT_STATE;
  },

  /**
   * Subscribes to native Feedback Duck state updates.
   */
  addStateListener(listener: (state: FeedbackDuckState) => void): FeedbackDuckSubscription {
    return NativeFeedbackDuck.addListener('onStateChange', listener);
  },
};

/**
 * React hook returning live Feedback Duck state (`bubbleEnabled`, `shakeEnabled`,
 * `hasWaitingDraft`, `isPresented`).
 */
export function useFeedbackDuckState(): FeedbackDuckState {
  const [state, setState] = useState<FeedbackDuckState>(() => FeedbackDuck.getState());

  useEffect(() => {
    const latest = FeedbackDuck.getState();
    setState((prev) => (statesEqual(prev, latest) ? prev : latest));

    const subscription = FeedbackDuck.addStateListener((next) => {
      setState((prev) => (statesEqual(prev, next) ? prev : next));
    });
    return () => {
      subscription.remove();
    };
  }, []);

  return state;
}
