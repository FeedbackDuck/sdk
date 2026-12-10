import { mapConfigToNative, parseHexColor, resolveSoundSource } from '../configMapper';
import { FeedbackDuck, isValidAppId, isValidEndpoint } from '../index';

const mockAddListener = jest.fn();
const mockConfigure = jest.fn();
const mockDisable = jest.fn();
const mockPresent = jest.fn();
const mockSetBubbleEnabled = jest.fn();
const mockSetShakeEnabled = jest.fn();
const mockAttachOverlay = jest.fn();
const mockDetachOverlay = jest.fn();
const mockGetState = jest.fn();

jest.mock('../NativeFeedbackDuck', () => ({
  __esModule: true,
  default: {
    configure: (...args: unknown[]) => mockConfigure(...args),
    disable: (...args: unknown[]) => mockDisable(...args),
    present: (...args: unknown[]) => mockPresent(...args),
    setBubbleEnabled: (...args: unknown[]) => mockSetBubbleEnabled(...args),
    setShakeEnabled: (...args: unknown[]) => mockSetShakeEnabled(...args),
    attachOverlay: (...args: unknown[]) => mockAttachOverlay(...args),
    detachOverlay: (...args: unknown[]) => mockDetachOverlay(...args),
    getState: (...args: unknown[]) => mockGetState(...args),
    addListener: (...args: unknown[]) => mockAddListener(...args),
  },
}));

describe('validation helpers', () => {
  it('validates https endpoints without userinfo or whitespace', () => {
    expect(isValidEndpoint('https://feedback.example.com')).toBe(true);
    expect(isValidEndpoint('https://feedback.example.com/custom')).toBe(true);
    expect(isValidEndpoint('http://feedback.example.com')).toBe(false);
    expect(isValidEndpoint('https://user:pass@feedback.example.com')).toBe(false);
    expect(isValidEndpoint('https://feedback.example.com/bad path')).toBe(false);
    expect(isValidEndpoint('not-a-url')).toBe(false);
    expect(isValidEndpoint('')).toBe(false);
  });

  it('validates appId format and max length', () => {
    expect(isValidAppId('feedback-duck-1')).toBe(true);
    expect(isValidAppId('FeedbackDuck')).toBe(false);
    expect(isValidAppId('app_id')).toBe(false);
    expect(isValidAppId('')).toBe(false);
    expect(isValidAppId('a'.repeat(65))).toBe(false);
  });

  it('parses #RGB, #RRGGBB, and #RRGGBBAA hex colors', () => {
    expect(parseHexColor('#fff')).toEqual({ r: 255, g: 255, b: 255, a: 1 });
    expect(parseHexColor('#495464')).toEqual({ r: 73, g: 84, b: 100, a: 1 });
    expect(parseHexColor('#49546480')).toEqual({
      r: 73,
      g: 84,
      b: 100,
      a: 128 / 255,
    });
    expect(parseHexColor('red')).toBeNull();
    expect(parseHexColor('#12345')).toBeNull();
  });
});

