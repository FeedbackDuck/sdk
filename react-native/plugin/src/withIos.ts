import {
  type ConfigPlugin,
  IOSConfig,
  withInfoPlist,
  withPodfileProperties,
  withXcodeProject,
} from 'expo/config-plugins';
import type { FeedbackDuckPluginProps } from './index';

export const DEFAULT_MICROPHONE_PERMISSION =
  'Allow $(PRODUCT_NAME) to record voice notes when sending feedback.';
export const DEFAULT_SPEECH_RECOGNITION_PERMISSION =
  'Allow $(PRODUCT_NAME) to transcribe voice notes on your device when sending feedback.';
export const MIN_IOS_DEPLOYMENT_TARGET = '17.0';

function parseSemverTuple(version: string): [number, number] {
  const parts = version.split('.');
  const major = Number.parseInt(parts[0] ?? '0', 10) || 0;
  const minor = Number.parseInt(parts[1] ?? '0', 10) || 0;
  return [major, minor];
}

function maxDeploymentTarget(existing: string | undefined, minimum: string): string {
  if (!existing) {
    return minimum;
  }
  const [eMajor, eMinor] = parseSemverTuple(existing);
  const [mMajor, mMinor] = parseSemverTuple(minimum);
  if (eMajor > mMajor || (eMajor === mMajor && eMinor >= mMinor)) {
    return existing;
  }
  return minimum;
}

export const withFeedbackDuckIos: ConfigPlugin<FeedbackDuckPluginProps> = (config, props) => {
  const minTarget = props.iosDeploymentTarget ?? MIN_IOS_DEPLOYMENT_TARGET;

  let nextConfig = withPodfileProperties(config, (c) => {
    c.modResults['ios.deploymentTarget'] = maxDeploymentTarget(
      c.modResults['ios.deploymentTarget'],
      minTarget,
    );
    return c;
  });

  nextConfig = withXcodeProject(nextConfig, (c) => {
    const [, mainTarget] = IOSConfig.Target.findFirstNativeTarget(c.modResults);
    for (const [, buildConfig] of IOSConfig.XcodeUtils.getBuildConfigurationsForListId(
      c.modResults,
      mainTarget.buildConfigurationList,
    )) {
      const current = buildConfig.buildSettings.IPHONEOS_DEPLOYMENT_TARGET;
      const currentStr =
        typeof current === 'string' ? current.replace(/^"(.*)"$/, '$1') : undefined;
      buildConfig.buildSettings.IPHONEOS_DEPLOYMENT_TARGET = maxDeploymentTarget(
        currentStr,
        minTarget,
      );
    }
    return c;
  });

  if (props.voice || props.videoAudio) {
    nextConfig = withInfoPlist(nextConfig, (c) => {
      if (props.microphonePermission !== undefined) {
        c.modResults.NSMicrophoneUsageDescription = props.microphonePermission;
      } else if (!c.modResults.NSMicrophoneUsageDescription) {
        c.modResults.NSMicrophoneUsageDescription = DEFAULT_MICROPHONE_PERMISSION;
      }

      if (props.voice) {
        if (props.speechRecognitionPermission !== undefined) {
          c.modResults.NSSpeechRecognitionUsageDescription = props.speechRecognitionPermission;
        } else if (!c.modResults.NSSpeechRecognitionUsageDescription) {
          c.modResults.NSSpeechRecognitionUsageDescription = DEFAULT_SPEECH_RECOGNITION_PERMISSION;
        }
      }

      return c;
    });
  }

  return nextConfig;
};
