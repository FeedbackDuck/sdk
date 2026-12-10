import type { ExpoConfig } from 'expo/config';
import { withFeedbackDuckAndroid } from '../src/withAndroid';
import {
  DEFAULT_MICROPHONE_PERMISSION,
  DEFAULT_SPEECH_RECOGNITION_PERMISSION,
  withFeedbackDuckIos,
} from '../src/withIos';

function makeBaseConfig(): ExpoConfig {
  return {
    name: 'example',
    slug: 'example',
    platforms: ['ios', 'android'],
  };
}

describe('withFeedbackDuck config plugin', () => {
  it('enforces iOS 17.0 and Android minSdk 26 without adding voice permissions by default', async () => {
    const iosModified = withFeedbackDuckIos(makeBaseConfig(), {}) as ExpoConfig & {
      mods?: {
        ios?: {
          podfileProperties?: (c: {
            modResults: Record<string, string>;
          }) =>
            | Promise<{ modResults: Record<string, string> }>
            | { modResults: Record<string, string> };
          infoPlist?: unknown;
        };
      };
    };

    expect(iosModified.mods?.ios?.infoPlist).toBeUndefined();
    const podResult = await iosModified.mods?.ios?.podfileProperties?.({ modResults: {} });
    expect(podResult?.modResults['ios.deploymentTarget']).toBe('17.0');

    const higherPodResult = await iosModified.mods?.ios?.podfileProperties?.({
      modResults: { 'ios.deploymentTarget': '18.2' },
    });
    expect(higherPodResult?.modResults['ios.deploymentTarget']).toBe('18.2');

    const androidModified = withFeedbackDuckAndroid(makeBaseConfig(), {}) as ExpoConfig & {
      mods?: {
        android?: {
          gradleProperties?: (c: {
            modResults: Array<{ type: string; key: string; value: string }>;
          }) =>
            | Promise<{ modResults: Array<{ type: string; key: string; value: string }> }>
            | { modResults: Array<{ type: string; key: string; value: string }> };
          manifest?: unknown;
        };
      };
    };

    expect(androidModified.mods?.android?.manifest).toBeUndefined();
    const gradleResult = await androidModified.mods?.android?.gradleProperties?.({
      modResults: [{ type: 'property', key: 'android.minSdkVersion', value: '24' }],
    });
    expect(gradleResult?.modResults).toEqual([
      { type: 'property', key: 'android.minSdkVersion', value: '26' },
    ]);
  });

  it('adds iOS microphone & speech descriptions and Android RECORD_AUDIO when voice is true', async () => {
    const iosModified = withFeedbackDuckIos(makeBaseConfig(), { voice: true }) as ExpoConfig & {
      mods?: {
        ios?: {
          infoPlist?: (c: {
            modResults: Record<string, unknown>;
          }) =>
            | Promise<{ modResults: Record<string, unknown> }>
            | { modResults: Record<string, unknown> };
        };
      };
    };

    const plistResult = await iosModified.mods?.ios?.infoPlist?.({ modResults: {} });
    expect(plistResult?.modResults.NSMicrophoneUsageDescription).toBe(
      DEFAULT_MICROPHONE_PERMISSION,
    );
    expect(plistResult?.modResults.NSSpeechRecognitionUsageDescription).toBe(
      DEFAULT_SPEECH_RECOGNITION_PERMISSION,
    );

    const customIos = withFeedbackDuckIos(makeBaseConfig(), {
      voice: true,
      microphonePermission: 'Custom mic',
      speechRecognitionPermission: 'Custom speech',
    }) as ExpoConfig & {
      mods?: {
        ios?: {
          infoPlist?: (c: {
            modResults: Record<string, unknown>;
          }) =>
            | Promise<{ modResults: Record<string, unknown> }>
            | { modResults: Record<string, unknown> };
        };
      };
    };
    const customPlist = await customIos.mods?.ios?.infoPlist?.({ modResults: {} });
    expect(customPlist?.modResults.NSMicrophoneUsageDescription).toBe('Custom mic');
    expect(customPlist?.modResults.NSSpeechRecognitionUsageDescription).toBe('Custom speech');

    const androidModified = withFeedbackDuckAndroid(makeBaseConfig(), {
      voice: true,
    }) as ExpoConfig & {
      mods?: {
        android?: {
          manifest?: unknown;
        };
      };
    };
    expect(androidModified.mods?.android?.manifest).toBeDefined();
  });

  it('adds only microphone permission on iOS and RECORD_AUDIO on Android when videoAudio is true', async () => {
    const iosModified = withFeedbackDuckIos(makeBaseConfig(), {
      videoAudio: true,
    }) as ExpoConfig & {
      mods?: {
        ios?: {
          infoPlist?: (c: {
            modResults: Record<string, unknown>;
          }) =>
            | Promise<{ modResults: Record<string, unknown> }>
            | { modResults: Record<string, unknown> };
        };
      };
    };

    const plistResult = await iosModified.mods?.ios?.infoPlist?.({ modResults: {} });
    expect(plistResult?.modResults.NSMicrophoneUsageDescription).toBe(
      DEFAULT_MICROPHONE_PERMISSION,
    );
    expect(plistResult?.modResults.NSSpeechRecognitionUsageDescription).toBeUndefined();

    const androidModified = withFeedbackDuckAndroid(makeBaseConfig(), {
      videoAudio: true,
    }) as ExpoConfig & {
      mods?: {
        android?: {
          manifest?: unknown;
        };
      };
    };
    expect(androidModified.mods?.android?.manifest).toBeDefined();
  });
});