describe('config mapping', () => {
  it('maps minimal config with defaults', () => {
    const result = mapConfigToNative({
      appId: 'my-app',
      appName: 'My App',
      endpoint: 'https://feedback.example.com',
    });

    expect(result.ok).toBe(true);
    if (!result.ok) return;

    expect(result.payload).toEqual({
      appId: 'my-app',
      appName: 'My App',
      endpoint: 'https://feedback.example.com',
      bubble: 'beta',
      shake: 'beta',
      bubbleBottomInset: 100,
      fields: {
        title: 'optional',
        email: 'optional',
        screenshot: 'optional',
        markup: true,
        voice: 'off',
        video: 'off',
        videoAudio: false,
      },
      sounds: {
        enabled: true,
        open: { kind: 'bundled' },
        sent: { kind: 'bundled' },
      },
      strings: {},
      branding: true,
      previewPlacement: 'inline',
      attachOverlay: true,
    });
  });

  it('maps full config groups including icons, sounds, theme, strings, and publicRepo', () => {
    const assetResolver = jest.fn(() => ({ uri: 'file:///bundle/custom.caf' }));
    const result = mapConfigToNative(
      {
        appId: 'my-app',
        appName: 'My App',
        endpoint: 'https://feedback.example.com',
        publicRepo: { slug: 'owner/repo' },
        bubble: 'on',
        shake: 'off',
        bubbleBottomInset: 120,
        fields: {
          title: 'required',
          email: 'off',
          screenshot: 'optional',
          markup: false,
          voice: 'optional',
          video: 'optional',
          videoAudio: true,
        },
        types: [
          {
            kind: 'bug',
            label: 'Problem',
            icon: { ios: 'exclamationmark.triangle', android: 'warning' },
          },
          { kind: 'idea', label: 'Request' },
        ],
        sounds: {
          enabled: true,
          open: 42,
          sent: null,
        },
        strings: {
          'feedback.row.title': 'Send a note to {app}',
        },
        theme: {
          light: { accent: '#112233' },
          dark: { accent: '#AABBCC' },
          cardRadius: 16,
          controlRadius: 10,
          bodyFontFamily: 'monospace',
        },
        branding: false,
        previewPlacement: 'topBar',
        attachOverlay: false,
      },
      assetResolver,
    );

    expect(result.ok).toBe(true);
    if (!result.ok) return;

    expect(assetResolver).toHaveBeenCalledWith(42);
    expect(result.payload).toEqual({
      appId: 'my-app',
      appName: 'My App',
      endpoint: 'https://feedback.example.com',
      publicRepoSlug: 'owner/repo',
      bubble: 'on',
      shake: 'off',
      bubbleBottomInset: 120,
      fields: {
        title: 'required',
        email: 'off',
        screenshot: 'optional',
        markup: false,
        voice: 'optional',
        video: 'optional',
        videoAudio: false,
      },
      types: [
        {
          kind: 'bug',
          label: 'Problem',
          iosIcon: 'exclamationmark.triangle',
          androidIcon: 'warning',
        },
        { kind: 'idea', label: 'Request' },
      ],
      sounds: {
        enabled: true,
        open: { kind: 'uri', uri: 'file:///bundle/custom.caf' },
        sent: { kind: 'none' },
      },
      strings: {
        'feedback.row.title': 'Send a note to {app}',
      },
      theme: {
        light: { accent: { r: 17, g: 34, b: 51, a: 1 } },
        dark: { accent: { r: 170, g: 187, b: 204, a: 1 } },
        cardRadius: 16,
        controlRadius: 10,
        bodyFontFamily: 'monospace',
      },
      branding: false,
      previewPlacement: 'topBar',
      attachOverlay: false,
    });
  });

  it('preserves videoAudio true for private repos', () => {
    const result = mapConfigToNative({
      appId: 'my-app',
      appName: 'My App',
      endpoint: 'https://feedback.example.com',
      fields: {
        video: 'optional',
        videoAudio: true,
      },
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.payload.fields.video).toBe('optional');
    expect(result.payload.fields.videoAudio).toBe(true);
  });

  it('rejects invalid endpoints without throwing', () => {
    const result = mapConfigToNative({
      appId: 'my-app',
      appName: 'My App',
      endpoint: 'http://insecure.example.com',
    });
    expect(result.ok).toBe(false);
  });

  it('resolves sound uri objects and invalid numbers safely', () => {
    const warnSpy = jest.spyOn(console, 'warn').mockImplementation(() => {});
    expect(resolveSoundSource({ uri: 'file:///tmp/quack.caf' })).toEqual({
      kind: 'uri',
      uri: 'file:///tmp/quack.caf',
    });
    expect(resolveSoundSource(99, () => null)).toEqual({ kind: 'none' });
    expect(resolveSoundSource({ uri: '   ' })).toEqual({ kind: 'none' });
    warnSpy.mockRestore();
  });
});

describe('FeedbackDuck runtime bridge', () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockGetState.mockReturnValue({
      bubbleEnabled: false,
      shakeEnabled: false,
      hasWaitingDraft: false,
      isPresented: false,
    });
  });

  it('logs and disables on invalid endpoint instead of throwing', () => {
    const errorSpy = jest.spyOn(console, 'error').mockImplementation(() => {});
    FeedbackDuck.configure({
      appId: 'my-app',
      appName: 'My App',
      endpoint: 'not valid',
    });

    expect(errorSpy).toHaveBeenCalledTimes(1);
    expect(mockDisable).toHaveBeenCalledTimes(1);
    expect(mockConfigure).not.toHaveBeenCalled();
    errorSpy.mockRestore();
  });

  it('forwards configure, present, toggles, overlay, state, and listeners', () => {
    const subscription = { remove: jest.fn() };
    mockAddListener.mockReturnValue(subscription);

    FeedbackDuck.configure({
      appId: 'my-app',
      appName: 'My App',
      endpoint: 'https://feedback.example.com',
    });
    FeedbackDuck.present();
    FeedbackDuck.setBubbleEnabled(true);
    FeedbackDuck.setShakeEnabled(false);
    FeedbackDuck.attachOverlay();
    FeedbackDuck.detachOverlay();
    const state = FeedbackDuck.getState();
    const listener = jest.fn();
    const sub = FeedbackDuck.addStateListener(listener);

    expect(mockConfigure).toHaveBeenCalledTimes(1);
    expect(mockPresent).toHaveBeenCalledTimes(1);
    expect(mockSetBubbleEnabled).toHaveBeenCalledWith(true);
    expect(mockSetShakeEnabled).toHaveBeenCalledWith(false);
    expect(mockAttachOverlay).toHaveBeenCalledTimes(1);
    expect(mockDetachOverlay).toHaveBeenCalledTimes(1);
    expect(state).toEqual({
      bubbleEnabled: false,
      shakeEnabled: false,
      hasWaitingDraft: false,
      isPresented: false,
    });
    expect(mockAddListener).toHaveBeenCalledWith('onStateChange', listener);
    sub.remove();
    expect(subscription.remove).toHaveBeenCalledTimes(1);
  });
});
