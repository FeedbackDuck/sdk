import { Image } from 'react-native';
import type {
  FeedbackDuckConfig,
  FeedbackDuckFieldMode,
  FeedbackDuckPalette,
  FeedbackDuckPreviewPlacement,
  FeedbackDuckSoundSource,
  FeedbackDuckTheme,
  FeedbackDuckTrigger,
  FeedbackDuckTypeKind,
  FeedbackDuckVideoMode,
  FeedbackDuckVoiceMode,
} from './FeedbackDuck.types';

export interface RgbaColor {
  r: number;
  g: number;
  b: number;
  a: number;
}

export interface NativeSoundSourcePayload {
  kind: 'bundled' | 'uri' | 'none';
  uri?: string;
}

export interface NativeTypeOptionPayload {
  kind: FeedbackDuckTypeKind;
  label?: string;
  iosIcon?: string;
  androidIcon?: string;
}

export interface NativeThemePayload {
  light?: Partial<Record<keyof FeedbackDuckPalette, RgbaColor>>;
  dark?: Partial<Record<keyof FeedbackDuckPalette, RgbaColor>>;
  cardRadius?: number;
  controlRadius?: number;
  bodyFontFamily?: string;
  titleFontFamily?: string;
}

export interface NativeConfigPayload {
  appId: string;
  appName: string;
  endpoint: string;
  publicRepoSlug?: string;
  bubble: FeedbackDuckTrigger;
  shake: FeedbackDuckTrigger;
  bubbleBottomInset: number;
  fields: {
    title: FeedbackDuckFieldMode;
    email: FeedbackDuckFieldMode;
    screenshot: FeedbackDuckFieldMode;
    markup: boolean;
    voice: FeedbackDuckVoiceMode;
    video: FeedbackDuckVideoMode;
    videoAudio: boolean;
  };
  types?: NativeTypeOptionPayload[];
  sounds: {
    enabled: boolean;
    open: NativeSoundSourcePayload;
    sent: NativeSoundSourcePayload;
  };
  strings: Record<string, string>;
  theme?: NativeThemePayload;
  branding: boolean;
  previewPlacement: FeedbackDuckPreviewPlacement;
  attachOverlay: boolean;
}

export type MapConfigResult =
  | { ok: true; payload: NativeConfigPayload }
  | { ok: false; error: string };

export type AssetResolver = (assetId: number) => { uri?: string } | null | undefined;

const APP_ID_PATTERN = /^[a-z0-9-]+$/;
const WHITESPACE_PATTERN = /\s/;
const PALETTE_KEYS: (keyof FeedbackDuckPalette)[] = [
  'background',
  'surface',
  'inset',
  'ink',
  'muted',
  'line',
  'accent',
  'onAccent',
  'danger',
];

export function isValidAppId(appId: string): boolean {
  return appId.length > 0 && appId.length <= 64 && APP_ID_PATTERN.test(appId);
}

export function isValidEndpoint(endpoint: string): boolean {
  if (!endpoint || WHITESPACE_PATTERN.test(endpoint)) {
    return false;
  }
  try {
    const parsed = new URL(endpoint);
    return (
      parsed.protocol === 'https:' &&
      parsed.hostname.length > 0 &&
      parsed.username === '' &&
      parsed.password === ''
    );
  } catch {
    return false;
  }
}

export function parseHexColor(value: string): RgbaColor | null {
  const trimmed = value.trim();
  const match = /^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.exec(trimmed);
  if (!match) {
    return null;
  }
  const hex = match[1];
  if (hex.length === 3) {
    const r = Number.parseInt(hex[0] + hex[0], 16);
    const g = Number.parseInt(hex[1] + hex[1], 16);
    const b = Number.parseInt(hex[2] + hex[2], 16);
    return { r, g, b, a: 1 };
  }
  const r = Number.parseInt(hex.slice(0, 2), 16);
  const g = Number.parseInt(hex.slice(2, 4), 16);
  const b = Number.parseInt(hex.slice(4, 6), 16);
  const a = hex.length === 8 ? Number.parseInt(hex.slice(6, 8), 16) / 255 : 1;
  return { r, g, b, a };
}

function defaultAssetResolver(assetId: number): { uri?: string } | null | undefined {
  return Image.resolveAssetSource(assetId);
}

export function resolveSoundSource(
  source: FeedbackDuckSoundSource | undefined,
  assetResolver: AssetResolver = defaultAssetResolver,
): NativeSoundSourcePayload {
  if (source === undefined || source === 'bundled') {
    return { kind: 'bundled' };
  }
  if (source === null) {
    return { kind: 'none' };
  }
  if (typeof source === 'number') {
    const resolved = assetResolver(source);
    const uri = resolved?.uri?.trim();
    if (!uri) {
      console.warn(
        `FeedbackDuck: Could not resolve sound asset module ${source}. Disabling sound.`,
      );
      return { kind: 'none' };
    }
    return { kind: 'uri', uri };
  }
  const uri = source.uri?.trim();
  if (!uri) {
    console.warn('FeedbackDuck: Sound URI is empty. Disabling sound.');
    return { kind: 'none' };
  }
  return { kind: 'uri', uri };
}

