export type FeedbackDuckTrigger = 'off' | 'beta' | 'on';

export type FeedbackDuckFieldMode = 'off' | 'optional' | 'required';

export type FeedbackDuckVoiceMode = 'off' | 'optional';

export type FeedbackDuckVideoMode = 'off' | 'optional';

export type FeedbackDuckTypeKind = 'bug' | 'idea' | 'other';

export type FeedbackDuckPreviewPlacement = 'inline' | 'topBar';

export interface FeedbackDuckFields {
  title?: FeedbackDuckFieldMode;
  email?: FeedbackDuckFieldMode;
  screenshot?: FeedbackDuckFieldMode;
  markup?: boolean;
  voice?: FeedbackDuckVoiceMode;
  /** Screen video recording. Private repos only. Default: `'off'`. */
  video?: FeedbackDuckVideoMode;
  /**
   * Opt-in microphone audio inside screen video. Private repos only. Default: `false`.
   * Requires host microphone permissions (`NSMicrophoneUsageDescription` on iOS, `RECORD_AUDIO` on Android).
   */
  videoAudio?: boolean;
}

export interface FeedbackDuckTypeIcon {
  /** SF Symbol name on iOS (for example, "exclamationmark.triangle"). */
  ios?: string;
  /** Material icon name on Android (for example, "warning" or "bug_report"). */
  android?: string;
}

export interface FeedbackDuckTypeOption {
  kind: FeedbackDuckTypeKind;
  label?: string;
  icon?: FeedbackDuckTypeIcon;
}

/**
 * Sound source for open or sent feedback sounds.
 * - `'bundled'`: Play the CC0 quack sound bundled in the SDK.
 * - `{ uri: string }`: Play a local file or resource URI.
 * - `number`: Asset module ID from `require('./sound.caf')`.
 * - `null`: Disable this sound.
 */
export type FeedbackDuckSoundSource = 'bundled' | { uri: string } | number | null;

export interface FeedbackDuckSounds {
  enabled?: boolean;
  open?: FeedbackDuckSoundSource;
  sent?: FeedbackDuckSoundSource;
}

export interface FeedbackDuckPublicRepo {
  slug: string;
}

export interface FeedbackDuckPalette {
  background: string;
  surface: string;
  inset: string;
  ink: string;
  muted: string;
  line: string;
  accent: string;
  onAccent: string;
  danger: string;
}

export interface FeedbackDuckTheme {
  light?: Partial<FeedbackDuckPalette>;
  dark?: Partial<FeedbackDuckPalette>;
  cardRadius?: number;
  controlRadius?: number;
  bodyFontFamily?: string;
  titleFontFamily?: string;
}

export interface FeedbackDuckConfig {
  appId: string;
  appName: string;
  endpoint: string;
  publicRepo?: FeedbackDuckPublicRepo | null;
  bubble?: FeedbackDuckTrigger;
  shake?: FeedbackDuckTrigger;
  bubbleBottomInset?: number;
  fields?: FeedbackDuckFields;
  types?: FeedbackDuckTypeOption[];
  sounds?: FeedbackDuckSounds;
  strings?: Record<string, string>;
  theme?: FeedbackDuckTheme;
  branding?: boolean;
  previewPlacement?: FeedbackDuckPreviewPlacement;
  /** Automatically attach the floating bubble and shake overlay on configure. Default: true. */
  attachOverlay?: boolean;
}

export interface FeedbackDuckState {
  bubbleEnabled: boolean;
  shakeEnabled: boolean;
  hasWaitingDraft: boolean;
  isPresented: boolean;
}

export interface FeedbackDuckSubscription {
  remove(): void;
}
