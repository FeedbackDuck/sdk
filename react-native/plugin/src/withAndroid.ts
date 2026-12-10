import { AndroidConfig, type ConfigPlugin, withGradleProperties } from 'expo/config-plugins';
import type { FeedbackDuckPluginProps } from './index';

export const MIN_ANDROID_SDK_VERSION = 26;

interface GradlePropertyLike {
  type: string;
  key?: string;
  value?: string;
}

function upsertGradleProperty(
  properties: GradlePropertyLike[],
  key: string,
  computeValue: (existing: string | undefined) => string,
) {
  const existingItem = properties.find((item) => item.type === 'property' && item.key === key);
  const nextValue = computeValue(existingItem?.value);
  if (existingItem) {
    existingItem.value = nextValue;
  } else {
    properties.push({ type: 'property', key, value: nextValue });
  }
}

export const withFeedbackDuckAndroid: ConfigPlugin<FeedbackDuckPluginProps> = (config, props) => {
  const requiredMinSdk = Math.max(
    MIN_ANDROID_SDK_VERSION,
    props.androidMinSdkVersion ?? MIN_ANDROID_SDK_VERSION,
  );

  let nextConfig = withGradleProperties(config, (c) => {
    upsertGradleProperty(
      c.modResults as GradlePropertyLike[],
      'android.minSdkVersion',
      (existing) => {
        const parsed = existing ? Number.parseInt(existing, 10) : 0;
        return String(Number.isFinite(parsed) ? Math.max(parsed, requiredMinSdk) : requiredMinSdk);
      },
    );
    return c;
  });

  if (props.voice || props.videoAudio) {
    nextConfig = AndroidConfig.Permissions.withPermissions(nextConfig, [
      'android.permission.RECORD_AUDIO',
    ]);
  }

  return nextConfig;
};
