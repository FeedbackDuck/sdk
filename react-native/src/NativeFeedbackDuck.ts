import { NativeModule, requireNativeModule } from 'expo';
import type { NativeConfigPayload } from './configMapper';
import type { FeedbackDuckState } from './FeedbackDuck.types';

export type FeedbackDuckNativeEvents = {
  onStateChange(state: FeedbackDuckState): void;
};

declare class FeedbackDuckNativeModule extends NativeModule<FeedbackDuckNativeEvents> {
  configure(config: NativeConfigPayload): void;
  disable(): void;
  present(): void;
  setBubbleEnabled(enabled: boolean): void;
  setShakeEnabled(enabled: boolean): void;
  attachOverlay(): void;
  detachOverlay(): void;
  getState(): FeedbackDuckState;
}

export default requireNativeModule<FeedbackDuckNativeModule>('FeedbackDuckReactNative');
