import { type ConfigPlugin, createRunOncePlugin } from 'expo/config-plugins';
import { withFeedbackDuckAndroid } from './withAndroid';
import { withFeedbackDuckIos } from './withIos';

export interface FeedbackDuckPluginProps {
  /**
   * Enable voice recording and on-device speech recognition permissions.
   * Default: false
   */
  voice?: boolean;
  /**
   * Enable microphone permission for opt-in screen video audio (`fields.videoAudio`).
   * Adds only NSMicrophoneUsageDescription (iOS) and RECORD_AUDIO (Android), without
   * speech recognition. Default: false
   */
  videoAudio?: boolean;
  /**
   * Override iOS NSMicrophoneUsageDescription when `voice` or `videoAudio` is true.
   */
  microphonePermission?: string;
  /**
   * Override iOS NSSpeechRecognitionUsageDescription when `voice` is true.
   */
  speechRecognitionPermission?: string;
  /**
   * Minimum iOS deployment target enforced during prebuild. Default: "17.0".
   */
  iosDeploymentTarget?: string;
  /**
   * Minimum Android minSdkVersion enforced during prebuild. Default: 26.
   */
  androidMinSdkVersion?: number;
}

const withFeedbackDuck: ConfigPlugin<FeedbackDuckPluginProps | undefined> = (
  config,
  props = {},
) => {
  let nextConfig = withFeedbackDuckIos(config, props);
  nextConfig = withFeedbackDuckAndroid(nextConfig, props);
  return nextConfig;
};

export default createRunOncePlugin(withFeedbackDuck, '@feedback-duck/react-native', '3.3.0');