function mapPalette(
  palette: Partial<FeedbackDuckPalette> | undefined,
  modeName: 'light' | 'dark',
): Partial<Record<keyof FeedbackDuckPalette, RgbaColor>> | undefined {
  if (!palette) {
    return undefined;
  }
  const mapped: Partial<Record<keyof FeedbackDuckPalette, RgbaColor>> = {};
  let hasAny = false;
  for (const key of PALETTE_KEYS) {
    const raw = palette[key];
    if (raw === undefined) {
      continue;
    }
    const parsed = parseHexColor(raw);
    if (!parsed) {
      console.warn(
        `FeedbackDuck: Invalid color '${raw}' for theme.${modeName}.${key}. Expected #RGB, #RRGGBB, or #RRGGBBAA.`,
      );
      continue;
    }
    mapped[key] = parsed;
    hasAny = true;
  }
  return hasAny ? mapped : undefined;
}

function mapTheme(theme: FeedbackDuckTheme | undefined): NativeThemePayload | undefined {
  if (!theme) {
    return undefined;
  }
  const light = mapPalette(theme.light, 'light');
  const dark = mapPalette(theme.dark, 'dark');
  const payload: NativeThemePayload = {};
  if (light) payload.light = light;
  if (dark) payload.dark = dark;
  if (typeof theme.cardRadius === 'number' && Number.isFinite(theme.cardRadius)) {
    payload.cardRadius = Math.max(0, theme.cardRadius);
  }
  if (typeof theme.controlRadius === 'number' && Number.isFinite(theme.controlRadius)) {
    payload.controlRadius = Math.max(0, theme.controlRadius);
  }
  if (typeof theme.bodyFontFamily === 'string' && theme.bodyFontFamily.trim().length > 0) {
    payload.bodyFontFamily = theme.bodyFontFamily.trim();
  }
  if (typeof theme.titleFontFamily === 'string' && theme.titleFontFamily.trim().length > 0) {
    payload.titleFontFamily = theme.titleFontFamily.trim();
  }
  return Object.keys(payload).length > 0 ? payload : undefined;
}

export function mapConfigToNative(
  config: FeedbackDuckConfig,
  assetResolver: AssetResolver = defaultAssetResolver,
): MapConfigResult {
  if (!isValidEndpoint(config.endpoint)) {
    return {
      ok: false,
      error:
        'FeedbackDuckConfig.endpoint must be an https URL with a non-empty host, no user info, and no whitespace.',
    };
  }

  if (!isValidAppId(config.appId)) {
    console.warn('FeedbackDuckConfig.appId should match ^[a-z0-9-]+$ and be <= 64 characters.');
  }

  const types = config.types?.map((option) => ({
    kind: option.kind,
    ...(option.label !== undefined ? { label: option.label } : {}),
    ...(option.icon?.ios ? { iosIcon: option.icon.ios } : {}),
    ...(option.icon?.android ? { androidIcon: option.icon.android } : {}),
  }));

  const publicRepoSlug = config.publicRepo?.slug;

  const payload: NativeConfigPayload = {
    appId: config.appId,
    appName: config.appName,
    endpoint: config.endpoint,
    ...(publicRepoSlug !== undefined ? { publicRepoSlug } : {}),
    bubble: config.bubble ?? 'beta',
    shake: config.shake ?? 'beta',
    bubbleBottomInset:
      typeof config.bubbleBottomInset === 'number' && Number.isFinite(config.bubbleBottomInset)
        ? Math.max(0, config.bubbleBottomInset)
        : 100,
    fields: {
      title: config.fields?.title ?? 'optional',
      email: config.fields?.email ?? 'optional',
      screenshot: config.fields?.screenshot ?? 'optional',
      markup: config.fields?.markup ?? true,
      voice: config.fields?.voice ?? 'off',
      video: config.fields?.video ?? 'off',
      videoAudio: publicRepoSlug !== undefined ? false : (config.fields?.videoAudio ?? false),
    },
    ...(types !== undefined ? { types } : {}),
    sounds: {
      enabled: config.sounds?.enabled ?? true,
      open: resolveSoundSource(config.sounds?.open, assetResolver),
      sent: resolveSoundSource(config.sounds?.sent, assetResolver),
    },
    strings: config.strings ?? {},
    ...(mapTheme(config.theme) ? { theme: mapTheme(config.theme) } : {}),
    branding: config.branding ?? true,
    previewPlacement: config.previewPlacement ?? 'inline',
    attachOverlay: config.attachOverlay ?? true,
  };

  return { ok: true, payload };
}
